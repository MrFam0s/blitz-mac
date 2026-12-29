import Foundation

enum SimulatorOperation: Equatable {
    case status, repair, start
    case select(udid: String, purpose: ProjectSimulatorProfile.Purpose?, pinnedRuntime: String?)
}

/// Both the app and every macOS MCP connection use this coordinator. A main-actor method
/// can re-enter at every await, so hold the profile lease through creation and verification.
@MainActor
final class ProjectSimulatorCoordinator {
    private struct Key: Hashable {
        let path: String
        let profileID: String
    }
    private static var busy: Set<Key> = []
    private static var pending: [Key: (SimulatorCreation, String)] = [:]
    private static var selections: [Key: UUID] = [:]
    private static var resetting: Set<UUID> = []

    static func isOccupied(_ owner: SimulatorMaintenanceOwner) -> Bool {
        let key = Key(path: owner.root.path, profileID: owner.profileID)
        return busy.contains(key) || pending[key] != nil || resetting.contains(owner.id)
    }

    /// Hold the same profile lease as UI and MCP through the final read, erase and verification.
    static func withResetLease(_ owner: SimulatorMaintenanceOwner, perform: () async throws -> Void) async throws {
        guard !isOccupied(owner) else { throw SimulatorProblem.transition }
        let key = Key(path: owner.root.path, profileID: owner.profileID)
        busy.insert(key)
        resetting.insert(owner.id)
        defer {
            resetting.remove(owner.id)
            busy.remove(key)
        }
        try await perform()
    }

    let service: any SimulatorDeviceService
    let store: any SimulatorPreferences

    init(service: any SimulatorDeviceService, store: any SimulatorPreferences) {
        self.service = service
        self.store = store
    }

    func run(_ operation: SimulatorOperation, project: Project, profileID: String = ProjectSimulatorProfile.primary,
             isCurrent: () -> Bool = { true }) async throws -> SimulatorResolution {
        guard project.platform == .iOS else { throw SimulatorProblem.registration }
        let key = Key(path: URL(fileURLWithPath: project.path).resolvingSymlinksInPath().standardizedFileURL.path,
                      profileID: profileID)
        let writing = operation != .status
        if case .select = operation { Self.selections[key] = UUID() }
        let selection = Self.selections[key]
        func check() throws {
            try Task.checkCancellation()
            guard isCurrent(), selection == Self.selections[key] else { throw SimulatorProblem.changed }
        }
        while Self.busy.contains(key) {
            try check()
            try await Task.sleep(for: .milliseconds(20))
        }
        Self.busy.insert(key)
        defer { Self.busy.remove(key) }
        try check()
        var record = try store.read(project, profileID: profileID)
        if profileID != ProjectSimulatorProfile.primary, record.profile == nil {
            guard case .select(_, .some, _) = operation else { throw SimulatorProblem.registration }
        }
        func recheck() throws {
            try check()
            let fresh = try store.read(project, profileID: profileID)
            // A sibling may have finished while this request awaited simctl. Refresh
            // ownership claims without discarding changes to unrelated profiles.
            guard fresh.root == record.root, fresh.projectID == record.projectID,
                  fresh.profileID == record.profileID, fresh.profile == record.profile,
                  fresh.udid == record.udid, fresh.releaseTarget == record.releaseTarget else {
                throw SimulatorProblem.changed
            }
            record = fresh
        }
        let minimum: SimulatorVersion?
        var inventory: SimulatorInventory
        do {
            minimum = try await Task.detached(priority: .userInitiated) { [record] in try record.deploymentTarget() }.value
            inventory = try await service.inventory()
        } catch {
            if !writing {
                try recheck()
                return SimulatorResolution(record: record, reason: .classify(error), action: .retry)
            }
            throw error
        }
        try recheck()
        func resolve() -> ProjectSimulatorResolver {
            ProjectSimulatorResolver(inventory: inventory, record: record, minimum: minimum)
        }
        var result: SimulatorResolution
        if case .select(let id, let role, let pin) = operation {
            let binding = pin ?? record.profile?.pinnedRuntime
            result = try resolve().selection(id, purpose: role, pin: binding == "" ? nil : binding)
        } else {
            result = resolve().resolve()
        }
        if !writing {
            if let pending = Self.pending[key], result.plan != nil ||
                (result.action == .reuse && result.device?.udid.caseInsensitiveCompare(pending.1) != .orderedSame) {
                return .init(record: record, reason: .unconfirmed, action: .retry, choices: result.choices)
            }
            return result
        }
        var created = false
        if let plan = result.plan {
            // A second snapshot can turn creation into reuse while Xcode is finishing an update.
            inventory = try await service.inventory()
            try recheck()
            result = resolve().resolve()
            if let fresh = result.plan {
                guard fresh == plan else { throw SimulatorProblem.changed }
                guard Self.pending[key] == nil else { throw SimulatorProblem.unconfirmed }
                let id = try await service.create(fresh)
                Self.pending[key] = (fresh, id)
                try recheck()
                inventory = try await service.inventory()
                try recheck()
                result = resolve().resolve()
                guard result.action == .reuse, result.device?.udid.caseInsensitiveCompare(id) == .orderedSame,
                      result.profile?.runtimeIdentifier == fresh.runtime else { throw SimulatorProblem.unconfirmed }
                created = true
            }
        }
        if result.action == .reuse, let pending = Self.pending[key] {
            guard let profile = result.profile,
                  profile.udid.caseInsensitiveCompare(pending.1) == .orderedSame,
                  profile.name == pending.0.name, profile.deviceTypeIdentifier == pending.0.type,
                  profile.runtimeIdentifier == pending.0.runtime else { throw SimulatorProblem.unconfirmed }
            created = true
        }
        guard result.action == .none || result.action == .reuse, let chosen = result.profile,
              let device = result.device else { return result }
        if let id = UUID(uuidString: chosen.udid), Self.resetting.contains(id) { throw SimulatorProblem.transition }
        try recheck()
        guard record.owns(device), !record.reservedNames.contains(chosen.name) else { throw SimulatorProblem.foreign }
        // Keep the previous binding if booting fails, the user switches projects,
        // or the freshly booted device no longer matches the original identity.
        if operation == .start && !device.isBooted {
            try await service.bootInBackground(udid: chosen.udid)
            try recheck()
            inventory = try await service.inventory()
            try recheck()
            let verified = resolve().resolve()
            guard verified.profile == chosen, verified.device?.isBooted == true,
                  verified.action == result.action else { throw SimulatorProblem.unconfirmed }
        }
        if chosen != record.profile {
            do { try store.save(chosen, replacing: record) }
            catch {
                let reason = SimulatorProblem.classify(error)
                throw reason == .offline ? SimulatorProblem.saveFailed : reason
            }
        }
        let saved = try store.read(project, profileID: profileID)
        guard saved.profile == chosen, saved.udid == chosen.udid else { throw SimulatorProblem.changed }
        Self.pending[key] = nil
        var final = ProjectSimulatorResolver(inventory: inventory, record: saved, minimum: minimum).resolve()
        guard final.action == .none, final.profile == chosen else { throw SimulatorProblem.changed }
        final.created = created
        return final
    }
}

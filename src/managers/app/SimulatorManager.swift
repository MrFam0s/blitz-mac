import Foundation

protocol SimulatorDeviceService: Sendable {
    func inventory() async throws -> SimulatorInventory
    func create(_ plan: SimulatorCreation) async throws -> String
    func bootInBackground(udid: String) async throws
}

@MainActor
@Observable
final class SimulatorManager {
    private(set) var simulators: [SimulatorInfo] = []
    private(set) var selectedDeviceID: String?
    private(set) var projectID: String?
    private(set) var isBooting = false
    private(set) var bootingDeviceName: String?
    private(set) var errorMessage: String?
    private(set) var recovery: SimulatorResolution?
    private(set) var pinnedRuntime: String?
    private(set) var createdMessage: String?
    private(set) var canStart = false
    private var revision = 0
    private var active: Project?
    let coordinator: ProjectSimulatorCoordinator

    var bootedDeviceId: String? {
        guard let selectedDeviceID, canStart else { return nil }
        return simulators.first {
            $0.isBooted && $0.udid.caseInsensitiveCompare(selectedDeviceID) == .orderedSame && $0.supportsAppInteraction
        }?.udid
    }

    init(service: any SimulatorDeviceService = SimulatorService(), store: any SimulatorPreferences = ProjectSimulatorStore()) {
        coordinator = ProjectSimulatorCoordinator(service: service, store: store)
    }

    /// The registered file is authoritative, even when the visible project did not change.
    func activate(project: Project?) {
        let changed = projectID != project?.id || active?.path != project?.path ||
            active?.selectedReleaseTarget != project?.selectedReleaseTarget
        active = project
        let saved: SimulatorRecord?
        do {
            saved = try project.flatMap { $0.platform == .iOS
                ? try coordinator.store.read($0, profileID: ProjectSimulatorProfile.primary) : nil }
        } catch {
            if !changed {
                canStart = false
                simulators = []
                errorMessage = SimulatorProblem.classify(error).message
                return
            }
            saved = nil
        }
        guard changed || selectedDeviceID != saved?.udid || pinnedRuntime != saved?.profile?.pinnedRuntime else { return }
        revision += 1
        projectID = project?.id
        selectedDeviceID = saved?.udid
        simulators = []
        canStart = false
        isBooting = false
        bootingDeviceName = nil
        errorMessage = nil
        recovery = nil
        pinnedRuntime = saved?.profile?.pinnedRuntime
        createdMessage = nil
    }

    private func display(_ result: SimulatorResolution) {
        let previous = selectedDeviceID
        simulators = result.choices
        selectedDeviceID = result.record.udid
        canStart = [.none, .reuse, .create].contains(result.action)
        recovery = result.action == .none ? nil : result
        pinnedRuntime = result.record.profile?.pinnedRuntime
        if !result.created && (result.record.udid != previous || result.action != .none) { createdMessage = nil }
        if result.created { createdMessage = result.message }
        errorMessage = result.action == .retry ? result.message : nil
    }

    @discardableResult
    func loadSimulators() async -> Bool {
        let token = revision
        do {
            if let active, active.platform == .iOS {
                let result = try await coordinator.run(.status, project: active, isCurrent: { self.revision == token })
                guard token == revision, !Task.isCancelled else { return false }
                display(result)
                return result.action != .retry
            }
            let inventory = try await coordinator.service.inventory()
            guard token == revision, !Task.isCancelled else { return false }
            simulators = inventory.choices(minimum: nil)
            errorMessage = nil
            return true
        } catch {
            guard token == revision, !Task.isCancelled else { return false }
            simulators = []
            canStart = false
            errorMessage = SimulatorProblem.classify(error).message
            return false
        }
    }

    func runningDeviceForPreview(in project: Project?) async -> String? {
        activate(project: project)
        guard project?.platform == .iOS, await loadSimulators(), projectID == project?.id else { return nil }
        return bootedDeviceId
    }

    /// MCP may address a background project. Only a verified primary write may update the visible choice.
    func perform(_ operation: SimulatorOperation, project: Project, profileID: String, fromUI: Bool = false) async throws -> SimulatorResolution {
        let token = revision
        let result = try await coordinator.run(operation, project: project, profileID: profileID,
            isCurrent: { !fromUI || self.revision == token && self.projectID == project.id })
        if operation != .status, profileID == ProjectSimulatorProfile.primary, result.action == .none,
           projectID == project.id, let active, active.selectedReleaseTarget == project.selectedReleaseTarget,
           URL(fileURLWithPath: active.path).resolvingSymlinksInPath().path == result.record.root.path {
            display(result)
        }
        return result
    }

    /// Selecting, repairing and starting are separate actions.
    @discardableResult
    func selectDevice(_ udid: String, for project: Project?, removePin: Bool = false) async -> Bool {
        await performVisible(.select(udid: udid, purpose: nil, pinnedRuntime: removePin ? "" : nil), project: project)
    }

    @discardableResult
    func repairSelectedDevice(for project: Project?) async -> Bool {
        await performVisible(.repair, project: project)
    }

    @discardableResult
    func startSelectedDevice(for project: Project?) async -> Bool {
        await performVisible(.start, project: project)
    }

    private func performVisible(_ operation: SimulatorOperation, project: Project?) async -> Bool {
        activate(project: project)
        guard let project, project.platform == .iOS else {
            errorMessage = L10n.tr("Wähle ein iOS-Projekt, um einen Simulator zu verwenden.")
            return false
        }
        guard !isBooting else { return false }
        let token = revision
        isBooting = true
        errorMessage = nil
        createdMessage = nil
        bootingDeviceName = simulators.first { $0.udid == selectedDeviceID }?.name
        defer {
            if token == revision { isBooting = false; bootingDeviceName = nil }
        }
        do {
            let result = try await perform(operation, project: project, profileID: ProjectSimulatorProfile.primary, fromUI: true)
            guard token == revision, !Task.isCancelled else { return false }
            if result.action != .none {
                display(result)
                errorMessage = result.message
                return false
            }
            return true
        } catch {
            guard token == revision, !Task.isCancelled else { return false }
            errorMessage = SimulatorProblem.classify(error).message
            return false
        }
    }

    func requiresUnpin(_ device: SimulatorInfo) -> Bool {
        guard let pin = pinnedRuntime else { return false }
        if let version = SimulatorVersion(pin) { return device.runtimeVersion.flatMap(SimulatorVersion.init) != version }
        return pin != device.runtimeIdentifier
    }
}

// Added for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

struct SimulatorMaintenanceOwner: Equatable, Sendable {
    let id: UUID
    let root: URL
    let profileID: String
    let profile: ProjectSimulatorProfile

    var isPrimary: Bool { profileID == ProjectSimulatorProfile.primary }
}

struct SimulatorMaintenanceEntry: Identifiable, Equatable, Sendable {
    let owner: SimulatorMaintenanceOwner
    let state: String
    let lastUse: Date?
    let bytes: Int64?
    let standardName: Bool
    let matchesEmptyDevice: Bool
    var id: UUID { owner.id }

    // A boot date alone cannot establish inactivity. Some Xcodes report both
    // dates. Never let an older use date override a more recent boot.
    static func lastUse(of device: SimulatorInventory.Device) -> Date? {
        func parse(_ raw: String) -> Date? {
            (try? Date(raw, strategy: .iso8601)) ??
            (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true)))
        }
        guard let used = device.lastUsedAt.flatMap(parse) else { return nil }
        guard let boot = device.lastBootedAt else { return used }
        return parse(boot).map { max(used, $0) }
    }
}

struct SimulatorMaintenanceSnapshot: Sendable {
    let entries: [SimulatorMaintenanceEntry]
    let others: [SimulatorInventory.Device]
    var otherCount: Int { others.count }
    let totalBytes: Int64?

    init(inventory: SimulatorInventory, owners: [UUID: SimulatorMaintenanceOwner]) {
        let names = Dictionary(grouping: inventory.devices) { $0.name.lowercased() }
        // Xcode can keep lastUsedAt after Reset Content and Settings. Use a
        // fresh device on this exact runtime as a reference, never a fixed MB limit.
        var emptySizes: [String: Set<Int64>] = [:]
        for device in inventory.devices where device.state == "Shutdown" && device.isAvailable &&
                device.lastUsedAt == nil && device.lastBootedAt == nil {
            if let runtime = device.runtimeIdentifier, let bytes = device.dataPathSize {
                emptySizes[runtime, default: []].insert(bytes)
            }
        }
        entries = inventory.devices.compactMap { device -> SimulatorMaintenanceEntry? in
            guard let id = UUID(uuidString: device.udid), let owner = owners[id],
                  names[device.name.lowercased()]?.count == 1, inventory.usable(device),
                  let runtime = inventory.runtime(device.runtimeIdentifier),
                  let type = device.deviceTypeIdentifier,
                  let model = inventory.types[type],
                  owner.profile.name == device.name,
                  owner.profile.deviceTypeIdentifier == type,
                  owner.profile.runtimeIdentifier == runtime.identifier,
                  runtime.matches(owner.profile.pinnedRuntime),
                  owner.profile.purpose == .screenshot || owner.profile.purpose == ProjectSimulatorProfile.purpose(for: type)
            else { return nil }
            let generic = ["iPhone", "iPad", model.name ?? "",
                String(type.split(separator: ".").last ?? "").replacingOccurrences(of: "-", with: " ")]
            let name = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let bytes = device.dataPathSize.flatMap { $0 >= 0 ? $0 : nil }
            return .init(owner: owner, state: device.state, lastUse: SimulatorMaintenanceEntry.lastUse(of: device),
                         bytes: bytes, standardName: generic.contains { $0.caseInsensitiveCompare(name) == .orderedSame },
                         matchesEmptyDevice: bytes.map { emptySizes[runtime.identifier]?.contains($0) == true } ?? false)
        }.sorted { $0.owner.profile.name.localizedStandardCompare($1.owner.profile.name) == .orderedAscending }
        let bound = Set(entries.map { $0.id.uuidString })
        others = inventory.devices.filter { device in
            !bound.contains(device.udid.uppercased())
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        totalBytes = inventory.devices.reduce(Optional(Int64(0))) { sum, device in
            guard let sum, let bytes = device.dataPathSize, bytes >= 0, bytes <= Int64.max - sum else { return nil }
            return sum + bytes
        }
    }
}

struct SimulatorMaintenancePolicy {
    static let intervals = [7, 14, 30, 60]
    var primaryDays = 30
    var additionalDays = 14
    var excluded: Set<UUID> = []
    var lastReset: [UUID: Date] = [:]

    func suggests(_ entry: SimulatorMaintenanceEntry, at now: Date) -> Bool {
        guard entry.state == "Shutdown", !excluded.contains(entry.id), !entry.standardName,
              !entry.matchesEmptyDevice, let bytes = entry.bytes, bytes > 0,
              let date = entry.lastUse, date > (lastReset[entry.id] ?? .distantPast) else { return false }
        let days = entry.owner.isPrimary ? primaryDays : additionalDays
        return Self.intervals.contains(days) && now.timeIntervalSince(date) >= Double(days) * 86_400
    }
}

struct SimulatorMaintenanceService: Sendable {
    let snapshot: @Sendable () async throws -> SimulatorMaintenanceSnapshot
    let erase: @Sendable (UUID) async throws -> Void
    let availableBytes: @Sendable () -> Int64?
    let testsInProgress: @Sendable () async throws -> Bool

    static let live = Self(
        snapshot: {
            let inventory = try await SimctlClient().inventory()
            return try SimulatorMaintenanceSnapshot(inventory: inventory, owners: ProjectSimulatorStore().maintenanceOwners())
        },
        erase: { try await SimctlClient().eraseContents(of: $0) },
        availableBytes: {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        },
        testsInProgress: {
            // A test may be preparing a destination that hasn't booted yet. Read only
            // executable names, never command lines, environment variables or logs.
            let names = try await ProcessRunner.run("/bin/ps", arguments: ["-ax", "-o", "ucomm="])
            guard !names.isEmpty else { throw SimulatorProblem.incomplete }
            return names.split(whereSeparator: \.isWhitespace).contains { $0 == "xcodebuild" || $0 == "xctest" }
        }
    )
}

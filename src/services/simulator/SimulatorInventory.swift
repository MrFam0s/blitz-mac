import Foundation

struct SimulatorVersion: Comparable, Sendable {
    private let parts: [Int]

    init?(_ raw: String) {
        let fields = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(fields.count),
              fields.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let numbers = fields.compactMap { Int($0) }
        guard numbers.count == fields.count else { return nil }
        parts = numbers + Array(repeating: 0, count: 4 - fields.count)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct SimulatorCreation: Equatable, Sendable {
    let name: String
    let type: String
    let runtime: String
}

/// Keep the actual runtime ID from simctl, including device-specific variants.
/// Version numbers order compatible runtimes but can never reconstruct their IDs.
struct SimulatorInventory: Sendable {
    typealias Device = SimctlClient.SimctlDevice

    struct DeviceType: Decodable, Sendable {
        let identifier: String
        var name: String?
        var productFamily: String?
        var minRuntimeVersionString: String?
        var maxRuntimeVersionString: String?
        var isAvailable: Bool?

        var supported: Bool {
            let model = identifier.split(separator: ".").last ?? ""
            return isAvailable != false && (model.hasPrefix("iPhone-") || model.hasPrefix("iPad-"))
        }

        func permits(_ version: SimulatorVersion) -> Bool {
            if let minimum = minRuntimeVersionString {
                guard let value = SimulatorVersion(minimum), version >= value else { return false }
            }
            if let maximum = maxRuntimeVersionString {
                guard let value = SimulatorVersion(maximum), version <= value else { return false }
            }
            return supported
        }
    }

    struct Runtime: Decodable, Sendable {
        let identifier: String
        let version: String
        let name: String
        let isAvailable: Bool
        let supportedDeviceTypes: [DeviceType]?
        var platform: String?
        var isInternal: Bool?
        var isBeta: Bool?
        var buildversion: String?
        var isCompatible: Bool?
        var isCompatibleWithXcode: Bool?
        var supportedArchitectures: [String]?
        var availabilityError: String?

        var ios: Bool { platform.map { $0 == "iOS" } ?? identifier.contains(".SimRuntime.iOS-") }
        var usable: Bool {
            guard ios, isAvailable, isCompatible != false, isCompatibleWithXcode != false,
                  availabilityError?.isEmpty != false else { return false }
            #if arch(arm64)
            return supportedArchitectures?.contains("arm64") != false
            #else
            return supportedArchitectures?.contains("x86_64") != false
            #endif
        }
        var stable: Bool {
            guard isInternal != true, isBeta != true, SimulatorVersion(version) != nil else { return false }
            // A seed can have a plain numeric version and a lowercase build suffix.
            if let buildversion, buildversion.range(of: #"[0-9][a-z]+$"#, options: .regularExpression) != nil { return false }
            let label = (name + " " + identifier).lowercased()
            return label.range(of: #"beta|alpha|preview|seed|internal|\brc[0-9]*\b"#, options: .regularExpression) == nil
        }

        func matches(_ pin: String?) -> Bool {
            guard let pin else { return true }
            if let number = SimulatorVersion(pin) { return SimulatorVersion(version) == number }
            return identifier == pin
        }
    }

    private struct Report: Decodable {
        let devices: [String: [Device]]
        let runtimes: [Runtime]
        let devicetypes: [DeviceType]
    }

    let devices: [Device]
    let runtimes: [Runtime]
    let types: [String: DeviceType]

    static func devices(in groups: [String: [Device]]) -> [Device] {
        groups.flatMap { runtime, values in
            values.map { value in
                var device = value
                device.runtimeIdentifier = runtime
                return device
            }
        }
    }

    init(json: Data) throws {
        let report: Report
        do { report = try JSONDecoder().decode(Report.self, from: json) }
        catch { throw SimulatorProblem.incomplete }
        let devices = Self.devices(in: report.devices)
        guard !report.devices.isEmpty, !report.devicetypes.isEmpty,
              report.devices.keys.allSatisfy({ !$0.isEmpty }),
              report.runtimes.filter(\.usable).allSatisfy({ runtime in
                  report.devices[runtime.identifier] != nil && runtime.supportedDeviceTypes?.isEmpty == false
              }),
              devices.filter(\.isAvailable).allSatisfy({ device in
                  report.runtimes.contains { $0.identifier == device.runtimeIdentifier }
              }),
              devices.allSatisfy({ UUID(uuidString: $0.udid) != nil }) else { throw SimulatorProblem.incomplete }
        try self.init(devices: devices, runtimes: report.runtimes, types: report.devicetypes)
    }

    init(devices: [Device], runtimes: [Runtime], types: [DeviceType]) throws {
        guard Set(devices.map { $0.udid.uppercased() }).count == devices.count,
              Set(runtimes.map(\.identifier)).count == runtimes.count,
              Set(types.map(\.identifier)).count == types.count,
              types.allSatisfy({ !$0.identifier.isEmpty }),
              runtimes.allSatisfy({ !$0.identifier.isEmpty && !$0.version.isEmpty && !$0.name.isEmpty }),
              devices.allSatisfy({ !$0.udid.isEmpty && !$0.name.isEmpty && !$0.state.isEmpty && $0.runtimeIdentifier != nil })
        else { throw SimulatorProblem.incomplete }
        self.devices = devices
        self.runtimes = runtimes
        self.types = Dictionary(uniqueKeysWithValues: types.map { ($0.identifier, $0) })
    }

    func device(_ udid: String?) -> Device? {
        guard let udid else { return nil }
        return devices.first { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }
    }

    func runtime(_ id: String?) -> Runtime? { runtimes.first { $0.identifier == id } }

    func compatible(_ runtime: Runtime, type: String, minimum: SimulatorVersion?) -> Bool {
        guard runtime.usable, let number = SimulatorVersion(runtime.version),
              minimum.map({ number >= $0 }) ?? true, types[type]?.permits(number) == true,
              let supported = runtime.supportedDeviceTypes?.first(where: { $0.identifier == type }) else { return false }
        return supported.permits(number)
    }

    func usable(_ device: Device, minimum: SimulatorVersion? = nil) -> Bool {
        guard device.isAvailable, device.availabilityError?.isEmpty != false,
              ["Shutdown", "Booted"].contains(device.state),
              let runtime = runtime(device.runtimeIdentifier), let type = device.deviceTypeIdentifier else { return false }
        return compatible(runtime, type: type, minimum: minimum)
    }

    func choices(minimum: SimulatorVersion?) -> [SimulatorInfo] {
        devices.filter { usable($0, minimum: minimum) }.map {
            SimulatorInfo(udid: $0.udid, name: $0.name, state: $0.state,
                          deviceTypeIdentifier: $0.deviceTypeIdentifier, lastBootedAt: $0.lastBootedAt,
                          runtimeIdentifier: $0.runtimeIdentifier, runtimeVersion: runtime($0.runtimeIdentifier)?.version)
        }.sorted { ($0.name, $0.udid) < ($1.name, $1.udid) }
    }
}

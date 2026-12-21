import Foundation

struct SimulatorResolution {
    enum Action: String { case none, reuse, create, select, retry }
    let record: SimulatorRecord
    let reason: SimulatorProblem
    let action: Action
    var device: SimulatorInventory.Device?
    var profile: ProjectSimulatorProfile?
    var previousRuntime: String?
    var plan: SimulatorCreation?
    var choices: [SimulatorInfo] = []
    var created = false

    var message: String {
        if created { return SimulatorProblem.created.message }
        switch action {
        case .reuse: return reason.message + " " + SimulatorProblem.reuse.message
        case .create: return reason.message + " " + SimulatorProblem.create.message
        default: return reason.message
        }
    }

    var payload: [String: Any] {
        var result: [String: Any] = [
            "projectId": record.projectID, "profileId": record.profileID, "platform": "iOS",
            "diagnosis": reason.rawValue, "proposedAction": action.rawValue, "message": message,
            "created": created, "emptyTestState": created,
            "registeredProfiles": record.registeredProfiles,
            "choices": choices.map { $0.simulatorPayload }
        ]
        let known = profile ?? record.profile
        result["savedUDID"] = record.udid
        result["savedName"] = record.profile?.name
        result["name"] = known?.name ?? device?.name
        result["deviceTypeIdentifier"] = known?.deviceTypeIdentifier ?? device?.deviceTypeIdentifier
        result["purpose"] = known?.purpose.rawValue
        result["lastRuntime"] = record.profile?.runtimeIdentifier ?? previousRuntime ?? (action == .none ? profile?.runtimeIdentifier : nil)
        result["pinnedRuntime"] = known?.pinnedRuntime
        result["runtimeIdentifier"] = plan?.runtime ?? known?.runtimeIdentifier ?? previousRuntime
        result["runtimeVersion"] = known?.runtimeVersion
        if let device, action == .none {
            result["udid"] = device.udid
            result["state"] = device.state
            result["isBooted"] = device.isBooted
        } else if let device, action == .reuse {
            result["candidateUDID"] = device.udid
        }
        return result
    }
}

extension SimulatorInfo {
    var simulatorPayload: [String: Any] {
        var fields: [String: Any] = ["udid": udid, "name": name, "state": state, "isBooted": isBooted,
            "supportsDevicePose": deviceTypeIdentifier == SimulatorPose.deviceType]
        fields["deviceTypeIdentifier"] = deviceTypeIdentifier
        fields["runtimeIdentifier"] = runtimeIdentifier
        fields["runtimeVersion"] = runtimeVersion
        return fields
    }
}

struct ProjectSimulatorResolver {
    typealias Device = SimulatorInventory.Device
    typealias Profile = ProjectSimulatorProfile
    let inventory: SimulatorInventory
    let record: SimulatorRecord
    let minimum: SimulatorVersion?

    private var choices: [SimulatorInfo] {
        inventory.choices(minimum: minimum).filter {
            !record.reservedIDs.contains($0.udid.uppercased()) && !record.reservedNames.contains($0.name)
        }
    }

    func selection(_ id: String, purpose: Profile.Purpose?, pin: String?) throws -> SimulatorResolution {
        guard let device = inventory.device(id), inventory.usable(device, minimum: minimum),
              let type = device.deviceTypeIdentifier, let runtime = inventory.runtime(device.runtimeIdentifier)
        else { throw SimulatorProblem.incompatible }
        guard record.owns(device), !record.reservedNames.contains(device.name) else { throw SimulatorProblem.foreign }
        let role = purpose ?? (record.profile?.purpose == .screenshot ? .screenshot : Profile.purpose(for: type))
        guard role == .screenshot || role == Profile.purpose(for: type) else { throw SimulatorProblem.registration }
        guard runtime.matches(pin) else { throw SimulatorProblem.pinned }
        let profile = Profile(projectID: record.projectID, udid: device.udid, name: device.name,
            deviceTypeIdentifier: type, platform: .iOS, runtimeIdentifier: runtime.identifier,
            runtimeVersion: runtime.version, purpose: role, pinnedRuntime: pin)
        return .init(record: record, reason: .ready, action: .none, device: device, profile: profile, choices: choices)
    }

    func resolve() -> SimulatorResolution {
        func blocked(_ reason: SimulatorProblem, _ action: SimulatorResolution.Action = .select) -> SimulatorResolution {
            let evidence = inventory.device(record.udid)
            return .init(record: record, reason: reason, action: action, device: evidence,
                         previousRuntime: evidence?.runtimeIdentifier, choices: choices)
        }
        guard let udid = record.udid else { return blocked(.unselected) }
        let old = inventory.device(udid)
        let saved = record.profile
        if let old {
            guard record.owns(old), !record.reservedNames.contains(old.name) else { return blocked(.foreign) }
            if let error = old.availabilityError, SimulatorProblem.denied(error) { return blocked(.permission, .retry) }
            if !["Booted", "Shutdown"].contains(old.state) { return blocked(.transition, .retry) }
            guard let type = old.deviceTypeIdentifier else { return blocked(.legacyUnknown) }
            if let saved, saved.deviceTypeIdentifier != type || saved.runtimeIdentifier != old.runtimeIdentifier {
                return blocked(.changed)
            }
            if inventory.usable(old, minimum: minimum) {
                guard let selected = try? selection(udid, purpose: saved?.purpose, pin: saved?.pinnedRuntime)
                else { return blocked(.pinned) }
                return selected
            }
            if old.isAvailable, inventory.runtime(old.runtimeIdentifier) == nil { return blocked(.incomplete, .retry) }
            if let runtime = inventory.runtime(old.runtimeIdentifier), runtime.usable, !old.isAvailable {
                return blocked(.incomplete, .retry)
            }
        }

        guard let name = saved?.name ?? old?.name, let type = saved?.deviceTypeIdentifier ?? old?.deviceTypeIdentifier,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.hasPrefix("-"), name.rangeOfCharacter(from: .controlCharacters) == nil,
              let previousRuntime = saved?.runtimeIdentifier ?? old?.runtimeIdentifier else { return blocked(.legacyUnknown) }
        if let old, old.name != name { return blocked(.changed) }
        guard let model = inventory.types[type], model.supported else { return blocked(.incompatible) }
        let role = saved?.purpose ?? Profile.purpose(for: type)
        guard role == .screenshot || role == Profile.purpose(for: type) else { return blocked(.changed) }
        // A stock model name does not establish a project identity. Never synthesize a prefix from a title.
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let generic = inventory.types.values.compactMap(\.name) + ["iPhone", "iPad",
            String(type.split(separator: ".").last ?? "").replacingOccurrences(of: "-", with: " ")]
        guard !generic.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return blocked(.generic) }
        guard !record.reservedNames.contains(name) else { return blocked(.foreign) }
        let matches = inventory.devices.filter { $0.name == name }
        for match in matches {
            if let error = match.availabilityError, SimulatorProblem.denied(error) { return blocked(.permission, .retry) }
            if !["Booted", "Shutdown"].contains(match.state) { return blocked(.transition, .retry) }
            if match.deviceTypeIdentifier == nil { return blocked(.legacyUnknown) }
            if match.deviceTypeIdentifier != type { return blocked(.ambiguous) }
            if !record.owns(match) { return blocked(.foreign) }
            if match.isAvailable, inventory.runtime(match.runtimeIdentifier) == nil { return blocked(.incomplete, .retry) }
            if inventory.runtime(match.runtimeIdentifier)?.usable == true,
               !match.isAvailable || match.availabilityError?.isEmpty == false { return blocked(.incomplete, .retry) }
        }

        let pin = saved?.pinnedRuntime
        let considered = inventory.runtimes.filter { $0.ios && $0.matches(pin) }
        if considered.contains(where: { SimulatorProblem.denied($0.availabilityError ?? "") }) {
            return blocked(.permission, .retry)
        }
        if considered.contains(where: { $0.usable && ($0.supportedDeviceTypes?.isEmpty != false || SimulatorVersion($0.version) == nil) }) {
            return blocked(.incomplete, .retry)
        }
        let viable = considered.filter { $0.stable && inventory.compatible($0, type: type, minimum: minimum) }
        let missing: SimulatorProblem = inventory.runtime(previousRuntime)?.usable == true ? .missingDevice : .missingRuntime
        guard !viable.isEmpty else {
            return blocked(pin != nil ? .pinned : considered.isEmpty ? .missingRuntime : .incompatible)
        }
        let existing = matches.filter { device in
            viable.contains { $0.identifier == device.runtimeIdentifier } && inventory.usable(device, minimum: minimum)
        }
        guard existing.count < 2 else { return blocked(.ambiguous) }
        if let device = existing.first {
            guard let selected = try? selection(device.udid, purpose: role, pin: pin) else { return blocked(.changed) }
            return .init(record: record, reason: missing, action: .reuse, device: device,
                         profile: selected.profile, previousRuntime: previousRuntime, choices: choices)
        }
        guard let latest = viable.compactMap({ SimulatorVersion($0.version) }).max() else { return blocked(.incompatible) }
        let preferred = viable.filter { SimulatorVersion($0.version) == latest }
        guard preferred.count == 1, let runtime = preferred.first else { return blocked(.ambiguous) }
        // A device can temporarily disappear from the available subset while CoreSimulator creates it.
        guard !matches.contains(where: { $0.runtimeIdentifier == runtime.identifier }) else { return blocked(.incomplete, .retry) }
        let profile = Profile(projectID: record.projectID, udid: udid, name: name, deviceTypeIdentifier: type,
                              platform: .iOS, runtimeIdentifier: runtime.identifier, runtimeVersion: runtime.version,
                              purpose: role, pinnedRuntime: pin)
        return .init(record: record, reason: missing, action: .create, profile: profile, previousRuntime: previousRuntime,
                     plan: .init(name: name, type: type, runtime: runtime.identifier), choices: choices)
    }
}

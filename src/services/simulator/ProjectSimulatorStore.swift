import Darwin
import Foundation

struct ProjectSimulatorProfile: Codable, Equatable, Sendable {
    enum Purpose: String, Codable, Sendable { case standard, duo, screenshot }

    let projectID: String
    let udid: String
    let name: String
    let deviceTypeIdentifier: String
    let platform: ProjectPlatform
    let runtimeIdentifier: String
    let runtimeVersion: String?
    let purpose: Purpose
    let pinnedRuntime: String?

    static let primary = "primary"

    static func purpose(for type: String) -> Purpose {
        type == SimulatorPose.deviceType ? .duo : .standard
    }
}

struct SimulatorRecord: Equatable, Sendable {
    let projectID: String
    let root: URL
    let profileID: String
    let udid: String?
    let profile: ProjectSimulatorProfile?
    var releaseTarget: ProjectReleaseTarget?
    var registeredProfiles: [String] = []
    var reservedIDs: Set<String> = []
    var reservedNames: Set<String> = []

    func owns(_ device: SimulatorInventory.Device) -> Bool {
        !reservedIDs.contains(device.udid.uppercased())
    }

    /// Reuse the read-only app target parser. Never run build scripts or inspect test targets.
    func deploymentTarget() throws -> SimulatorVersion? {
        let projects = XcodeProjectDiscovery.projectURLs(in: root)
        guard !projects.isEmpty else { return nil }
        var configurations = projects.flatMap(XcodeProjectDiscovery.configurations(in:))
        if let scheme = releaseTarget?.buildSettings?.scheme, !scheme.isEmpty {
            let named = configurations.filter { $0.name == scheme }
            if !named.isEmpty { configurations = named }
        }
        if let bundle = releaseTarget?.bundleIdentifier {
            let matches = configurations.filter { $0.concreteBundleIdentifier == bundle }
            if !matches.isEmpty { configurations = matches }
        }
        if let config = releaseTarget?.buildSettings?.configuration, !config.isEmpty {
            configurations = configurations.filter { $0.configuration == config }
        }
        let targets = Set(configurations.map { $0.projectURL.path + "/" + $0.targetID })
        guard targets.count == 1 else { throw SimulatorProblem.deployment }
        return try configurations.map { config -> SimulatorVersion in
            guard !config.hasUnresolvedBaseConfiguration,
                  !config.settings.keys.contains(where: { $0.hasPrefix("IPHONEOS_DEPLOYMENT_TARGET[") }),
                  let raw = config.settings["IPHONEOS_DEPLOYMENT_TARGET"] as? String,
                  let version = SimulatorVersion(raw) else { throw SimulatorProblem.deployment }
            return version
        }.max()
    }
}

protocol SimulatorPreferences {
    func registered(_ id: String) throws -> Project
    func read(_ project: Project, profileID: String) throws -> SimulatorRecord
    func save(_ selection: ProjectSimulatorProfile, replacing record: SimulatorRecord) throws
}

/// Coordinate the short read/modify/replace section with ordinary metadata saves.
/// Lock the directory, since atomic replacement changes the project.json inode.
enum ProjectMetadataAccess {
    static func locked<T>(_ directory: URL, _ body: () throws -> T) throws -> T {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw SimulatorProblem.transition }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    static let keys = ["simulatorUDID", "simulatorSelection", "simulatorProfiles"]

    static func object(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SimulatorProblem.registration
        }
        return value
    }

    static func encode(_ json: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
    }
}

/// No hydration, project import, settings migration or file creation on a read.
struct ProjectSimulatorStore: SimulatorPreferences {
    var baseDirectory: URL = BlitzPaths.projects

    private func directory(_ id: String, alreadyListed: Bool = false) throws -> URL {
        guard !id.isEmpty, !id.hasPrefix("."), !id.contains("/"), !id.utf8.contains(0),
              try alreadyListed || FileManager.default.contentsOfDirectory(atPath: baseDirectory.path).contains(id) else {
            throw SimulatorProblem.registration
        }
        let root = baseDirectory.appendingPathComponent(id).resolvingSymlinksInPath().standardizedFileURL
        let dir = root.appendingPathComponent(".blitz")
        for file in [dir, dir.appendingPathComponent("project.json")] {
            let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
            let expected: FileAttributeType = file == dir ? .typeDirectory : .typeRegular
            guard attrs[.type] as? FileAttributeType == expected else { throw SimulatorProblem.registration }
        }
        return root
    }

    func registered(_ id: String) throws -> Project {
        let root = try directory(id)
        guard let metadata = try ProjectRepository(baseDirectory: baseDirectory).readMetadataFromDirectory(root),
              metadata.resolvedPlatform == .iOS else { throw SimulatorProblem.registration }
        return Project(id: id, metadata: metadata, path: root.path)
    }

    /// One pass over the registry, including foreign and legacy claims. A name alone
    /// never establishes ownership. An unreadable registration invalidates the scan.
    func maintenanceOwners() throws -> [UUID: SimulatorMaintenanceOwner] {
        let fm = FileManager.default
        let repository = ProjectRepository(baseDirectory: baseDirectory)
        var claims: [UUID: Int] = [:]
        var names: [String: Int] = [:]
        var owners: [UUID: SimulatorMaintenanceOwner] = [:]
        let entries = try fm.contentsOfDirectory(atPath: baseDirectory.path)
        for id in entries where !id.hasPrefix(".") {
            let file = baseDirectory.appendingPathComponent(id).appendingPathComponent(".blitz/project.json")
            do { _ = try fm.attributesOfItem(atPath: file.path) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { continue }
            let root = try directory(id, alreadyListed: true)
            guard let metadata = try repository.readMetadataFromDirectory(root) else { throw SimulatorProblem.changed }

            func claim(_ key: String, _ saved: ProjectSimulatorProfile?, primary: Bool) {
                let selected = primary ? metadata.simulatorUDID : saved?.udid
                let ids = Set([selected, saved?.udid].compactMap { $0.flatMap(UUID.init(uuidString:)) })
                for device in ids { claims[device, default: 0] += 1 }
                guard let saved else { return }
                names[saved.name.lowercased(), default: 0] += 1
                guard metadata.resolvedPlatform == .iOS, saved.projectID == id, saved.platform == .iOS,
                      ProjectReleaseTarget.validID(key), primary == (key == ProjectSimulatorProfile.primary),
                      let selected, let device = UUID(uuidString: selected), UUID(uuidString: saved.udid) == device
                else { return }
                owners[device] = SimulatorMaintenanceOwner(id: device, root: root, profileID: key, profile: saved)
            }
            claim(ProjectSimulatorProfile.primary, metadata.simulatorSelection, primary: true)
            for (key, profile) in metadata.simulatorProfiles ?? [:] { claim(key, profile, primary: false) }
        }
        return owners.filter { claims[$0.key] == 1 && names[$0.value.profile.name.lowercased()] == 1 }
    }

    func read(_ project: Project, profileID: String) throws -> SimulatorRecord {
        guard ProjectReleaseTarget.validID(profileID) else { throw SimulatorProblem.registration }
        let current = try registered(project.id)
        let root = URL(fileURLWithPath: current.path).standardizedFileURL
        guard URL(fileURLWithPath: project.path).resolvingSymlinksInPath().standardizedFileURL.path == root.path,
              current.selectedReleaseTarget == project.selectedReleaseTarget else { throw SimulatorProblem.changed }
        let main = profileID == ProjectSimulatorProfile.primary
        let metadata = current.metadata
        var profile = main ? metadata.simulatorSelection : metadata.simulatorProfiles?[profileID]
        let udid = main ? metadata.simulatorUDID : profile?.udid
        if let saved = profile {
            guard saved.projectID == current.id, saved.platform == .iOS else { throw SimulatorProblem.changed }
            // An older Blitz or a manual repair may have replaced just the legacy key.
            // Never apply the former device's identity or version binding to that new ID.
            if udid?.caseInsensitiveCompare(saved.udid) != .orderedSame { profile = nil }
        }
        var record = SimulatorRecord(projectID: current.id, root: root, profileID: profileID,
                                     udid: udid, profile: profile, releaseTarget: current.selectedReleaseTarget)
        record.registeredProfiles = [ProjectSimulatorProfile.primary] + (metadata.simulatorProfiles ?? [:]).keys.sorted()
        func reserve(_ id: String?, _ value: ProjectSimulatorProfile?) {
            if let id { record.reservedIDs.insert(id.uppercased()) }
            if let value { record.reservedNames.insert(value.name) }
        }
        func reserveOthers(_ info: BlitzProjectMetadata, sameProject: Bool) {
            if !sameProject || !main { reserve(info.simulatorUDID, info.simulatorSelection) }
            for (key, item) in info.simulatorProfiles ?? [:] where !sameProject || key != profileID {
                reserve(item.udid, item)
            }
        }
        reserveOthers(metadata, sameProject: true)
        let repository = ProjectRepository(baseDirectory: baseDirectory)
        for id in try FileManager.default.contentsOfDirectory(atPath: baseDirectory.path) where id != project.id {
            let path = baseDirectory.appendingPathComponent(id)
            guard !id.hasPrefix("."), FileManager.default.fileExists(atPath: path.appendingPathComponent(".blitz/project.json").path) else { continue }
            let other = try directory(id, alreadyListed: true)
            guard other.path != root.path else { throw SimulatorProblem.registration }
            if let info = try repository.readMetadataFromDirectory(other) { reserveOthers(info, sameProject: false) }
        }
        return record
    }

    func save(_ selection: ProjectSimulatorProfile, replacing record: SimulatorRecord) throws {
        let dir = record.root.appendingPathComponent(".blitz")
        let file = dir.appendingPathComponent("project.json")
        try ProjectMetadataAccess.locked(dir) {
            let original = try Data(contentsOf: file)
            let project = try registered(record.projectID)
            guard selection.projectID == project.id,
                  try read(project, profileID: record.profileID) == record else { throw SimulatorProblem.changed }
            var json = try ProjectMetadataAccess.object(original)
            let fields = try ProjectMetadataAccess.object(JSONEncoder().encode(selection))
            func updating(_ previous: Any?) -> [String: Any] {
                var value = previous as? [String: Any] ?? [:]
                value["pinnedRuntime"] = nil
                value["runtimeVersion"] = nil
                return value.merging(fields) { _, fresh in fresh }
            }
            if record.profileID == ProjectSimulatorProfile.primary {
                json["simulatorUDID"] = selection.udid
                json["simulatorSelection"] = updating(json["simulatorSelection"])
            } else {
                var profiles = json["simulatorProfiles"] as? [String: Any] ?? [:]
                profiles[record.profileID] = updating(profiles[record.profileID])
                json["simulatorProfiles"] = profiles
            }
            let bytes = try ProjectMetadataAccess.encode(json)
            guard try directory(project.id).path == record.root.path, try Data(contentsOf: file) == original else {
                throw SimulatorProblem.changed
            }
            try bytes.write(to: file, options: .atomic)
        }
    }
}

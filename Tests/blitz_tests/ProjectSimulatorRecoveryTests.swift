import Foundation
import Testing
import SwiftUI
@testable import Blitz

private typealias Inventory = SimulatorInventory
private typealias Profile = ProjectSimulatorProfile
private let duo = SimulatorPose.deviceType
private let phone = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
private let models = [duo, phone, phone + "-Pro", "com.apple.CoreSimulator.SimDeviceType.iPhone-15"]
    .map { Inventory.DeviceType(identifier: $0) }
private let current = "com.apple.CoreSimulator.SimRuntime.iOS-27-3"
private let variant = current + "-Duo"
private let previous = "com.apple.CoreSimulator.SimRuntime.iOS-27-2"

private func runtime(_ id: String, _ version: String = "27.3", _ types: [String] = []) -> Inventory.Runtime {
    .init(identifier: id, version: version, name: "iOS " + version, isAvailable: true,
          supportedDeviceTypes: models.filter { types.isEmpty || types.contains($0.identifier) }, platform: "iOS")
}

private func device(_ id: String, _ name: String, _ type: String? = phone, _ runtime: String = current,
                    _ state: String = "Shutdown", available: Bool = true) -> Inventory.Device {
    .init(udid: id, name: name, state: state, isAvailable: available, deviceTypeIdentifier: type,
          lastBootedAt: nil, runtimeIdentifier: runtime)
}

private actor FixtureService: SimulatorDeviceService {
    var devices: [Inventory.Device]
    var runtimes: [Inventory.Runtime]
    var creations: [SimulatorCreation] = []
    var starts: [String] = []
    var wrongReceipt = false
    func returnWrongReceipt() { wrongReceipt = true }
    var bootFailure = false
    func failBoot() { bootFailure = true }
    var reads = 0
    var failures: [Int: SimulatorProblem] = [:]
    var appearOnSecondRead: Inventory.Device?
    var pausedAt: Int?
    var resume: CheckedContinuation<Void, Never>?

    init(_ devices: [Inventory.Device] = [], runtimes: [Inventory.Runtime] = [runtime(current)]) {
        self.devices = devices
        self.runtimes = runtimes
    }

    func fail(_ read: Int, _ problem: SimulatorProblem) { failures[read] = problem }
    func pause(_ read: Int) { pausedAt = read }
    func proceed() { resume?.resume(); resume = nil }
    func paused() -> Bool { resume != nil }
    func secondRead(_ device: Inventory.Device) { appearOnSecondRead = device }

    func inventory() async throws -> Inventory {
        reads += 1
        if let failure = failures[reads] { throw failure }
        if reads == 2, let appearOnSecondRead { devices.append(appearOnSecondRead) }
        if reads == pausedAt { await withCheckedContinuation { resume = $0 } }
        return try Inventory(devices: devices, runtimes: runtimes, types: models)
    }

    func create(_ plan: SimulatorCreation) async throws -> String {
        creations.append(plan)
        let id = "replacement-\(creations.count)"
        devices.append(device(id, plan.name, plan.type, plan.runtime))
        return wrongReceipt ? "unexpected" : id
    }

    func bootInBackground(udid: String) async throws {
        starts.append(udid)
        if bootFailure { throw SimulatorProblem.offline }
        guard let i = devices.firstIndex(where: { $0.udid == udid }) else { throw SimulatorProblem.changed }
        let d = devices[i]
        devices[i] = device(d.udid, d.name, d.deviceTypeIdentifier, d.runtimeIdentifier!, "Booted")
    }
}

private final class FixtureStore: SimulatorPreferences {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: ProjectSimulatorStore { ProjectSimulatorStore(baseDirectory: base) }
    var failWrite = false
    var writes = 0
    deinit { try? FileManager.default.removeItem(at: base) }

    func file(_ id: String) -> URL { base.appendingPathComponent(id + "/.blitz/project.json") }
    func registered(_ id: String) throws -> Project { try store.registered(id) }
    func read(_ project: Project, profileID: String) throws -> SimulatorRecord {
        try store.read(project, profileID: profileID)
    }
    func save(_ selection: Profile, replacing record: SimulatorRecord) throws {
        if failWrite { throw CocoaError(.fileWriteUnknown) }
        try store.save(selection, replacing: record)
        writes += 1
    }
    func add(_ id: String, _ name: String? = nil, type: String = phone, pin: String? = nil,
             udid: String? = "old", runtimeID: String = previous) throws -> Project {
        let path = file(id)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        var metadata = BlitzProjectMetadata(name: "Unrelated app title", type: .swift, platform: .iOS, simulatorUDID: udid)
        if let name, let udid {
            metadata.simulatorSelection = Profile(projectID: id, udid: udid, name: name, deviceTypeIdentifier: type,
                platform: .iOS, runtimeIdentifier: runtimeID, runtimeVersion: nil, purpose: Profile.purpose(for: type),
                pinnedRuntime: pin)
        }
        var json = try ProjectMetadataAccess.object(JSONEncoder().encode(metadata))
        json["custom"] = ["untouched": true]
        if var saved = json["simulatorSelection"] as? [String: Any] {
            saved["futureOption"] = 17
            json["simulatorSelection"] = saved
        }
        try ProjectMetadataAccess.encode(json).write(to: path, options: .atomic)
        return try registered(id)
    }
}

@MainActor
@Suite struct ProjectSimulatorRecoveryTests {
    private func waitForPause(_ service: FixtureService) async throws {
        for _ in 0..<500 {
            if await service.paused() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw SimulatorProblem.offline
    }

    @Test func fourIndependentProjectsReuseExactNamesAndNeverAdoptTheTestPhone() async throws {
        let cases = [
            ("Daily Reader", "Daily Reader iPhone Duo", duo, "Daily Reader iPhone 17", phone),
            ("StudioBuddy", "Studio Notes iPhone 17", phone, "Studio Notes Gallery", phone),
            ("PuzzleBox", "PuzzleBox iPhone Duo", duo, "PuzzleBox iPhone 15", models[3].identifier),
            ("Wildlife", "wildlife iPhone Duo", duo, "wildlife iPhone 17 Pro", phone + "-Pro")
        ]
        for (id, name, model, second, otherType) in cases {
            let store = FixtureStore()
            let project = try store.add(id, name, type: model)
            let other = try store.add("background", udid: "other")
            let target = model == duo ? variant : current
            let service = FixtureService([
                device("running", second, otherType, current, "Booted"),
                device("exact", name, model, target),
                device("stock", "iPhone Duo", duo, variant),
                device("gallery", "Studio Notes Portrait")
            ], runtimes: [runtime(current, "27.3", [phone, phone + "-Pro", models[3].identifier]),
                          runtime(variant, "27.3", [duo])])
            let manager = SimulatorManager(service: service, store: store)
            manager.activate(project: other)
            let before = try Data(contentsOf: store.file(id))
            let args = ["projectId": id]
            let status = try await manager.simulatorTool("simulator_project_status", args, activeProjectID: other.id)
            #expect(status["proposedAction"] as? String == "reuse")
            #expect(status["candidateUDID"] as? String == "exact")
            #expect(status["udid"] == nil)
            let listing = try await manager.simulatorTool("simulator_list_devices", args, activeProjectID: other.id)
            let devices = try #require(listing["devices"] as? [[String: Any]])
            #expect(devices.allSatisfy { $0["isSelectedForProject"] as? Bool == false })
            #expect(try Data(contentsOf: store.file(id)) == before)
            #expect(manager.projectID == other.id && manager.selectedDeviceID == "other")
            let fixed = try await manager.simulatorTool("simulator_repair", args, activeProjectID: other.id)
            #expect(fixed["udid"] as? String == "exact")
            #expect(fixed["runtimeIdentifier"] as? String == target)
            #expect(manager.projectID == other.id && manager.selectedDeviceID == "other")
            manager.activate(project: project)
            #expect(await manager.loadSimulators())
            #expect(manager.projectID == fixed["projectId"] as? String)
            #expect(manager.selectedDeviceID == fixed["udid"] as? String)
            let saved = try ProjectMetadataAccess.object(Data(contentsOf: store.file(id)))
            #expect((saved["custom"] as? [String: Bool])?["untouched"] == true)
            #expect((saved["simulatorSelection"] as? [String: Any])?["futureOption"] as? Int == 17)
            _ = try await manager.simulatorTool("simulator_repair", args, activeProjectID: nil)
            #expect(store.writes == 1)
            #expect(await service.starts.isEmpty)
            #expect(await service.creations.isEmpty)
        }
    }

    @Test func firstSelectionUsesOnlyTheNewProjectDeviceAndLeavesTheOtherProjectRunning() async throws {
        let store = FixtureStore()
        let currentProject = try store.add("Reader", "Reader iPhone 17", udid: "running", runtimeID: current)
        let newProject = try store.add("Notes", udid: nil)
        let service = FixtureService([
            device("running", "Reader iPhone 17", phone, current, "Booted"),
            device("stock", "iPhone 17")
        ])
        let manager = SimulatorManager(service: service, store: store)
        manager.activate(project: currentProject)
        let scope = ["projectId": newProject.id, "profileId": "primary"]
        let status = try await manager.simulatorTool("simulator_project_status", scope, activeProjectID: currentProject.id)
        #expect(status["diagnosis"] as? String == "unselected")
        #expect(status["proposedAction"] as? String == "select")
        #expect(status["udid"] == nil && status["savedUDID"] == nil && status["savedName"] == nil)
        #expect(await service.creations.isEmpty)
        #expect(store.writes == 0)
        var choice = scope
        choice["udid"] = "running"
        await #expect(throws: SimulatorProblem.foreign) {
            try await manager.simulatorTool("simulator_select_device", choice, activeProjectID: currentProject.id)
        }
        let id = try await service.create(.init(name: "Notes iPhone 17", type: phone, runtime: current))
        choice["udid"] = id
        let saved = try await manager.simulatorTool("simulator_select_device", choice, activeProjectID: currentProject.id)
        #expect(saved["savedName"] as? String == "Notes iPhone 17")
        #expect(saved["udid"] as? String == id)
        #expect(await service.starts.isEmpty)
        let started = try await manager.simulatorTool("simulator_start", scope, activeProjectID: currentProject.id)
        #expect(started["udid"] as? String == id)
        #expect(started["name"] as? String == "Notes iPhone 17")
        #expect(try store.registered(currentProject.id).metadata.simulatorUDID == "running")
        #expect(manager.projectID == currentProject.id)
        #expect(await service.starts == [id])
        #expect(await service.creations.count == 1)
        #expect(store.writes == 1)
    }

    @Test func externalRenameIsReadOnlyUntilReselectedAndSurvivesRuntimeReplacement() async throws {
        let store = FixtureStore()
        let project = try store.add("Reader", "iPhone 17", runtimeID: current)
        let name = "Reader iPhone 17"
        let service = FixtureService([device("old", name, phone, current, "Booted")])
        let manager = SimulatorManager(service: service, store: store)
        let scope = ["projectId": project.id]
        let read = try await manager.simulatorTool("simulator_project_status", scope, activeProjectID: nil)
        #expect(read["name"] as? String == name)
        #expect(read["savedName"] as? String == "iPhone 17")
        #expect(read["udid"] as? String == "old")
        #expect(store.writes == 0)
        _ = try await manager.simulatorTool("simulator_select_device",
            ["projectId": project.id, "udid": "old"], activeProjectID: nil)
        let verified = try await manager.simulatorTool("simulator_project_status", scope, activeProjectID: nil)
        #expect(verified["savedName"] as? String == name)
        #expect(verified["udid"] as? String == "old")
        #expect(verified["isBooted"] as? Bool == true)
        #expect(store.writes == 1)
        #expect(await service.starts.isEmpty)
        #expect(await service.creations.isEmpty)

        let next = FixtureService([device("stock", "iPhone 17")], runtimes: [runtime("new", "27.4")])
        let replacement = try await ProjectSimulatorCoordinator(service: next, store: store).run(.repair, project: project)
        #expect(replacement.created && replacement.profile?.name == name)
        #expect(await next.creations == [.init(name: name, type: phone, runtime: "new")])
        #expect(await next.starts.isEmpty)
    }

    @Test func twoScreenshotProfilesAreExplicitAndSeparateFromThePrimary() async throws {
        let store = FixtureStore()
        let project = try store.add("StudioBuddy", "Studio Notes iPhone 17", runtimeID: current)
        let service = FixtureService([device("old", "Studio Notes iPhone 17"), device("a", "Studio Notes Large"),
                                      device("b", "Studio Notes Small")])
        let manager = SimulatorManager(service: service, store: store)
        manager.activate(project: project)
        let archive = store.file(project.id).deletingLastPathComponent().appendingPathComponent("archive.json")
        try Data("unchanged".utf8).write(to: archive)
        for id in ["a", "b"] {
            let args = ["projectId": project.id, "profileId": "shots-" + id]
            await #expect(throws: SimulatorProblem.registration) {
                try await manager.simulatorTool("simulator_repair", args, activeProjectID: nil)
            }
            let selection = args.merging(["udid": id, "purpose": "screenshot", "pinnedRuntime": "27.3"]) { _, v in v }
            let saved = try await manager.simulatorTool("simulator_select_device", selection, activeProjectID: nil)
            #expect(saved["purpose"] as? String == "screenshot")
            #expect(saved["pinnedRuntime"] as? String == "27.3")
            #expect(saved["udid"] as? String == id)
        }
        let after = try store.registered(project.id)
        #expect(after.metadata.simulatorProfiles?.count == 2)
        #expect(after.metadata.simulatorUDID == "old" && manager.selectedDeviceID == "old")
        #expect(try Data(contentsOf: archive) == Data("unchanged".utf8))
        #expect(await service.starts.isEmpty)
        #expect(await service.creations.isEmpty)
    }

    @Test func listingAndStatusDoNotCreateThenConcurrentStartAndRepairCreateExactlyOnce() async throws {
        let store = FixtureStore()
        let project = try store.add("Wildlife", "wildlife iPhone Duo", type: duo)
        var beta = runtime("seed", "28")
        beta.isBeta = true
        var unsupported = runtime("xcode", "27.11")
        unsupported.isCompatibleWithXcode = false
        let service = FixtureService([device("running", "wildlife iPhone 17 Pro", phone + "-Pro", current, "Booted")],
            runtimes: [runtime(current, "27.3", [phone + "-Pro"]), runtime("smaller", "27.9"),
                       runtime("new-Duo", "27.10", [duo]), beta, unsupported])
        let manager = SimulatorManager(service: service, store: store)
        let args = ["projectId": project.id]
        let before = try Data(contentsOf: store.file(project.id))
        #expect(await manager.runningDeviceForPreview(in: project) == nil)
        for tool in ["simulator_list_devices", "simulator_project_status"] {
            let status = try await manager.simulatorTool(tool, args, activeProjectID: nil)
            #expect(status["proposedAction"] as? String == "create")
            #expect(status["runtimeIdentifier"] as? String == "new-Duo")
        }
        #expect(try Data(contentsOf: store.file(project.id)) == before)
        #expect(await service.creations.isEmpty)
        #expect(await service.starts.isEmpty)
        let start = Task { await manager.startSelectedDevice(for: project) }
        let repair = try await manager.simulatorTool("simulator_repair", args, activeProjectID: nil)
        #expect(await start.value)
        #expect(repair["udid"] as? String == "replacement-1")
        #expect(manager.bootedDeviceId == "replacement-1")
        let confirmation = try await manager.simulatorTool("simulator_start", args, activeProjectID: nil)
        #expect(confirmation["udid"] as? String == manager.selectedDeviceID)
        #expect(confirmation["created"] as? Bool == false)
        #expect(await service.creations == [.init(name: "wildlife iPhone Duo", type: duo, runtime: "new-Duo")])
        #expect(await service.starts == ["replacement-1"])
        #expect(store.writes == 1)
    }

    @Test func evidenceRequiredForLegacyIDsAndExistingOlderSelectionsWin() async throws {
        for available in [true, false] {
            let store = FixtureStore()
            let project = try store.add("legacy")
            let service = FixtureService([
                device("old", "Exact custom name", phone, previous, available: available),
                device("newer", "Exact custom name")
            ], runtimes: available ? [runtime(previous, "27.2"), runtime(current)] : [runtime(current)])
            let manager = SimulatorManager(service: service, store: store)
            let result = try await manager.perform(.repair, project: project, profileID: "primary")
            #expect(result.device?.udid == (available ? "old" : "newer"))
            #expect(try store.registered(project.id).metadata.simulatorSelection?.name == "Exact custom name")
            #expect(await service.creations.isEmpty)
        }
    }

    @Test func unsafeInventoriesLeaveMetadataUntouched() async throws {
        let cases: [(String?, [Inventory.Device], String?, SimulatorProblem)] = [
            (nil, [device("one", "App")], nil, .legacyUnknown),
            (nil, [device("old", "App", nil, previous, available: false)], nil, .legacyUnknown),
            ("App", [device("one", "App"), device("two", "App")], nil, .ambiguous),
            ("App", [device("one", "App", duo)], nil, .ambiguous),
            ("App", [device("one", "App", phone, current, "Creating")], nil, .transition),
            ("App", [device("old", "App", phone, previous, "Shutting Down")], nil, .transition),
            ("iPhone 17", [device("one", "iPhone 17")], nil, .generic),
            ("App", [device("one", "App")], "27.2", .pinned)
        ]
        for (name, devices, pin, reason) in cases {
            let store = FixtureStore()
            let project = try store.add("project", name, pin: pin)
            let service = FixtureService(devices)
            let coordinator = ProjectSimulatorCoordinator(service: service, store: store)
            let result = try await coordinator.run(.start, project: project)
            #expect(result.reason == reason)
            #expect(result.payload["udid"] == nil)
            #expect(store.writes == 0)
            #expect(await service.creations.isEmpty)
            #expect(await service.starts.isEmpty)
        }
    }

    @Test func offlinePermissionErrorsAndConflictingClaimsDoNotCauseFallback() async throws {
        let store = FixtureStore()
        let project = try store.add("primaryProject", "Reserved")
        _ = try store.add("otherProject", "Reserved", udid: "other")
        let service = FixtureService([device("other", "Reserved")])
        let coordinator = ProjectSimulatorCoordinator(service: service, store: store)
        for (i, error) in [SimulatorProblem.offline, .permission, .incomplete].enumerated() {
            await service.fail(i + 1, error)
            let result = try await coordinator.run(.status, project: project)
            #expect(result.action == .retry && result.reason == error)
        }
        let conflict = try await coordinator.run(.repair, project: project)
        #expect(conflict.reason == .foreign && conflict.choices.isEmpty)
        #expect(store.writes == 0)
        #expect(await service.creations.isEmpty)
    }

    @Test func justInTimeInventoryCanAvoidCreation() async throws {
        let store = FixtureStore()
        let project = try store.add("project", "App")
        let service = FixtureService()
        await service.secondRead(device("appeared", "App"))
        let coordinator = ProjectSimulatorCoordinator(service: service, store: store)
        let result = try await coordinator.run(.repair, project: project)
        #expect(result.device?.udid == "appeared" && !result.created)
        #expect(await service.creations.isEmpty)
    }

    @Test func verificationOrWriteFailureReusesTheCreatedDeviceOnRetry() async throws {
        for failWrite in [true, false] {
            let store = FixtureStore()
            let project = try store.add("project", "App")
            let service = FixtureService()
            store.failWrite = failWrite
            if !failWrite { await service.fail(3, .offline) }
            let manager = SimulatorManager(service: service, store: store)
            manager.activate(project: project)
            await #expect(throws: failWrite ? SimulatorProblem.saveFailed : .offline) {
                try await manager.perform(.repair, project: project, profileID: "primary")
            }
            #expect(manager.selectedDeviceID == "old")
            #expect(try store.registered(project.id).metadata.simulatorUDID == "old")
            #expect(await service.starts.isEmpty)
            store.failWrite = false
            let result = try await manager.perform(.repair, project: project, profileID: "primary")
            #expect(result.created)
            #expect(manager.createdMessage == SimulatorProblem.created.message)
            #expect(manager.selectedDeviceID == "replacement-1")
            #expect(await service.creations.count == 1)
            var stale = project.metadata
            stale.lastOpenedAt = Date()
            try ProjectRepository(baseDirectory: store.base).writeMetadata(projectId: project.id, metadata: stale)
            #expect(try store.registered(project.id).metadata.simulatorUDID == "replacement-1")
        }
    }

    @Test func projectSwitchOrExternalSelectionCancelsPendingCreation() async throws {
        for switchProject in [true, false] {
            let store = FixtureStore()
            let project = try store.add("project", "App")
            let other = try store.add("other", udid: "parallel")
            let service = FixtureService([device("user", "Manual choice")])
            await service.pause(2)
            let manager = SimulatorManager(service: service, store: store)
            let start = Task { await manager.startSelectedDevice(for: project) }
            try await waitForPause(service)
            if switchProject {
                manager.activate(project: other)
            } else {
                var saved = try ProjectMetadataAccess.object(Data(contentsOf: store.file(project.id)))
                saved["simulatorUDID"] = "user"
                try ProjectMetadataAccess.encode(saved).write(to: store.file(project.id), options: .atomic)
            }
            await service.proceed()
            #expect(await start.value == false)
            #expect(await service.creations.isEmpty)
            #expect(await service.starts.isEmpty)
            #expect(store.writes == 0)
            if switchProject {
                #expect(manager.projectID == "other" && manager.selectedDeviceID == "parallel")
            } else {
                manager.activate(project: project)
                #expect(manager.selectedDeviceID == "user")
            }
        }
    }

    @Test func simctlReportPreservesOrphansAndRejectsPartialResults() throws {
        let oldID = UUID().uuidString
        let liveID = UUID().uuidString
        let data = Data("""
        {"devices":{"\(previous)":[{"udid":"\(oldID)","name":"Example","isAvailable":false,"state":"Shutdown",
        "deviceTypeIdentifier":"\(duo)","availabilityError":"runtime profile not found"}],
        "\(variant)":[{"udid":"\(liveID)","name":"Example","isAvailable":true,"state":"Shutdown","deviceTypeIdentifier":"\(duo)"}]},
        "devicetypes":[{"identifier":"\(duo)","minRuntimeVersionString":"27.0"}],
        "runtimes":[{"identifier":"\(variant)","name":"iOS","version":"27.3","isAvailable":true,
        "supportedDeviceTypes":[{"identifier":"\(duo)"}]}]}
        """.utf8)
        let inventory = try Inventory(json: data)
        #expect(inventory.device(oldID)?.runtimeIdentifier == previous)
        #expect(inventory.device(oldID)?.availabilityError != nil)
        #expect(inventory.choices(minimum: nil).map(\.udid) == [liveID])
        #expect(inventory.choices(minimum: SimulatorVersion("28")).isEmpty)
        #expect(throws: SimulatorProblem.incomplete) { try Inventory(json: Data(data.dropLast())) }
        #expect(throws: SimulatorProblem.incomplete) { try Inventory(json: Data("{}".utf8)) }
    }

    @Test func failedStartRetainsOldIDAndNextRepairReusesWithoutBooting() async throws {
        let store = FixtureStore()
        let project = try store.add("project", "App")
        let service = FixtureService()
        await service.failBoot()
        let manager = SimulatorManager(service: service, store: store)
        #expect(await manager.startSelectedDevice(for: project) == false)
        #expect(try store.registered(project.id).metadata.simulatorUDID == "old")
        #expect(manager.selectedDeviceID == "old")
        #expect(await manager.repairSelectedDevice(for: project))
        #expect(manager.selectedDeviceID == "replacement-1")
        #expect(await service.starts == ["replacement-1"])
        #expect(await service.creations.count == 1)
    }

    @Test func missingOrStaleDeviceUsesXcodeTargetAndOnlySupportedStableRuntime() async throws {
        let store = FixtureStore()
        let project = try store.add("project", "App", type: duo, runtimeID: previous)
        let xcode = store.file(project.id).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Example.xcodeproj")
        try FileManager.default.createDirectory(at: xcode, withIntermediateDirectories: true)
        let projectFile = xcode.appendingPathComponent("project.pbxproj")
        try Data("""
        { objects = {
            APP = { isa = PBXNativeTarget; name = App; productType = "com.apple.product-type.application"; buildConfigurationList = LIST; };
            LIST = { buildConfigurations = (CONF); };
            CONF = { name = Debug; buildSettings = { IPHONEOS_DEPLOYMENT_TARGET = "27.3"; }; };
        }; }
        """.utf8).write(to: projectFile)
        var seed = runtime("seed", "28")
        seed.buildversion = "24D5123a"
        let service = FixtureService([], runtimes: [runtime(previous, "27.2"), runtime(current, "27.3", [phone]), seed])
        let coordinator = ProjectSimulatorCoordinator(service: service, store: store)
        let blocked = try await coordinator.run(.repair, project: project)
        #expect(blocked.reason == .incompatible)
        #expect(await service.creations.isEmpty)
        let compatible = FixtureService([], runtimes: [runtime(previous, "27.2"), runtime(variant, "27.3", [duo]), seed])
        let resolved = try await ProjectSimulatorCoordinator(service: compatible, store: store).run(.status, project: project)
        #expect(resolved.reason == .missingDevice)
        #expect(resolved.plan?.runtime == variant)
        #expect(store.writes == 0)
    }

    @Test func aVersionPinDisambiguatesOnlyWhenExactlyOneDeviceMatches() async throws {
        for pin in [nil, "27.2", previous] as [String?] {
            let store = FixtureStore()
            let project = try store.add("example", "Demo", pin: pin)
            let manager = SimulatorManager(service: FixtureService([
                device("newer", "Demo"), device("older", "Demo", phone, previous)
            ], runtimes: [runtime(previous, "27.2"), runtime(current)]), store: store)
            manager.activate(project: project)
            let status = try await manager.perform(.repair, project: project, profileID: "primary")
            if pin == nil {
                #expect(status.reason == .ambiguous)
                #expect(store.writes == 0)
            } else {
                #expect(status.device?.udid == "older")
                #expect(status.profile?.pinnedRuntime == pin)
                let newer = try #require(status.choices.first { $0.udid == "newer" })
                #expect(manager.requiresUnpin(newer))
                #expect(await manager.selectDevice("newer", for: project) == false)
                #expect(await manager.selectDevice("newer", for: project, removePin: true))
                #expect(try store.registered(project.id).metadata.simulatorSelection?.pinnedRuntime == nil)
            }
        }
    }

    @Test func registryAndExplicitProjectArgumentsAreRequiredForMutations() async throws {
        let manager = SimulatorManager(service: FixtureService(), store: FixtureStore())
        for name in ["simulator_repair", "simulator_select_device", "simulator_start"] {
            #expect(MCPRegistry.category(for: name) == .simulatorControl)
            let tool = try #require(MCPRegistry.allTools().first { $0["name"] as? String == name })
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            #expect((schema["required"] as? [String])?.contains("projectId") == true)
            await #expect(throws: (any Error).self) {
                try await manager.simulatorTool(name, [:], activeProjectID: "visible")
            }
        }
        #expect(MCPRegistry.category(for: "simulator_project_status") == .query)
        #expect(MCPRegistry.category(for: "simulator_list_devices") == .query)
        await #expect(throws: SimulatorProblem.registration) {
            try await manager.simulatorTool("simulator_project_status", ["projectId": "../another"], activeProjectID: nil)
        }
    }

    @Test func invalidCreationReceiptNeverBecomesAGuessedSelection() async throws {
        let store = FixtureStore()
        let project = try store.add("project", "Demo")
        let service = FixtureService()
        await service.returnWrongReceipt()
        let coordinator = ProjectSimulatorCoordinator(service: service, store: store)
        await #expect(throws: SimulatorProblem.unconfirmed) { try await coordinator.run(.repair, project: project) }
        let status = try await coordinator.run(.status, project: project)
        #expect(status.reason == .unconfirmed)
        await #expect(throws: SimulatorProblem.unconfirmed) { try await coordinator.run(.start, project: project) }
        #expect(store.writes == 0)
        #expect(await service.creations.count == 1)
        #expect(await service.starts.isEmpty)
    }

    @Test func importedProjectIsBoundToTheResolvedPathAndSurvivesRelinking() async throws {
        let store = FixtureStore()
        _ = try store.add("alias", "Original")
        let path = store.base.appendingPathComponent("alias")
        let original = store.base.appendingPathComponent(".original")
        let replacement = store.base.appendingPathComponent(".different")
        let fm = FileManager.default
        try fm.moveItem(at: path, to: original)
        try fm.copyItem(at: original, to: replacement)
        try fm.createSymbolicLink(at: path, withDestinationURL: original)
        let project = try store.registered("alias")
        let visible = Project(id: project.id, metadata: project.metadata, path: path.path)
        let service = FixtureService([device("replacement", "Original")])
        let manager = SimulatorManager(service: service, store: store)
        manager.activate(project: visible)
        #expect(await manager.loadSimulators())
        #expect(manager.recovery?.action == .reuse)
        await service.pause(2)
        let repair = Task { await manager.repairSelectedDevice(for: visible) }
        try await waitForPause(service)
        try fm.removeItem(at: path)
        try fm.createSymbolicLink(at: path, withDestinationURL: replacement)
        await service.proceed()
        #expect(await repair.value == false)
        #expect(store.writes == 0)
        #expect(try store.registered("alias").metadata.simulatorUDID == "old")
        #expect(await service.starts.isEmpty)
    }

    @Test func concurrentManualChoiceWinsOverRepairBeforeCreation() async throws {
        let store = FixtureStore()
        let project = try store.add("example", "Demo")
        let service = FixtureService([device("chosen", "My project phone")])
        await service.pause(2)
        let manager = SimulatorManager(service: service, store: store)
        manager.activate(project: project)
        let repair = Task { await manager.repairSelectedDevice(for: project) }
        try await waitForPause(service)
        let resume = Task { @MainActor in await service.proceed() }
        let result = try await manager.simulatorTool("simulator_select_device",
            ["projectId": project.id, "udid": "chosen"], activeProjectID: nil)
        await resume.value
        #expect(await repair.value == false)
        #expect(result["udid"] as? String == "chosen")
        #expect(manager.selectedDeviceID == "chosen")
        #expect(try store.registered(project.id).metadata.simulatorUDID == "chosen")
        #expect(await service.creations.isEmpty)
        #expect(await service.starts.isEmpty)
    }

    @Test func concurrentRepairsOfIndependentProfilesPreserveBothChoices() async throws {
        let store = FixtureStore()
        let project = try store.add("example", "Demo Duo", type: duo)
        let shots = Profile(projectID: project.id, udid: "old-gallery", name: "Gallery",
            deviceTypeIdentifier: phone, platform: .iOS, runtimeIdentifier: previous, runtimeVersion: nil,
            purpose: .screenshot, pinnedRuntime: nil)
        try store.store.save(shots, replacing: store.read(project, profileID: "gallery"))
        let service = FixtureService()
        await service.pause(2)
        let manager = SimulatorManager(service: service, store: store)
        let main = Task { await manager.repairSelectedDevice(for: project) }
        try await waitForPause(service)
        let gallery = try await manager.simulatorTool("simulator_repair",
            ["projectId": project.id, "profileId": "gallery"], activeProjectID: nil)
        await service.proceed()
        #expect(await main.value)
        let metadata = try store.registered(project.id).metadata
        #expect(metadata.simulatorUDID == "replacement-2")
        #expect(metadata.simulatorSelection?.purpose == .duo)
        #expect(metadata.simulatorProfiles?["gallery"]?.udid == "replacement-1")
        #expect(metadata.simulatorProfiles?["gallery"]?.udid == gallery["udid"] as? String)
        #expect(manager.selectedDeviceID == metadata.simulatorUDID)
        #expect(await service.creations.count == 2)
        #expect(await service.starts.isEmpty)
    }

    @Test func renderRecoveryControls() throws {
        let record = SimulatorRecord(projectID: "demo", root: URL(fileURLWithPath: "/tmp"), profileID: "primary",
                                     udid: "old", profile: nil)
        let profile = Profile(projectID: "demo", udid: "old", name: "Daily Reader iPhone Duo",
            deviceTypeIdentifier: duo, platform: .iOS, runtimeIdentifier: variant,
            runtimeVersion: "27.3", purpose: .duo, pinnedRuntime: nil)
        let recovery = SimulatorResolution(record: record, reason: .missingRuntime, action: .create, profile: profile)
        for (language, width, dark) in [("de", 312, true), ("en", 460, false)] {
            try L10n.$overrideLanguage.withValue(language) {
                let view = SimulatorRecoveryControls(recovery: recovery, interrupted: nil,
                    canStart: true, repair: {}, start: {})
                    .padding(16).frame(width: CGFloat(width))
                    .background(dark ? Color.black : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light)
                let host = NSHostingView(rootView: view)
                host.frame.size = host.fittingSize
                host.layoutSubtreeIfNeeded()
                #expect(host.bounds.width <= CGFloat(width))
                #expect(host.bounds.height > 100 && host.bounds.height < 330)
                if let path = ProcessInfo.processInfo.environment["BLITZ_TEST_SNAPSHOT_DIR"] {
                    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try #require(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("recovery-\(language).png"))
                }
            }
        }
    }
}

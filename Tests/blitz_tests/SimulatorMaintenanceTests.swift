// Added for the AmoSystems Blitz Neo maintenance fork (2026).
import SwiftUI
import Testing
@testable import Blitz

private typealias Entry = SimulatorMaintenanceEntry
private typealias Owner = SimulatorMaintenanceOwner
private typealias Snapshot = SimulatorMaintenanceSnapshot
private let checkDate = try! Date("2026-12-29T12:00:00Z", strategy: .iso8601)
private let phoneType = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
private let runtimeID = "com.apple.CoreSimulator.SimRuntime.iOS-27-3"

private func makeOwner(_ name: String = "Sample iPhone 17", profileID: String = "primary") -> Owner {
    let id = UUID()
    let profile = ProjectSimulatorProfile(projectID: "Sample", udid: id.uuidString, name: name,
        deviceTypeIdentifier: phoneType, platform: .iOS, runtimeIdentifier: runtimeID, runtimeVersion: "27.3",
        purpose: profileID == "primary" ? .standard : .screenshot, pinnedRuntime: nil)
    return Owner(id: id, root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                 profileID: profileID, profile: profile)
}

private func device(_ owner: Owner, state: String = "Shutdown", days: Int = 35, bytes: Int64 = 3_260_000_000,
                    name: String? = nil) -> SimulatorInventory.Device {
    .init(udid: owner.id.uuidString, name: name ?? owner.profile.name, state: state, isAvailable: true,
          deviceTypeIdentifier: phoneType, lastBootedAt: nil,
          lastUsedAt: checkDate.addingTimeInterval(-86_400 * Double(days)).ISO8601Format(),
          dataPathSize: bytes, runtimeIdentifier: runtimeID)
}

private func snapshot(_ devices: [SimulatorInventory.Device], _ owners: [Owner]) throws -> Snapshot {
    let type = SimulatorInventory.DeviceType(identifier: phoneType, name: "iPhone 17")
    let runtime = SimulatorInventory.Runtime(identifier: runtimeID, version: "27.3", name: "iOS 27.3",
                                              isAvailable: true, supportedDeviceTypes: [type])
    return try Snapshot(inventory: .init(devices: devices, runtimes: [runtime], types: [type]),
                        owners: Dictionary(uniqueKeysWithValues: owners.map { ($0.id, $0) }))
}

private actor MaintenanceProbe {
    var reports: [Snapshot]
    var reads = 0
    var erasures: [UUID] = []
    var failingWrite = false
    init(_ reports: [Snapshot]) { self.reports = reports }
    func read() throws -> Snapshot {
        reads += 1
        guard !reports.isEmpty else { throw SimulatorProblem.incomplete }
        return reports.removeFirst()
    }
    func write(_ id: UUID) throws {
        erasures.append(id)
        if failingWrite { throw SimulatorProblem.offline }
    }
    func failWrite() { failingWrite = true }
}

private final class MaintenanceFixture {
    let domain = "SimulatorMaintenanceTests." + UUID().uuidString
    let probe: MaintenanceProbe
    let defaults: UserDefaults
    init(_ reports: Snapshot...) {
        probe = MaintenanceProbe(reports)
        defaults = UserDefaults(suiteName: domain)!
    }
    deinit { defaults.removePersistentDomain(forName: domain) }

    @MainActor
    func manager(at date: Date = checkDate, free: Int64? = 13_000_000_000, busy: Bool = false) -> SimulatorMaintenanceManager {
        let service = SimulatorMaintenanceService(snapshot: { [probe] in try await probe.read() },
            erase: { [probe] in try await probe.write($0) }, availableBytes: { free }, testsInProgress: { busy })
        return SimulatorMaintenanceManager(defaults: defaults, service: service, now: { date })
    }
}

@MainActor
@Suite struct SimulatorMaintenanceTests {
    @Test func simctlUsageIsDistinctFromBootAndIncludesFractionalSeconds() throws {
        let sample = """
        {"devices":{"\(runtimeID)":[{"udid":"\(UUID().uuidString)","name":"Sample",
        "state":"Shutdown","isAvailable":true,"lastUsedAt":"2026-12-02T09:30:10.123Z",
        "dataPathSize":8200000000}]}}
        """
        let device = try #require(SimctlClient().parseDeviceList(json: Data(sample.utf8)).first)
        #expect(device.dataPathSize == 8_200_000_000)
        #expect(Entry.lastUse(of: device)?.ISO8601Format() == "2026-12-02T09:30:10Z")
        var data = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(device)) as? [String: Any])
        data["lastBootedAt"] = "2026-12-28T08:00:00Z"
        let both = try JSONDecoder().decode(SimulatorInventory.Device.self, from: JSONSerialization.data(withJSONObject: data))
        #expect(Entry.lastUse(of: both)?.ISO8601Format() == "2026-12-28T08:00:00Z")
        var legacy = both
        legacy.lastUsedAt = nil
        #expect(Entry.lastUse(of: legacy) == nil)
        legacy.lastUsedAt = "unknown"
        #expect(Entry.lastUse(of: legacy) == nil)
    }

    @Test func exactCutoffsAndUnknownOrRunningDevices() throws {
        let policy = SimulatorMaintenancePolicy()
        for (profile, limit) in [("primary", 30), ("ios17", 14)] {
            let owner = makeOwner(profileID: profile)
            let report = try snapshot([device(owner, days: limit)], [owner])
            let entry = try #require(report.entries.first)
            #expect(policy.suggests(entry, at: checkDate))
            #expect(!policy.suggests(entry, at: checkDate.addingTimeInterval(-1)))
            for state in ["Booted", "Booting", "Shutting Down", "Creating", "Unknown"] {
                let other = try snapshot([device(owner, state: state)], [owner])
                #expect(!other.entries.contains { policy.suggests($0, at: checkDate) })
            }
            for stamp in [nil, "invalid", "2027-01-03T00:00:00Z"] {
                var d = device(owner)
                d.lastUsedAt = stamp
                let other = try snapshot([d], [owner])
                #expect(!other.entries.contains { policy.suggests($0, at: checkDate) })
            }
        }
    }

    @Test func unregisteredRenamedStockAndAmbiguousDevicesAreProtected() throws {
        let a = makeOwner(), b = makeOwner("Sample Gallery", profileID: "gallery")
        let stock = makeOwner("iPhone 17")
        var wrongRuntime = device(a)
        wrongRuntime.runtimeIdentifier = "previous"
        let devices = [device(a, name: "Renamed"), device(stock), device(b)]
        let report = try snapshot(devices, [a, stock])
        #expect(report.entries.map(\.id) == [stock.id])
        #expect(!report.entries.contains { SimulatorMaintenancePolicy().suggests($0, at: checkDate) })
        #expect(report.otherCount == 2)
        #expect(report.totalBytes == 9_780_000_000)
        #expect(try snapshot([wrongRuntime], [a]).entries.isEmpty)
        #expect(try snapshot([device(a), device(b, name: a.profile.name)], [a]).entries.isEmpty)
    }

    @Test func staleTimestampAfterExternalResetDoesNotSuggestAnEmptyDevice() throws {
        let a = makeOwner()
        var empty = device(makeOwner("Unassigned"), bytes: 18_337_792)
        empty.lastUsedAt = nil
        let report = try snapshot([empty, device(a, bytes: 18_337_792)], [a])
        let entry = try #require(report.entries.first)
        #expect(entry.matchesEmptyDevice)
        #expect(!SimulatorMaintenancePolicy().suggests(entry, at: checkDate))
        var unknown = device(a)
        unknown.dataPathSize = nil
        let incomplete = try snapshot([unknown], [a])
        #expect(incomplete.totalBytes == nil)
        #expect(!incomplete.entries.contains { SimulatorMaintenancePolicy().suggests($0, at: checkDate) })
    }

    @Test func registryRejectsDuplicateLegacyAndConflictingClaimsWithoutSaving() throws {
        let owner = makeOwner(), extra = makeOwner("Sample Store", profileID: "store")
        let dir = owner.root
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProjectSimulatorStore(baseDirectory: dir)
        func save(_ id: String, _ metadata: BlitzProjectMetadata) throws -> URL {
            let folder = dir.appendingPathComponent(id + "/.blitz")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appendingPathComponent("project.json")
            try JSONEncoder().encode(metadata).write(to: path)
            return path
        }
        var app = BlitzProjectMetadata(name: "Sample", type: .swift, platform: .iOS, simulatorUDID: owner.id.uuidString)
        app.simulatorSelection = owner.profile
        app.simulatorProfiles = ["store": extra.profile]
        let file = try save("Sample", app)
        let before = try Data(contentsOf: file)
        let records = try store.maintenanceOwners()
        #expect(records[owner.id]?.isPrimary == true)
        #expect(records[extra.id]?.isPrimary == false)
        let other = try save("Legacy", .init(name: "Legacy", type: .swift, simulatorUDID: owner.id.uuidString.lowercased()))
        #expect(try Set(store.maintenanceOwners().keys) == [extra.id])
        #expect(try Data(contentsOf: file) == before)
        app.simulatorUDID = UUID().uuidString
        _ = try save("Sample", app)
        _ = try save("Legacy", .init(name: "Legacy", type: .swift))
        #expect(try Set(store.maintenanceOwners().keys) == [extra.id])
        try Data("invalid".utf8).write(to: other)
        #expect(throws: (any Error).self) { try store.maintenanceOwners() }
    }

    @Test func startupIsReadOnlyLimitedAcrossLaunchesAndManualRefreshIsIndependent() async throws {
        let owner = makeOwner()
        let report = try snapshot([device(owner)], [owner])
        let f = MaintenanceFixture(report, report, report)
        let first = f.manager()
        #expect(first.lowSpace)
        await first.check(atLaunch: true)
        #expect(first.suggestions.count == 1)
        let sameDay = f.manager(at: checkDate.addingTimeInterval(86_399), free: 20_000_000_000)
        #expect(!sameDay.lowSpace)
        await sameDay.check(atLaunch: true)
        #expect(await f.probe.reads == 1)
        let next = f.manager(at: checkDate.addingTimeInterval(86_400), free: nil)
        #expect(!next.lowSpace)
        await next.check(atLaunch: true)
        #expect(await f.probe.reads == 2)
        next.automatic = false
        let disabled = f.manager(at: checkDate.addingTimeInterval(200_000))
        await disabled.check(atLaunch: true)
        #expect(await f.probe.reads == 2)
        await disabled.check()
        #expect(await f.probe.reads == 3)
        #expect(await f.probe.erasures.isEmpty)
    }

    @Test func protectionAndIntervalsPersistAndApplyToOnlyTheirOwnDevices() async throws {
        let a = makeOwner(), b = makeOwner("Sample Gallery", profileID: "store")
        let report = try snapshot([device(a, days: 12), device(b, days: 15)], [a, b])
        let f = MaintenanceFixture(report, report)
        let manager = f.manager()
        await manager.check()
        #expect(manager.suggestions.map(\.id) == [b.id])
        manager.setInterval(7, primary: true)
        manager.setInterval(60, primary: false)
        manager.setInterval(0, primary: false)
        let entry = try #require(manager.suggestions.first)
        #expect(entry.id == a.id)
        manager.setExcluded(a.id, true)
        await manager.resetConfirmed(entry)
        #expect(manager.suggestions.isEmpty)
        let reloaded = f.manager()
        await reloaded.check()
        #expect(reloaded.suggestions.isEmpty)
        #expect(reloaded.policy.additionalDays == 60)
        reloaded.setExcluded(a.id, false)
        #expect(reloaded.suggestions.map(\.id) == [a.id])
        #expect(await f.probe.erasures.isEmpty)
    }

    @Test func preflightRejectsConcurrentUsageChangedDataOwnershipOrReadFailure() async throws {
        let a = makeOwner()
        let report = try snapshot([device(a)], [a])
        for changed in [device(a, state: "Booted"), device(a, days: 32), device(a, bytes: 42),
                        device(a, name: "Other"), device(makeOwner())] {
            let f = MaintenanceFixture(report, try snapshot([changed], [a]))
            let manager = f.manager()
            await manager.check()
            let approved = try #require(manager.suggestions.first)
            await manager.resetConfirmed(approved)
            #expect(manager.error != nil)
            #expect(await f.probe.erasures.isEmpty)
        }
        let f = MaintenanceFixture(report)
        let manager = f.manager()
        await manager.check()
        let entry = try #require(manager.suggestions.first)
        await manager.resetConfirmed(entry)
        #expect(manager.error != nil)
        #expect(manager.suggestions.isEmpty)
        #expect(await f.probe.erasures.isEmpty)
    }

    @Test func xcodeTestsAndBlitzProfileOperationsPreventErasure() async throws {
        let a = makeOwner(), b = makeOwner("Sample Additional", profileID: "tests")
        let report = try snapshot([device(a), device(b)], [a, b])
        let f = MaintenanceFixture(report, report)
        let busy = f.manager(busy: true)
        await busy.check()
        let entry = try #require(busy.suggestions.first { $0.id == a.id })
        await busy.resetConfirmed(entry)
        #expect(busy.error != nil)
        let manager = f.manager()
        await manager.check()
        try await ProjectSimulatorCoordinator.withResetLease(a) {
            #expect(manager.suggestions.map(\.id) == [b.id])
            await manager.resetConfirmed(entry)
        }
        #expect(manager.suggestions.count == 2)
        #expect(await f.probe.erasures.isEmpty)
    }

    @Test func confirmationErasesOnlyTheExactDeviceAndSuppressesUnchangedXcodeStamps() async throws {
        let a = makeOwner(), b = makeOwner("Sample Store", profileID: "store")
        let report = try snapshot([device(a), device(b)], [a, b])
        let after = try snapshot([device(a, bytes: 18_000_000), device(b)], [a, b])
        let f = MaintenanceFixture(report, report, after, after)
        let manager = f.manager()
        await manager.check()
        let approved = try #require(manager.suggestions.first { $0.id == a.id })
        await manager.resetConfirmed(approved)
        #expect(manager.error == nil && manager.notice != nil)
        #expect(manager.snapshot?.entries.count == 2)
        #expect(manager.suggestions.map(\.id) == [b.id])
        let reloaded = f.manager()
        await reloaded.check()
        #expect(reloaded.suggestions.map(\.id) == [b.id])
        await reloaded.resetConfirmed(approved)
        #expect(await f.probe.erasures == [a.id])
    }

    @Test func progressStaysVisibleAndASecondConfirmationCannotStartAnotherReset() async throws {
        let a = makeOwner()
        let report = try snapshot([device(a)], [a])
        let f = MaintenanceFixture(report, report, report)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (resume, gate) = AsyncStream<Void>.makeStream()
        let service = SimulatorMaintenanceService(snapshot: { [probe = f.probe] in try await probe.read() },
            erase: { [probe = f.probe] id in
                try await probe.write(id)
                signal.yield()
                for await _ in resume { break }
            }, availableBytes: { nil }, testsInProgress: { false })
        let manager = SimulatorMaintenanceManager(defaults: f.defaults, service: service, now: { checkDate })
        await manager.check()
        let approved = try #require(manager.suggestions.first)
        let reset = Task {
            defer { signal.finish() }
            await manager.resetConfirmed(approved)
        }
        for await _ in started { break }
        #expect(manager.resetting == a.id)
        #expect(manager.entriesForReview == [approved])
        #expect(manager.suggestions.isEmpty)
        await manager.resetConfirmed(approved)
        gate.finish()
        await reset.value
        #expect(manager.entriesForReview.isEmpty)
        #expect(await f.probe.erasures == [a.id])
    }

    @Test func ambiguousResultIsNeverRetriedOrReportedAsSuccess() async throws {
        let a = makeOwner()
        let report = try snapshot([device(a)], [a])
        for lostResponse in [true, false] {
            let f = MaintenanceFixture(report, report, try snapshot([], []), report)
            if lostResponse { await f.probe.failWrite() }
            let manager = f.manager()
            await manager.check()
            let entry = try #require(manager.suggestions.first)
            await manager.resetConfirmed(entry)
            #expect(manager.error != nil && manager.notice == nil)
            await manager.check()
            if lostResponse { await manager.check() }
            #expect(manager.suggestions.isEmpty)
            await manager.resetConfirmed(entry)
            #expect(await f.probe.erasures == [a.id])
        }
    }

    @Test func maintenanceLayoutInBothLanguages() async throws {
        let a = makeOwner("Sample Standard iPhone 17"), b = makeOwner("Sample Gallery iPhone 17", profileID: "store")
        let report = try snapshot([device(a), device(b, days: 16, bytes: 2_500_000_000), device(makeOwner("Unassigned"))], [a, b])
        let f = MaintenanceFixture(report)
        let manager = f.manager()
        await manager.check()
        for (language, width, dark) in [("de", 320, true), ("en", 640, false)] {
            try L10n.$overrideLanguage.withValue(language) {
                let view = Form {
                    SimulatorMaintenanceSection(manager: manager)
                }.formStyle(.grouped).font(BlitzLayout.bodyFont)
                    .frame(width: CGFloat(width), height: 720)
                    .environment(\.locale, L10n.locale)
                    .environment(\.colorScheme, dark ? .dark : .light)
                let host = NSHostingView(rootView: view)
                host.frame.size = host.fittingSize
                host.layoutSubtreeIfNeeded()
                #expect(host.bounds.width == CGFloat(width))
                #expect(host.bounds.height == 720)
                if let path = ProcessInfo.processInfo.environment["BLITZ_TEST_SNAPSHOT_DIR"] {
                    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try #require(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("maintenance-\(language).png"))
                }
            }
        }
    }
}

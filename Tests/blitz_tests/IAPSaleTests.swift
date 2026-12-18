import BlitzMCPCommon
import Foundation
import Testing
@testable import Blitz

/// No session, browser, Keychain or live product is involved.
private final class SaleFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let target = IAPSaleTarget(accountKey: "issuer:key", appID: "12", bundleID: "org.example.App",
                               iapID: "99", productID: "org.example.App.Pro")
    var selection = IAPSaleSettings(territoryCodes: ["CAN", "DEU", "USA"], availableInNewTerritories: true)
    var productType = "NON_CONSUMABLE"
    var productState = "APPROVED"
    var bundle = "org.example.App"
    var product = "org.example.App.Pro"
    var selectionExists = true
    var unexpectedFlag: Any?
    var next: String?
    var total: Any?
    var unexpectedLinks: Any?
    var writeError = false
    var droppedResponse = false
    var loseReadsAfterWrite: Int?
    var accountChanged = false
    var writes: [[String: Any]] = []
    var checkedBackup = false
    var backup: IAPSaleBackup { .init(directory: root.appendingPathComponent("iap-sale-settings")) }

    deinit { try? FileManager.default.removeItem(at: root) }

    var service: IAPSaleService {
        let adapter = ReleaseWorkflowASCAdapter(accountKey: target.accountKey, transport: { [self] method, path, _, body in
            try reply(method, path, body)
        }, cli: { _ in throw ReleaseWorkflowError.invalidTarget }, loadBuild: { _ in throw ReleaseWorkflowError.invalidTarget },
           validateContext: { [self] in if accountChanged { throw ReleaseWorkflowError.accountChanged } })
        return .init(api: adapter, root: root)
    }

    private func reply(_ method: String, _ path: String, _ body: Data?) throws -> ASCDaemonClient.HTTPResponse {
        func json(_ data: [String: Any], _ status: Int = 200) throws -> ASCDaemonClient.HTTPResponse {
            .init(statusCode: status, headers: [:], contentType: "application/json", body: try JSONSerialization.data(withJSONObject: data))
        }
        let url = try #require(URL(string: "https://api.appstoreconnect.apple.com" + path))
        if loseReadsAfterWrite == writes.count { throw URLError(.notConnectedToInternet) }
        switch (method, url.path) {
        case ("GET", "/v1/apps/12"):
            return try json(["data": ["type": "apps", "id": "12", "attributes": ["bundleId": bundle]] as [String: Any]])
        case ("GET", "/v1/apps/12/inAppPurchasesV2"):
            let attrs = ["productId": product, "inAppPurchaseType": productType, "state": productState]
            return try json(["data": [["id": "99", "type": "inAppPurchases", "attributes": attrs] as [String: Any]]])
        case ("GET", "/v2/inAppPurchases/99/inAppPurchaseAvailability"):
            if !selectionExists { return try json(["data": NSNull()]) }
            let flag: Any = unexpectedFlag ?? selection.availableInNewTerritories
            return try json(["data": ["type": "inAppPurchaseAvailabilities", "id": "abc",
                                      "attributes": ["availableInNewTerritories": flag]] as [String: Any]])
        case ("GET", "/v1/inAppPurchaseAvailabilities/abc/availableTerritories"):
            let codes = selection.territoryCodes.reversed().map { ["type": "territories", "id": $0] }
            var links: [String: String] = [:]
            let second = url.query?.contains("cursor=2") == true
            if !second && codes.count > 1 { links["next"] = next ?? url.path + "?cursor=2" }
            let page = second ? Array(codes.dropFirst()) : Array(codes.prefix(1))
            return try json(["data": page, "links": unexpectedLinks ?? links, "meta": ["paging": ["total": total ?? codes.count]]])
        case ("POST", "/v1/inAppPurchaseAvailabilities"):
            let bytes = try #require(body)
            let document = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            writes.append(document)
            checkedBackup = try backup.load(target) != nil
            let data = try #require(document["data"] as? [String: Any])
            #expect(data["type"] as? String == "inAppPurchaseAvailabilities")
            let rel = try #require(data["relationships"] as? [String: [String: Any]])
            #expect(Set(rel.keys) == ["inAppPurchase", "availableTerritories"])
            #expect(rel["inAppPurchase"]?["data"] as? [String: String] == ["type": "inAppPurchases", "id": "99"])
            let rows = try #require(rel["availableTerritories"]?["data"] as? [[String: String]])
            #expect(rows.allSatisfy { $0["type"] == "territories" })
            let future = try IAPSaleSettings.futureFlag(data)
            if writeError { return try json(["errors": [["code": "INVALID"]]], 409) }
            selection = .init(territoryCodes: rows.compactMap { $0["id"] }, availableInNewTerritories: future)
            if droppedResponse { throw URLError(.timedOut) }
            return try json(["data": ["type": "inAppPurchaseAvailabilities", "id": "abc"]], 201)
        default:
            Issue.record("Unexpected request \(method) \(path)")
            throw ReleaseWorkflowError.invalidTarget
        }
    }

    func apply(_ action: IAPSaleSnapshot.Action, _ snapshot: IAPSaleSnapshot) async throws -> IAPSaleSnapshot {
        try await service.change(action, target: target, digest: snapshot.digest, platform: "IOS")
    }
}

struct IAPSaleTests {
    @Test(arguments: [true, false])
    func pauseAndRestoreEveryPageAndPolicyAcrossServiceRestarts(future: Bool) async throws {
        let fixture = SaleFixture()
        let original = IAPSaleSettings(territoryCodes: ["CAN", "DEU", "USA"], availableInNewTerritories: future)
        fixture.selection = original
        let live = try await fixture.service.read(fixture.target)
        #expect(live.current == original && live.action == .pause)
        let paused = try await fixture.apply(.pause, live)
        #expect(fixture.checkedBackup && fixture.writes.count == 1)
        #expect(paused.current == .offSale && paused.action == .resume && paused.restore == original)
        #expect(try paused.payload()["availability"] as? String == "offSale")
        #expect(try live.digest != paused.digest)
        await #expect(throws: (any Error).self) { try await fixture.apply(.pause, live) }
        let restored = try await fixture.apply(.resume, paused)
        #expect(restored.current == original && fixture.writes.count == 2)
        #expect(try fixture.backup.load(fixture.target) == nil)
        #expect(try restored.payload()["restoreSettings"] == nil)
        await #expect(throws: (any Error).self) { try await fixture.apply(.resume, paused) }
        #expect(fixture.writes.count == 2)
    }

    @Test(arguments: ["account", "bundle", "product", "territory", "flag", "status", "type", "page", "total", "boolean", "missing"])
    func rejectsStaleOrPartialAppleEvidence(_ problem: String) async throws {
        let fixture = SaleFixture()
        let original = try await fixture.service.read(fixture.target)
        switch problem {
        case "account": fixture.accountChanged = true
        case "bundle": fixture.bundle = "org.example.app"
        case "product": fixture.product = "org.example.App.pro"
        case "territory": fixture.selection = .init(territoryCodes: ["CAN"], availableInNewTerritories: true)
        case "flag": fixture.selection = .init(territoryCodes: ["CAN", "DEU", "USA"], availableInNewTerritories: false)
        case "status": fixture.productState = "REMOVED_FROM_SALE"
        case "type": fixture.productType = "AUTO_RENEWABLE_SUBSCRIPTION"
        case "page": fixture.next = "/v1/inAppPurchaseAvailabilities/foreign/availableTerritories?cursor=2"
        case "total": fixture.total = 4
        case "boolean": fixture.unexpectedFlag = 1
        default: fixture.selectionExists = false
        }
        await #expect(throws: (any Error).self) { try await fixture.apply(.pause, original) }
        #expect(fixture.writes.isEmpty)
    }

    @Test func rejectsInvalidPageMetadataEvenWhenDataLooksComplete() async throws {
        let fixture = SaleFixture()
        fixture.selection = .init(territoryCodes: ["CAN"], availableInNewTerritories: false)
        let original = try await fixture.service.read(fixture.target)
        fixture.total = true
        await #expect(throws: (any Error).self) { try await fixture.apply(.pause, original) }
        fixture.total = nil
        fixture.unexpectedLinks = "invalid"
        await #expect(throws: (any Error).self) { try await fixture.apply(.pause, original) }
        #expect(fixture.writes.isEmpty)
    }

    @Test func refusesPauseIfBackupDirectoryIsRedirected() async throws {
        let fixture = SaleFixture()
        let live = try await fixture.service.read(fixture.target)
        let other = fixture.root.appendingPathComponent("unrelated")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: fixture.backup.directory, withDestinationURL: other)
        await #expect(throws: (any Error).self) { try await fixture.apply(.pause, live) }
        #expect(fixture.writes.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
    }

    @Test func noImplicitWorldwideRestoreOrUnconfiguredPause() async throws {
        let fixture = SaleFixture()
        fixture.selection = .offSale
        let foreign = IAPSaleTarget(accountKey: "other:key", appID: "12", bundleID: fixture.bundle, iapID: "99", productID: fixture.product)
        try fixture.backup.save(.init(territoryCodes: ["CAN"], availableInNewTerritories: true), for: foreign)
        let off = try await fixture.service.read(fixture.target)
        #expect(off.action == nil && off.restore == nil)
        await #expect(throws: (any Error).self) { try await fixture.apply(.resume, off) }
        fixture.selectionExists = false
        let missing = try await fixture.service.read(fixture.target)
        #expect(missing.current == nil && missing.action == nil)
        await #expect(throws: (any Error).self) { try await fixture.apply(.pause, missing) }
        #expect(fixture.writes.isEmpty)
    }

    @Test func neverReplaysUncertainWrites() async throws {
        let fixture = SaleFixture()
        let original = try await fixture.service.read(fixture.target)
        fixture.droppedResponse = true
        let paused = try await fixture.apply(.pause, original)
        #expect(paused.current == .offSale && fixture.writes.count == 1)
        fixture.loseReadsAfterWrite = 2
        await #expect(throws: IAPSaleError.self) { try await fixture.apply(.resume, paused) }
        #expect(fixture.writes.count == 2)
        fixture.loseReadsAfterWrite = nil
        let recovered = try await fixture.service.read(fixture.target)
        #expect(recovered.current == original.current && fixture.writes.count == 2)
    }

    @Test func refusalDoesNotClaimSuccessOrChangeOtherFields() async throws {
        let fixture = SaleFixture()
        let original = try await fixture.service.read(fixture.target)
        fixture.writeError = true
        await #expect(throws: IAPSaleError.self) { try await fixture.apply(.pause, original) }
        #expect(fixture.selection == original.current && fixture.writes.count == 1)
        #expect(try fixture.backup.load(fixture.target) == nil)
    }

    @Test func invalidLocalRecoveryRecordOrChangedRestoreChoiceCannotBeUsed() async throws {
        let fixture = SaleFixture()
        let live = try await fixture.service.read(fixture.target)
        let paused = try await fixture.apply(.pause, live)
        try fixture.backup.save(.init(territoryCodes: ["CAN"], availableInNewTerritories: false), for: fixture.target)
        await #expect(throws: (any Error).self) { try await fixture.apply(.resume, paused) }
        let files = try FileManager.default.contentsOfDirectory(at: fixture.backup.directory, includingPropertiesForKeys: nil)
        try Data("{}".utf8).write(to: #require(files.first))
        await #expect(throws: (any Error).self) { try await fixture.service.read(fixture.target) }
        #expect(fixture.writes.count == 1)
    }

    @Test func cliAndMCPRequireExplicitScopedArguments() throws {
        let target = ["projectId": "p", "appId": "12", "bundleId": "org.example.App", "platform": "IOS"]
        let read: [String: Any] = ["target": target, "accountKey": "issuer:key", "iapId": "99", "productId": "org.example.App.Pro"]
        let get = try BlitzReleaseCLI.parse(["iap", "availability", "--request", "-"])
        #expect(get.tool == "store_iap_availability_get")
        try MCPStoreArguments.validate(get.tool, read)
        for action in ["pause", "resume"] {
            let call = try BlitzReleaseCLI.parse(["iap", action, "--request", "request.json"])
            #expect(call.tool == "store_iap_" + action)
            var args = read
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(call.tool, args) }
            args["confirm"] = true
            args["availabilityDigest"] = String(repeating: "a", count: 64)
            try MCPStoreArguments.validate(call.tool, args)
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(get.tool, args) }
            let invalid: [String: Any] = ["confirm": 1, "availabilityDigest": "stale", "productId": "bad/path",
                                          "iapId": "..", "territoryCodes": ["CAN"], "operationId": UUID().uuidString]
            for (key, value) in invalid {
                var bad = args
                bad[key] = value
                #expect(throws: (any Error).self) { try MCPStoreArguments.validate(call.tool, bad) }
            }
        }
        #expect(throws: (any Error).self) { try BlitzReleaseCLI.parse(["iap", "delete", "--request", "-"]) }
        #expect(throws: (any Error).self) { try BlitzReleaseCLI.parse(["release", "pause", "--request", "-"]) }
    }
}

extension IAPSaleTests {
    @Test func offSaleIsAnExplicitReviewDecisionBoundToTheSpecificIAPVersion() async throws {
        var fixture = JointProductFixture()
        let resource = "/v2/inAppPurchases/iap1/inAppPurchaseAvailability"
        let list = "/v1/inAppPurchaseAvailabilities/availability-iap1/availableTerritories"
        let sub = "/v1/subscriptionAvailabilities/availability-sub1/availableTerritories"
        var items = JointProductFixture.allItems
        items[0].keepOffSale = true
        let live = try await fixture.inspect(items: items)
        #expect(live.diagnostics.contains { $0.reason == "off_sale_unconfirmed" })
        fixture.lists[list] = []
        let futureEnabled = try await fixture.inspect(items: items)
        #expect(futureEnabled.diagnostics.contains { $0.reason == "off_sale_unconfirmed" })
        fixture.singles[resource]?["attributes"] = ["availableInNewTerritories": false]
        let normal = try await fixture.inspect()
        #expect(normal.diagnostics.contains { $0.reason == "availability_empty" })
        let off = try await fixture.inspect(items: items)
        #expect(off.diagnostics.isEmpty)
        #expect(try JointProductFixture.digest(live) != JointProductFixture.digest(off))
        fixture.lists[sub] = []
        let subscription = try await fixture.inspect(items: items)
        #expect(subscription.diagnostics.contains { $0.reason == "availability_empty" })
        fixture.singles[resource] = nil
        let missing = try await fixture.inspect(items: items)
        #expect(missing.diagnostics.contains { $0.reason == "availability_missing" })
    }

    @Test func onlyIAPMetadataVersionsMayOptInToReviewWithoutSale() throws {
        let item: [String: Any] = ["type": "inAppPurchaseVersions", "id": "v", "keepOffSale": true]
        let parsed = try ReleaseWorkflowArguments.reviewItems(["reviewItems": [item]])
        #expect(parsed.first?.keepOffSale == true)
        let plain = ["id": "v", "type": "inAppPurchaseVersions"]
        let legacy = try JSONDecoder().decode(ReleaseReviewItem.self, from: JSONSerialization.data(withJSONObject: plain))
        #expect(legacy.keepOffSale == nil)
        #expect(try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: String] == plain)
        #expect(throws: (any Error).self) { try ReleaseWorkflowArguments.reviewItems(["reviewItems": [item, plain]]) }
        let invalid: [[String: Any]] = [["type": "subscriptionVersions"], ["type": "subscriptionGroupVersions"],
                                        ["keepOffSale": 1], ["keepOffSale": false], ["keepOffSale": "true"]]
        for patch in invalid {
            let bad = item.merging(patch) { _, value in value }
            #expect(throws: (any Error).self) { try ReleaseWorkflowArguments.reviewItems(["reviewItems": [bad]]) }
        }
    }
}

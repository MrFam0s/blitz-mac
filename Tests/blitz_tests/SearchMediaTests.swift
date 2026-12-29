import BlitzMCPCommon
import Foundation
import Testing
@testable import Blitz

// Isolated transport, no credentials. Check both the writes and what Apple returns later.
private final class SearchFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let scope = SearchMediaScope(accountKey: "issuer:key", appId: "app1", bundleId: "org.example.App", platform: "IOS", versionId: "version1")
    let old = SearchMediaAsset(mediaType: .image, assetId: "photo")
    let video = SearchMediaAsset(mediaType: .video, assetId: "film")
    var current: SearchMediaAsset? = .init(mediaType: .image, assetId: "photo")
    var placement = "old-placement"
    var state = "PREPARE_FOR_SUBMISSION"
    var oldApproved = true
    var compatible = true
    var foreignOwner = false
    var duplicate = false
    var writes: [String] = []
    var scenario = ""
    var readCount = 0

    deinit { try? FileManager.default.removeItem(at: root) }

    var service: SearchMediaService {
        let recovery = SearchMediaRecovery(directory: root)
        let api = ReleaseWorkflowASCAdapter(accountKey: scope.accountKey, searchRecovery: recovery,
            transport: { [self] method, path, _, body in try reply(method, path, body) },
            cli: { _ in throw ReleaseWorkflowError.invalidTarget }, loadBuild: { _ in throw ReleaseWorkflowError.invalidTarget })
        return .init(api: api, scope: scope, expectedBuildId: "build1", recovery: recovery)
    }

    private func reply(_ method: String, _ path: String, _ body: Data?) throws -> ASCDaemonClient.HTTPResponse {
        func response(_ data: Any, status: Int = 200) throws -> ASCDaemonClient.HTTPResponse {
            .init(statusCode: status, headers: [:], contentType: "application/json",
                  body: try JSONSerialization.data(withJSONObject: ["data": data]))
        }
        let url = try #require(URLComponents(string: path))
        if method == "GET" {
            switch url.path {
            case "/v1/apps/app1":
                return try response(["id": "app1", "type": "apps", "attributes": ["bundleId": scope.bundleId]] as [String: Any])
            case "/v1/apps/app1/appStoreVersions":
                return try response([["id": "version1", "type": "appStoreVersions",
                    "attributes": ["versionString": "1.2", "platform": "IOS", "appVersionState": state]] as [String: Any]])
            case "/v1/appStoreVersions/version1/build": return try response(["id": "build1"])
            case "/v1/appStoreVersions/version1/appStoreVersionLocalizations":
                return try response([["id": "english", "attributes": ["locale": "en-US"]],
                                     ["id": "german", "attributes": ["locale": "de-DE"]]] as [[String: Any]])
            case "/v1/appStoreVersionLocalizations/english/placements": return try response([])
            case "/v1/appStoreVersionLocalizations/german/placements":
                let query = url.queryItems ?? []
                #expect(query.contains(URLQueryItem(name: "filter[placementType]", value: "APP_STORE_SEARCH_RESULTS_ASSET")))
                #expect(query.contains(URLQueryItem(name: "include", value: "image,video,appStoreVersionLocalization")))
                readCount += 1
                if scenario == "race" && readCount == 3 { placement = "other" }
                guard let current else { return try response([]) }
                let row = searchMediaTestRow(current, id: placement, owner: foreignOwner ? "english" : "german")
                return try response(duplicate ? [row, searchMediaTestRow(current, id: "another", owner: "german")] : [row])
            case "/v1/apps/app1/assetLibrary":
                return try response(["id": "library", "type": "appAssetLibraries"])
            case "/v1/appAssetLibraryRefData":
                let type = "APP_STORE_SEARCH_RESULTS_ASSET"
                let policy: [String: Any] = ["placementType": type, "groupLimits": [["groupIds": ["DEFAULT_PROFILE"], "maxCount": 1] as [String: Any]]]
                let attrs: [String: Any] = [
                    "features": [["featureId": "APP_STORE_VERSIONS", "placementPolicies": [policy]] as [String: Any]],
                    "imageSpecs": [["specId": "photoSpec", "compatiblePlacementTypes": [type]] as [String: Any]],
                    "videoSpecs": [["specId": "filmSpec", "compatiblePlacementTypes": [compatible ? type : "PRODUCT_PAGE_HEADER_ASSET"]] as [String: Any]]]
                return try response([["type": "appAssetLibraryRefData", "attributes": attrs] as [String: Any]])
            case "/v1/appAssetLibraries/library/videos", "/v1/appAssetLibraries/library/images":
                let ids = url.path.hasSuffix("videos") ? ["film"] : ["photo", "other"]
                return try response(ids.map { id -> [String: Any] in
                    ["id": id, "type": id == "film" ? "appAssetLibraryVideos" : "appAssetLibraryImages",
                     "attributes": ["category": "CREATIVE_ASSETS", "specId": id == "film" ? "filmSpec" : "photoSpec",
                                    "state": id == "photo" && !oldApproved ? "REJECTED" : "APPROVED"]]
                })
            default: Issue.record("Unexpected GET \(path)"); throw ReleaseWorkflowAPIError.invalidResponse
            }
        }
        if method == "DELETE", path == "/v1/appAssetLibraryPlacements/old-placement" {
            #expect(try service.recovery.read(scope)?.previous.asset == old)
            writes.append("delete")
            if scenario == "deleteDenied" { return try response([], status: 403) }
            current = nil
            if scenario == "lockedAfterDelete" { state = "WAITING_FOR_REVIEW" }
            if scenario == "lostDelete" { throw URLError(.timedOut) }
            return try response([], status: 204)
        }
        guard method == "POST", path == "/v1/appAssetLibraryPlacements" else {
            Issue.record("Unexpected write \(method) \(path)"); throw ReleaseWorkflowAPIError.invalidResponse
        }
        let payload = try #require(body)
        let data = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let row = try #require(data["data"] as? [String: Any])
        #expect(row["type"] as? String == "appAssetLibraryPlacements")
        #expect(row["attributes"] as? [String: String] == ["placementType": "APP_STORE_SEARCH_RESULTS_ASSET", "placementGroup": "DEFAULT_PROFILE"])
        let links = try #require(row["relationships"] as? [String: [String: [String: String]]])
        #expect(links["appStoreVersionLocalization"]?["data"]?["id"] == "german")
        let kind: SearchMediaKind = links["image"] == nil ? .video : .image
        let media = try #require(links[kind.relationship]?["data"])
        #expect(media["type"] == kind.resource)
        let id = try #require(media["id"])
        let swap = links["placementToSwapOut"]?["data"]?["id"]
        #expect(swap == (current != nil ? placement : nil))
        writes.append((swap != nil ? "swap:" : "place:") + id)
        if id == "film" {
            if scenario == "lostPost" { throw URLError(.timedOut) }
            if scenario == "serverError" { return try response([], status: 500) }
            if scenario == "raceAfterDelete" { current = .init(mediaType: .image, assetId: "other") }
            if ["reject", "raceAfterDelete", "restoreFailed"].contains(scenario) { return try response([], status: 409) }
        }
        if scenario == "restoreFailed" { return try response([], status: 403) }
        current = .init(mediaType: kind, assetId: id)
        placement = "new-placement"
        if scenario == "lostSuccess" { throw URLError(.timedOut) }
        return try response(["type": "appAssetLibraryPlacements", "id": placement], status: 201)
    }

    func change(_ asset: SearchMediaAsset? = nil) async throws -> SearchMediaService.Receipt {
        let listing = try await service.list()
        let revision = try #require(listing.searchMedia.first(where: { $0.slot.locale == "de-DE" })?.revision)
        return try await service.set(locale: "de-DE", revision: revision, asset: asset ?? video)
    }
}

func searchMediaTestRow(_ asset: SearchMediaAsset, id: String = "placement", owner: String = "loc1") -> [String: Any] {
    var links: [String: Any] = ["image": ["data": NSNull()], "video": ["data": NSNull()],
        "appStoreVersionLocalization": ["data": ["type": "appStoreVersionLocalizations", "id": owner]]]
    links[asset.mediaType.relationship] = ["data": ["type": asset.mediaType.resource, "id": asset.assetId]]
    return ["type": "appAssetLibraryPlacements", "id": id, "relationships": links,
            "attributes": ["placementType": "APP_STORE_SEARCH_RESULTS_ASSET", "placementGroup": "DEFAULT_PROFILE",
                           "mediaType": asset.mediaType.rawValue, "state": "ACTIVE"]]
}

struct SearchMediaTests {
    @Test(arguments: ["", "lostSuccess"])
    func changeTypeAndReadBack(scenario: String) async throws {
        let f = SearchFixture()
        f.scenario = scenario
        let result = try await f.change()
        #expect(result.verified && result.current.asset == f.video && result.previous.asset == f.old)
        #expect(f.writes == ["delete", "place:film"])
        let listing = try await f.service.list()
        #expect(listing.searchMedia.map(\.slot.locale) == ["de-DE", "en-US"])
        #expect(listing.searchMedia.last?.slot.asset == nil)
        #expect(listing.pendingChange == nil)
        _ = try await f.change()
        #expect(f.writes.count == 2)
    }

    @Test func sameTypeIsAtomicAndEmptyCreates() async throws {
        let f = SearchFixture()
        _ = try await f.change(.init(mediaType: .image, assetId: "other"))
        #expect(f.writes == ["swap:other"])
        f.current = nil
        _ = try await f.change()
        #expect(f.writes == ["swap:other", "place:film"])
    }

    @Test func rejectionRestoresOldAssetWithNewPlacementId() async throws {
        let f = SearchFixture()
        f.scenario = "reject"
        do { _ = try await f.change(); Issue.record("Incorrectly reported success") }
        catch SearchMediaError.restored {}
        #expect(f.writes == ["delete", "place:film", "place:photo"])
        #expect(f.current == f.old && f.placement == "new-placement")
        #expect(try f.service.recovery.read(f.scope) == nil)
    }

    @Test(arguments: ["lostDelete", "lostPost", "serverError", "raceAfterDelete", "lockedAfterDelete", "restoreFailed"])
    func incompleteSwitchRetainsRecoveryWithoutClobberingOtherEdits(scenario: String) async throws {
        let f = SearchFixture()
        f.scenario = scenario
        do { _ = try await f.change(); Issue.record("Incorrectly reported success") }
        catch SearchMediaError.unconfirmed {}
        let intent = try #require(try f.service.recovery.read(f.scope))
        #expect(intent.previous.asset == f.old && intent.requested == f.video)
        #expect(f.writes.filter { $0 == "place:film" }.count <= 1)
        if scenario == "raceAfterDelete" {
            #expect(f.current?.assetId == "other" && f.writes.count == 2)
        } else if scenario == "lockedAfterDelete" || scenario == "lostDelete" {
            #expect(f.writes == ["delete"])
        } else if scenario == "restoreFailed" {
            #expect(f.writes == ["delete", "place:film", "place:photo"])
        } else { #expect(f.writes == ["delete", "place:film"]) }
        if scenario == "lostPost" {
            await #expect(throws: SearchMediaError.self) { try await f.change() }
            let receipt = try await f.change(f.old)
            #expect(receipt.change == "restored" && receipt.current.asset == f.old)
            #expect(f.writes == ["delete", "place:film", "place:photo"])
        }
    }

    @Test func failedDeleteNeverAddsVideo() async throws {
        let f = SearchFixture()
        f.scenario = "deleteDenied"
        await #expect(throws: ReleaseWorkflowAPIError.self) { try await f.change() }
        #expect(f.writes == ["delete"] && f.current == f.old)
        #expect(try f.service.recovery.read(f.scope) == nil)
    }

    @Test(arguments: ["WAITING_FOR_REVIEW", "IN_REVIEW", "READY_FOR_REVIEW", "READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "UNKNOWN"])
    func lockedVersionIsReadOnly(state: String) async throws {
        let f = SearchFixture()
        f.state = state
        #expect(try await !f.service.list().editable)
        await #expect(throws: SearchMediaError.self) { try await f.change() }
        #expect(f.writes.isEmpty)
    }

    @Test func conflictingOrUnapprovedSelectionsCannotDelete() async throws {
        let f = SearchFixture()
        let first = try await f.service.list()
        let revision = try #require(first.searchMedia.first?.revision)
        await #expect(throws: SearchMediaError.self) { try await f.service.set(locale: "en-US", revision: revision, asset: f.video) }
        await #expect(throws: SearchMediaError.self) { try await f.change(.init(mediaType: .video, assetId: "foreign")) }
        f.compatible = false
        await #expect(throws: SearchMediaError.self) { try await f.change() }
        f.compatible = true
        f.oldApproved = false
        await #expect(throws: SearchMediaError.self) { try await f.change() }
        f.oldApproved = true
        f.foreignOwner = true
        await #expect(throws: SearchMediaError.self) { try await f.change() }
        f.foreignOwner = false
        f.duplicate = true
        await #expect(throws: SearchMediaError.self) { try await f.change() }
        f.duplicate = false
        f.readCount = 0
        f.scenario = "race"
        await #expect(throws: SearchMediaError.self) { try await f.change() }
        #expect(f.writes.isEmpty)
    }

    @Test func cliAndMCPRequireExplicitScopedIntent() throws {
        for verb in ["list", "set"] {
            let call = try BlitzReleaseCLI.parse(["search-media", verb, "--request", "-"])
            #expect(call.tool == "store_search_media_\(verb)")
        }
        let scope = ["projectId": "p", "appId": "app", "bundleId": "org.example.App", "platform": "IOS"]
        var request: [String: Any] = ["accountKey": "issuer:key", "target": scope]
        #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_search_media_list", request) }
        request["target"] = scope.merging(["versionId": "v1"]) { $1 }
        try MCPStoreArguments.validate("store_search_media_list", request)
        let selection = ["locale": "de-DE", "assetId": "film", "mediaType": "VIDEO"]
        request.merge(selection) { _, rhs in rhs }
        request["revision"] = String(repeating: "a", count: 64)
        request["confirm"] = true
        try MCPStoreArguments.validate("store_search_media_set", request)
        for (key, bad) in [("confirm", false as Any), ("confirm", 1), ("locale", "../bad"), ("assetId", "/id"),
                           ("mediaType", "movie"), ("revision", "wrong")] {
            var changed = request
            changed[key] = bad
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_search_media_set", changed) }
        }
        #expect(try ReleaseWorkflowArguments.searchMedia(["expectedSearchMedia": [selection]]).first?.assetId == "film")
        #expect(throws: (any Error).self) { try ReleaseWorkflowArguments.searchMedia(["expectedSearchMedia": [selection, selection]]) }
        let reply = #"{"jsonrpc":"2.0","id":"a","result":{"content":[{"type":"text","text":"{\"verified\":false}"}]}}"#
        #expect(try BlitzReleaseCLI.output(response: reply, id: "a", tool: "store_search_media_set").failed)
    }
}

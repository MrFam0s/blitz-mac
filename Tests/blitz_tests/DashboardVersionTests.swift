import Foundation
import Testing
@testable import Blitz

@Test func dashboardJoinsOnlyExplicitBuildRelationshipsAcrossPages() async throws {
    let service = AppStoreConnectService { method, path, _, body in
        #expect(method == "GET" && body == nil)
        let url = try #require(URLComponents(string: path))
        #expect(url.path == "/v1/apps/123/appStoreVersions")
        #expect(url.queryItems?.contains(URLQueryItem(name: "include", value: "build")) == true)
        #expect(url.queryItems?.contains(URLQueryItem(name: "fields[builds]", value: "version")) == true)
        let second = url.queryItems?.contains(URLQueryItem(name: "cursor", value: "two")) == true
        let json = second ? """
        {"data":[
          {"id":"mac","attributes":{"platform":"MAC_OS","versionString":"1.0","appVersionState":"IN_REVIEW"},
           "relationships":{"build":{"data":{"type":"builds","id":"mac-build"}}}}
        ],"included":[{"type":"builds","id":"mac-build","attributes":{"version":"007"}}]}
        """ : """
        {"data":[
          {"id":"ios","attributes":{"platform":"IOS","versionString":"1.0","appStoreState":"READY_FOR_SALE"},
           "relationships":{"build":{"data":{"type":"builds","id":"selected"}}}},
          {"id":"unbound","attributes":{"versionString":"2.0"},"relationships":{"build":{"data":null}}},
          {"id":"missing","attributes":{"versionString":"3.0"},"relationships":{"build":{"data":{"type":"builds","id":"absent"}}}},
          {"id":"ambiguous","attributes":{"versionString":"4.0"},"relationships":{"build":{"data":{"type":"builds","id":"dup"}}}}
        ],"included":[
          {"type":"builds","id":"unrelated","attributes":{"version":"99"}},
          {"type":"preReleaseVersions","id":"selected","attributes":{"version":"1.0"}},
          {"type":"builds","id":"selected","attributes":{"version":"41"}},
          {"type":"builds","id":"dup","attributes":{"version":"51"}},
          {"type":"builds","id":"dup","attributes":{"version":"52"}}
        ],"links":{"next":"?cursor=two"}}
        """
        return .init(statusCode: 200, headers: [:], contentType: "application/json", body: Data(json.utf8))
    }
    let versions = try await service.fetchDashboardVersions(appId: "123")
    #expect(versions.map(\.attachedBuildNumber) == ["41", nil, nil, nil, "007"])
    #expect(versions.map(\.attachedBuildID) == ["selected", nil, nil, nil, "mac-build"])
    let status = ASCDashboardProjectStatus(versions: versions.filter { $0.attributes.platform != nil }, availability: .available)
    let row = DashboardAppRow(id: "example", bundleId: "example", name: "App", source: .asc,
        ascAppId: "123", linkedProjectId: nil, status: status, iconURL: nil, platformCodes: ["IOS", "MAC_OS"])
    let captions = row.dashboardCaptions(primary: DashboardAppOrdering.status(for: row))
    #expect(captions.map(\.platform) == ["macOS", "iOS"])
    #expect(captions.map(\.statuses) == [[.pendingReview], [.live]])
    #expect(captions.map { $0.version?.buildNumber } == ["007", "41"])
    let ios = DashboardLocalVersionRequest(path: "/phone", bundleID: "example", platform: .iOS, configuration: "Release")
    let mac = DashboardLocalVersionRequest(path: "/mac", bundleID: "example", platform: .macOS, configuration: "Release")
    let local = try #require(DashboardVersionInfo(version: "1.0", buildNumber: "42"))
    let linked = row.dashboardCaptions(primary: .live, localVersions: ["IOS": local, "MAC_OS": local],
        requests: ["IOS": ios, "MAC_OS": mac])
    #expect(linked.map { $0.history?.project.path } == ["/mac", "/phone"])
    #expect(linked.map { $0.history?.store.buildID } == ["mac-build", "selected"])
    let missing = row.dashboardCaptions(primary: .live, localVersions: ["IOS": local], requests: ["IOS": mac])
    #expect(missing.allSatisfy { $0.history == nil })
    #expect(row.dashboardCaptions(primary: .unknown).allSatisfy { $0.version == nil })
    for language in ["de", "en"] {
        L10n.$overrideLanguage.withValue(language) {
            #expect(captions.first?.versionTitle == "Version 1.0 · Build 007")
        }
    }
}

@Test func dashboardStillShowsVersionsWhenBuildExpansionIsUnavailable() async throws {
    let service = AppStoreConnectService { method, path, _, _ in
        let query = try #require(URLComponents(string: path)?.queryItems)
        #expect(method == "GET")
        let expanded = query.contains { $0.name == "include" }
        let json = #"{"data":[{"id":"v","attributes":{"platform":"IOS","versionString":"1.0","appVersionState":"IN_REVIEW"}}]}"#
        return .init(statusCode: expanded ? 403 : 200, headers: [:], contentType: "application/json", body: Data(json.utf8))
    }
    let versions = try await service.fetchDashboardVersions(appId: "123")
    let status = ASCDashboardProjectStatus(versions: versions)
    #expect(status.isPendingReview)
    #expect(status.versionsByPlatform?["IOS"] == DashboardVersionInfo(version: "1.0", buildNumber: nil))
}

@Test func dashboardLocalComparisonRequiresAConfirmedDifference() throws {
    let store = try #require(DashboardVersionInfo(version: "1.2", buildNumber: "007"))
    let missing = DashboardVersionInfo(version: "1.2", buildNumber: nil)
    #expect(DashboardVersionComparison(store: store, local: store) == nil)
    #expect(DashboardVersionComparison(store: store, local: missing) == nil)
    #expect(DashboardVersionComparison(store: missing, local: store) == nil)
    #expect(DashboardVersionComparison(store: store, local: nil) == nil)
    #expect(DashboardVersionComparison(store: nil, local: store) == nil)

    let olderVersion = DashboardVersionInfo(version: "1.1", buildNumber: "007")
    let versionOnly = try #require(DashboardVersionComparison(store: store, local: olderVersion))
    #expect(versionOnly.versionChanged && !versionOnly.buildChanged)
    let partial = try #require(DashboardVersionComparison(store: missing, local: olderVersion))
    #expect(partial.versionChanged && !partial.buildChanged)
    let buildOnly = try #require(DashboardVersionComparison(store: store, local: .init(version: "1.2", buildNumber: "008")))
    #expect(!buildOnly.versionChanged && buildOnly.buildChanged)
}

@Test func dashboardLocalVersionsAreLabeledAndLeaveTheStoreStatusIntact() throws {
    let store = try #require(DashboardVersionInfo(version: "1.2", buildNumber: "7"))
    let local = try #require(DashboardVersionInfo(version: "1.3", buildNumber: "8"))
    var status = ASCDashboardProjectStatus.empty
    status.versionsByPlatform = ["IOS": store]
    let row = DashboardAppRow(id: "example", bundleId: "example", name: "App", source: .asc,
        ascAppId: "123", linkedProjectId: "p", status: status, iconURL: nil, platformCodes: ["IOS"])
    let caption = try #require(row.dashboardCaptions(primary: .draft, localVersions: ["IOS": local]).first)
    #expect(caption.statuses == [.draft])
    #expect(caption.version == store)
    #expect(caption.comparison?.versionChanged == true)
    #expect(caption.comparison?.buildChanged == true)
    for (language, label) in [("de", "Lokal"), ("en", "Local")] {
        L10n.$overrideLanguage.withValue(language) {
            #expect(caption.description.contains("App Store Connect · Version 1.2 · Build 7"))
            #expect(caption.description.contains("\(label) · Version 1.3 · Build 8"))
        }
    }
    #expect(row.dashboardCaptions(primary: .draft, localVersions: ["IOS": store]).first?.comparison == nil)
    #expect(row.dashboardCaptions(primary: .draft, localVersions: ["MAC_OS": local]).first?.comparison == nil)
    let stale = try #require(row.dashboardCaptions(primary: .unknown, localVersions: ["IOS": local]).first)
    #expect(stale.version == nil && stale.comparison == nil)
}

@Test func dashboardVersionFollowsTheStatusInsteadOfTheNewestDraft() {
    func version(_ number: String, _ state: String, _ build: String?) -> ASCAppStoreVersion {
        ASCAppStoreVersion(id: number, attributes: .init(versionString: number + ".0", appStoreState: state,
            releaseType: nil, createdDate: "2026-12-0\(number)T12:00:00Z", copyright: nil, platform: " ios "),
            attachedBuildNumber: build)
    }
    let old = version("1", "REJECTED", "4")
    let live = version("2", "READY_FOR_DISTRIBUTION", "10")
    let review = version("3", "WAITING_FOR_REVIEW", "15")
    let removed = version("4", "DEVELOPER_REMOVED_FROM_SALE", "20")
    let rejected = version("5", "REJECTED", "21")
    let draft = version("6", "PREPARE_FOR_SUBMISSION", nil)
    func selected(_ versions: [ASCAppStoreVersion]) -> DashboardVersionInfo? {
        ASCDashboardProjectStatus(versions: versions, availability: .available).versionsByPlatform?["IOS"]
    }
    #expect(selected([old, live, draft]) == DashboardVersionInfo(version: "2.0", buildNumber: "10"))
    #expect(selected([review, live, draft]) == DashboardVersionInfo(version: "3.0", buildNumber: "15"))
    #expect(selected([removed, live, review]) == DashboardVersionInfo(version: "4.0", buildNumber: "20"))
    #expect(selected([removed, rejected]) == DashboardVersionInfo(version: "5.0", buildNumber: "21"))
    let caption = DashboardAppCaption(platform: "iOS", statuses: [.draft], version: selected([draft]))
    #expect(caption.versionTitle == "Version 6.0 · Build —")
    #expect(selected([]) == nil)
}

@Test func dashboardHistoryRequiresASubmittedVersionForThatPlatform() throws {
    func version(_ id: String, _ state: String, _ platform: String) -> ASCAppStoreVersion {
        .init(id: id, attributes: .init(versionString: id, appStoreState: state, releaseType: nil,
            createdDate: "2026-12-0\(id)T12:00:00Z", copyright: nil, platform: platform),
            attachedBuildNumber: "9", attachedBuildID: "apple-\(id)")
    }
    let ios = DashboardLocalVersionRequest(path: "/phone", bundleID: "org.app", platform: .iOS, configuration: "Release")
    let mac = DashboardLocalVersionRequest(path: "/mac", bundleID: "org.app", platform: .macOS, configuration: "Release")
    let local = try #require(DashboardVersionInfo(version: "3.0", buildNumber: "10"))
    func captions(_ versions: [ASCAppStoreVersion]) -> [DashboardAppCaption] {
        let status = ASCDashboardProjectStatus(versions: versions)
        let row = DashboardAppRow(id: "example", bundleId: "org.app", name: "App", source: .asc,
            ascAppId: "123", linkedProjectId: nil, status: status, iconURL: nil,
            platformCodes: Array(Set(versions.compactMap { $0.attributes.platform })))
        return row.dashboardCaptions(primary: DashboardAppOrdering.status(for: row),
            localVersions: ["IOS":local, "MAC_OS":local], requests: ["IOS":ios, "MAC_OS":mac])
    }
    for state in ["PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED", "INVALID_BINARY", "UNKNOWN"] {
        let draft = version("2", state, "IOS")
        #expect(captions([draft]).first?.history == nil)
    }
    let submitted = version("1", "READY_FOR_DISTRIBUTION", "IOS")
    let draft = version("2", "PREPARE_FOR_SUBMISSION", "IOS")
    #expect(captions([submitted, draft]).first?.history?.store.buildID == "apple-1")
    let split = captions([submitted, version("2","READY_FOR_REVIEW","MAC_OS")])
    #expect(split.map { $0.history?.store.buildID } == [nil, "apple-1"])
    for state in ["WAITING_FOR_REVIEW", "IN_REVIEW", "REJECTED", "PENDING_DEVELOPER_RELEASE"] {
        #expect(captions([submitted, version("2", state, "IOS")]).first?.history?.store.buildID == "apple-2")
    }
}

@Test func dashboardOrderUsesNumericVersionsThenBuilds() throws {
    let store = try #require(DashboardVersionInfo(version: "1.9", buildNumber: "10"))
    #expect(DashboardVersionInfo(version:"1.10",buildNumber:"1")?.compared(to:store) == .orderedDescending)
    #expect(DashboardVersionInfo(version:"1.8",buildNumber:"501")?.compared(to:store) == .orderedAscending)
    #expect(DashboardVersionInfo(version:"1.9",buildNumber:"9")?.compared(to:store) == .orderedAscending)
    #expect(DashboardVersionInfo(version:"1.9",buildNumber:"10.1")?.compared(to:store) == .orderedDescending)
    #expect(DashboardVersionInfo(version:"1.9",buildNumber:nil)?.compared(to:store) == nil)
    #expect(DashboardVersionComparison(store: store,local:.init(version:"1.9.0",buildNumber:"010")) == nil)
}

@Test func dashboardReadsOnlyUnambiguousLocalApplicationSettings() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let xcode = folder.appendingPathComponent("Example.xcodeproj")
    try FileManager.default.createDirectory(at: xcode, withIntermediateDirectories: true)
    let file = xcode.appendingPathComponent("project.xcproj")
    let target = ProjectReleaseTarget(id: "mac", platform: .macOS, bundleIdentifier: "org.example.App",
        buildSettings: .init(configuration: "Store"))
    let project = Project(id: "example", metadata: .init(name: "Example", type: .swift, releaseTargets: [target]), path: folder.path)
    let row = DashboardAppRow.localOnly(project: project, target: target)
    let request = try #require(DashboardLocalVersionRequest.requests(for: row, projects: [project])["MAC_OS"])
    let json = """
    {"configurations":["Debug","Store"],"build-settings":{"PRODUCT_BUNDLE_IDENTIFIER":"org.example.App"},
     "targets":[
      {"name":"Phone","product-type":"application","build-settings":{"SDKROOT":"iphoneos","MARKETING_VERSION":"9.0"}},
      {"name":"Tests","product-type":"unit-test","build-settings":{"SDKROOT":"macosx","MARKETING_VERSION":"9.1"}},
      {"name":"App","product-type":"application","build-settings":{"SDKROOT":"macosx",
        "MARKETING_VERSION[config=Store]":"1.10.2","MARKETING_VERSION[config=Debug]":"0.1","CURRENT_PROJECT_VERSION":"47"}}
    ]}
    """
    try Data(json.utf8).write(to: file)
    let resolved = await DashboardLocalVersionRequest.resolve([request])
    let value = try #require(resolved[request])
    #expect(value == DashboardVersionInfo(version: "1.10.2", buildNumber: "47"))
    let caption = try #require(row.dashboardCaptions(primary: .localOnly, localVersions: ["MAC_OS": value]).first)
    #expect(caption.version == value)
    #expect(caption.comparison == nil)
    try Data(json.replacingOccurrences(of: "\"47\"", with: "48").utf8).write(to: file)
    let numeric = await DashboardLocalVersionRequest.resolve([request])[request]
    #expect(numeric?.buildNumber == "48")
    try Data(json.replacingOccurrences(of: "47", with: "$(BUILD_NUMBER)").utf8).write(to: file)
    let unresolved = await DashboardLocalVersionRequest.resolve([request])[request]
    #expect(unresolved == DashboardVersionInfo(version: "1.10.2", buildNumber: nil))
    try Data(json.replacingOccurrences(of: "iphoneos", with: "macosx").utf8).write(to: file)
    let ambiguous = await DashboardLocalVersionRequest.resolve([request])
    #expect(ambiguous.isEmpty)
}

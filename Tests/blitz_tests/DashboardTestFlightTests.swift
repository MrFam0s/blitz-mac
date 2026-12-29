import Foundation
import Testing
@testable import Blitz

@Suite struct DashboardTestFlightTests {
    private func build(_ id: String, version: String = "0.8.0", number: String = "36",
                       platform: String = "IOS", date: String? = "2026-12-14T05:10:00-08:00",
                       state: String = "VALID", expired: Bool? = false, expiry: String? = nil,
                       app: String = "app") -> ASCBuild {
        ASCBuild(id: id, attributes: .init(version: number, uploadedDate: date, processingState: state,
            expirationDate: expiry, expired: expired, minOsVersion: nil, iconAssetToken: nil),
            relationships: .init(app: .init(data: .init(id: app)), preReleaseVersion: .init(data: .init(id: "train"))),
            preReleaseVersion: .init(id: "train", attributes: .init(version: version, platform: platform)))
    }

    @Test func latestValidUploadUsesActualDateAndPlatform() {
        let builds = [
            build("new"), build("higher", version: "1.0", number: "40", date: "2026-12-14T13:09:59Z"),
            build("mac", version: "3.0", platform: "MAC_OS"),
            build("failed", date: "2026-12-15T13:09:00Z", state: "FAILED"),
            build("pending", date: "2026-12-15T13:09:00Z", state: "PROCESSING"),
            build("expired", date: "2026-12-15T13:09:00Z", expired: true),
            build("tooOld", date: "2026-12-15T13:09:00Z", expiry: "2026-12-16T00:00:00Z")
        ]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for records in [builds, Array(builds.reversed())] {
            let result = DashboardTestFlight.select(records, appID: "app", now: now)
            #expect(result.version(for: "IOS")?.buildID == "new")
            #expect(result.version(for: "MAC_OS")?.buildID == "mac")
            #expect(result.version(for: "TV_OS") == nil)
        }
    }

    @Test func missingOrConflictingIdentityDoesNotPickAnOlderBuild() {
        var mismatch = build("wrong")
        mismatch.relationships?.preReleaseVersion?.data?.id = "foreign"
        for bad in [mismatch, build("foreign", app: "other"), build("undated", date: nil),
                    build("ambiguous"), build("noExpiry", expired: nil), build("")] {
            #expect(DashboardTestFlight.select([build("one"), bad], appID: "app").scoped(to: "IOS") == .unavailable)
        }
        #expect(DashboardTestFlight.select([build("expired", expired: true)], appID: "app") == .loaded([:]))
    }

    @Test func ambiguousPlatformDoesNotHideTheOtherPlatform() throws {
        let selection = DashboardTestFlight.select([build("one"), build("another"),
            build("mac", platform: "MAC_OS")], appID: "app")
        let row = DashboardAppRow(id: "example", bundleId: "example", name: "App", source: .asc,
            ascAppId: "app", linkedProjectId: nil, status: nil, iconURL: nil, platformCodes: ["MAC_OS", "IOS"])
        let captions = row.dashboardCaptions(primary: .unknown, testFlight: selection)
        #expect(captions.count == 2)
        let phone = try #require(captions.first { $0.platform == "iOS" })
        #expect(phone.testFlight == .unavailable && phone.history == nil && phone.version == nil)
        #expect(captions.first { $0.platform == "macOS" }?.version?.buildID == "mac")
    }

    @Test func comparisonIsIndependentOfDraftAndDoesNotMutateStoreStatus() throws {
        let draft = ASCAppStoreVersion(id: "version", attributes: .init(versionString: "1.0",
            appStoreState: "PREPARE_FOR_SUBMISSION", releaseType: nil, createdDate: nil, copyright: nil,
            platform: "IOS"), attachedBuildNumber: "5", attachedBuildID: "draft")
        let row = DashboardAppRow(id: "example", bundleId: "example", name: "App", source: .asc,
            ascAppId: "app", linkedProjectId: nil, status: .init(versions: [draft]), iconURL: nil,
            platformCodes: ["IOS"])
        let project = DashboardLocalVersionRequest(path: "/project", bundleID: "example", platform: .iOS,
                                                   configuration: "Release")
        func caption(_ beta: DashboardTestFlight?, number: String = "37") throws -> DashboardAppCaption {
            let local = try #require(DashboardVersionInfo(version: "0.8.0", buildNumber: number))
            return try #require(row.dashboardCaptions(primary: .draft, localVersions: ["IOS":local],
                                                       requests: ["IOS":project], testFlight: beta).first)
        }
        let upload = DashboardTestFlight.select([build("beta")], appID: "app")
        let beta = try caption(upload)
        #expect(beta.statuses == [.draft])
        #expect(beta.history?.source == .testFlight)
        #expect(beta.history?.store.buildID == "beta")
        #expect(beta.comparison?.versionChanged == false)
        #expect(beta.comparison?.buildChanged == true)
        #expect(beta.description.contains("TestFlight"))
        let equal = try caption(upload, number: "36")
        #expect(equal.history == nil && equal.versionTitle == "TestFlight 0.8.0 (36)")
        for state in [DashboardTestFlight.loading, .unavailable, .loaded([:])] {
            let missing = try caption(state)
            #expect(missing.version == nil && missing.history == nil)
            #expect(missing.versionTitle?.contains("TestFlight") == true)
        }
        let store = try caption(nil)
        #expect(store.version?.buildID == "draft" && store.history == nil)
        #expect(row.status?.submittedPlatforms == [])
    }

    @Test func independentFetchesAndAccountKeys() async {
        let request = DashboardTestFlightRequest(account: "account", refreshedAt: Date(), appIDs: ["app", "blocked"])
        let other = DashboardTestFlightRequest(account: "other", refreshedAt: request.refreshedAt, appIDs: request.appIDs)
        #expect(request != other)
        let result = await request.load { id in
            if id == "blocked" { throw CocoaError(.fileReadNoPermission) }
            return [build("valid")]
        }
        #expect(result["app"]?.version(for: "IOS")?.buildID == "valid")
        #expect(result["blocked"] == .unavailable)
    }
}

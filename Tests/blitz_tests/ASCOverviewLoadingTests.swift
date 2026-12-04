import Foundation
import Testing
@testable import Blitz

private func decoded<T: Decodable>(_ text: String, as: T.Type = T.self) -> T {
    try! JSONDecoder().decode(T.self, from: Data(text.utf8))
}

private let listingApp: ASCApp = decoded(#"{"id":"app-a","attributes":{"name":"Example","bundleId":"org.example.a","primaryLocale":"de-DE"}}"#)
private let listingVersion: ASCAppStoreVersion = decoded(#"{"id":"version-a","attributes":{"versionString":"1.2","appStoreState":"READY_FOR_SALE","platform":"IOS"}}"#)
private let listingText: ASCVersionLocalization = decoded(#"{"id":"locale-a","attributes":{"locale":"de-DE","description":"Saved description","keywords":"words","supportUrl":"https://example.org"}}"#)

private actor OverviewGate {
    private var entered = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    func wait() async {
        entered = true
        arrival?.resume(); arrival = nil
        if !released { await withCheckedContinuation { waiter = $0 } }
    }
    func waitUntilEntered() async {
        if !entered { await withCheckedContinuation { arrival = $0 } }
    }
    func release() {
        released = true
        waiter?.resume(); waiter = nil
    }
}

private struct OverviewFixtureService: ASCOverviewService {
    var screenshotsGate: OverviewGate?
    var failLocalizations = false
    var failPrivacy = false
    var published: Bool? = nil
    func fetchPrivacyPublication(appId: String, bundleId: String) async throws -> Bool? { published }
    var buildIconURL: URL?
    var buildIconGate: OverviewGate?
    var failBuildLookup = false
    func fetchApp(id: String) async throws -> ASCApp { listingApp }
    func fetchBuilds(appId: String) async throws -> [ASCBuild] { [] }
    func fetchAppStoreVersions(appId: String) async throws -> [ASCAppStoreVersion] { [listingVersion] }
    func fetchLocalizations(versionId: String) async throws -> [ASCVersionLocalization] {
        if failLocalizations { throw URLError(.timedOut) }
        return [listingText]
    }
    func fetchAppInfo(appId: String) async throws -> ASCAppInfo {
        decoded(#"{"id":"info-a","attributes":{},"relationships":{"primaryCategory":{"data":{"id":"EDUCATION"}}}}"#)
    }
    func fetchAppInfoLocalizations(appInfoId: String) async throws -> [ASCAppInfoLocalization] {
        if failPrivacy { throw URLError(.notConnectedToInternet) }
        return [decoded(#"{"id":"info-locale","attributes":{"locale":"de-DE","name":"Example","privacyPolicyUrl":"https://example.org/privacy"}}"#)]
    }
    func fetchAgeRating(appInfoId: String) async throws -> ASCAgeRatingDeclaration {
        decoded(#"{"id":"age","attributes":{}}"#)
    }
    func fetchReviewDetail(versionId: String) async throws -> ASCReviewDetail {
        throw ASCError.notFound("No review detail")
    }
    func fetchBuildAttachedToVersion(versionId: String) async throws -> ASCBuild? {
        if failBuildLookup { throw URLError(.timedOut) }
        return nil
    }
    func fetchVersionIconURL(appId: String, version: ASCAppStoreVersion, attachedBuild: ASCBuild?, dimension: Int) async throws -> URL? {
        #expect(appId == listingApp.id && version.id == listingVersion.id && attachedBuild == nil && dimension == 1024)
        await buildIconGate?.wait()
        return buildIconURL
    }
    func fetchScreenshotSets(localizationId: String) async throws -> [ASCScreenshotSet] {
        await screenshotsGate?.wait()
        return []
    }
    func fetchScreenshots(setId: String) async throws -> [ASCScreenshot] { [] }
    func fetchPricingConfiguredDetailed(appId: String) async throws -> Bool { true }
}

@MainActor
private func overviewManager() -> ASCManager {
    let manager = ASCManager()
    manager.loadedProjectId = "asc:org.example.a"
    manager.app = listingApp
    return manager
}

@MainActor
@Test func readinessAgentTargetsBlitzForTheDisplayedStoreApp() throws {
    let manager = overviewManager()
    manager.appStoreVersions = [listingVersion]
    manager.selectedVersionId = listingVersion.id
    let field = SubmissionReadiness.FieldStatus(label: "Content Rights", value: nil)
    let prompt = try #require(manager.readinessAgentPrompt(for: field, localProjectId: nil))
    #expect(prompt.contains("blitz_macos") && prompt.contains("blitz-release/SKILL.md"))
    #expect(prompt.contains("~/.blitz/bin/asc apps content-rights view --app 'app-a'"))
    #expect(prompt.contains("org.example.a") && prompt.contains("1.2 (version-a), platform IOS"))
    #expect(prompt.contains("no linked local project"))
    #expect(manager.readinessAgentPrompt(for: field, localProjectId: "another-project") == nil)
    manager.loadedProjectId = "registered-project"
    let other = SubmissionReadiness.FieldStatus(label: "What's New", value: nil, hint: "Use the saved release notes.")
    let scoped = try #require(manager.readinessAgentPrompt(for: other, localProjectId: "registered-project"))
    #expect(scoped.contains("Blitz project ID: registered-project") && scoped.contains("Use the saved release notes."))
    #expect(!scoped.contains("content-rights view"))
    #expect(manager.readinessAgentPrompt(for: other, localProjectId: nil) == nil)
}

@MainActor
@Test func overviewShowsStoreOnlyBuildIconIndependentlyOfAttachment() async {
    let manager = overviewManager()
    let url = URL(string: "https://example.org/build-icon.png")!
    await manager.loadOverview(using: OverviewFixtureService(buildIconURL: url))
    #expect(manager.remoteAppIconURL == url)
    #expect(manager.submissionReadiness.fields.first { $0.label == "App Icon" }?.value == "Build icon")
    #expect(manager.submissionReadiness.missingRequired.contains { $0.label == "Build" })

    await manager.loadOverview(using: OverviewFixtureService())
    #expect(manager.remoteAppIconURL == nil)
    #expect(manager.submissionReadiness.fields.first { $0.label == "App Icon" }?.unverified == true)
    #expect(!manager.submissionReadiness.missingRequired.contains { $0.label == "App Icon" })

    await manager.loadOverview(using: OverviewFixtureService(buildIconURL: url, failBuildLookup: true))
    #expect(manager.remoteAppIconURL == nil)
    #expect(manager.submissionReadiness.fields.first { $0.label == "App Icon" }?.loadFailed == true)
}

@MainActor
@Test func lateStoreOnlyIconCannotFollowTheUserToAnotherVersion() async {
    let manager = overviewManager()
    let gate = OverviewGate()
    let service = OverviewFixtureService(buildIconURL: URL(string: "https://example.org/old.png"), buildIconGate: gate)
    let fetch = Task { await manager.loadOverview(using: service) }
    await gate.waitUntilEntered()
    manager.prepareForVersionSelection("next-version")
    await gate.release()
    await fetch.value
    #expect(manager.remoteBuildIcon == nil)
    #expect(manager.remoteAppIconURL == nil)
}

@MainActor
@Test func overviewPublishesTextBeforeSlowScreenshotsAndKeepsUIExecutorAvailable() async {
    let manager = overviewManager()
    let gate = OverviewGate()
    let task = Task { await manager.loadOverview(using: OverviewFixtureService(screenshotsGate: gate)) }
    await gate.waitUntilEntered()
    #expect(manager.localizations.first?.attributes.description == "Saved description")
    #expect(!manager.overviewReadinessLoadingFields.contains("Description"))
    #expect(manager.overviewReadinessLoadingFields.contains("iPhone Screenshots"))
    // This assertion runs on the UI actor while the network request is suspended.
    #expect(manager.overviewFailedFields.isEmpty)
    await gate.release()
    await task.value
}

@MainActor
@Test func overviewFailureRetainsSavedTextAndIsNotAMissingRequiredField() async {
    let manager = overviewManager()
    manager.localizations = [listingText]
    manager.selectedVersionId = listingVersion.id
    await manager.loadOverview(using: OverviewFixtureService(failLocalizations: true, failPrivacy: true))
    #expect(manager.localizations.first?.attributes.description == "Saved description")
    let fields = manager.submissionReadiness.fields
    #expect(fields.first { $0.label == "Description" }?.loadFailed == true)
    #expect(fields.first { $0.label == "Privacy Policy URL" }?.loadFailed == true)
    #expect(fields.first { $0.label == "App Name" }?.loadFailed == true)
    #expect(!manager.submissionReadiness.missingRequired.contains { $0.label == "Privacy Policy URL" })
    #expect(!manager.submissionReadiness.isComplete)
    #expect(manager.monetizationStatus == "Configured")
}

@MainActor
@Test func overviewRetryReplacesFailureWithConfirmedEmptyOrSuccess() async {
    let manager = overviewManager()
    await manager.loadOverview(using: OverviewFixtureService(failPrivacy: true))
    #expect(manager.overviewFailedFields.contains("Privacy Policy URL"))
    await manager.loadOverview(using: OverviewFixtureService())
    #expect(manager.overviewFailedFields.isEmpty)
    #expect(manager.primaryAppInfoLocalization()?.attributes.privacyPolicyUrl == "https://example.org/privacy")
    #expect(manager.submissionReadiness.missingRequired.contains { $0.label == "Review Contact Email" })
}

@MainActor
@Test func overviewLateResponsesCannotOverwriteAnotherProjectOrSameProjectReopened() async {
    let manager = overviewManager()
    let gate = OverviewGate()
    let task = Task { await manager.loadOverview(using: OverviewFixtureService(screenshotsGate: gate)) }
    await gate.waitUntilEntered()
    manager.resetProjectData(preserveCredentials: true)
    // Even A -> B -> A must reject the old request, rather than compare only IDs.
    manager.loadedProjectId = "asc:org.example.a"
    manager.app = listingApp
    manager.overviewFailedFields = ["new-state"]
    await gate.release()
    await task.value
    #expect(manager.localizations.isEmpty)
    #expect(manager.overviewFailedFields == ["new-state"])
    #expect(manager.overviewCacheDate == nil)
    #expect(manager.screenshotSetsByLocale.isEmpty)
}

@MainActor
@Test func overviewSnapshotFromPartialRefreshMustRevalidate() {
    let manager = overviewManager()
    manager.loadedTabs = [.app]
    manager.tabLoadedAt[.app] = Date()
    manager.overviewReadinessLoadingFields = ["Age Rating"]
    let snapshot = ASCManager.ProjectSnapshot(manager: manager, projectId: "example")
    #expect(!snapshot.loadedTabs.contains(.app))
}

@MainActor
@Test func overviewVersionSwitchDiscardsOldVersionResponse() async {
    let manager = overviewManager()
    let gate = OverviewGate()
    let task = Task { await manager.loadOverview(using: OverviewFixtureService(screenshotsGate: gate)) }
    await gate.waitUntilEntered()
    manager.prepareForVersionSelection("next-version")
    await gate.release()
    await task.value
    #expect(manager.selectedVersionId == "next-version")
    #expect(manager.localizations.isEmpty)
    #expect(manager.screenshotSetsByLocale.isEmpty)
    #expect(manager.overviewCacheDate == nil)
}

@MainActor
@Test func overviewSnapshotsNeverCrossAccounts() {
    let manager = overviewManager()
    manager.credentials = ASCCredentials(issuerId: "first", keyId: "key", privateKey: "unused")
    manager.projectSnapshots["second-project"] = ASCManager.ProjectSnapshot(manager: manager, projectId: "second-project")
    manager.credentials = ASCCredentials(issuerId: "second", keyId: "key", privateKey: "unused")
    manager.prepareForProjectSwitch(to: "second-project", bundleId: listingApp.bundleId)
    #expect(manager.app == nil)
}

@MainActor
@Test func overviewDiskCacheIsScopedExpiresAndExcludesSecrets() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = ASCOverviewCache(directory: root)
    let manager = overviewManager()
    manager.selectedVersionId = listingVersion.id
    manager.appStoreVersions = [listingVersion]
    manager.localizations = [listingText]
    manager.credentials = ASCCredentials(issuerId: "issuer", keyId: "key", privateKey: "PRIVATE-KEY-SENTINEL")
    manager.reviewDetail = decoded(#"{"id":"review","attributes":{"contactEmail":"PRIVATE-CONTACT-SENTINEL","demoAccountName":"PRIVATE-LOGIN-SENTINEL","demoAccountPassword":"PRIVATE-PASSWORD-SENTINEL"}}"#)
    manager.overviewResolvedFields = ASCManager.overviewAllFields
    let date = Date()
    await cache.save(ASCOverviewCacheEntry(manager: manager, savedAt: date), account: "account-a")
    let loaded = await cache.load(account: "account-a", bundle: listingApp.bundleId, platform: .iOS)
    #expect(loaded?.localizations.first?.attributes.description == "Saved description")
    #expect(await cache.load(account: "account-b", bundle: listingApp.bundleId, platform: .iOS) == nil)
    #expect(await cache.load(account: "account-a", bundle: "wrong.bundle", platform: .iOS) == nil)
    #expect(await cache.load(account: "account-a", bundle: listingApp.bundleId, platform: .iOS,
                             now: date.addingTimeInterval(ASCOverviewCache.maximumAge + 1)) == nil)
    let file = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
    let bytes = try String(contentsOf: file, encoding: .utf8)
    #expect(!bytes.contains("SENTINEL"))
    #expect(!bytes.contains("reviewDetail"))
    let restored = ASCManager()
    loaded?.apply(to: restored)
    #expect(restored.localizations.count == 1)
    #expect(restored.reviewDetail == nil)
    #expect(restored.shouldRefreshTabCache(.app))
    #expect(restored.overviewReadinessLoadingFields.contains("Review Contact Email"))
    try Data("broken cache".utf8).write(to: file)
    #expect(await cache.load(account: "account-a", bundle: listingApp.bundleId, platform: .iOS) == nil)
}

@MainActor
@Test func overviewDiskCacheEvictsBeyondItsLimit() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = ASCOverviewCache(directory: root)
    let entry = ASCOverviewCacheEntry(manager: overviewManager())
    for index in 0..<(ASCOverviewCache.maximumEntries + 3) {
        await cache.save(entry, account: "account-\(index)")
    }
    let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    #expect(files.count == ASCOverviewCache.maximumEntries)
}

@MainActor
@Test func overviewDistinguishesPublishedUnpublishedAndUnknownPrivacy() async throws {
    let manager = overviewManager()
    for published: Bool? in [true, false, nil] {
        await manager.loadOverview(using: OverviewFixtureService(published: published))
        let readiness = manager.submissionReadiness
        let field = try #require(readiness.fields.first { $0.label == "Privacy Nutrition Labels" })
        #expect(field.value == (published == true ? "Published" : nil))
        #expect(field.unverified == (published == nil))
        #expect(readiness.missingRequired.contains { $0.label == field.label } == (published == false))
    }
}

@Test func uncertainDeviceSupportIsReportedSeparatelyFromMissingScreenshots() {
    let field = SubmissionReadiness.FieldStatus(label: "iPad Screenshots", value: nil, unverified: true, required: false)
    let readiness = SubmissionReadiness(fields: [field])
    #expect(!readiness.isComplete)
    #expect(readiness.missingRequired.isEmpty)
    let payload = MCPExecutor.overviewSubmissionReadinessPayload(readiness: readiness, reviewDetail: nil, pendingFormValues: [:])
    #expect(payload["isCompleteConsideringDrafts"] as? Bool == false)
    let details = (payload["fields"] as? [[String: Any]])?.first
    #expect(details?["unverified"] as? Bool == true)
    #expect(details?["savedToASC"] as? Bool == false)
}

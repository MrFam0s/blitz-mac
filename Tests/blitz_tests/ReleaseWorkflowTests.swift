import Foundation
import Testing
@testable import Blitz

private func workflowTarget(_ root: URL, app: String = "app1", version: String = "version1", build: String = "build1") -> ReleaseWorkflowTarget {
    ReleaseWorkflowTarget(projectID: "project1", projectPath: root.resolvingSymlinksInPath().path,
        appID: app, bundleID: "org.example.App", platform: "IOS", accountKey: "issuer:key",
        versionID: version, buildID: build)
}

private func workflowSnapshot(app: String = "app1", build: String = "build1", attached: String? = "build1",
                              content: String = "content-a", state: String = "PREPARE_FOR_SUBMISSION",
                              mode: String = "MANUAL", valid: Bool = true, version: String = "1.2",
                              buildNumber: String = "12") -> ReleaseWorkflowSnapshot {
    ReleaseWorkflowSnapshot(appID: app, bundleID: "org.example.App", versionID: "version1", platform: "IOS",
        versionString: version, buildID: build, buildNumber: buildNumber, buildValid: valid,
        attachedBuildID: attached, appleState: state, releaseType: mode, contentDigest: content,
        submissionID: state == "WAITING_FOR_REVIEW" ? "submission1" : nil,
        submissionState: state == "WAITING_FOR_REVIEW" ? "WAITING_FOR_REVIEW" : nil)
}

private actor WorkflowMockAPI: ReleaseWorkflowAPI {
    nonisolated let accountKey = "issuer:key"
    var value = workflowSnapshot()
    var report = ReleaseWorkflowValidation(ready: true, blocking: 0, warnings: 0, unverified: 0, checkIDs: ["metadata.required"])
    var readinessFails = false
    var submitFails = false
    var conflictPhase: ReleaseSubmissionPhase?
    func encounterReview(at phase: ReleaseSubmissionPhase) { conflictPhase = phase }
    var pendingItemID: String?
    var retiredSubmission = false
    func recordPendingItem(_ id: String) { pendingItemID = id }
    func retireSubmission() { retiredSubmission = true }
    func submissionRetired(_ id: String, previousItemID: String, target: ReleaseWorkflowTarget) async throws -> Bool {
        retiredSubmission && id == "submission1" && previousItemID == pendingItemID
    }
    var modeFails = false
    var submissions = 0
    var modeWrites = 0
    var snapshotReads = 0
    var pause = false
    private var snapshotWaiter: CheckedContinuation<Void, Never>?
    private var enteredWaiter: CheckedContinuation<Void, Never>?

    func configure(value: ReleaseWorkflowSnapshot? = nil, readinessFails: Bool? = nil,
                   submitFails: Bool? = nil, modeFails: Bool? = nil, report: ReleaseWorkflowValidation? = nil) {
        if let value { self.value = value }
        if let readinessFails { self.readinessFails = readinessFails }
        if let submitFails { self.submitFails = submitFails }
        if let modeFails { self.modeFails = modeFails }
        if let report { self.report = report }
    }
    func pauseNextSnapshot() { pause = true }
    func waitUntilPaused() async {
        if snapshotWaiter != nil { return }
        await withCheckedContinuation { enteredWaiter = $0 }
    }
    func resumeSnapshot() { snapshotWaiter?.resume(); snapshotWaiter = nil }
    func snapshot(_ target: ReleaseWorkflowTarget) async throws -> ReleaseWorkflowSnapshot {
        snapshotReads += 1
        if pause {
            pause = false
            await withCheckedContinuation { continuation in
                snapshotWaiter = continuation
                enteredWaiter?.resume(); enteredWaiter = nil
            }
        }
        return value
    }
    func readiness(_ target: ReleaseWorkflowTarget) async throws -> ReleaseWorkflowValidation {
        if readinessFails { throw ReleaseWorkflowAPIError.httpStatus(401) }
        return report
    }
    func setReleaseMode(_ mode: ReleaseWorkflowMode, target: ReleaseWorkflowTarget) async throws {
        modeWrites += 1
        value = workflowSnapshot(mode: mode.rawValue)
        if modeFails { throw ReleaseWorkflowAPIError.httpStatus(503) }
    }
    func submit(_ target: ReleaseWorkflowTarget, expectedContentDigest: String, expectedFingerprintVersion: Int?, expectedReleaseMode: ReleaseWorkflowMode, resumingSubmissionID: String?,
                progress: @escaping @Sendable (ReleaseSubmissionProgress) async throws -> Void) async throws -> String? {
        if let conflictPhase {
            try await progress(.init(phase: conflictPhase))
            throw ReleaseWorkflowError.reviewConflict
        }
        submissions += 1
        try await progress(.init(phase: .submitting, submissionID: "submission1", submissionItemID: pendingItemID))
        if submitFails { throw ReleaseWorkflowAPIError.httpStatus(503) }
        value = workflowSnapshot(state: "WAITING_FOR_REVIEW", mode: value.releaseType ?? "MANUAL")
        try await progress(.init(phase: .acknowledged, submissionID: "submission1"))
        return "submission1"
    }
}

private func workflowDirectory() -> URL {
    FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("blitz-workflow-\(UUID().uuidString)")
}

@Test func releaseWorkflowUsesFixedTargetAndRequiresFreshValidationAndConfirmation() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let prepared = try await service.prepare(target: workflowTarget(root), mode: .automaticAfterApproval)
    #expect(prepared.state == .prepared)
    #expect(await api.submissions == 0)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: prepared.operationID, accountKey: "issuer:key", confirmationDigest: prepared.confirmationDigest)
    }
    let checked = try await service.validate(operationID: prepared.operationID, accountKey: "issuer:key")
    #expect(checked.state == .validated)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: prepared.operationID, accountKey: "issuer:key", confirmationDigest: "wrong")
    }
    let result = try await service.submit(operationID: prepared.operationID, accountKey: "issuer:key", confirmationDigest: prepared.confirmationDigest)
    #expect(result.state == .submitted)
    #expect(result.appleState == "WAITING_FOR_REVIEW")
    #expect(result.submissionID == "submission1")
    #expect(await api.submissions == 1)
    #expect(await api.modeWrites == 1)
    _ = try await service.submit(operationID: prepared.operationID, accountKey: "issuer:key", confirmationDigest: prepared.confirmationDigest)
    #expect(await api.submissions == 1)
}

@Test func releaseWorkflowRefusesWrongAppBuildAndMissingAttachment() async throws {
    for snapshot in [workflowSnapshot(app: "other"), workflowSnapshot(build: "other"),
                     workflowSnapshot(attached: nil), workflowSnapshot(valid: false)] {
        let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let api = WorkflowMockAPI(); await api.configure(value: snapshot)
        let service = ReleaseWorkflowService(directory: root, api: api)
        await #expect(throws: ReleaseWorkflowError.self) {
            try await service.prepare(target: workflowTarget(root), mode: .manual)
        }
        #expect(await api.submissions == 0)
    }
}

@Test func releaseWorkflowRejectsAccountBeforeReadAndKeepsStablePrepareID() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let first = try await service.prepare(target: workflowTarget(root), mode: .manual)
    let second = try await service.prepare(target: workflowTarget(root), mode: .manual)
    #expect(first.operationID == second.operationID)
    let reads = await api.snapshotReads
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.status(operationID: first.operationID, accountKey: "other:key")
    }
    #expect(await api.snapshotReads == reads)
}

@Test func releaseWorkflowChangedContentInvalidatesPriorConfirmation() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let first = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: first.operationID, accountKey: "issuer:key")
    await api.configure(value: workflowSnapshot(content: "edited-screenshots"))
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: first.operationID, accountKey: "issuer:key", confirmationDigest: first.confirmationDigest)
    }
    #expect(await api.submissions == 0)
    let next = try await service.prepare(target: workflowTarget(root), mode: .manual)
    #expect(next.operationID != first.operationID)
    #expect(next.confirmationDigest != first.confirmationDigest)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.validate(operationID: first.operationID, accountKey: "issuer:key")
    }
}

@Test func releaseWorkflowReadOnlyAuthenticationFailureCanContinueAfterLogin() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    await api.configure(readinessFails: true)
    await #expect(throws: ReleaseWorkflowAPIError.self) {
        try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    }
    #expect(await api.submissions == 0)
    await api.configure(readinessFails: false)
    let restarted = ReleaseWorkflowService(directory: root, api: api)
    let resumed = try await restarted.validate(operationID: record.operationID, accountKey: "issuer:key")
    #expect(resumed.operationID == record.operationID)
    #expect(resumed.state == .validated)
}

@Test func releaseWorkflowUnknownSubmissionSurvivesRestartAndCannotBeBypassedByPrepare() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    await api.configure(submitFails: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    }
    let restarted = ReleaseWorkflowService(directory: root, api: api)
    let status = try await restarted.status(operationID: record.operationID, accountKey: "issuer:key")
    #expect(status.state == .submissionPending)
    let reads = await api.snapshotReads
    do {
        _ = try await restarted.prepare(target: workflowTarget(root), mode: .manual)
        Issue.record("Preparation replayed an operation with an uncertain result")
    } catch ReleaseWorkflowError.uncertainOutcome {}
    for changed in [workflowTarget(root, build: "build2"), workflowTarget(root, version: "version2")] {
        do {
            _ = try await restarted.prepare(target: changed, mode: .manual)
            Issue.record("Preparation replaced an operation with an uncertain result")
        } catch let ReleaseWorkflowError.previousReleasePending(version, build, operationID) {
            #expect(version == record.versionString)
            #expect(build == record.buildNumber)
            #expect(operationID == record.operationID)
        }
    }
    #expect(await api.snapshotReads == reads)
    #expect(try await restarted.activeOperation(target: workflowTarget(root)) == status)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    }
    #expect(await api.submissions == 1)
    await api.configure(value: workflowSnapshot(state: "WAITING_FOR_REVIEW"))
    let reconciled = try await restarted.status(operationID: record.operationID, accountKey: "issuer:key")
    #expect(reconciled.state == .submitted)
    #expect(await api.submissions == 1)
}

@Test func releaseWorkflowRetargetsOnlyAfterTheOldDraftIsRetiredAndNewPublicBuildIsBound() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let first = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: first.operationID, accountKey: first.target.accountKey)
    await api.recordPendingItem("old-item")
    await api.configure(submitFails: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: first.operationID, accountKey: first.target.accountKey, confirmationDigest: first.confirmationDigest)
    }
    let failed = try await service.loadRecord(operationID: first.operationID)
    let target = workflowTarget(root, build: "build2")
    let newVersion = workflowSnapshot(build: "build2", attached: "build2", version: "1.3", buildNumber: "13")
    await api.configure(value: newVersion)
    await #expect(throws: ReleaseWorkflowError.self) { try await service.prepare(target: target, mode: .manual) }
    await api.retireSubmission()
    var competing = newVersion
    competing.hasSubmissionConflict = true
    for ineligible in [competing, workflowSnapshot(build: "build2", attached: "build1", version: "1.3"),
                       workflowSnapshot(build: "build2", attached: "build2")] {
        await api.configure(value: ineligible)
        await #expect(throws: ReleaseWorkflowError.self) { try await service.prepare(target: target, mode: .manual) }
        #expect(try await service.activeOperation(target: target) == failed)
    }
    await api.configure(value: newVersion)
    var untrusted = target
    untrusted.retiredSubmissionItems["foreign-review"] = "foreign-item"
    let prepared = try await service.prepare(target: untrusted, mode: .manual)
    #expect(prepared.state == .prepared && prepared.versionString == "1.3" && prepared.buildNumber == "13")
    #expect(prepared.operationID != first.operationID && prepared.confirmationDigest != first.confirmationDigest)
    #expect(prepared.submissionID == nil && prepared.target.retiredSubmissionItems == ["submission1": "old-item"])
    let restarted = ReleaseWorkflowService(directory: root, api: api)
    #expect(try await restarted.prepare(target: target, mode: .manual) == prepared)
    #expect(try await restarted.loadRecord(operationID: first.operationID) == failed)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: first.operationID, accountKey: first.target.accountKey, confirmationDigest: first.confirmationDigest)
    }
    #expect(await api.submissions == 1)
}

@Test func releaseWorkflowReconcilesUncertainReleaseModeWithoutRepeatingWrite() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .automaticAfterApproval)
    _ = try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    await api.configure(modeFails: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    }
    #expect(await api.submissions == 0)
    let status = try await service.status(operationID: record.operationID, accountKey: "issuer:key")
    #expect(status.state == .prepared)
    _ = try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    _ = try await service.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    #expect(await api.modeWrites == 1)
    #expect(await api.submissions == 1)
}

@Test func releaseWorkflowUnverifiedReadinessBlocksSubmission() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    await api.configure(report: ReleaseWorkflowValidation(ready: false, blocking: 0, warnings: 0, unverified: 1, checkIDs: ["privacy.unverified"]))
    let checked = try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    #expect(checked.state == .prepared)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    }
    #expect(await api.submissions == 0)
}

@Test func releaseWorkflowSerializesAcrossServiceInstances() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI()
    let a = ReleaseWorkflowService(directory: root, api: api), b = ReleaseWorkflowService(directory: root, api: api)
    await api.pauseNextSnapshot()
    let task = Task { try await a.prepare(target: workflowTarget(root), mode: .manual) }
    await api.waitUntilPaused()
    await #expect(throws: ReleaseWorkflowError.self) { try await b.prepare(target: workflowTarget(root), mode: .manual) }
    await api.resumeSnapshot()
    _ = try await task.value
    #expect(await api.submissions == 0)
}

@Test func appWideStoreEditsShareReleaseLocksAcrossPlatforms() async throws {
    let root = workflowDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI()
    let first = ReleaseWorkflowService(directory: root, api: api)
    let second = ReleaseWorkflowService(directory: root, api: api)
    let target = workflowTarget(root)
    await api.pauseNextSnapshot()
    let preparing = Task { try await first.prepare(target: target, mode: .manual) }
    await api.waitUntilPaused()
    await #expect(throws: ReleaseWorkflowError.self) {
        try await second.withStoreEdit(account: target.accountKey, app: target.appID, platform: "MAC_OS",
                                       appWide: true, operationID: nil) { Issue.record("Concurrent storefront edit") }
    }
    let unrelated = try await second.withStoreEdit(account: target.accountKey, app: "other", platform: "IOS",
                                                   appWide: true, operationID: nil) { "ok" }
    #expect(unrelated == "ok")
    await api.resumeSnapshot()
    let record = try await preparing.value
    await #expect(throws: ReleaseWorkflowError.self) {
        try await second.withStoreEdit(account: target.accountKey, app: target.appID, platform: target.platform,
                                       appWide: false, operationID: UUID().uuidString) { Issue.record("Wrong operation") }
    }
    let permitted = try await second.withStoreEdit(account: target.accountKey, app: target.appID, platform: target.platform,
                                                   appWide: false, operationID: record.operationID) { "ok" }
    #expect(permitted == "ok")
}

@Test func releaseWorkflowJournalUsesPublicIDKeysAndRejectsSymlink() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    let data = try Data(contentsOf: root.appendingPathComponent("\(record.operationID).json"))
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["operationId"] as? String == record.operationID)
    #expect((json["target"] as? [String: Any])?["buildId"] as? String == "build1")
    #expect(!String(decoding: data, as: UTF8.self).contains("demoAccountPassword"))
    let link = root.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
    let unsafe = ReleaseWorkflowService(directory: link, api: api)
    await #expect(throws: ReleaseWorkflowError.self) { try await unsafe.prepare(target: workflowTarget(root), mode: .manual) }
}

@Test func releaseWorkflowAdapterUsesExplicitReadinessScopeAndRejectsUnverifiedDeepChecks() async throws {
    let target = workflowTarget(workflowDirectory())
    for count in [0, 1] {
        let fixture = WorkflowSnapshotFixture()
        let adapter = ReleaseWorkflowASCAdapter(accountKey: "issuer:key", transport: { try await fixture.response($0,$1,$2,$3) },
            cli: { _ in throw ReleaseWorkflowAPIError.invalidResponse },
            loadBuild: { _ in throw ReleaseWorkflowAPIError.invalidResponse }, readinessReport: { requested in
                #expect(requested == target)
                let web = ReleaseWebEvidence(appId: target.appID, bundleId: target.bundleID, bindingVerified: true,
                    bindingReason: "fixture", appleId: "fixture@example.invalid", providerId: "PROVIDER",
                    programLicense: .init(status: count == 0 ? "passed" : "unverified", reason: "fixture"),
                    businessFree: .init(status: "passed", reason: "fixture"), businessPaid: .init(status: "passed", reason: "fixture"),
                    chinaGeneratedContent: .init(status: "passed", reason: "fixture"),
                    chinaSecurityAssessment: .init(status: "passed", reason: "fixture"))
                return ReleaseReadinessPayload(report: Data("""
                {"appId":"app1","versionId":"version1","platform":"IOS","summary":{"blocking":0,"warnings":0},"deep":{"summary":{"blocked":0,"unverified":0},"checks":[]},"checks":[]}
                """.utf8), web: web, exitCode: 0)
            })
        let report = try await adapter.readiness(target)
        #expect(report.ready == (count == 0))
    }
}

@Test func releaseWorkflowAdapterRejectsDifferentValidationTargetAndUnknownOutput() async throws {
    for output in ["{}", "{\"appId\":\"other\",\"versionId\":\"version1\"}", "not json"] {
        let adapter = ReleaseWorkflowASCAdapter(accountKey: "issuer:key", transport: { _, _, _, _ in throw ReleaseWorkflowAPIError.invalidResponse },
            cli: { _ in (0, output, "") }, loadBuild: { _ in throw ReleaseWorkflowAPIError.invalidResponse })
        await #expect(throws: ReleaseWorkflowAPIError.self) { try await adapter.readiness(workflowTarget(workflowDirectory())) }
    }
}

private actor WorkflowSnapshotFixture {
    struct PlatformlessDraft {
        var versionID: String? = "previous-version"
        var versionState = "READY_FOR_DISTRIBUTION"
        var state = "READY_FOR_REVIEW"
        var submittedDate: String?
        var containsItem = false
        var omitPlatform = false
        var versionType = "appStoreVersions"
        var detailID: String?
        var detailPlatform: String?
        var detailAppID = "app1"

        func submission(id: String, includeVersion: Bool, detail: Bool = false) -> [String: Any] {
            var relationships = ["app": ["data": ["type": "apps", "id": detail ? detailAppID : "app1"]]]
            if includeVersion, let versionID {
                relationships["appStoreVersionForReview"] = ["data": ["type": versionType, "id": versionID]]
            }
            var attributes: [String: Any] = ["state": state, "submittedDate": submittedDate as Any? ?? NSNull()]
            if !omitPlatform { attributes["platform"] = NSNull() }
            if detail, let detailPlatform { attributes["platform"] = detailPlatform }
            return ["type": "reviewSubmissions", "id": detail ? (detailID ?? id) : id,
                    "attributes": attributes, "relationships": relationships]
        }
    }

    var searchAsset: SearchMediaAsset?
    var changeSearchAfterItem = false
    func configureSearch(_ asset: SearchMediaAsset?, changeAfterItem: Bool = false) {
        searchAsset = asset
        changeSearchAfterItem = changeAfterItem
    }
    var mediaState: String?
    var secondMediaReview = false
    var mixedReview = false
    func configureMedia(state: String = "WAITING_FOR_REVIEW", second: Bool = false, mixed: Bool = false) {
        mediaState = state
        secondMediaReview = second
        mixedReview = mixed
    }
    var platformlessDraft: PlatformlessDraft?
    func configurePlatformlessDraft(_ value: PlatformlessDraft) { platformlessDraft = value }
    var retiredReview: [String: Any]?
    var retiredItems: [[String: Any]] = []
    var returnRetiredID = false
    func configureRetiredReview(occupied: Bool = false, reuse: Bool = false, dated: Bool = false) {
        retiredReview = ["type": "reviewSubmissions", "id": "retired-review",
            "attributes": ["platform": "IOS", "state": "READY_FOR_REVIEW", "submittedDate": dated ? "2026-01-02" as Any : NSNull()],
            "relationships": ["app": ["data": ["type": "apps", "id": "app1"]]]]
        retiredItems = occupied ? [["type": "reviewSubmissionItems", "id": "foreign-item",
            "relationships": ["appEvent": ["data": ["type": "appEvents", "id": "foreign-event"]]]]] : []
        returnRetiredID = reuse
    }
    var interruptAfterCreatingDraft = false
    func interruptNextDraft() { interruptAfterCreatingDraft = true }
    var reversedScreenshots = false
    var changedText = false
    var foreignPage = false
    var existingSubmission = false
    var editAfterItem = false
    var createdDraft = false
    var addedVersion = false
    var submitted = false
    var completedHistory = false
    var otherItem = false
    var rejectAt: String?
    var failReadAfterSubmit = false
    var appInfoCount = 0
    var ageRating: [String: Any]?
    var attachedBuildID = "build1"
    var initialInfoState = "DEVELOPER_REJECTED"
    var timeoutAt: String?
    var unknownOtherRelationship = false
    var writes: [(method: String, path: String, body: Data?)] = []
    func configure(reversed: Bool = false, changedText: Bool = false, foreignPage: Bool = false, existing: Bool = false, editAfterItem: Bool = false) {
        reversedScreenshots = reversed; self.changedText = changedText
        self.foreignPage = foreignPage; existingSubmission = existing
        self.editAfterItem = editAfterItem
    }
    func configureSubmission(history: Bool = false, otherItem: Bool = false, rejectAt: String? = nil,
                             failReadAfterSubmit: Bool = false, timeoutAt: String? = nil, unknownOtherRelationship: Bool = false) {
        completedHistory = history; self.otherItem = otherItem; self.rejectAt = rejectAt
        self.failReadAfterSubmit = failReadAfterSubmit
        self.timeoutAt = timeoutAt; self.unknownOtherRelationship = unknownOtherRelationship
    }
    func configureInfo(count: Int = 1, state: String = "DEVELOPER_REJECTED") { appInfoCount = count; initialInfoState = state }
    func configureAgeRating(sharedLocation: Bool?, dating: Bool?) {
        appInfoCount = 1
        initialInfoState = "PREPARE_FOR_SUBMISSION"
        ageRating = ["advertising": false,
                     "sharedLocation": sharedLocation as Any? ?? NSNull(),
                     "datingAndRelationships": dating as Any? ?? NSNull()]
    }
    func restoreEmptyDraft() { createdDraft = true }
    func replaceAttachedBuild() { attachedBuildID = "other-build" }
    func response(_ method: String, _ path: String, _ headers: [String: String], _ body: Data?) throws -> ASCDaemonClient.HTTPResponse {
        #expect(headers["Accept"] == "application/json")
        let url = try #require(URLComponents(string: path))
        var object: [String: Any]
        var code = 200
        if method != "GET" {
            writes.append((method, path, body))
            if path == timeoutAt { throw URLError(.timedOut) }
            if path == rejectAt {
                return ASCDaemonClient.HTTPResponse(statusCode: 409, headers: [:], contentType: "application/json",
                    body: try JSONSerialization.data(withJSONObject: ["errors": [["code": "ENTITY_ERROR.ATTRIBUTE.INVALID",
                        "source": ["pointer": "/data/attributes/submitted"], "detail": "secret-demo-password", "title": "private-user-value"]]]))
            }
            if path == "/v1/reviewSubmissionItems", editAfterItem { changedText = true }
            if path == "/v1/reviewSubmissions" {
                createdDraft = true
                object = ["data": ["id": returnRetiredID ? "retired-review" : "submission1", "type": "reviewSubmissions"]]
            } else if path == "/v1/reviewSubmissionItems" {
                addedVersion = true
                object = ["data": ["id": "item1", "type": "reviewSubmissionItems"]]
            } else if path.hasPrefix("/v1/reviewSubmissions/") {
                submitted = true
                object = ["data": ["id": String(path.split(separator: "/").last!), "type": "reviewSubmissions"]]
            }
            else { object = [:] }
        } else {
            if submitted && failReadAfterSubmit { throw ReleaseWorkflowAPIError.httpStatus(503) }
            switch url.path {
            case "/v1/apps/app1": object = ["data": ["id": "app1", "attributes": ["bundleId": "org.example.App", "name": "App"]]]
            case "/v1/apps/app1/appStoreVersions":
                var versions: [[String: Any]] = [["id": "version1", "attributes": ["versionString": "1.2", "platform": "IOS", "appStoreState": submitted ? "WAITING_FOR_REVIEW" : (addedVersion || existingSubmission ? "READY_FOR_REVIEW" : "PREPARE_FOR_SUBMISSION"), "releaseType": "MANUAL"]]]
                if let platformlessDraft {
                    versions.append(["type": "appStoreVersions", "id": "previous-version",
                                     "attributes": ["platform": "IOS", "versionString": "1.1", "appVersionState": platformlessDraft.versionState,
                                                    "appStoreState": platformlessDraft.versionState == "READY_FOR_DISTRIBUTION" ? "READY_FOR_SALE" : platformlessDraft.versionState]])
                }
                object = ["data": versions]
            case "/v1/appStoreVersions/version1/build": object = ["data": ["id": attachedBuildID]]
            case "/v1/appStoreVersions/version1/appStoreVersionLocalizations":
                object = ["data": [["id": "loc1", "attributes": ["locale": "de-DE", "description": changedText ? "New" : "Original",
                    "whatsNew": "Die Trainingssteuerung ist jetzt beim Training erreichbar."]]]]
                if foreignPage { object["links"] = ["next": "https://foreign.invalid/v1/appStoreVersions/version1/appStoreVersionLocalizations?limit=200"] }
            case "/v1/appStoreVersionLocalizations/loc1/appScreenshotSets":
                object = ["data": [["id": "set1", "attributes": ["screenshotDisplayType": "APP_IPHONE_67"]]]]
            case "/v1/appScreenshotSets/set1/appScreenshots":
                let shots = [["id": "shot1", "attributes": ["sourceFileChecksum": "a"]], ["id": "shot2", "attributes": ["sourceFileChecksum": "b"]]] as [[String: Any]]
                object = ["data": reversedScreenshots ? Array(shots.reversed()) : shots]
            case "/v1/appStoreVersionLocalizations/loc1/placements":
                let asset = addedVersion && changeSearchAfterItem ? SearchMediaAsset(mediaType: .image, assetId: "other") : searchAsset
                object = ["data": asset.map { [searchMediaTestRow($0)] } ?? []]
            case "/v1/appStoreVersionLocalizations/loc1/appPreviewSets": object = ["data": []]
            case "/v1/apps/app1/appInfos": object = ["data": (0..<appInfoCount).map { ["id": "info\($0)", "type": "appInfos",
                "attributes": ["state": addedVersion || existingSubmission ? "READY_FOR_REVIEW" : initialInfoState]] as [String: Any] }]
            case "/v1/appStoreVersions/version1/appStoreReviewDetail": object = [:]; code = 404
            case "/v1/reviewSubmissions":
                #expect(url.queryItems?.contains(URLQueryItem(name: "filter[app]", value: "app1")) == true)
                if createdDraft && interruptAfterCreatingDraft {
                    interruptAfterCreatingDraft = false
                    throw URLError(.timedOut)
                }
                let includes = url.queryItems?.first { $0.name == "include" }?.value?.split(separator: ",") ?? []
                #expect(includes == ["app"])
                let includeVersion = includes.contains("appStoreVersionForReview")
                var list: [[String: Any]] = []
                if let platformlessDraft {
                    list = ["old-draft-a", "old-draft-b"].map { platformlessDraft.submission(id: $0, includeVersion: includeVersion) }
                }
                if let mediaState {
                    for id in secondMediaReview ? ["media1", "media2"] : ["media1"] {
                        list.append(mediaSubmission(id: id, state: mediaState))
                    }
                }
                if let retiredReview { list.append(retiredReview) }
                if existingSubmission || createdDraft {
                    var relationships = ["app": ["data": ["id": "app1", "type": "apps"]]]
                    if includeVersion {
                        // Apple also returns the public version here for a new, empty draft.
                        relationships["appStoreVersionForReview"] = ["data": ["id": addedVersion ? "version1" : "previous-version", "type": "appStoreVersions"]]
                    }
                    list.append(["id": existingSubmission ? "existing-submission" : "submission1",
                        "attributes": ["platform": "IOS", "state": submitted ? "WAITING_FOR_REVIEW" : "READY_FOR_REVIEW"],
                        "relationships": relationships])
                }
                if completedHistory {
                    list.append(["id": "old-withdrawn", "attributes": ["platform": "IOS", "state": "COMPLETE", "submittedDate": "2026-11-11T20:16:05Z"],
                        "relationships": ["app": ["data": ["id": "app1", "type": "apps"]]]])
                }
                object = ["data": list]
            case "/v1/reviewSubmissions/media1/items", "/v1/reviewSubmissions/media2/items":
                let fields = url.queryItems?.first(where: { $0.name == "include" })?.value?.split(separator: ",") ?? []
                if mediaState == "WAITING_FOR_REVIEW" || mediaState == "IN_REVIEW" {
                    #expect(Set(fields).isSuperset(of: ["appStoreVersion", "appAssetLibraryVideo", "appAssetLibraryImage"]))
                }
                let video = mediaItem("v1")
                let second = mixedReview ? mediaItem("v2", version: "version1") : mediaItem("v2")
                object = ["data": [video, second]]
            case "/v1/reviewSubmissions/retired-review": object = ["data": try #require(retiredReview)]
            case "/v1/reviewSubmissions/retired-review/items": object = ["data": retiredItems]
            case "/v1/reviewSubmissions/old-draft-a", "/v1/reviewSubmissions/old-draft-b":
                let includes = url.queryItems?.first { $0.name == "include" }?.value?.split(separator: ",") ?? []
                #expect(Set(includes) == ["app", "appStoreVersionForReview"])
                let draft = try #require(platformlessDraft)
                let id = try #require(url.path.split(separator: "/").last)
                object = ["data": draft.submission(id: String(id), includeVersion: includes.contains("appStoreVersionForReview"), detail: true)]
            case "/v1/reviewSubmissions/old-draft-a/items", "/v1/reviewSubmissions/old-draft-b/items":
                let items: [[String: Any]] = platformlessDraft?.containsItem == true
                    ? [["type": "reviewSubmissionItems", "id": "unexpected", "relationships": ["appEvent": ["data": ["type": "appEvents", "id": "event1"]]]]]
                    : []
                object = ["data": items]
            case "/v1/reviewSubmissions/existing-submission/items", "/v1/reviewSubmissions/submission1/items", "/v1/reviewSubmissions/old-withdrawn/items":
                var items: [[String: Any]] = existingSubmission || addedVersion || url.path.contains("old-withdrawn") ? [["id": "item1", "attributes": ["state": submitted ? "WAITING_FOR_REVIEW" : "READY_FOR_REVIEW"], "relationships": ["appStoreVersion": ["data": ["id": "version1", "type": "appStoreVersions"]]]]] : []
                if unknownOtherRelationship && !items.isEmpty {
                    var relationships = items[0]["relationships"] as? [String: Any] ?? [:]
                    relationships["appEvent"] = ["links": ["related": "/v1/appEvents/unknown"]]
                    items[0]["relationships"] = relationships
                }
                if otherItem { items.append(["id": "unrelated-item", "relationships": ["appEvent": ["data": ["id": "event1", "type": "appEvents"]]]]) }
                object = ["data": items]
            default:
                if url.path.hasPrefix("/v1/appInfos/info"), url.path.hasSuffix("/appInfoLocalizations") { object = ["data": []] }
                else if url.path.hasPrefix("/v1/appInfos/info"), url.path.hasSuffix("/ageRatingDeclaration") {
                    if let ageRating {
                        object = ["data": ["id": "age1", "type": "ageRatingDeclarations", "attributes": ageRating] as [String: Any]]
                    } else {
                        object = ["data": NSNull()]
                    }
                }
                else { throw ReleaseWorkflowAPIError.invalidResponse }
            }
        }
        return ASCDaemonClient.HTTPResponse(statusCode: code, headers: [:], contentType: "application/json",
            body: try JSONSerialization.data(withJSONObject: object))
    }
}

private func fixtureAdapter(_ fixture: WorkflowSnapshotFixture, recovery: SearchMediaRecovery? = nil) -> ReleaseWorkflowASCAdapter {
    ReleaseWorkflowASCAdapter(accountKey: "issuer:key", searchRecovery: recovery, transport: { try await fixture.response($0, $1, $2, $3) },
        cli: { _ in throw ReleaseWorkflowAPIError.validationUnavailable }, loadBuild: { id in
            #expect(id == "build1")
            var build = ASCBuild(id: "build1", attributes: .init(version: "12", uploadedDate: nil,
                processingState: "VALID", expirationDate: nil, expired: false, minOsVersion: nil, iconAssetToken: nil))
            build.relationships = .init(app: .init(data: .init(id: "app1")), preReleaseVersion: .init(data: .init(id: "pre1")))
            build.preReleaseVersion = .init(id: "pre1", attributes: .init(version: "1.2", platform: "IOS"))
            return build
        }, readinessReport: { target in
            let report: [String: Any] = ["appId": target.appID, "versionId": target.versionID, "platform": target.platform,
                "checks": [], "summary": ["blocking": 0, "warnings": 0],
                "deep": ["checks": [], "summary": ["blocked": 0, "unverified": 0]]]
            let passed = ReleaseWebEvidence.Check(status: "passed", reason: "fixture_verified")
            return ReleaseReadinessPayload(report: try JSONSerialization.data(withJSONObject: report),
                web: .init(appId: target.appID, bundleId: target.bundleID, bindingVerified: true, bindingReason: "fixture_verified",
                           appleId: "fixture@example.invalid", providerId: "provider", developerTeamId: "team",
                           programLicense: passed, businessFree: passed, businessPaid: passed,
                           chinaGeneratedContent: passed, chinaSecurityAssessment: passed), exitCode: 0)
        })
}

@Test func releaseWorkflowAdapterProtectsTextsAndOrderedScreenshotsWithoutMutations() async throws {
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
    let adapter = fixtureAdapter(fixture)
    let before = try await adapter.snapshot(target)
    #expect(before.attachedBuildID == "build1")
    #expect(before.versionString == "1.2")
    #expect(before.buildNumber == "12")
    await fixture.configure(reversed: true)
    let reordered = try await adapter.snapshot(target)
    #expect(reordered.contentDigest != before.contentDigest)
    await fixture.configure(changedText: true)
    let edited = try await adapter.snapshot(target)
    #expect(edited.contentDigest != before.contentDigest)
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowAdapterRejectsForeignPaginationAndExistingSubmission() async throws {
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
    let adapter = fixtureAdapter(fixture)
    await fixture.configure(foreignPage: true)
    await #expect(throws: ReleaseWorkflowAPIError.self) { try await adapter.snapshot(target) }
    await fixture.configure(existing: true)
    let snapshot = try await adapter.snapshot(target)
    #expect(snapshot.submissionID == "existing-submission")
    #expect(snapshot.hasSubmissionConflict)
    await #expect(throws: ReleaseWorkflowError.self) { try await adapter.submit(target, expectedContentDigest: snapshot.contentDigest) }
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowAdapterRetiresOnlyTheRecordedEmptyDraftAndSendsToADifferentReview() async throws {
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    var target = workflowTarget(workflowDirectory())
    await fixture.configureRetiredReview()
    #expect(try await adapter.snapshot(target).hasSubmissionConflict)
    target.retiredSubmissionItems["retired-review"] = "old-item"
    #expect(try await adapter.submissionRetired("retired-review", previousItemID: "old-item", target: target))
    let ready = try await adapter.snapshot(target)
    #expect(!ready.hasSubmissionConflict && ready.submissionID == nil)
    await fixture.configureRetiredReview(occupied: true)
    #expect(try await !adapter.submissionRetired("retired-review", previousItemID: "old-item", target: target))
    await #expect(throws: ReleaseWorkflowError.self) { try await adapter.snapshot(target) }
    await fixture.configureRetiredReview(dated: true)
    await #expect(throws: ReleaseWorkflowError.self) { try await adapter.snapshot(target) }
    await fixture.configureRetiredReview()
    await fixture.configure(existing: true)
    await #expect(throws: ReleaseWorkflowError.self) { try await adapter.submit(target, expectedContentDigest: ready.contentDigest) }
    #expect(await fixture.writes.isEmpty)
    await fixture.configure()
    #expect(try await adapter.submit(target, expectedContentDigest: ready.contentDigest) == "submission1")
    let writes = await fixture.writes
    #expect(writes.map(\.path) == ["/v1/reviewSubmissions", "/v1/reviewSubmissionItems", "/v1/reviewSubmissions/submission1"])
    let itemBody = try #require(writes[1].body)
    #expect(!String(decoding: itemBody, as: UTF8.self).contains("retired-review"))
    let alias = WorkflowSnapshotFixture()
    await alias.configureRetiredReview(reuse: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await fixtureAdapter(alias).submit(target, expectedContentDigest: ready.contentDigest)
    }
    #expect(await alias.writes.map(\.path) == ["/v1/reviewSubmissions"])
}

@Test func releaseWorkflowAdapterSubmitUsesExactVersionAppAndPlatform() async throws {
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
    let adapter = fixtureAdapter(fixture)
    let snapshot = try await adapter.snapshot(target)
    #expect(try await adapter.submit(target, expectedContentDigest: snapshot.contentDigest) == "submission1")
    let writes = await fixture.writes
    #expect(writes.map(\.method) == ["POST", "POST", "PATCH"])
    let createBody = try #require(writes.first?.body)
    let create = try #require(JSONSerialization.jsonObject(with: createBody) as? [String: Any])
    let data = try #require(create["data"] as? [String: Any])
    #expect((data["attributes"] as? [String: String])?["platform"] == "IOS")
    let app = ((data["relationships"] as? [String: [String: Any]])?["app"]?["data"] as? [String: String])
    #expect(app?["id"] == "app1")
    let itemBody = try #require(writes[1].body)
    let item = try #require(JSONSerialization.jsonObject(with: itemBody) as? [String: Any])
    let itemData = try #require(item["data"] as? [String: Any])
    let version = ((itemData["relationships"] as? [String: [String: Any]])?["appStoreVersion"]?["data"] as? [String: String])
    #expect(version?["id"] == "version1")
}

@Test func releaseWorkflowSearchMediaMatchesPlanAndBindsEachSelection() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(root)
    let adapter = fixtureAdapter(fixture), account = target.accountKey
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let intended = SearchMediaExpectation(locale: "de-DE", mediaType: .video, assetId: "film")
    let image = SearchMediaAsset(mediaType: .image, assetId: "photo")
    for value in [nil, image, SearchMediaAsset(mediaType: .video, assetId: "other")] {
        await fixture.configureSearch(value)
        await #expect(throws: SearchMediaError.self) {
            try await service.prepare(target: target, mode: .manual, expectedSearchMedia: [intended])
        }
    }
    #expect(try await service.activeOperation(target: target) == nil)
    await fixture.configureSearch(.init(mediaType: .video, assetId: "film"))
    let plan = try await service.prepare(target: target, mode: .manual, expectedSearchMedia: [intended])
    #expect(plan.searchMedia?.first?.asset?.assetId == "film")
    let validated = try await service.validate(operationID: plan.operationID, accountKey: account)
    try #require(validated.validation?.ready == true)
    await fixture.configureSearch(image)
    let changed = try await adapter.snapshot(target)
    #expect(changed.contentDigest != plan.contentDigest)
    await #expect(throws: SearchMediaError.self) {
        try await service.submit(operationID: plan.operationID, accountKey: account, confirmationDigest: plan.confirmationDigest)
    }
    let invalidated = try await service.loadRecord(operationID: plan.operationID)
    #expect(invalidated.state == .needsPreparation && invalidated.nextAction == "inspectSearchMedia")
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowSearchMediaChangeInFinalReadPreventsSubmitPatch() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(root)
    await fixture.configureSearch(.init(mediaType: .video, assetId: "film"), changeAfterItem: true)
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let plan = try await service.prepare(target: target, mode: .manual)
    _ = try await service.validate(operationID: plan.operationID, accountKey: target.accountKey)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: plan.operationID, accountKey: target.accountKey,
                                 confirmationDigest: plan.confirmationDigest)
    }
    #expect(await fixture.writes.map(\.path) == ["/v1/reviewSubmissions", "/v1/reviewSubmissionItems"])
    #expect(try await service.loadRecord(operationID: plan.operationID).state == .submissionPending)
}

@Test func releaseWorkflowSearchMediaInterruptedChangeBlocksEmptySlotAfterRestart() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(root)
    let scope = SearchMediaScope(accountKey: target.accountKey, appId: target.appID, bundleId: target.bundleID,
                                 platform: target.platform, versionId: target.versionID)
    let recovery = SearchMediaRecovery(directory: root.appendingPathComponent("media"))
    let old = SearchMediaSlot(locale: "de-DE", localizationId: "loc1", placementId: "placement",
                              asset: SearchMediaAsset(mediaType: .image, assetId: "photo"), state: "ACTIVE")
    try recovery.save(scope, old: old, requested: .init(mediaType: .video, assetId: "film"))
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture, recovery: recovery))
    await #expect(throws: SearchMediaError.self) { try await service.prepare(target: target, mode: .manual) }
    #expect(await fixture.writes.isEmpty)
}

private func mediaSubmission(id: String = "media1", state: String = "WAITING_FOR_REVIEW") -> [String: Any] {
    ["type": "reviewSubmissions", "id": id, "attributes": ["platform": "IOS", "state": state,
        "submittedDate": "2026-03-17T20:33:37.782Z"],
     "relationships": ["app": ["data": ["type": "apps", "id": "app1"]]]]
}

private func mediaItem(_ id: String, image: Bool = false, version: String? = nil,
                       extra: [String: Any] = [:]) -> [String: Any] {
    let name = image ? "appAssetLibraryImage" : "appAssetLibraryVideo"
    let versionLink: Any = version.map { ["type": "appStoreVersions", "id": $0] as Any } ?? NSNull()
    var links: [String: Any] = ["appStoreVersion": ["data": versionLink],
        "appAssetLibraryImage": ["data": NSNull()], "appAssetLibraryVideo": ["data": NSNull()]]
    links[name] = ["data": ["id": id, "type": name + "s"]]
    return ["type": "reviewSubmissionItems", "id": "item-" + id, "attributes": ["state": "READY_FOR_REVIEW"],
            "relationships": links.merging(extra) { _, rhs in rhs }]
}

@Test(arguments: ["WAITING_FOR_REVIEW", "IN_REVIEW"])
func releaseWorkflowSubmitsOnlyAppAlongsideStandaloneVideos(state: String) async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(root)
    let adapter = fixtureAdapter(fixture)
    await fixture.configureMedia(state: state)
    let snapshot = try await adapter.snapshot(target)
    #expect(!snapshot.hasSubmissionConflict && snapshot.submissionID == nil)
    #expect(!snapshot.currentlySubmitted && !snapshot.canResumeSubmission)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let plan = try await service.prepare(target: target, mode: .manual)
    let validated = try await service.validate(operationID: plan.operationID, accountKey: target.accountKey)
    try #require(validated.validation?.ready == true)
    let sent = try await service.submit(operationID: plan.operationID, accountKey: target.accountKey,
                                        confirmationDigest: plan.confirmationDigest)
    #expect(sent.state == .submitted && sent.submissionID == "submission1" && sent.submissionItemID == "item1")
    let checked = try await service.status(operationID: plan.operationID, accountKey: target.accountKey)
    #expect(checked.submissionID == "submission1" && checked.submissionState == "WAITING_FOR_REVIEW")
    let writes = await fixture.writes
    #expect(writes.map(\.path) == ["/v1/reviewSubmissions", "/v1/reviewSubmissionItems", "/v1/reviewSubmissions/submission1"])
    #expect(writes.allSatisfy { !String(decoding: $0.body ?? Data(), as: UTF8.self).contains("media1") })
}

@Test func releaseWorkflowOnlyExemptsProvenAssets() {
    let target = workflowTarget(workflowDirectory())
    func qualifies(_ items: [[String: Any]], _ review: [String: Any] = mediaSubmission()) -> Bool {
        ReleaseSubmissionContents.isStandaloneMediaReview(review, items: items, target: target)
    }
    let image = mediaItem("picture", image: true)
    #expect(qualifies([image, mediaItem("video")]))
    #expect(!qualifies([]))
    #expect(!qualifies([image, image]))
    var duplicate = mediaItem("video")
    duplicate["id"] = image["id"]
    #expect(!qualifies([image, duplicate]))
    duplicate["id"] = "another"
    duplicate["relationships"] = image["relationships"]
    #expect(!qualifies([image, duplicate]))
    #expect(!qualifies([image, mediaItem("video", version: "version1")]))
    #expect(!qualifies([image, mediaItem("video", version: "other")]))
    for extra: [String: Any] in [
        ["appEvent": ["data": ["type": "appEvents", "id": "foreign"]]],
        ["inAppPurchaseVersion": ["data": ["type": "inAppPurchaseVersions", "id": "purchase"]]],
        ["appAssetLibraryImage": ["data": ["type": "appAssetLibraryImages", "id": "also"]]],
        ["reviewSubmission": ["data": ["type": "reviewSubmissions", "id": "another"]]],
        ["appAssetLibraryVideo": ["data": ["type": "apps", "id": "wrong"]]],
        ["appAssetLibraryVideo": ["data": NSNull()]],
        ["appStoreVersion": ["links": ["related": "unexpanded"]]]
    ] {
        #expect(!qualifies([mediaItem("video", extra: extra)]))
    }
    var incomplete = mediaSubmission()
    incomplete["attributes"] = ["platform": "IOS", "state": "IN_REVIEW"]
    #expect(!qualifies([image], incomplete))
    incomplete = mediaSubmission()
    incomplete["relationships"] = ["app": ["data": ["type": "apps", "id": "other"]]]
    #expect(!qualifies([image], incomplete))
}

@Test func releaseWorkflowBlocksAmbiguousOrCompetingReviewsBeforeWrites() async throws {
    for (state, mixed, second, draft) in [
        ("READY_FOR_REVIEW", false, false, false),
        ("UNRESOLVED_ISSUES", false, false, false),
        ("WAITING_FOR_REVIEW", true, false, false),
        ("WAITING_FOR_REVIEW", false, true, false),
        ("WAITING_FOR_REVIEW", false, false, true)
    ] {
        let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
        let fixture = WorkflowSnapshotFixture()
        if draft { await fixture.configure(existing: true) }
        await fixture.configureMedia(state: state, second: second, mixed: mixed)
        let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
        do {
            _ = try await service.prepare(target: workflowTarget(root), mode: .manual)
            Issue.record("Unexpectedly allowed \(state)")
        } catch ReleaseWorkflowError.reviewConflict {}
        #expect(await fixture.writes.isEmpty)
    }
}

@Test func releaseWorkflowLateConflictBeforeCreateRequiresValidationWithoutUnknownWrite() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let plan = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: plan.operationID, accountKey: plan.target.accountKey)
    await api.encounterReview(at: .checkingExisting)
    do {
        _ = try await service.submit(operationID: plan.operationID, accountKey: plan.target.accountKey,
                                     confirmationDigest: plan.confirmationDigest)
        Issue.record("Expected a competing review")
    } catch ReleaseWorkflowError.reviewConflict {}
    let record = try await service.loadRecord(operationID: plan.operationID)
    #expect(record.state == .prepared && record.validation == nil && record.lastErrorCode == "review_conflict")
    #expect(record.submissionProgress == nil && record.submissionID == nil)
    #expect(await api.submissions == 0)
}

@Test func releaseWorkflowReviewConflictAfterCreateIntentStaysPending() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let plan = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: plan.operationID, accountKey: plan.target.accountKey)
    await api.encounterReview(at: .creatingSubmission)
    do {
        _ = try await service.submit(operationID: plan.operationID, accountKey: plan.target.accountKey,
                                     confirmationDigest: plan.confirmationDigest)
        Issue.record("Expected an unconfirmed submission")
    } catch let ReleaseWorkflowError.submissionFailed(diagnostic) {
        #expect(diagnostic.category == "review_conflict")
    }
    let restarted = ReleaseWorkflowService(directory: root, api: api)
    let record = try await restarted.loadRecord(operationID: plan.operationID)
    #expect(record.state == .submissionPending && record.lastErrorCode == "submission_outcome_unknown")
    #expect(record.submissionProgress?.phase == .creatingSubmission)
    do {
        _ = try await restarted.prepare(target: workflowTarget(root), mode: .manual)
        Issue.record("Unexpectedly replaced an unconfirmed operation")
    } catch ReleaseWorkflowError.uncertainOutcome {}
}

@Test(arguments: ["de", "en"])
func releaseWorkflowReviewConflictExplainsWhereToCheck(language: String) {
    L10n.$overrideLanguage.withValue(language) {
        let message = ReleaseWorkflowError.reviewConflict.localizedDescription
        #expect(message.contains(language == "de" ? "App-Prüfung" : "App Review"))
        #expect(message.contains("App Store Connect"))
        #expect(message != ReleaseWorkflowError.uncertainOutcome.localizedDescription)
    }
}

@Test func releaseWorkflowAdapterSubmitsWithTwoEmptyPlatformlessDraftsOfPublishedVersion() async throws {
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
    await fixture.configurePlatformlessDraft(.init())
    let adapter = fixtureAdapter(fixture)
    let before = try await adapter.snapshot(target)
    #expect(!before.hasSubmissionConflict)
    #expect(before.submissionID == nil)
    #expect(try await adapter.submit(target, expectedContentDigest: before.contentDigest) == "submission1")
    let after = try await adapter.snapshot(target)
    #expect(after.submissionID == "submission1")
    #expect(after.submissionState == "WAITING_FOR_REVIEW")
    #expect(await fixture.writes.map(\.path) == ["/v1/reviewSubmissions", "/v1/reviewSubmissionItems", "/v1/reviewSubmissions/submission1"])
}

@Test func releaseWorkflowAdapterBlocksUnverifiedPlatformlessDraftsBeforeWrites() async throws {
    let cases: [WorkflowSnapshotFixture.PlatformlessDraft] = [
        .init(versionID: nil), .init(versionID: "version1"), .init(versionID: "unknown-version"),
        .init(versionState: "PREPARE_FOR_SUBMISSION"), .init(state: "WAITING_FOR_REVIEW"),
        .init(submittedDate: "2026-11-01T12:00:00Z"), .init(containsItem: true),
        .init(omitPlatform: true), .init(versionType: "appEvents"), .init(detailID: "swapped-id"),
        .init(detailPlatform: "IOS"), .init(detailAppID: "other-app")
    ]
    for draft in cases {
        let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
        let adapter = fixtureAdapter(fixture)
        let before = try await adapter.snapshot(target)
        await fixture.configurePlatformlessDraft(draft)
        await #expect(throws: ReleaseWorkflowAPIError.self) {
            try await adapter.submit(target, expectedContentDigest: before.contentDigest)
        }
        #expect(await fixture.writes.isEmpty)
    }
}

@Test(arguments: [false, true])
func releaseWorkflowResumesItsEmptyDraftAlongsidePlatformlessPublishedDrafts(withMedia: Bool) async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture()
    if withMedia { await fixture.configureMedia() }
    await fixture.configurePlatformlessDraft(.init())
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    let validated = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    try #require(validated.validation?.ready == true)
    await fixture.interruptNextDraft()
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                 confirmationDigest: record.confirmationDigest)
    }

    let restarted = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let status = try await restarted.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.submissionProgress?.phase == .submissionCreated)
    #expect(status.resumableSubmissionID == "submission1")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.withStoreEdit(account: record.target.accountKey, app: record.target.appID,
                                          platform: record.target.platform, appWide: false, operationID: record.operationID) {
            Issue.record("Media changed after Apple draft creation")
        }
    }
    let appWide = try await restarted.withStoreEdit(account: record.target.accountKey, app: record.target.appID,
                                                    platform: record.target.platform, appWide: true,
                                                    operationID: record.operationID) { "ok" }
    #expect(appWide == "ok")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                   confirmationDigest: record.confirmationDigest, resumeSubmissionID: "old-draft-a")
    }
    #expect(await fixture.writes.map(\.path) == ["/v1/reviewSubmissions"])
    let done = try await restarted.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                          confirmationDigest: record.confirmationDigest, resumeSubmissionID: "submission1")
    #expect(done.state == .submitted && done.submissionID == "submission1" && done.submissionItemID == "item1")
    #expect(done.submissionState == "WAITING_FOR_REVIEW")
    let writes = await fixture.writes
    #expect(writes.map(\.path) == ["/v1/reviewSubmissions", "/v1/reviewSubmissionItems", "/v1/reviewSubmissions/submission1"])
    let item = try #require(writes.first { $0.path == "/v1/reviewSubmissionItems" }?.body)
    let payload = try #require(JSONSerialization.jsonObject(with: item) as? [String: Any])
    let data = try #require(payload["data"] as? [String: Any])
    let links = try #require(data["relationships"] as? [String: [String: [String: String]]])
    #expect(links == ["reviewSubmission": ["data": ["type": "reviewSubmissions", "id": "submission1"]],
                      "appStoreVersion": ["data": ["type": "appStoreVersions", "id": "version1"]]])
}

@Test func releaseWorkflowAdapterDoesNotConfirmIfContentChangesAfterSubmissionItem() async throws {
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
    let adapter = fixtureAdapter(fixture)
    let snapshot = try await adapter.snapshot(target)
    await fixture.configure(editAfterItem: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await adapter.submit(target, expectedContentDigest: snapshot.contentDigest)
    }
    #expect(await fixture.writes.map(\.method) == ["POST", "POST"])
}

@Test func releaseWorkflowCanReprepareChangedContentAfterKnownReleaseModeEffect() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .automaticAfterApproval)
    _ = try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    await api.configure(modeFails: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    }
    await api.configure(value: workflowSnapshot(content: "edited", mode: "AFTER_APPROVAL"))
    let status = try await service.status(operationID: record.operationID, accountKey: "issuer:key")
    #expect(status.state == .needsPreparation)
    let new = try await service.prepare(target: workflowTarget(root), mode: .automaticAfterApproval)
    #expect(new.operationID != record.operationID)
    #expect(await api.modeWrites == 1)
    #expect(await api.submissions == 0)
}

@Test func releaseWorkflowRejectsTamperedRecordEvenWithOldConfirmationValue() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    let path = root.appendingPathComponent("\(record.operationID).json")
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
    var target = try #require(json["target"] as? [String: Any])
    target["appId"] = "otherApp"; json["target"] = target
    try JSONSerialization.data(withJSONObject: json).write(to: path)
    await #expect(throws: ReleaseWorkflowError.self) { try await service.loadRecord(operationID: record.operationID) }
    #expect(await api.submissions == 0)
}

@Test func releaseWorkflowExplicitUIAttachmentIsJournaledAndReadOnlyRecovered() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let target = workflowTarget(root)
    await api.configure(value: workflowSnapshot(attached: nil))
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.prepareAfterAttachingBuild(target: target, mode: .manual) {
            // Simulate an applied PATCH followed by a lost response.
            await api.configure(value: workflowSnapshot())
            throw ReleaseWorkflowAPIError.httpStatus(503)
        }
    }
    let pending = try #require(await service.activeOperation(target: target))
    #expect(pending.state == .attachmentPending)
    await #expect(throws: ReleaseWorkflowError.self) { try await service.prepare(target: target, mode: .manual) }
    let status = try await service.status(operationID: pending.operationID, accountKey: "issuer:key")
    #expect(status.state == .prepared)
    #expect(await api.submissions == 0)
}

@Test func releaseWorkflowDoesNotReconcileAnotherAttachedBuildAsSubmitted() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let api = WorkflowMockAPI(), service = ReleaseWorkflowService(directory: root, api: api)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: "issuer:key")
    await api.configure(submitFails: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: "issuer:key", confirmationDigest: record.confirmationDigest)
    }
    await api.configure(value: workflowSnapshot(attached: "another-build", state: "WAITING_FOR_REVIEW"))
    await #expect(throws: ReleaseWorkflowError.self) { try await service.status(operationID: record.operationID, accountKey: "issuer:key") }
    let saved = try await service.loadRecord(operationID: record.operationID)
    #expect(saved.state == .submissionPending)
    #expect(await api.submissions == 1)
}

@Test func releaseWorkflowAdapterRejectsMixedDataAndErrorsEvenForHTTP200() async throws {
    let fixture = WorkflowSnapshotFixture()
    let base = fixtureAdapter(fixture)
    let adapter = ReleaseWorkflowASCAdapter(accountKey: "issuer:key", transport: { method, path, headers, body in
        let response = try await fixture.response(method, path, headers, body)
        if URLComponents(string: path)?.path == "/v1/reviewSubmissions" {
            var object = try #require(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
            object["errors"] = [["code": "PARTIAL_RESULT", "detail": "Collection is incomplete"]]
            return ASCDaemonClient.HTTPResponse(statusCode: 200, headers: [:], contentType: "application/json",
                body: try JSONSerialization.data(withJSONObject: object))
        }
        return response
    }, cli: { _ in throw ReleaseWorkflowAPIError.validationUnavailable }, loadBuild: { _ in
        throw ReleaseWorkflowAPIError.invalidResponse
    })
    let target = workflowTarget(workflowDirectory())
    let snapshot = try await base.snapshot(target)
    await #expect(throws: ReleaseWorkflowAPIError.self) {
        try await adapter.submit(target, expectedContentDigest: snapshot.contentDigest)
    }
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowNewSubmissionAcceptsReadyForReviewAndKeepsEachBoundary() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    let result = try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                          confirmationDigest: record.confirmationDigest)
    #expect(result.state == .submitted)
    #expect(result.submissionProgress?.phase == .acknowledged)
    #expect(result.submissionID == "submission1")
    #expect(await fixture.writes.map(\.method) == ["POST", "POST", "PATCH"])
}

@Test func releaseWorkflowCurrentDraftWinsOverDatedWithdrawnHistory() async throws {
    let fixture = WorkflowSnapshotFixture(), target = workflowTarget(workflowDirectory())
    await fixture.configure(existing: true)
    await fixture.configureSubmission(history: true)
    let snapshot = try await fixtureAdapter(fixture).snapshot(target)
    #expect(snapshot.submissionID == "existing-submission")
    #expect(snapshot.submissionState == "READY_FOR_REVIEW")
    #expect(snapshot.canResumeSubmission)
    #expect(await fixture.writes.isEmpty)
}

/// Emulate a pre-phase-journaling operation interrupted after item creation.
private func legacyPending(_ record: ReleaseWorkflowRecord, root: URL, legacyDigest: String? = nil) throws {
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    object["state"] = "submissionPending"
    object["submissionId"] = "old-withdrawn"
    object["lastErrorCode"] = "submission_outcome_unknown"
    object.removeValue(forKey: "submissionProgress")
    if let legacyDigest {
        struct LegacyConfirmation: Encodable {
            let target: ReleaseWorkflowTarget
            let mode: ReleaseWorkflowMode
            let operationID: String
            let versionString: String
            let buildNumber: String
            let contentDigest: String
        }
        object["contentDigest"] = legacyDigest
        object.removeValue(forKey: "contentFingerprintVersion")
        object["confirmationDigest"] = try ReleaseWorkflowService.digest(LegacyConfirmation(target: record.target, mode: record.mode,
            operationID: record.operationID, versionString: record.versionString, buildNumber: record.buildNumber, contentDigest: legacyDigest))
    }
    try JSONSerialization.data(withJSONObject: object).write(to: root.appendingPathComponent("\(record.operationID).json"))
}

@Test func releaseWorkflowFingerprintMigrationProvesOnlyAppInfoStateChanged() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture), target = workflowTarget(root)
    await fixture.configureInfo()
    let before = try await adapter.snapshot(target)
    let oldDigest = try #require(before.legacyContentDigests.first)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: target, mode: .manual)
    try legacyPending(record, root: root, legacyDigest: oldDigest)
    await fixture.configure(existing: true)
    let after = try await adapter.snapshot(target)
    #expect(before.contentDigest == after.contentDigest)
    #expect(after.matchesContentDigest(oldDigest, fingerprintVersion: nil))
    let status = try await service.status(operationID: record.operationID, accountKey: target.accountKey)
    #expect(status.resumableSubmissionID == "existing-submission")
    #expect(status.requiresLegacyRecoveryConfirmation == true)
    #expect(status.contentDigest == oldDigest)
    #expect(status.contentFingerprintVersion == nil)
    await fixture.configure(changedText: true, existing: true)
    let changed = try await adapter.snapshot(target)
    #expect(!changed.matchesContentDigest(oldDigest, fingerprintVersion: nil))
    let invalid = try await service.status(operationID: record.operationID, accountKey: target.accountKey)
    #expect(invalid.resumableSubmissionID == nil)
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowFingerprintCompatibilityHasFiniteBound() async throws {
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture), target = workflowTarget(workflowDirectory())
    await fixture.configureInfo(count: 4)
    let before = try await adapter.snapshot(target)
    let oldDigest = try #require(before.legacyContentDigests.first)
    await fixture.configure(existing: true)
    let after = try await adapter.snapshot(target)
    #expect(before.contentDigest == after.contentDigest)
    #expect(after.legacyContentDigests.count == 1)
    #expect(!after.matchesContentDigest(oldDigest, fingerprintVersion: nil))
}

@Test func releaseWorkflowRecordedDraftCannotBeReplacedByAnotherMatchingDraft() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    await fixture.configure(editAfterItem: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                 confirmationDigest: record.confirmationDigest)
    }
    await fixture.configure(existing: true)
    let status = try await service.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.submissionID == "submission1")
    #expect(status.submissionItemID == "item1")
    #expect(status.resumableSubmissionID == nil)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
            confirmationDigest: record.confirmationDigest, resumeSubmissionID: "existing-submission")
    }
    #expect(await fixture.writes.count == 2)
}

@Test func releaseWorkflowLegacyDraftRequiresExactExplicitResumeAndPerformsOnlyPatch() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    try legacyPending(record, root: root)
    await fixture.configure(existing: true)
    await fixture.configureSubmission(history: true)
    let status = try await service.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.state == .submissionPending)
    #expect(status.submissionID == "existing-submission")
    #expect(status.resumableSubmissionID == "existing-submission")
    #expect(await fixture.writes.isEmpty)
    for id in [nil, "old-withdrawn", "other-draft", "existing-submission"] as [String?] {
        await #expect(throws: ReleaseWorkflowError.self) {
            try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                     confirmationDigest: record.confirmationDigest, resumeSubmissionID: id)
        }
    }
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    let submitted = try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
        confirmationDigest: record.confirmationDigest, resumeSubmissionID: "existing-submission", confirmLegacyDraftRecovery: true)
    #expect(submitted.state == .submitted)
    #expect(await fixture.writes.map(\.method) == ["PATCH"])
    #expect(await fixture.writes.first?.path == "/v1/reviewSubmissions/existing-submission")
}

/// Persist the version-2 journal left by an older Blitz after Apple created a
/// draft but rejected its version item. Only the full content digest was saved.
private func ageRatingDraftJournal(_ root: URL, fixture: WorkflowSnapshotFixture,
                                   phase: ReleaseSubmissionPhase = .addingVersion,
                                   rejected: Bool = true) async throws -> ReleaseWorkflowRecord {
    await fixture.configureAgeRating(sharedLocation: nil, dating: nil)
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    var record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    #expect(record.contentFingerprintVersion == 2)
    record.state = .submissionPending
    record.submissionID = "submission1"
    record.submissionProgress = .init(phase: phase, submissionID: "submission1")
    record.lastErrorCode = "submission_outcome_unknown"
    record.lastDiagnostic = rejected
        ? .init(phase: phase, category: "apple_request_rejected",
                apple: .init(httpStatus: 409, codes: ["STATE_ERROR.ENTITY_STATE_INVALID"], pointers: []))
        : .init(phase: phase, category: "request_outcome_unknown")
    try JSONEncoder().encode(record).write(to: root.appendingPathComponent("\(record.operationID).json"))
    await fixture.restoreEmptyDraft()
    await fixture.configureAgeRating(sharedLocation: false, dating: false)
    return record
}

@Test func releaseWorkflowCorrectedAgeRatingRequiresNewConfirmationForOriginalDraft() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture()
    let old = try await ageRatingDraftJournal(root, fixture: fixture)
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let id = old.operationID, account = old.target.accountKey
    let status = try await service.status(operationID: id, accountKey: account)
    #expect(status.refreshableSubmissionID == "submission1")
    #expect(status.resumableSubmissionID == nil)
    #expect(status.nextAction == "prepareDraftRefresh")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: id, accountKey: account,
                                 confirmationDigest: old.confirmationDigest, resumeSubmissionID: "submission1")
    }
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.prepareDraftRefresh(operationID: id, accountKey: account,
                                             submissionID: "other", confirmationDigest: old.confirmationDigest)
    }
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.prepareDraftRefresh(operationID: id, accountKey: account,
                                             submissionID: "submission1", confirmationDigest: "stale")
    }
    let refreshed = try await service.prepareDraftRefresh(operationID: id, accountKey: account,
                                                         submissionID: "submission1", confirmationDigest: old.confirmationDigest)
    #expect(refreshed.operationID == id && refreshed.target == old.target && refreshed.mode == old.mode)
    #expect(refreshed.submissionID == "submission1" && refreshed.resumableSubmissionID == "submission1")
    #expect(refreshed.contentDigest != old.contentDigest && refreshed.confirmationDigest != old.confirmationDigest)
    #expect(refreshed.ageRatingCorrection == .init(declarationID: "age1", sharedLocation: false, datingAndRelationships: false))
    #expect(refreshed.validation == nil)

    let restarted = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let recovered = try await restarted.status(operationID: id, accountKey: account)
    #expect(recovered.resumableSubmissionID == "submission1" && recovered.refreshableSubmissionID == nil)
    #expect(recovered.ageRatingCorrection == refreshed.ageRatingCorrection)
    await fixture.configure(changedText: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.validate(operationID: id, accountKey: account)
    }
    let interrupted = try await restarted.loadRecord(operationID: id)
    #expect(interrupted.resumableSubmissionID == nil && interrupted.ageRatingCorrection == nil)
    await fixture.configure()
    let repeatedPreview = try await restarted.prepareDraftRefresh(operationID: id, accountKey: account,
                                                                  submissionID: "submission1", confirmationDigest: old.confirmationDigest)
    #expect(repeatedPreview.confirmationDigest == refreshed.confirmationDigest)
    #expect(repeatedPreview.resumableSubmissionID == "submission1" && repeatedPreview.refreshableSubmissionID == nil)
    #expect(repeatedPreview.ageRatingCorrection == refreshed.ageRatingCorrection)
    #expect(repeatedPreview.nextAction == "validateDraftContinuation" && repeatedPreview.validation == nil)
    let validated = try await restarted.validate(operationID: id, accountKey: account)
    #expect(validated.validation?.ready == true)
    let validatedPreview = try await restarted.prepareDraftRefresh(operationID: id, accountKey: account,
                                                                  submissionID: "submission1", confirmationDigest: old.confirmationDigest)
    #expect(validatedPreview.confirmationDigest == refreshed.confirmationDigest)
    #expect(validatedPreview.nextAction == "confirmDraftContinuation" && validatedPreview.validation?.ready == true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: id, accountKey: account,
                                   confirmationDigest: old.confirmationDigest, resumeSubmissionID: "submission1")
    }
    #expect(await fixture.writes.isEmpty)
    let done = try await restarted.submit(operationID: id, accountKey: account,
                                          confirmationDigest: refreshed.confirmationDigest, resumeSubmissionID: "submission1")
    #expect(done.state == .submitted && done.submissionID == "submission1" && done.submissionItemID == "item1")
    _ = try await restarted.submit(operationID: id, accountKey: account,
                                   confirmationDigest: refreshed.confirmationDigest, resumeSubmissionID: "submission1")
    let writes = await fixture.writes
    #expect(writes.map(\.method) == ["POST", "PATCH"])
    #expect(writes.map(\.path) == ["/v1/reviewSubmissionItems", "/v1/reviewSubmissions/submission1"])
    let firstBody = try #require(writes.first?.body)
    let payload = try #require(JSONSerialization.jsonObject(with: firstBody) as? [String: Any])
    let item = try #require(payload["data"] as? [String: Any])
    let relationships = try #require(item["relationships"] as? [String: [String: [String: String]]])
    #expect(relationships == ["reviewSubmission": ["data": ["type": "reviewSubmissions", "id": "submission1"]],
                              "appStoreVersion": ["data": ["type": "appStoreVersions", "id": old.target.versionID]]])
}

private enum UnsafeAgeRatingRefresh: CaseIterable {
    case halfAnswered, editedDescription, changedBuild, foreignDraft, additionalItem, lostVersionItemReply, finalPatch
}

@Test(arguments: UnsafeAgeRatingRefresh.allCases)
private func releaseWorkflowRejectsUnsafeAgeRatingDraftRefresh(_ scenario: UnsafeAgeRatingRefresh) async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture()
    let old = try await ageRatingDraftJournal(root, fixture: fixture,
        phase: scenario == .finalPatch ? .submitting : .addingVersion, rejected: scenario != .lostVersionItemReply)
    switch scenario {
    case .halfAnswered: await fixture.configureAgeRating(sharedLocation: false, dating: nil)
    case .editedDescription: await fixture.configure(changedText: true)
    case .changedBuild: await fixture.replaceAttachedBuild()
    case .foreignDraft: await fixture.configure(existing: true)
    case .additionalItem: await fixture.configureSubmission(otherItem: true)
    case .lostVersionItemReply, .finalPatch: break
    }
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let status = try await service.status(operationID: old.operationID, accountKey: old.target.accountKey)
    #expect(status.refreshableSubmissionID == nil && status.resumableSubmissionID == nil)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.prepareDraftRefresh(operationID: old.operationID, accountKey: old.target.accountKey,
                                             submissionID: "submission1", confirmationDigest: old.confirmationDigest)
    }
    let saved = try await service.loadRecord(operationID: old.operationID)
    #expect(saved.confirmationDigest == old.confirmationDigest && saved.submissionID == "submission1")
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowAgeRatingDraftRefreshStillRejectsLaterEdits() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture()
    let old = try await ageRatingDraftJournal(root, fixture: fixture)
    let service = ReleaseWorkflowService(directory: root, api: fixtureAdapter(fixture))
    let refreshed = try await service.prepareDraftRefresh(operationID: old.operationID, accountKey: old.target.accountKey,
                                                         submissionID: "submission1", confirmationDigest: old.confirmationDigest)
    await fixture.configureAgeRating(sharedLocation: true, dating: false)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: refreshed.operationID, accountKey: refreshed.target.accountKey,
                                 confirmationDigest: refreshed.confirmationDigest, resumeSubmissionID: "submission1")
    }
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowNeverResumesDraftContainingAdditionalContent() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    try legacyPending(record, root: root)
    await fixture.configure(existing: true)
    await fixture.configureSubmission(otherItem: true)
    let status = try await service.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.resumableSubmissionID == nil)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
            confirmationDigest: record.confirmationDigest, resumeSubmissionID: "existing-submission")
    }
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowPersistsCreatedIDAndSanitizedAppleFailureBeforeRestart() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    await fixture.configureSubmission(rejectAt: "/v1/reviewSubmissionItems")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                 confirmationDigest: record.confirmationDigest)
    }
    let restarted = ReleaseWorkflowService(directory: root, api: adapter)
    let saved = try await restarted.loadRecord(operationID: record.operationID)
    #expect(saved.state == .submissionPending)
    #expect(saved.submissionID == "submission1")
    #expect(saved.submissionProgress?.phase == .addingVersion)
    #expect(saved.lastDiagnostic?.apple?.httpStatus == 409)
    #expect(saved.lastDiagnostic?.apple?.codes == ["ENTITY_ERROR.ATTRIBUTE.INVALID"])
    #expect(saved.lastDiagnostic?.apple?.pointers == ["/data/attributes/submitted"])
    let contents = try String(contentsOf: root.appendingPathComponent("\(record.operationID).json"), encoding: .utf8)
    #expect(!contents.contains("secret-demo-password") && !contents.contains("private-user-value"))
    #expect(await fixture.writes.map(\.method) == ["POST", "POST"])
}

@Test func legacyGreenValidationBeforeItemConflictIsDiscardedWhenLoadingDraft() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let plan = try await service.prepare(target: workflowTarget(root), mode: .manual)
    let account = plan.target.accountKey, id = plan.operationID
    let validated = try await service.validate(operationID: id, accountKey: account)
    await fixture.configureSubmission(rejectAt: "/v1/reviewSubmissionItems")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: id, accountKey: account, confirmationDigest: plan.confirmationDigest)
    }

    // 1.0.88 retained the old green validation and advertised immediate continuation.
    let journal = root.appendingPathComponent("\(id).json")
    var legacy = try await service.loadRecord(operationID: id)
    legacy.validation = validated.validation
    legacy.resumableSubmissionID = legacy.submissionID
    legacy.lastErrorCode = "submission_draft_requires_confirmation"
    legacy.nextAction = "confirmDraftContinuation"
    try JSONEncoder().encode(legacy).write(to: journal)
    let restarted = ReleaseWorkflowService(directory: root, api: adapter)
    let read = try await restarted.loadRecord(operationID: id)
    #expect(read.validation == nil && read.nextAction == "validateDraftContinuation")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: id, accountKey: account, confirmationDigest: plan.confirmationDigest,
                                   resumeSubmissionID: "submission1")
    }
    let status = try await restarted.status(operationID: id, accountKey: account)
    #expect(status.lastDiagnostic?.apple?.httpStatus == 409 && status.lastErrorCode == "submission_item_rejected")
    #expect(status.nextAction == "validateDraftContinuation" && status.resumableSubmissionID == "submission1")
    #expect(await fixture.writes.map(\.method) == ["POST", "POST"])
    _ = try await restarted.validate(operationID: id, accountKey: account)
    // Even if a second preflight is green, a second Apple rejection invalidates it again.
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: id, accountKey: account, confirmationDigest: plan.confirmationDigest,
                                   resumeSubmissionID: "submission1")
    }
    let second = try await restarted.status(operationID: id, accountKey: account)
    #expect(second.validation == nil && second.nextAction == "validateDraftContinuation")
    #expect(await fixture.writes.map(\.path) == ["/v1/reviewSubmissions", "/v1/reviewSubmissionItems", "/v1/reviewSubmissionItems"])
}

@Test func releaseWorkflowFinalPatchIntentCannotBeResumedEvenWithSameDraftID() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    await fixture.configureSubmission(rejectAt: "/v1/reviewSubmissions/submission1")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                 confirmationDigest: record.confirmationDigest)
    }
    let status = try await service.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.submissionProgress?.phase == .submitting)
    #expect(status.resumableSubmissionID == nil)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
            confirmationDigest: record.confirmationDigest, resumeSubmissionID: "submission1")
    }
    #expect(await fixture.writes.count == 3)
}

@Test func releaseWorkflowKeepsAcceptedPatchWhenStatusReadFailsAndReconcilesWithoutWrites() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    await fixture.configureSubmission(failReadAfterSubmit: true)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                 confirmationDigest: record.confirmationDigest)
    }
    let saved = try await service.loadRecord(operationID: record.operationID)
    #expect(saved.submissionProgress?.phase == .acknowledged)
    #expect(saved.submissionID == "submission1")
    #expect(saved.lastErrorCode == "submission_accepted_status_unverified")
    await fixture.configureSubmission()
    let status = try await service.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.state == .submitted)
    #expect(status.lastDiagnostic == nil)
    #expect(await fixture.writes.count == 3)
}

@Test func releaseWorkflowCheckingExistingCannotAdoptForeignDraft() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    try legacyPending(record, root: root)
    let file = root.appendingPathComponent("\(record.operationID).json")
    var journal = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    journal["submissionProgress"] = ["phase": "checkingExisting"]
    journal.removeValue(forKey: "submissionId")
    try JSONSerialization.data(withJSONObject: journal).write(to: file)
    await fixture.configure(existing: true)
    let status = try await service.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.resumableSubmissionID == nil)
    #expect(status.requiresLegacyRecoveryConfirmation == nil)
    #expect(status.submissionID == nil)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
            confirmationDigest: record.confirmationDigest, resumeSubmissionID: "existing-submission", confirmLegacyDraftRecovery: true)
    }
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowDraftWithUnresolvedOtherContentRelationshipIsNotResumable() async throws {
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture), target = workflowTarget(workflowDirectory())
    await fixture.configure(existing: true)
    await fixture.configureSubmission(unknownOtherRelationship: true)
    let snapshot = try await adapter.snapshot(target)
    #expect(!snapshot.canResumeSubmission)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await adapter.submit(target, expectedContentDigest: snapshot.contentDigest, resumingSubmissionID: "existing-submission")
    }
    #expect(await fixture.writes.isEmpty)
}

@Test func releaseWorkflowLostFinalPatchReplyNeverAllowsExplicitReplay() async throws {
    let root = workflowDirectory(); defer { try? FileManager.default.removeItem(at: root) }
    let fixture = WorkflowSnapshotFixture(), adapter = fixtureAdapter(fixture)
    let service = ReleaseWorkflowService(directory: root, api: adapter)
    let record = try await service.prepare(target: workflowTarget(root), mode: .manual)
    _ = try await service.validate(operationID: record.operationID, accountKey: record.target.accountKey)
    await fixture.configureSubmission(timeoutAt: "/v1/reviewSubmissions/submission1")
    await #expect(throws: ReleaseWorkflowError.self) {
        try await service.submit(operationID: record.operationID, accountKey: record.target.accountKey,
                                 confirmationDigest: record.confirmationDigest)
    }
    let restarted = ReleaseWorkflowService(directory: root, api: adapter)
    let status = try await restarted.status(operationID: record.operationID, accountKey: record.target.accountKey)
    #expect(status.submissionProgress?.phase == .submitting)
    #expect(status.lastDiagnostic?.category == "request_outcome_unknown")
    #expect(status.resumableSubmissionID == nil)
    await #expect(throws: ReleaseWorkflowError.self) {
        try await restarted.submit(operationID: record.operationID, accountKey: record.target.accountKey,
            confirmationDigest: record.confirmationDigest, resumeSubmissionID: "submission1", confirmLegacyDraftRecovery: true)
    }
    #expect(await fixture.writes.count == 3)
}


@Test func currentSubmissionOutcomeRequiresBothCurrentReviewAndVersionEvidence() {
    for versionState in ["REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "READY_FOR_REVIEW", "PREPARE_FOR_SUBMISSION", "UNKNOWN"] {
        for reviewState in ["WAITING_FOR_REVIEW", "IN_REVIEW", "COMPLETE"] {
            var snapshot = workflowSnapshot(state: versionState)
            snapshot.submissionState = reviewState
            #expect(!snapshot.currentlySubmitted)
        }
    }
    for reviewState in ["UNRESOLVED_ISSUES", "READY_FOR_REVIEW", "CANCELING", "UNKNOWN"] {
        var snapshot = workflowSnapshot(state: "ACCEPTED")
        snapshot.submissionState = reviewState
        #expect(!snapshot.currentlySubmitted)
    }
    var queued = workflowSnapshot(state: "WAITING_FOR_REVIEW")
    #expect(queued.currentlySubmitted)
    queued.submissionState = nil
    #expect(!queued.currentlySubmitted)
}

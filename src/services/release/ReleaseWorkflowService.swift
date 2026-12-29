import CryptoKit
import Darwin
import Foundation

/// An explicit, reviewable product metadata version. Parent product IDs are not
/// interchangeable with version IDs, and a release never adopts all pending products.
struct ReleaseReviewItem: Codable, Hashable, Sendable {
    enum ResourceType: String, Codable, CaseIterable, Sendable {
        case inAppPurchaseVersions, subscriptionVersions, subscriptionGroupVersions

        var relationshipName: String {
            switch self {
            case .inAppPurchaseVersions: return "inAppPurchaseVersion"
            case .subscriptionVersions: return "subscriptionVersion"
            case .subscriptionGroupVersions: return "subscriptionGroupVersion"
            }
        }
    }
    typealias Kind = ResourceType
    let type: ResourceType
    let id: String
    // Optional for backwards-compatible decoding and unchanged release digests.
    var keepOffSale: Bool? = nil
    var key: String { "\(type.rawValue):\(id)" }
    var relationshipName: String { type.relationshipName }
}

/// A release belongs to this identity, never to the currently visible Blitz tab.
struct ReleaseWorkflowTarget: Codable, Equatable, Sendable {
    let projectID: String
    let projectPath: String
    let appID: String
    let bundleID: String
    let platform: String
    let accountKey: String
    let versionID: String
    let buildID: String
    let releaseTargetID: String?
    let reviewItems: [ReleaseReviewItem]
    /// Old submission -> former app item. Never supplied by a release request.
    /// Kept in the confirmation so subsequent operations cannot adopt a retired draft.
    var retiredSubmissionItems: [String: String] = [:]

    init(projectID: String, projectPath: String, appID: String, bundleID: String, platform: String,
         accountKey: String, versionID: String, buildID: String, releaseTargetID: String? = nil,
         reviewItems: [ReleaseReviewItem] = []) {
        self.projectID = projectID; self.projectPath = projectPath
        self.appID = appID; self.bundleID = bundleID; self.platform = platform
        self.accountKey = accountKey; self.versionID = versionID; self.buildID = buildID
        self.releaseTargetID = releaseTargetID
        self.reviewItems = reviewItems.sorted { $0.key < $1.key }
    }
    enum CodingKeys: String, CodingKey {
        case projectID = "projectId", projectPath, appID = "appId", bundleID = "bundleId", platform, accountKey
        case versionID = "versionId", buildID = "buildId", releaseTargetID = "releaseTargetId", reviewItems, retiredSubmissionItems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(projectID: try c.decode(String.self, forKey: .projectID),
            projectPath: try c.decode(String.self, forKey: .projectPath),
            appID: try c.decode(String.self, forKey: .appID), bundleID: try c.decode(String.self, forKey: .bundleID),
            platform: try c.decode(String.self, forKey: .platform), accountKey: try c.decode(String.self, forKey: .accountKey),
            versionID: try c.decode(String.self, forKey: .versionID), buildID: try c.decode(String.self, forKey: .buildID),
            releaseTargetID: try c.decodeIfPresent(String.self, forKey: .releaseTargetID),
            reviewItems: try c.decodeIfPresent([ReleaseReviewItem].self, forKey: .reviewItems) ?? [])
        retiredSubmissionItems = try c.decodeIfPresent([String: String].self, forKey: .retiredSubmissionItems) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(projectID, forKey: .projectID); try c.encode(projectPath, forKey: .projectPath)
        try c.encode(appID, forKey: .appID); try c.encode(bundleID, forKey: .bundleID)
        try c.encode(platform, forKey: .platform); try c.encode(accountKey, forKey: .accountKey)
        try c.encode(versionID, forKey: .versionID); try c.encode(buildID, forKey: .buildID)
        try c.encodeIfPresent(releaseTargetID, forKey: .releaseTargetID)
        // The exact bytes of existing app-only confirmation documents stay valid.
        if !reviewItems.isEmpty { try c.encode(reviewItems, forKey: .reviewItems) }
        if !retiredSubmissionItems.isEmpty { try c.encode(retiredSubmissionItems, forKey: .retiredSubmissionItems) }
    }

    func validate() throws {
        guard !projectID.isEmpty, !bundleID.isEmpty, !accountKey.isEmpty,
              releaseTargetID.map(Self.validID) ?? true,
              ["IOS", "MAC_OS", "TV_OS", "VISION_OS"].contains(platform),
              [appID, versionID, buildID].allSatisfy(Self.validID),
              reviewItems.count <= 199, Set(reviewItems.map(\.key)).count == reviewItems.count,
              reviewItems.allSatisfy({ Self.validID($0.id) &&
                  ($0.keepOffSale == nil || ($0.keepOffSale == true && $0.type == .inAppPurchaseVersions)) }),
              retiredSubmissionItems.allSatisfy({ Self.validID($0.key) && Self.validID($0.value) }),
              projectPath.hasPrefix("/"),
              URL(fileURLWithPath: projectPath).resolvingSymlinksInPath().path == projectPath else {
            throw ReleaseWorkflowError.invalidTarget
        }
    }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    func matchesRequestedRelease(_ request: Self) -> Bool {
        var bound = request
        bound.retiredSubmissionItems = retiredSubmissionItems
        return self == bound
    }
}

enum ReleaseWorkflowMode: String, Codable, Sendable {
    case manual = "MANUAL"
    case automaticAfterApproval = "AFTER_APPROVAL"
}

struct ReleaseWorkflowSnapshot: Equatable, Sendable {
    let appID: String
    let bundleID: String
    let versionID: String
    let platform: String
    let versionString: String
    let buildID: String
    let buildNumber: String
    let buildValid: Bool
    let attachedBuildID: String?
    let appleState: String
    let releaseType: String?
    /// Digest of all protected metadata/media, not their plaintext or demo credentials.
    let contentDigest: String
    var submissionID: String? = nil
    var hasSubmissionConflict: Bool = false
    var submissionState: String? = nil
    var canResumeSubmission: Bool = false
    var submissionItemID: String? = nil
    var legacyContentDigests: Set<String> = []
    /// False for a proven subset/empty draft. Such drafts require a journaled
    /// submission ID; they may never be adopted from a matching app alone.
    var submissionItemsComplete: Bool = true
    var reviewItemIDs: [String: String] = [:]
    var reviewProductsReady: Bool = true
    /// A previously submitted, rejected review whose exact complete item set has
    /// already been resolved in App Store Connect. This is never draft recovery.
    var canResubmitSubmission: Bool = false
    var canResolveSubmission: Bool = false
    var submissionItemStates: [String: String] = [:]
    /// Exact v2 fingerprints of the same Apple content with the new age questions unanswered.
    /// Used only to prepare a replacement confirmation, never to authorize a submit.
    var priorIncompleteAgeRatings: [String: ReleaseAgeRatingCorrection] = [:]

    var searchMedia: [SearchMediaSlot] = []

    static let submittedAppleStates: Set<String> = ["WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE",
        "PENDING_APPLE_RELEASE", "PROCESSING_FOR_APP_STORE", "READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "ACCEPTED"]

    var currentlySubmitted: Bool {
        ["WAITING_FOR_REVIEW", "IN_REVIEW", "COMPLETING", "COMPLETE"].contains(submissionState ?? "") &&
            Self.submittedAppleStates.contains(ASCReleaseStatus.normalize(appleState))
    }

    func matchesContentDigest(_ digest: String, fingerprintVersion: Int?) -> Bool {
        if fingerprintVersion == 2 { return contentDigest == digest }
        guard fingerprintVersion == nil else { return false }
        return legacyContentDigests.isEmpty ? contentDigest == digest : legacyContentDigests.contains(digest)
    }

    func check(_ target: ReleaseWorkflowTarget, requirePreparedBuild: Bool = true) throws {
        guard appID == target.appID, bundleID == target.bundleID,
              versionID == target.versionID, platform == target.platform,
              buildID == target.buildID,
              (!requirePreparedBuild || (buildValid && attachedBuildID == target.buildID)) else {
            throw ReleaseWorkflowError.identityChanged
        }
        if let inactive = searchMedia.first(where: { $0.asset != nil && $0.state != "ACTIVE" }) {
            throw SearchMediaError.ambiguous(inactive.locale)
        }
    }
}

struct ReleaseWorkflowValidation: Codable, Equatable, Sendable {
    let ready: Bool
    let blocking: Int
    let warnings: Int
    let unverified: Int
    /// Stable identifiers and generated diagnostics only; never persist raw CLI/review data.
    let checkIDs: [String]
    var diagnostics: [ReleaseReadinessDiagnostic]? = nil
    /// Older journals could retain a successful check from before a rejected item write.
    var checkedAfterItemConflict: Bool? = nil
}

protocol ReleaseWorkflowAPI {
    var accountKey: String { get }
    func snapshot(_ target: ReleaseWorkflowTarget) async throws -> ReleaseWorkflowSnapshot
    func submissionRetired(_ id: String, previousItemID: String, target: ReleaseWorkflowTarget) async throws -> Bool
    func readiness(_ target: ReleaseWorkflowTarget) async throws -> ReleaseWorkflowValidation
    func readiness(_ target: ReleaseWorkflowTarget, resubmission: ReleaseResubmissionBinding?) async throws -> ReleaseWorkflowValidation
    func setReleaseMode(_ mode: ReleaseWorkflowMode, target: ReleaseWorkflowTarget) async throws
    func submit(_ target: ReleaseWorkflowTarget, expectedContentDigest: String,
                expectedFingerprintVersion: Int?, expectedReleaseMode: ReleaseWorkflowMode, resumingSubmissionID: String?,
                progress: @escaping @Sendable (ReleaseSubmissionProgress) async throws -> Void) async throws -> String?
    func resubmit(_ target: ReleaseWorkflowTarget, binding: ReleaseResubmissionBinding,
                  expectedContentDigest: String, expectedFingerprintVersion: Int?, expectedReleaseMode: ReleaseWorkflowMode,
                  progress: @escaping @Sendable (ReleaseSubmissionProgress) async throws -> Void) async throws -> String?
}

extension ReleaseWorkflowAPI {
    func submissionRetired(_ id: String, previousItemID: String, target: ReleaseWorkflowTarget) async throws -> Bool { false }
    func readiness(_ target: ReleaseWorkflowTarget, resubmission: ReleaseResubmissionBinding?) async throws -> ReleaseWorkflowValidation {
        try await readiness(target)
    }
    func resubmit(_ target: ReleaseWorkflowTarget, binding: ReleaseResubmissionBinding,
                  expectedContentDigest: String, expectedFingerprintVersion: Int?, expectedReleaseMode: ReleaseWorkflowMode,
                  progress: @escaping @Sendable (ReleaseSubmissionProgress) async throws -> Void) async throws -> String? {
        throw ReleaseWorkflowError.unsafeState
    }
}

/// A fresh attempt binds the existing review and its complete item identities.
/// The prior acknowledged operation and its fingerprint remain unchanged.
struct ReleaseResubmissionBinding: Codable, Equatable, Sendable {
    let previousOperationID: String
    let submissionID: String
    let submissionItemID: String
    let reviewItemIDs: [String: String]
    var itemIDsToResolve: [String]? = nil
    var itemStates: [String: String]? = nil

    /// State changes may only be the approved REJECTED → READY_FOR_REVIEW transitions.
    func matches(_ snapshot: ReleaseWorkflowSnapshot) -> Bool {
        guard snapshot.submissionID == submissionID, snapshot.submissionItemID == submissionItemID,
              snapshot.reviewItemIDs == reviewItemIDs, snapshot.submissionItemsComplete,
              snapshot.canResubmitSubmission || (itemIDsToResolve?.isEmpty == false && snapshot.canResolveSubmission) else { return false }
        guard let itemStates else { return snapshot.canResubmitSubmission }
        guard Set(itemStates.keys) == Set(snapshot.submissionItemStates.keys) else { return false }
        return itemStates.allSatisfy { id, state in
            snapshot.submissionItemStates[id] == state ||
                (state == "REJECTED" && itemIDsToResolve?.contains(id) == true && snapshot.submissionItemStates[id] == "READY_FOR_REVIEW")
        }
    }

    enum CodingKeys: String, CodingKey {
        case previousOperationID = "previousOperationId", submissionID = "submissionId"
        case submissionItemID = "submissionItemId", reviewItemIDs, itemIDsToResolve, itemStates
    }
}

enum ReleaseWorkflowState: String, Codable, Sendable {
    case prepared, validated, needsPreparation, attachmentPending, releaseModePending, submissionPending, submitted
}

struct ReleaseDraftRefreshBinding: Codable, Equatable, Sendable {
    let previousConfirmationDigest: String
    let submissionID: String
    let correction: ReleaseAgeRatingCorrection
    enum CodingKeys: String, CodingKey {
        case previousConfirmationDigest, submissionID = "submissionId", correction
    }
}

struct ReleaseWorkflowRecord: Codable, Equatable, Sendable {
    let operationID: String
    let target: ReleaseWorkflowTarget
    let mode: ReleaseWorkflowMode
    let versionString: String
    let buildNumber: String
    var contentDigest: String
    var confirmationDigest: String
    let preparedAt: Date
    var updatedAt: Date
    var state: ReleaseWorkflowState
    var validation: ReleaseWorkflowValidation?
    var lastErrorCode: String?
    var appleState: String?
    var submissionID: String?
    var submissionProgress: ReleaseSubmissionProgress? = nil
    var lastDiagnostic: ReleaseSubmissionDiagnostic? = nil
    var resumableSubmissionID: String? = nil
    var submissionItemID: String? = nil
    var contentFingerprintVersion: Int? = nil
    var requiresLegacyRecoveryConfirmation: Bool? = nil
    /// Resource key -> reviewSubmissionItem ID, persisted after every confirmed
    /// add. Optional only for decoding journals written before joint submissions.
    var reviewItemIDs: [String: String]? = nil
    var resubmission: ReleaseResubmissionBinding? = nil
    /// Current Apple review state, distinct from the historical local write state.
    var submissionState: String? = nil
    var resubmittableSubmissionID: String? = nil
    var resolvableSubmissionID: String? = nil
    var resumableResubmissionID: String? = nil
    var submissionItemStates: [String: String]? = nil
    /// The per-locale selections covered by the prepared content digest.
    var searchMedia: [SearchMediaSlot]? = nil
    var reviewOutcome: String? = nil
    var nextAction: String? = nil
    var refreshableSubmissionID: String? = nil
    var draftRefresh: ReleaseDraftRefreshBinding? = nil
    var ageRatingCorrection: ReleaseAgeRatingCorrection? = nil

    var hasItemConflict: Bool {
        guard state == .submissionPending, let diagnostic = lastDiagnostic,
              diagnostic.category == "apple_request_rejected", diagnostic.apple?.httpStatus == 409,
              diagnostic.phase == submissionProgress?.phase else { return false }
        return diagnostic.phase == .addingVersion || diagnostic.phase == .addingReviewItem
    }

    enum CodingKeys: String, CodingKey {
        case operationID = "operationId", target, mode, versionString, buildNumber, contentDigest, confirmationDigest
        case preparedAt, updatedAt, state, validation, lastErrorCode, appleState, submissionID = "submissionId"
        case submissionProgress, lastDiagnostic
        case resumableSubmissionID = "resumableSubmissionId"
        case submissionItemID = "submissionItemId"
        case contentFingerprintVersion
        case requiresLegacyRecoveryConfirmation, reviewItemIDs, resubmission, submissionState
        case resubmittableSubmissionID = "resubmittableSubmissionId"
        case resolvableSubmissionID = "resolvableSubmissionId", resumableResubmissionID = "resumableResubmissionId"
        case submissionItemStates, searchMedia, reviewOutcome, nextAction
        case refreshableSubmissionID = "refreshableSubmissionId", draftRefresh, ageRatingCorrection
    }
}

enum ReleaseWorkflowError: Error, LocalizedError {
    case invalidTarget, accountChanged, identityChanged, contentChanged, buildNotPrepared
    case unknownOperation, busy, unsafeState, confirmationRequired, notReady, uncertainOutcome, storage
    case reviewConflict
    case previousReleasePending(version: String, build: String, operationID: String)
    case submissionFailed(ReleaseSubmissionDiagnostic)
    var errorDescription: String? {
        switch self {
        case .invalidTarget: return L10n.tr("Der Release-Auftrag benötigt eindeutige Projekt-, Konto-, App-, Plattform-, Versions- und Build-IDs.")
        case .accountChanged: return L10n.tr("Der Release-Auftrag gehört zu einem anderen Apple-Konto.")
        case .identityChanged: return L10n.tr("App, Plattform, Version oder zugeordneter Build stimmen nicht mit dem Release-Auftrag überein.")
        case .contentChanged: return L10n.tr("Texte, Medien oder Release-Daten haben sich geändert. Bitte erneut vorbereiten und prüfen.")
        case .buildNotPrepared: return L10n.tr("Zuerst die genaue Version mit einem verarbeiteten, passenden Build vorbereiten und verknüpfen.")
        case .unknownOperation: return L10n.tr("Der Release-Auftrag wurde nicht gefunden.")
        case .busy: return L10n.tr("Für diese App und Plattform läuft bereits ein Release-Schritt.")
        case .unsafeState: return L10n.tr("Der gespeicherte Release-Zustand ist ungültig oder nicht mehr aktiv.")
        case .confirmationRequired: return L10n.tr("Der Bestätigungswert muss genau dem geprüften Release-Auftrag entsprechen.")
        case .notReady: return L10n.tr("Die frische Release-Prüfung hat offene oder nicht verifizierte Punkte gefunden.")
        case .reviewConflict: return L10n.tr("Für diese App und Plattform ist bereits eine Einreichung oder ein Entwurf offen. Prüfe die enthaltenen Elemente in App Store Connect unter „App-Prüfung“.")
        case .uncertainOutcome: return L10n.tr("Ein vorheriger Schreibauftrag hat einen unklaren Ausgang. Nur den Status abgleichen; nicht erneut einreichen.")
        case let .previousReleasePending(version, build, operationID):
            return L10n.tr("Der Vorgang für Version \(version) (Build \(build)) ist noch ungeklärt. Prüfe Vorgang \(operationID) mit blitz-neo release status. Blitz hat die angeforderte Version und ihren Build bei dieser Vorbereitung noch nicht mit Apple abgeglichen.")
        case .submissionFailed(let diagnostic): return diagnostic.message
        case .storage: return L10n.tr("Der private Release-Zustand konnte nicht sicher gespeichert werden.")
        }
    }
}

/// Persistent boundaries survive new chats, helper processes and app restarts.
/// All network effects remain in a captured account-bound API implementation.
actor ReleaseWorkflowService {
    private let directory: URL
    private let api: any ReleaseWorkflowAPI

    init(directory: URL, api: any ReleaseWorkflowAPI) {
        self.directory = directory
        self.api = api
    }

    /// Local inspection only; callers can verify registration/account before any API access.
    func loadRecord(operationID: String) throws -> ReleaseWorkflowRecord { try load(operationID) }

    func activeOperation(target: ReleaseWorkflowTarget) throws -> ReleaseWorkflowRecord? {
        try target.validate()
        try checkAccount(target.accountKey, target: target)
        return try activeRecord(target)
    }

    func prepare(target: ReleaseWorkflowTarget, mode: ReleaseWorkflowMode,
                 preserveReviewSelection: Bool = false,
                 expectedSearchMedia: [SearchMediaExpectation] = []) async throws -> ReleaseWorkflowRecord {
        try await prepareInternal(target: target, mode: mode, attach: nil, preserveReviewSelection: preserveReviewSelection,
                                  expectedSearchMedia: expectedSearchMedia)
    }

    /// Explicit UI action only. MCP/CLI `release_prepare` never attaches a build.
    /// The existing manager supplies its checked attachment operation; the same
    /// process lock and durable intent cover it before final preparation begins.
    func prepareAfterAttachingBuild(target: ReleaseWorkflowTarget, mode: ReleaseWorkflowMode,
                                   preserveReviewSelection: Bool = false,
                                   attach: @escaping () async throws -> Void) async throws -> ReleaseWorkflowRecord {
        try await prepareInternal(target: target, mode: mode, attach: attach, preserveReviewSelection: preserveReviewSelection)
    }

    private func prepareInternal(target requestedTarget: ReleaseWorkflowTarget, mode: ReleaseWorkflowMode,
                                 attach: (() async throws -> Void)?, preserveReviewSelection: Bool,
                                 expectedSearchMedia: [SearchMediaExpectation] = []) async throws -> ReleaseWorkflowRecord {
        var target = requestedTarget
        try target.validate()
        try checkAccount(target.accountKey, target: target)
        let lock = try acquire(target); defer { release(lock) }
        let previous = try activeRecord(target)
        // Only a previously verified journal can supply retired identities.
        target.retiredSubmissionItems = previous?.target.retiredSubmissionItems ?? [:]
        // App-only UI entry points must not silently replace a jointly prepared
        // selection. The check belongs under the same lock as the new journal.
        if preserveReviewSelection, let previous, previous.state != .submitted,
           previous.target.reviewItems != target.reviewItems { throw ReleaseWorkflowError.unsafeState }
        let snapshot: ReleaseWorkflowSnapshot
        if let previous, [.submissionPending, .releaseModePending, .attachmentPending].contains(previous.state) {
            guard previous.target.versionID != target.versionID || previous.target.buildID != target.buildID else {
                throw ReleaseWorkflowError.uncertainOutcome
            }
            // Apple can reuse a public version resource when the owner replaces its
            // marketing version. A blocked or missing item alone cannot release the old lock.
            let pending = ReleaseWorkflowError.previousReleasePending(version: previous.versionString, build: previous.buildNumber,
                                                                      operationID: previous.operationID)
            let old = previous.target
            guard previous.state == .submissionPending, previous.submissionProgress?.phase == .submitting,
                  previous.resubmission == nil, old.reviewItems.isEmpty, target.reviewItems.isEmpty,
                  old.projectID == target.projectID, old.projectPath == target.projectPath, old.releaseTargetID == target.releaseTargetID,
                  old.appID == target.appID, old.accountKey == target.accountKey, old.platform == target.platform,
                  old.bundleID == target.bundleID, old.versionID == target.versionID, old.buildID != target.buildID,
                  previous.mode == mode,
                  let id = previous.submissionID, previous.submissionProgress?.submissionID == id,
                  let item = previous.submissionItemID, previous.submissionProgress?.submissionItemID == item,
                  try await api.submissionRetired(id, previousItemID: item, target: old) else { throw pending }
            target.retiredSubmissionItems[id] = item
            snapshot = try await api.snapshot(target)
            try snapshot.check(target) // Replacement must already be attached, including for the UI attach path.
            guard snapshot.versionString != previous.versionString, snapshot.releaseType == mode.rawValue else {
                throw ReleaseWorkflowError.identityChanged
            }
        } else {
            snapshot = try await api.snapshot(target)
        }
        try snapshot.check(target, requirePreparedBuild: attach == nil)
        for expected in expectedSearchMedia { try expected.check(snapshot.searchMedia) }
        guard snapshot.buildValid else { throw ReleaseWorkflowError.buildNotPrepared }
        guard !snapshot.hasSubmissionConflict else { throw ReleaseWorkflowError.reviewConflict }
        guard ASCReleaseStatus.isEditable(snapshot.appleState) else { throw ReleaseWorkflowError.buildNotPrepared }
        if let previous, previous.target == target, previous.mode == mode,
           snapshot.attachedBuildID == target.buildID,
           snapshot.matchesContentDigest(previous.contentDigest, fingerprintVersion: previous.contentFingerprintVersion), previous.versionString == snapshot.versionString,
           previous.buildNumber == snapshot.buildNumber,
           previous.state == .prepared || previous.state == .validated {
            return previous
        }
        let id = UUID().uuidString.lowercased()
        let now = Date()
        let digest = try Self.digest(Confirmation(target: target, mode: mode, operationID: id,
            versionString: snapshot.versionString, buildNumber: snapshot.buildNumber, contentDigest: snapshot.contentDigest, contentFingerprintVersion: 2))
        var record = ReleaseWorkflowRecord(operationID: id, target: target, mode: mode,
            versionString: snapshot.versionString, buildNumber: snapshot.buildNumber,
            contentDigest: snapshot.contentDigest, confirmationDigest: digest, preparedAt: now,
            updatedAt: now, state: .prepared, appleState: snapshot.appleState, contentFingerprintVersion: 2)
        record.searchMedia = snapshot.searchMedia
        try save(record)
        try write(Data(id.utf8), to: activeURL(target))
        if let attach, snapshot.attachedBuildID != target.buildID {
            record.state = .attachmentPending
            try save(record)
            do {
                try await attach()
                let after = try await api.snapshot(target)
                try checkUnchanged(after, record: record)
                record.state = .prepared
                record.updatedAt = Date()
                try save(record)
            } catch { throw ReleaseWorkflowError.uncertainOutcome }
        }
        return record
    }

    /// Prepare a new confirmation for the exact rejected review. An explicit
    /// resolution plan names its rejected items; preparation never writes Apple.
    func prepareResubmission(operationID: String, accountKey: String, submissionID: String,
                             resolveRejectedItems: Bool = false,
                             expectedSearchMedia: [SearchMediaExpectation] = []) async throws -> ReleaseWorkflowRecord {
        let previous = try load(operationID)
        try checkAccount(accountKey, target: previous.target)
        guard ReleaseWorkflowTarget.validID(submissionID) else { throw ReleaseWorkflowError.invalidTarget }
        let lock = try acquire(previous.target); defer { release(lock) }
        guard let active = try activeRecord(previous.target) else { throw ReleaseWorkflowError.unsafeState }
        guard previous.state == .submitted, previous.submissionProgress?.phase == .acknowledged,
              previous.submissionID == submissionID,
              active.operationID == previous.operationID ||
                (active.resubmission?.previousOperationID == previous.operationID &&
                 [.prepared, .validated, .needsPreparation].contains(active.state)) else {
            throw ReleaseWorkflowError.unsafeState
        }
        let snapshot = try await api.snapshot(previous.target)
        try snapshot.check(previous.target)
        for expected in expectedSearchMedia { try expected.check(snapshot.searchMedia) }
        guard canPrepareResubmission(snapshot, record: previous, resolveRejectedItems: resolveRejectedItems), let itemID = snapshot.submissionItemID else {
            throw ReleaseWorkflowError.uncertainOutcome
        }
        let binding = ReleaseResubmissionBinding(previousOperationID: previous.operationID,
            submissionID: submissionID, submissionItemID: itemID, reviewItemIDs: snapshot.reviewItemIDs,
            itemIDsToResolve: resolveRejectedItems ? snapshot.submissionItemStates.filter { $0.value == "REJECTED" }.keys.sorted() : nil,
            itemStates: snapshot.submissionItemStates.isEmpty ? nil : snapshot.submissionItemStates)
        if active.resubmission == binding,
           active.contentDigest == snapshot.contentDigest, active.state == .prepared || active.state == .validated {
            return active
        }
        let id = UUID().uuidString.lowercased(), now = Date()
        let digest = try Self.digest(Confirmation(target: previous.target, mode: previous.mode, operationID: id,
            versionString: snapshot.versionString, buildNumber: snapshot.buildNumber,
            contentDigest: snapshot.contentDigest, contentFingerprintVersion: 2, resubmission: binding))
        var record = ReleaseWorkflowRecord(operationID: id, target: previous.target, mode: previous.mode,
            versionString: snapshot.versionString, buildNumber: snapshot.buildNumber,
            contentDigest: snapshot.contentDigest, confirmationDigest: digest, preparedAt: now, updatedAt: now,
            state: .prepared, appleState: snapshot.appleState, submissionID: submissionID,
            submissionItemID: itemID, contentFingerprintVersion: 2, reviewItemIDs: snapshot.reviewItemIDs,
            resubmission: binding, submissionState: snapshot.submissionState)
        record.searchMedia = snapshot.searchMedia
        updateReviewStatus(&record, snapshot: snapshot)
        record.nextAction = "validateResubmission"
        try save(record)
        try write(Data(id.utf8), to: activeURL(previous.target))
        return record
    }

    /// Reads Apple and replaces only this draft's stale local confirmation. The
    /// recorded write boundary and its diagnostic remain the evidence for resuming.
    func prepareDraftRefresh(operationID: String, accountKey: String, submissionID: String,
                             confirmationDigest: String) async throws -> ReleaseWorkflowRecord {
        var record = try load(operationID)
        try checkAccount(accountKey, target: record.target)
        let lock = try acquire(record.target); defer { release(lock) }
        record = try requireActive(record)
        guard ReleaseWorkflowTarget.validID(submissionID), record.submissionID == submissionID,
              record.submissionProgress?.submissionID == submissionID, record.state == .submissionPending else {
            throw ReleaseWorkflowError.unsafeState
        }
        let repeatedRefresh = record.draftRefresh?.previousConfirmationDigest == confirmationDigest
        guard confirmationDigest == record.confirmationDigest || repeatedRefresh else {
            throw ReleaseWorkflowError.confirmationRequired
        }
        let snapshot = try await api.snapshot(record.target)
        if record.draftRefresh == nil || !canResume(snapshot, record: record) {
            // The former token can retrieve the current confirmation but never
            // authorize another revision.
            guard !repeatedRefresh else { throw ReleaseWorkflowError.confirmationRequired }
            guard let correction = draftCorrection(snapshot, record: record) else { throw ReleaseWorkflowError.unsafeState }
            let binding = ReleaseDraftRefreshBinding(previousConfirmationDigest: record.confirmationDigest,
                                                    submissionID: submissionID, correction: correction)
            record.contentDigest = snapshot.contentDigest
            record.searchMedia = snapshot.searchMedia
            record.draftRefresh = binding
            record.confirmationDigest = try Self.digest(Confirmation(target: record.target, mode: record.mode,
                operationID: record.operationID, versionString: record.versionString, buildNumber: record.buildNumber,
                contentDigest: record.contentDigest, contentFingerprintVersion: record.contentFingerprintVersion,
                draftRefresh: binding))
            record.validation = nil
        }
        record.submissionItemID = snapshot.submissionItemID
        record.reviewItemIDs = snapshot.reviewItemIDs
        updateReviewStatus(&record, snapshot: snapshot)
        describeResumableDraft(&record, snapshot: snapshot)
        record.updatedAt = Date()
        try save(record)
        return record
    }

    func status(operationID: String, accountKey: String) async throws -> ReleaseWorkflowRecord {
        var record = try load(operationID)
        try checkAccount(accountKey, target: record.target)
        let lock = try acquire(record.target); defer { release(lock) }
        record = try load(operationID)
        let snapshot = try await api.snapshot(record.target)
        try snapshot.check(record.target, requirePreparedBuild: false)
        if record.lastErrorCode == "age_rating_confirmation_changed" ||
            (record.draftRefresh != nil && record.lastErrorCode == "submission_draft_requires_confirmation") {
            record.lastErrorCode = nil
        }
        updateReviewStatus(&record, snapshot: snapshot)
        if record.submissionProgress == nil || (record.submissionID == nil && record.submissionProgress?.phase == .creatingSubmission) {
          if snapshot.submissionItemsComplete && ((record.state == .submissionPending && snapshot.submissionState != "COMPLETE") || snapshot.currentlySubmitted && Self.submittedStates.contains(ASCReleaseStatus.normalize(snapshot.appleState))) {
            record.submissionID = snapshot.submissionID ?? record.submissionID
            record.submissionItemID = snapshot.submissionItemID ?? record.submissionItemID
          }
        }
        record.resumableSubmissionID = nil
        record.refreshableSubmissionID = nil
        record.ageRatingCorrection = nil
        record.requiresLegacyRecoveryConfirmation = nil
        record.resumableResubmissionID = nil
        if snapshot.currentlySubmitted && Self.submittedStates.contains(ASCReleaseStatus.normalize(snapshot.appleState)) {
            guard snapshot.attachedBuildID == record.target.buildID,
                  snapshot.versionString == record.versionString, snapshot.buildNumber == record.buildNumber else {
                throw ReleaseWorkflowError.identityChanged
            }
            guard isConfirmedSubmission(snapshot, record: record) else { throw ReleaseWorkflowError.uncertainOutcome }
            record.state = .submitted
            record.lastErrorCode = nil
            record.lastDiagnostic = nil
        } else if record.state == .submissionPending, canResumeResubmission(snapshot, record: record) {
            record.resumableResubmissionID = snapshot.submissionID
            record.lastErrorCode = "resubmission_requires_confirmation"
            record.nextAction = "confirmResubmissionContinuation"
        } else if record.state == .submissionPending, canResume(snapshot, record: record) {
            // This only advertises a verified draft. Resuming still needs the
            // exact draft ID plus explicit confirmation in a separate submit.
            describeResumableDraft(&record, snapshot: snapshot)
        } else if let correction = draftCorrection(snapshot, record: record) {
            record.validation = nil
            record.refreshableSubmissionID = snapshot.submissionID
            record.ageRatingCorrection = correction
            record.lastErrorCode = "age_rating_confirmation_changed"
            record.nextAction = "prepareDraftRefresh"
        } else if record.state == .submissionPending, record.draftRefresh != nil || record.hasItemConflict {
            record.validation = nil
        } else if (record.state == .releaseModePending && snapshot.releaseType == record.mode.rawValue) ||
                    (record.state == .attachmentPending && snapshot.attachedBuildID == record.target.buildID) {
            // The mode effect is now known. Changed content needs a new plan, not
            // an irreversible pending state: no submission request was sent yet.
            do {
                try checkUnchanged(snapshot, record: record)
                record.state = .prepared
                record.lastErrorCode = nil
            } catch {
                record.state = .needsPreparation
                record.lastErrorCode = "prepared_content_changed"
            }
        }
        // An editable version does NOT prove that a timed-out submission POST failed.
        record.updatedAt = Date()
        try save(record)
        return record
    }

    func validate(operationID: String, accountKey: String) async throws -> ReleaseWorkflowRecord {
        var record = try load(operationID)
        try checkAccount(accountKey, target: record.target)
        let lock = try acquire(record.target); defer { release(lock) }
        record = try requireActive(record)
        guard record.state == .prepared || record.state == .validated ||
                (record.state == .submissionPending && (record.resumableSubmissionID != nil || record.resumableResubmissionID != nil)) else { throw ReleaseWorkflowError.unsafeState }
        return try await validateLocked(record, allowingDraft: record.state == .submissionPending ? record.resumableSubmissionID : nil)
    }

    func submit(operationID: String, accountKey: String, confirmationDigest: String,
                resumeSubmissionID: String? = nil, confirmLegacyDraftRecovery: Bool = false) async throws -> ReleaseWorkflowRecord {
        var record = try load(operationID)
        try checkAccount(accountKey, target: record.target)
        let lock = try acquire(record.target); defer { release(lock) }
        record = try requireActive(record)
        guard record.confirmationDigest == confirmationDigest else { throw ReleaseWorkflowError.confirmationRequired }
        if record.state == .submitted {
            // Idempotency must not misrepresent a later rejection as a new submit.
            let snapshot = try await api.snapshot(record.target)
            try snapshot.check(record.target, requirePreparedBuild: false)
            if snapshot.currentlySubmitted && Self.submittedStates.contains(ASCReleaseStatus.normalize(snapshot.appleState)) {
                guard snapshot.attachedBuildID == record.target.buildID,
                      snapshot.versionString == record.versionString, snapshot.buildNumber == record.buildNumber else {
                    throw ReleaseWorkflowError.identityChanged
                }
                guard isConfirmedSubmission(snapshot, record: record) else { throw ReleaseWorkflowError.uncertainOutcome }
            }
            updateReviewStatus(&record, snapshot: snapshot)
            record.updatedAt = Date()
            try save(record)
            return record
        }
        guard record.resubmission == nil || !confirmLegacyDraftRecovery else {
            throw ReleaseWorkflowError.unsafeState
        }
        if let resumeSubmissionID {
            guard record.state == .submissionPending, ReleaseWorkflowTarget.validID(resumeSubmissionID) else { throw ReleaseWorkflowError.unsafeState }
            // Old journals cannot prove their final-request boundary. This extra
            // confirmation asserts independent evidence of a pre-PATCH abort;
            // a merely unknown historical outcome must not be retried.
            guard record.submissionProgress != nil || confirmLegacyDraftRecovery else { throw ReleaseWorkflowError.confirmationRequired }
            if record.hasItemConflict, record.validation?.ready != true { throw ReleaseWorkflowError.notReady }
            let candidate = try await api.snapshot(record.target)
            guard (record.resubmission == nil ? canResume(candidate, record: record) : canResumeResubmission(candidate, record: record)),
                  candidate.submissionID == resumeSubmissionID else {
                throw ReleaseWorkflowError.uncertainOutcome
            }
            record.submissionID = resumeSubmissionID
            record.submissionItemID = candidate.submissionItemID
            if !candidate.reviewItemIDs.isEmpty { record.reviewItemIDs = candidate.reviewItemIDs }
            record.resumableSubmissionID = resumeSubmissionID
            try save(record)
        }
        guard (record.state != .submissionPending || resumeSubmissionID != nil), record.state != .releaseModePending,
              record.state != .attachmentPending else { throw ReleaseWorkflowError.uncertainOutcome }
        guard record.state == .validated || resumeSubmissionID != nil else { throw ReleaseWorkflowError.notReady }
        record = try await validateLocked(record, allowingDraft: resumeSubmissionID)
        guard record.validation?.ready == true else { throw ReleaseWorkflowError.notReady }

        var snapshot = try await api.snapshot(record.target)
        try checkUnchanged(snapshot, record: record, allowingDraft: resumeSubmissionID)
        if snapshot.releaseType != record.mode.rawValue {
            record.state = .releaseModePending
            record.submissionProgress = .init(phase: .settingReleaseMode)
            record.updatedAt = Date()
            try save(record) // Intent must be durable before the first mutation.
            do {
                try await api.setReleaseMode(record.mode, target: record.target)
                snapshot = try await api.snapshot(record.target)
                try checkUnchanged(snapshot, record: record)
                guard snapshot.releaseType == record.mode.rawValue else { throw ReleaseWorkflowError.uncertainOutcome }
            } catch {
                let diagnostic = ReleaseSubmissionDiagnostic.make(error, phase: .settingReleaseMode)
                record.lastDiagnostic = diagnostic
                record.lastErrorCode = diagnostic.category
                record.updatedAt = Date()
                try save(record)
                throw ReleaseWorkflowError.submissionFailed(diagnostic)
            }
            record.state = .validated
            record.lastDiagnostic = nil
            try save(record)
        }
        record.state = .submissionPending
        record.submissionProgress = (record.resubmission?.submissionID ?? resumeSubmissionID).map {
            .init(phase: .verifyingContent, submissionID: $0, submissionItemID: record.submissionItemID)
        } ?? .init(phase: .checkingExisting)
        record.resumableSubmissionID = nil
        record.resumableResubmissionID = nil
        record.refreshableSubmissionID = nil
        record.ageRatingCorrection = nil
        record.requiresLegacyRecoveryConfirmation = nil
        record.lastDiagnostic = nil
        record.updatedAt = Date()
        try save(record) // Never replay this boundary, even after a crash or lost reply.
        do {
            let submissionID: String?
            if let binding = record.resubmission {
                submissionID = try await api.resubmit(record.target, binding: binding,
                    expectedContentDigest: record.contentDigest, expectedFingerprintVersion: record.contentFingerprintVersion,
                    expectedReleaseMode: record.mode) { progress in
                    try await self.persistSubmissionProgress(operationID: operationID, progress: progress)
                }
            } else {
                submissionID = try await api.submit(record.target, expectedContentDigest: record.contentDigest,
                    expectedFingerprintVersion: record.contentFingerprintVersion,
                    expectedReleaseMode: record.mode, resumingSubmissionID: resumeSubmissionID) { progress in
                    try await self.persistSubmissionProgress(operationID: operationID, progress: progress)
                }
            }
            record = try load(operationID)
            record.submissionID = submissionID ?? record.submissionID
            try save(record)
            let after = try await api.snapshot(record.target)
            try after.check(record.target)
            guard after.versionString == record.versionString, after.buildNumber == record.buildNumber else {
                throw ReleaseWorkflowError.identityChanged
            }
            updateReviewStatus(&record, snapshot: after)
            if after.currentlySubmitted && Self.submittedStates.contains(ASCReleaseStatus.normalize(after.appleState)) && isConfirmedSubmission(after, record: record) {
                record.state = .submitted
            }
            record.updatedAt = Date()
            try save(record)
            return record
        } catch {
            // Do not store raw Apple/CLI bodies, cookies or demo credentials.
            record = try load(operationID)
            // A competing review can appear after validation but before the
            // create intent. Never clear a pending write or a resumed draft.
            if case ReleaseWorkflowError.reviewConflict = error,
               record.submissionProgress?.phase == .checkingExisting, record.submissionID == nil,
               record.resubmission == nil, resumeSubmissionID == nil {
                record.state = .prepared
                record.validation = nil
                record.submissionProgress = nil
                record.lastErrorCode = "review_conflict"
                record.nextAction = "inspectReviewStatus"
                record.updatedAt = Date()
                try save(record)
                throw error
            }
            let diagnostic = ReleaseSubmissionDiagnostic.make(error, phase: record.submissionProgress?.phase)
            record.lastDiagnostic = diagnostic
            if record.hasItemConflict {
                record.validation = nil
                record.lastErrorCode = "submission_item_rejected"
                record.nextAction = "inspectReviewStatus"
            } else {
                record.lastErrorCode = record.submissionProgress?.phase == .acknowledged ? "submission_accepted_status_unverified" : "submission_outcome_unknown"
            }
            record.updatedAt = Date()
            try save(record)
            throw ReleaseWorkflowError.submissionFailed(diagnostic)
        }
    }

    private func persistSubmissionProgress(operationID: String, progress: ReleaseSubmissionProgress) throws {
        var record = try load(operationID)
        guard record.state == .submissionPending,
              progress.submissionID.map(ReleaseWorkflowTarget.validID) ?? true,
              progress.submissionItemID.map(ReleaseWorkflowTarget.validID) ?? true,
              progress.reviewItemID.map(ReleaseWorkflowTarget.validID) ?? true,
              record.submissionID == nil || progress.submissionID == record.submissionID,
              record.submissionItemID == nil || progress.submissionItemID == nil || record.submissionItemID == progress.submissionItemID else {
            throw ReleaseWorkflowError.unsafeState
        }
        if progress.phase == .resolvingReviewItem || progress.phase == .reviewItemResolved {
            guard let id = progress.resolvedItemID, record.resubmission?.itemIDsToResolve?.contains(id) == true,
                  ReleaseWorkflowTarget.validID(id) else { throw ReleaseWorkflowError.unsafeState }
        } else if progress.resolvedItemID != nil { throw ReleaseWorkflowError.unsafeState }
        if progress.phase == .addingReviewItem || progress.phase == .reviewItemAdded {
            guard let item = progress.reviewItem, record.target.reviewItems.contains(item),
                  progress.submissionID != nil,
                  (progress.phase == .addingReviewItem && progress.reviewItemID == nil) ||
                    (progress.phase == .reviewItemAdded && progress.reviewItemID != nil) else {
                throw ReleaseWorkflowError.unsafeState
            }
            if let itemID = progress.reviewItemID {
                var itemIDs = record.reviewItemIDs ?? [:]
                guard itemIDs[item.key] == nil || itemIDs[item.key] == itemID,
                      !itemIDs.contains(where: { $0.key != item.key && $0.value == itemID }),
                      itemID != record.submissionItemID else { throw ReleaseWorkflowError.unsafeState }
                itemIDs[item.key] = itemID
                record.reviewItemIDs = itemIDs
            }
        } else if progress.reviewItem != nil || progress.reviewItemID != nil {
            throw ReleaseWorkflowError.unsafeState
        }
        record.submissionProgress = progress
        record.submissionID = progress.submissionID ?? record.submissionID
        record.submissionItemID = progress.submissionItemID ?? record.submissionItemID
        record.updatedAt = Date()
        try save(record)
    }

    private func validateLocked(_ input: ReleaseWorkflowRecord, allowingDraft: String? = nil) async throws -> ReleaseWorkflowRecord {
        var record = input
        do {
            let before = try await api.snapshot(record.target)
            try checkUnchanged(before, record: record, allowingDraft: allowingDraft)
            var validation = try await api.readiness(record.target, resubmission: record.resubmission)
            if record.hasItemConflict { validation.checkedAfterItemConflict = true }
            let after = try await api.snapshot(record.target)
            try checkUnchanged(after, record: record, allowingDraft: allowingDraft)
            record.validation = validation
            record.state = input.state == .submissionPending ? .submissionPending : (validation.ready ? .validated : .prepared)
            record.lastErrorCode = validation.ready ? nil : "readiness_blocked"
            updateReviewStatus(&record, snapshot: after)
            if record.resubmission != nil { record.nextAction = validation.ready ? "confirmResubmission" : "completeReadinessChecks" }
            if record.draftRefresh != nil || record.hasItemConflict {
                record.nextAction = validation.ready ? "confirmDraftContinuation" : "completeReadinessChecks"
            }
            record.updatedAt = Date()
            try save(record)
            return record
        } catch {
            if input.state == .submissionPending {
                record.state = .submissionPending
                record.resumableSubmissionID = nil
                record.refreshableSubmissionID = nil
                record.ageRatingCorrection = nil
            }
            else if case ReleaseWorkflowError.contentChanged = error { record.state = .needsPreparation }
            else if case SearchMediaError.mismatch = error { record.state = .needsPreparation }
            else { record.state = .prepared }
            record.validation = nil
            if error is SearchMediaError {
                record.lastErrorCode = "check_search_media"
                record.nextAction = "inspectSearchMedia"
            } else if case ReleaseWorkflowError.reviewConflict = error {
                record.lastErrorCode = "review_conflict"
                record.nextAction = "inspectReviewStatus"
            } else {
                record.lastErrorCode = "preflight_failed"
            }
            record.updatedAt = Date()
            try save(record)
            throw error
        }
    }

    private func canResumeResubmission(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord) -> Bool {
        guard record.state == .submissionPending, let binding = record.resubmission, binding.matches(snapshot),
              let progress = record.submissionProgress else { return false }
        switch progress.phase {
        case .verifyingContent, .reviewItemResolved: break
        case .resolvingReviewItem:
            // A read proves the resolution took effect; an unresolved item after
            // timeout does not prove the write failed and may not be retried.
            guard let id = progress.resolvedItemID, snapshot.submissionItemStates[id] == "READY_FOR_REVIEW" else { return false }
        default: return false
        }
        return (try? checkUnchanged(snapshot, record: record)) != nil
    }

    private func canResume(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord) -> Bool {
        snapshot.matchesContentDigest(record.contentDigest, fingerprintVersion: record.contentFingerprintVersion)
            && resumableDraftMatches(snapshot, record: record)
    }

    private func describeResumableDraft(_ record: inout ReleaseWorkflowRecord, snapshot: ReleaseWorkflowSnapshot) {
        record.resumableSubmissionID = snapshot.submissionID
        record.refreshableSubmissionID = nil
        record.requiresLegacyRecoveryConfirmation = record.submissionProgress == nil ? true : nil
        record.ageRatingCorrection = record.draftRefresh?.correction
        record.lastErrorCode = "submission_draft_requires_confirmation"
        if record.draftRefresh != nil || record.hasItemConflict {
            if let validation = record.validation {
                record.nextAction = validation.ready ? "confirmDraftContinuation" : "completeReadinessChecks"
                if !validation.ready { record.lastErrorCode = "readiness_blocked" }
            } else {
                record.nextAction = "validateDraftContinuation"
                if record.hasItemConflict { record.lastErrorCode = "submission_item_rejected" }
            }
        }
    }

    private func draftCorrection(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord) -> ReleaseAgeRatingCorrection? {
        guard record.state == .submissionPending, record.contentFingerprintVersion == 2,
              record.contentDigest != snapshot.contentDigest,
              let correction = snapshot.priorIncompleteAgeRatings[record.contentDigest],
              let id = record.submissionID, record.submissionProgress?.submissionID == id,
              snapshot.submissionID == id, snapshot.submissionState == "READY_FOR_REVIEW",
              resumableDraftMatches(snapshot, record: record) else { return nil }
        return correction
    }

    private func resumableDraftMatches(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord) -> Bool {
        // Legacy journals have no phase; an explicit ID confirmation can recover
        // their unique unchanged draft. A known final PATCH intent is never replayed.
        guard record.resubmission == nil,
              let id = snapshot.submissionID, snapshot.canResumeSubmission,
              snapshot.releaseType == record.mode.rawValue,
              knownSubmissionItemsMatch(snapshot, record: record) else { return false }
        if !snapshot.submissionItemsComplete {
            // An empty or partial draft cannot identify its owner. Only a saved
            // successful create response proves that this operation owns it.
            guard record.submissionID == id, record.submissionProgress != nil else { return false }
        }
        if let progress = record.submissionProgress {
            switch progress.phase {
            case .creatingSubmission: break // The create reply may have been lost.
            case .submissionCreated, .versionAdded, .reviewItemAdded, .verifyingContent:
                guard record.submissionID != nil else { return false }
            case .addingVersion:
                guard record.submissionID != nil,
                      snapshot.submissionItemID != nil || lastWriteWasRejected(record) else { return false }
            case .addingReviewItem:
                guard record.submissionID != nil, let item = progress.reviewItem,
                      snapshot.reviewItemIDs[item.key] != nil || lastWriteWasRejected(record) else { return false }
            case .settingReleaseMode, .checkingExisting, .submitting, .acknowledged, .resolvingReviewItem, .reviewItemResolved: return false
            }
            guard record.submissionID == nil || record.submissionID == id,
                  record.submissionItemID == nil || record.submissionItemID == snapshot.submissionItemID else { return false }
        }
        do { try checkBoundRelease(snapshot, record: record, allowingDraft: id); return true }
        catch { return false }
    }

    private func isConfirmedSubmission(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord) -> Bool {
        guard let id = record.submissionID, snapshot.submissionID == id,
              snapshot.submissionItemsComplete,
              record.target.reviewItems.isEmpty || snapshot.submissionItemID != nil,
              Set(snapshot.reviewItemIDs.keys) == Set(record.target.reviewItems.map(\.key)),
              knownSubmissionItemsMatch(snapshot, record: record),
              ["WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES", "COMPLETING", "COMPLETE"].contains(snapshot.submissionState ?? ""),
              record.submissionItemID == nil || snapshot.submissionItemID == record.submissionItemID else { return false }
        return true
    }

    private func lastWriteWasRejected(_ record: ReleaseWorkflowRecord) -> Bool {
        guard let diagnostic = record.lastDiagnostic, diagnostic.phase == record.submissionProgress?.phase,
              diagnostic.category == "apple_request_rejected", let status = diagnostic.apple?.httpStatus else { return false }
        // A timeout status is still an uncertain effect, even when represented
        // as an HTTP client error. Missing items alone never prove failure.
        return (400..<500).contains(status) && status != 408
    }

    private func knownSubmissionItemsMatch(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord) -> Bool {
        let expected = Set(record.target.reviewItems.map(\.key))
        guard Set(snapshot.reviewItemIDs.keys).isSubset(of: expected),
              snapshot.reviewItemIDs.values.allSatisfy(ReleaseWorkflowTarget.validID),
              Set(snapshot.reviewItemIDs.values).count == snapshot.reviewItemIDs.count,
              !snapshot.reviewItemIDs.values.contains(where: { $0 == snapshot.submissionItemID }),
              record.submissionItemID == nil || record.submissionItemID == snapshot.submissionItemID,
              (record.reviewItemIDs ?? [:]).allSatisfy({ snapshot.reviewItemIDs[$0.key] == $0.value }) else { return false }
        return true
    }

    private func checkUnchanged(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord, allowingDraft: String? = nil) throws {
        try checkBoundRelease(snapshot, record: record, allowingDraft: allowingDraft)
        if let prepared = record.searchMedia, prepared != snapshot.searchMedia {
            let mismatch = prepared.first { !snapshot.searchMedia.contains($0) } ?? snapshot.searchMedia.first { !prepared.contains($0) }
            if let mismatch { throw SearchMediaError.mismatch(mismatch.locale) }
        }
        guard snapshot.matchesContentDigest(record.contentDigest, fingerprintVersion: record.contentFingerprintVersion) else {
            throw ReleaseWorkflowError.contentChanged
        }
    }

    private func checkBoundRelease(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord, allowingDraft: String?) throws {
        try snapshot.check(record.target)
        let ownResubmission = record.resubmission.map { binding in
            binding.matches(snapshot) && snapshot.releaseType == record.mode.rawValue
        } ?? false
        if record.resubmission != nil && !ownResubmission { throw ReleaseWorkflowError.uncertainOutcome }
        let ownDraft = ownResubmission || (allowingDraft != nil && snapshot.submissionID == allowingDraft && snapshot.canResumeSubmission &&
            snapshot.releaseType == record.mode.rawValue)
        if let allowingDraft, !ownDraft || snapshot.submissionID != allowingDraft { throw ReleaseWorkflowError.uncertainOutcome }
        guard (ASCReleaseStatus.isEditable(snapshot.appleState) || (ownDraft && ["READY_FOR_REVIEW", "ACCEPTED"].contains(ASCReleaseStatus.normalize(snapshot.appleState)))), snapshot.versionString == record.versionString,
              snapshot.buildNumber == record.buildNumber else {
            throw ReleaseWorkflowError.contentChanged
        }
        guard !snapshot.hasSubmissionConflict || ownDraft else { throw ReleaseWorkflowError.reviewConflict }
        if ownDraft && !knownSubmissionItemsMatch(snapshot, record: record) { throw ReleaseWorkflowError.uncertainOutcome }
    }

    private func canPrepareResubmission(_ snapshot: ReleaseWorkflowSnapshot, record: ReleaseWorkflowRecord, resolveRejectedItems: Bool = false) -> Bool {
        record.state == .submitted && record.submissionProgress?.phase == .acknowledged &&
            (snapshot.canResubmitSubmission || (resolveRejectedItems && snapshot.canResolveSubmission)) && snapshot.submissionID == record.submissionID &&
            snapshot.submissionItemID != nil && snapshot.submissionItemID == record.submissionItemID &&
            snapshot.reviewItemIDs == (record.reviewItemIDs ?? [:]) &&
            snapshot.submissionItemsComplete && snapshot.reviewProductsReady &&
            snapshot.attachedBuildID == record.target.buildID && snapshot.buildValid &&
            snapshot.versionString == record.versionString && snapshot.buildNumber == record.buildNumber &&
            snapshot.releaseType == record.mode.rawValue && knownSubmissionItemsMatch(snapshot, record: record) &&
            Set(snapshot.reviewItemIDs.keys) == Set(record.target.reviewItems.map(\.key))
    }

    private func updateReviewStatus(_ record: inout ReleaseWorkflowRecord, snapshot: ReleaseWorkflowSnapshot) {
        record.appleState = snapshot.appleState
        record.submissionState = snapshot.submissionState
        record.submissionItemStates = snapshot.submissionItemStates
        record.resolvableSubmissionID = snapshot.canResolveSubmission && canPrepareResubmission(snapshot, record: record, resolveRejectedItems: true) ? snapshot.submissionID : nil
        record.reviewOutcome = snapshot.submissionState == "UNRESOLVED_ISSUES" ? "issuesUnresolved" : (snapshot.currentlySubmitted ? "submitted" : "notSubmitted")
        record.nextAction = record.resolvableSubmissionID != nil ? "resolveReviewIssues" : (snapshot.currentlySubmitted ? "waitForApple" : "inspectReviewStatus")
        record.resubmittableSubmissionID = canPrepareResubmission(snapshot, record: record) ? snapshot.submissionID : nil
        if record.resubmittableSubmissionID != nil { record.lastErrorCode = "resubmission_requires_preparation"; record.nextAction = "prepareResubmission" }
        else if record.state == .submitted && snapshot.submissionState == "UNRESOLVED_ISSUES" {
            record.lastErrorCode = "review_issues_require_resolution"
        }
    }

    private func checkAccount(_ account: String, target: ReleaseWorkflowTarget) throws {
        guard account == target.accountKey, api.accountKey == target.accountKey else { throw ReleaseWorkflowError.accountChanged }
    }

    private func requireActive(_ record: ReleaseWorkflowRecord) throws -> ReleaseWorkflowRecord {
        guard try activeRecord(record.target)?.operationID == record.operationID else { throw ReleaseWorkflowError.unsafeState }
        return try load(record.operationID)
    }

    private static let submittedStates = ReleaseWorkflowSnapshot.submittedAppleStates

    private struct Confirmation: Encodable {
        let target: ReleaseWorkflowTarget
        let mode: ReleaseWorkflowMode
        let operationID: String
        let versionString: String
        let buildNumber: String
        let contentDigest: String
        var contentFingerprintVersion: Int? = nil
        var resubmission: ReleaseResubmissionBinding? = nil
        var draftRefresh: ReleaseDraftRefreshBinding? = nil
    }

    static func digest<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
    }

    private func scope(_ target: ReleaseWorkflowTarget) -> String {
        scope(account: target.accountKey, app: target.appID, platform: target.platform)
    }

    private func scope(account: String, app: String, platform: String) -> String {
        SHA256.hash(data: Data("\(account)|\(app)|\(platform)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func activeURL(_ target: ReleaseWorkflowTarget) -> URL { directory.appendingPathComponent("active-\(scope(target)).txt") }

    private func activeRecord(_ target: ReleaseWorkflowTarget) throws -> ReleaseWorkflowRecord? {
        try activeRecord(at: activeURL(target))
    }

    private func activeRecord(at url: URL) throws -> ReleaseWorkflowRecord? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try rejectSymlink(url)
        let id = try String(contentsOf: url, encoding: .utf8)
        return try load(id)
    }

    private func load(_ id: String) throws -> ReleaseWorkflowRecord {
        guard UUID(uuidString: id) != nil else { throw ReleaseWorkflowError.unknownOperation }
        let url = directory.appendingPathComponent("\(id.lowercased()).json")
        try rejectSymlink(url)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ReleaseWorkflowError.unknownOperation }
        var record = try JSONDecoder().decode(ReleaseWorkflowRecord.self, from: Data(contentsOf: url))
        guard record.operationID == id.lowercased() else { throw ReleaseWorkflowError.unsafeState }
        try record.target.validate()
        let itemIDs = record.reviewItemIDs ?? [:]
        guard Set(itemIDs.keys).isSubset(of: Set(record.target.reviewItems.map(\.key))),
              itemIDs.values.allSatisfy(ReleaseWorkflowTarget.validID),
              Set(itemIDs.values).count == itemIDs.count,
              !itemIDs.values.contains(where: { $0 == record.submissionItemID }) else { throw ReleaseWorkflowError.unsafeState }
        if let binding = record.resubmission {
            guard UUID(uuidString: binding.previousOperationID) != nil, binding.previousOperationID != record.operationID,
                  ReleaseWorkflowTarget.validID(binding.submissionID), ReleaseWorkflowTarget.validID(binding.submissionItemID),
                  record.submissionID == binding.submissionID, record.submissionItemID == binding.submissionItemID,
                  itemIDs == binding.reviewItemIDs,
                  Set(itemIDs.keys) == Set(record.target.reviewItems.map(\.key)),
                  binding.itemIDsToResolve.map({ Set($0).count == $0.count && Set($0).isSubset(of: Set([binding.submissionItemID] + Array(binding.reviewItemIDs.values))) && $0.allSatisfy { binding.itemStates?[$0] == "REJECTED" } }) ?? true,
                  binding.itemStates.map({ Set($0.keys) == Set([binding.submissionItemID] + Array(binding.reviewItemIDs.values)) }) ?? true else { throw ReleaseWorkflowError.unsafeState }
        }
        guard record.contentFingerprintVersion == nil || record.contentFingerprintVersion == 2 else { throw ReleaseWorkflowError.unsafeState }
        if let refresh = record.draftRefresh {
            guard record.resubmission == nil, record.contentFingerprintVersion == 2,
                  ReleaseWorkflowTarget.validID(refresh.submissionID), refresh.submissionID == record.submissionID else {
                throw ReleaseWorkflowError.unsafeState
            }
        }
        let expected = try Self.digest(Confirmation(target: record.target, mode: record.mode, operationID: record.operationID,
            versionString: record.versionString, buildNumber: record.buildNumber, contentDigest: record.contentDigest,
            contentFingerprintVersion: record.contentFingerprintVersion, resubmission: record.resubmission, draftRefresh: record.draftRefresh))
        guard expected == record.confirmationDigest else { throw ReleaseWorkflowError.unsafeState }
        if record.hasItemConflict, let check = record.validation, check.checkedAfterItemConflict != true {
            // A pre-upgrade green result cannot prove the rejected draft was rechecked.
            record.validation = nil
            record.lastErrorCode = "submission_item_rejected"
            record.nextAction = record.resumableSubmissionID == nil ? "inspectReviewStatus" : "validateDraftContinuation"
        }
        return record
    }

    private func save(_ record: ReleaseWorkflowRecord) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(encoder.encode(record), to: directory.appendingPathComponent("\(record.operationID).json"))
    }

    private func write(_ data: Data, to url: URL) throws {
        try rejectSymlink(url)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw ReleaseWorkflowError.storage }
        defer { Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw ReleaseWorkflowError.storage }
        let parent = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY)
        guard parent >= 0 else { throw ReleaseWorkflowError.storage }
        defer { Darwin.close(parent) }
        guard fsync(parent) == 0 else { throw ReleaseWorkflowError.storage }
    }

    private func rejectSymlink(_ url: URL) throws {
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw ReleaseWorkflowError.storage }
    }

    /// App-level declarations and storefronts are shared by every platform on this Apple record.
    /// Use the same filesystem locks as prepare/submit, including across MCP connections.
    func withStoreEdit<T>(account: String, app: String, platform: String, appWide: Bool,
                          operationID: String?, editsProduct: Bool = false, edit: () async throws -> T) async throws -> T {
        let platforms = appWide ? ["IOS", "MAC_OS", "TV_OS", "VISION_OS"] : [platform]
        var held: [Int32] = []
        defer { for fd in held { release(fd) } }
        for item in platforms {
            let key = scope(account: account, app: app, platform: item)
            held.append(try acquire(scope: key))
            let active = try activeRecord(at: directory.appendingPathComponent("active-\(key).txt"))
            if item == platform, let operationID, active?.operationID != operationID {
                throw ReleaseWorkflowError.identityChanged
            }
            guard let active else { continue }
            switch active.state {
            case .attachmentPending, .releaseModePending: throw ReleaseWorkflowError.busy
            case .submissionPending:
                // Media and purchase availability are fingerprinted. Editing it here would invalidate the confirmed Apple draft.
                guard appWide, !editsProduct else { throw ReleaseWorkflowError.contentChanged }
                guard active.operationID == operationID, active.submissionID != nil,
                      active.resumableSubmissionID == active.submissionID,
                      let phase = active.submissionProgress?.phase,
                      phase != .submitting, phase != .acknowledged else { throw ReleaseWorkflowError.uncertainOutcome }
            case .submitted where active.operationID == operationID: throw ReleaseWorkflowError.unsafeState
            default: break
            }
        }
        return try await edit()
    }

    private func acquire(_ target: ReleaseWorkflowTarget) throws -> Int32 {
        try acquire(scope: scope(target))
    }

    private func acquire(scope key: String) throws -> Int32 {
        try rejectSymlink(directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("lock-\(key)").path
        let fd = Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ReleaseWorkflowError.storage }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(fd); throw ReleaseWorkflowError.busy }
        return fd
    }

    private func release(_ fd: Int32) { _ = flock(fd, LOCK_UN); Darwin.close(fd) }
}

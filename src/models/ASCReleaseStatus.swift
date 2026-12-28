import Foundation

struct DashboardVersionInfo: Codable, Hashable, Sendable {
    let version: String
    let buildNumber: String?

    var buildID: String? = nil

    /// A new marketing version can restart build numbering. Only compare
    /// build numbers within the same numeric version.
    func compared(to other: Self) -> ComparisonResult? {
        guard let versionOrder = BuildArtifactMetadata.compareNumbers(version, other.version) else { return nil }
        guard versionOrder == .orderedSame else { return versionOrder }
        guard let buildNumber, let otherNumber = other.buildNumber else { return nil }
        return BuildArtifactMetadata.compareNumbers(buildNumber, otherNumber)
    }

    init?(version: String?, buildNumber: String?, buildID: String? = nil) {
        self.buildID = buildID
        guard let version = version?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty else { return nil }
        self.version = version
        let build = buildNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.buildNumber = build.flatMap { $0.isEmpty ? nil : $0 }
    }
}

struct ASCDashboardProjectStatus: Codable, Sendable, Equatable {
    let isLiveOnStore: Bool
    let isPendingReview: Bool
    let isRejected: Bool
    let storeAvailability: ASCStoreAvailability?
    var platformSummaries: [String: String]? = nil
    var versionsByPlatform: [String: DashboardVersionInfo]? = nil
    // An attached binary alone can belong to TestFlight or an unsent draft.
    // Unknown in old caches until the next successful status read.
    var submittedPlatforms: Set<String>? = nil

    /// Cache only language-independent codes. Older snapshots stored these
    /// system-owned labels in German or English; translate them at display time
    /// without rewriting the cache or interpreting arbitrary user content.
    var localizedPlatformSummaries: [String: String]? {
        platformSummaries?.mapValues { value in
            switch value {
            case "REJECTED", "Abgelehnt", "Rejected": return L10n.tr("Abgelehnt")
            case "IN_REVIEW", "In Prüfung", "In Review", "In review": return L10n.tr("In Prüfung")
            case "LIVE_ON_STORE", "Live": return "Live"
            case "APPROVED", "Freigegeben", "Approved": return L10n.tr("Freigegeben")
            case "UNAVAILABLE_ON_STORE", "Nicht im Store", "Not in Store", "Not in store": return L10n.tr("Nicht im Store")
            case "UNPUBLISHED", "Nicht veröffentlicht", "Not Published", "Not published": return L10n.tr("Nicht veröffentlicht")
            default: return value
            }
        }
    }

    var isUnavailableOnStore: Bool { storeAvailability == .unavailable }

    init(isLiveOnStore: Bool, isPendingReview: Bool, isRejected: Bool, storeAvailability: ASCStoreAvailability? = nil) {
        self.isLiveOnStore = isLiveOnStore && storeAvailability != .unavailable
        self.isPendingReview = isPendingReview
        self.isRejected = isRejected
        self.storeAvailability = storeAvailability
    }

    static let empty = ASCDashboardProjectStatus(
        isLiveOnStore: false,
        isPendingReview: false,
        isRejected: false
    )

    init(versions: [ASCAppStoreVersion], availability: ASCStoreAvailability? = nil) {
        storeAvailability = availability
        // A newer release on one platform must not hide another platform's review.
        let platforms = Dictionary(grouping: versions) { version in
            let code = ASCReleaseStatus.normalize(version.attributes.platform)
            return code.isEmpty ? "UNKNOWN" : code
        }
        if platforms.count > 1 {
            let byPlatform = platforms.mapValues { ASCDashboardProjectStatus(versions: $0, availability: availability) }
            versionsByPlatform = byPlatform.compactMapValues { $0.versionsByPlatform?.values.first }
            submittedPlatforms = Set(byPlatform.values.flatMap { $0.submittedPlatforms ?? [] })
            platformSummaries = byPlatform.mapValues { status in
                if status.isRejected { return "REJECTED" }
                if status.isPendingReview { return "IN_REVIEW" }
                if status.isLiveOnStore { return availability == .available ? "LIVE_ON_STORE" : "APPROVED" }
                if status.isUnavailableOnStore { return "UNAVAILABLE_ON_STORE" }
                return "UNPUBLISHED"
            }
            let statuses = Array(byPlatform.values)
            isLiveOnStore = statuses.contains { $0.isLiveOnStore }
            isPendingReview = statuses.contains { $0.isPendingReview }
            isRejected = statuses.contains { $0.isRejected }
            return
        }
        let sortedVersions = ASCReleaseStatus.sortedVersionsByRecency(versions)
        // Removal or replacement is a publication boundary too: an older ready
        // version and older review outcomes no longer describe this platform.
        let publishedIndex = sortedVersions.firstIndex {
            ASCReleaseStatus.publishedStates.contains(
                ASCReleaseStatus.normalize($0.attributes.effectiveState)
            )
        }
        let actionable = sortedVersions.prefix(publishedIndex ?? sortedVersions.count).first { version in
            let state = ASCReleaseStatus.normalize(version.attributes.effectiveState)
            return ASCReleaseStatus.pendingReviewStates.contains(state)
                || ASCReleaseStatus.rejectedStates.contains(state)
        }

        let published = publishedIndex.map { sortedVersions[$0] }
        isLiveOnStore = ASCReleaseStatus.isLive(published?.attributes.effectiveState) && availability != .unavailable
        let actionableState = ASCReleaseStatus.normalize(actionable?.attributes.effectiveState)
        isPendingReview = ASCReleaseStatus.pendingReviewStates.contains(actionableState)
        isRejected = ASCReleaseStatus.rejectedStates.contains(actionableState)

        // Use the very version behind the visible status. An unsubmitted
        // draft must never supply the numbers for a live or removed version.
        versionsByPlatform = [:]
        submittedPlatforms = []
        if let platform = platforms.keys.first, let selected = actionable ?? published ?? sortedVersions.first {
            let state = ASCReleaseStatus.normalize(selected.attributes.effectiveState)
            if ASCReleaseStatus.hasAppReviewEvidence(state) {
                submittedPlatforms?.insert(platform)
            }
            versionsByPlatform?[platform] = DashboardVersionInfo(
                version: selected.attributes.versionString, buildNumber: selected.attachedBuildNumber, buildID: selected.attachedBuildID)
        }
    }
}

struct ASCDashboardSummary: Codable, Sendable, Equatable {
    var liveCount: Int
    var pendingCount: Int
    var rejectedCount: Int

    static let empty = ASCDashboardSummary(liveCount: 0, pendingCount: 0, rejectedCount: 0)

    mutating func include(_ projectStatus: ASCDashboardProjectStatus) {
        if projectStatus.isLiveOnStore {
            liveCount += 1
        }
        if projectStatus.isPendingReview {
            pendingCount += 1
        }
        if projectStatus.isRejected {
            rejectedCount += 1
        }
    }
}

enum ASCReleaseStatus {
    static let liveStates: Set<String> = [ "READY_FOR_SALE", "READY_FOR_DISTRIBUTION" ]

    static let removedStates: Set<String> = [
        "REMOVED_FROM_SALE",
        "DEVELOPER_REMOVED_FROM_SALE",
    ]

    static let publishedStates = liveStates.union(removedStates).union(["REPLACED_WITH_NEW_VERSION"])

    static func inferredPlatform(from versions: [ASCAppStoreVersion]) -> ProjectPlatform? {
        guard !versions.isEmpty else { return nil }
        let names = Set(versions.map { normalize($0.attributes.platform) })
        guard names.count == 1, let name = names.first else { return nil }
        return ProjectPlatform.allCases.first { $0.ascPlatformValue == name }
    }

    static func versions(_ versions: [ASCAppStoreVersion], for platform: ProjectPlatform?) -> [ASCAppStoreVersion] {
        guard let platform else { return versions }
        return versions.filter { normalize($0.attributes.platform) == platform.ascPlatformValue }
    }

    /// Store versions are one to three numeric components, strictly increasing.
    static func newVersionError(_ value: String, history: [ASCAppStoreVersion]) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ReleaseAutomationService.compareVersions(value, value) != nil else {
            return L10n.tr("Die Version muss aus ein bis drei Zahlengruppen bestehen, z. B. 1.4.2.")
        }
        for previous in history {
            guard let order = ReleaseAutomationService.compareVersions(value, previous.attributes.versionString) else {
                return L10n.tr("Die vorhandene Version \(previous.attributes.versionString) konnte nicht verglichen werden.")
            }
            guard order == .orderedDescending else {
                return L10n.tr("Die neue Version muss höher als \(previous.attributes.versionString) sein.")
            }
        }
        return nil
    }

    static let pendingReviewStates: Set<String> = [
        "ACCEPTED",
        "IN_REVIEW",
        "PENDING_APPLE_RELEASE",
        "PENDING_DEVELOPER_RELEASE",
        "PROCESSING",
        "PROCESSING_FOR_APP_STORE",
        "PROCESSING_FOR_DISTRIBUTION",
        "WAITING_FOR_REVIEW",
    ]

    static let rejectedStates: Set<String> = [
        "INVALID_BINARY",
        "METADATA_REJECTED",
        "REJECTED",
    ]

    /// Only states reached through App Review qualify as a comparison baseline.
    /// READY_FOR_REVIEW and PREPARE_FOR_SUBMISSION can already have an attached build.
    static func hasAppReviewEvidence(_ state: String) -> Bool {
        publishedStates.contains(state) || pendingReviewStates.contains(state) ||
            state == "REJECTED" || state == "METADATA_REJECTED"
    }

    static let editableStates: Set<String> = Set([
        "DEVELOPER_REJECTED",
        "PREPARE_FOR_SUBMISSION",
    ]).union(rejectedStates)

    static let lockedStates: Set<String> = liveStates.union(removedStates).union(pendingReviewStates)

    static func submissionHistoryEventType(forVersionState state: String?) -> ASCSubmissionHistoryEventType? {
        switch normalize(state) {
        case "WAITING_FOR_REVIEW":
            return .submitted
        case "IN_REVIEW":
            return .inReview
        case "PROCESSING", "PROCESSING_FOR_APP_STORE", "PROCESSING_FOR_DISTRIBUTION":
            return .processing
        case "ACCEPTED", "PENDING_DEVELOPER_RELEASE":
            return .accepted
        case "READY_FOR_SALE", "READY_FOR_DISTRIBUTION":
            return .live
        case "INVALID_BINARY":
            return .submissionError
        case "METADATA_REJECTED", "REJECTED":
            return .rejected
        case "DEVELOPER_REJECTED":
            return .withdrawn
        case "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE":
            return .removed
        default:
            return nil
        }
    }

    static func reviewSubmissionEventType(forVersionState state: String?) -> ASCSubmissionHistoryEventType {
        if normalize(state) == "INVALID_BINARY" {
            return .submissionError
        }
        return .submitted
    }

    static func isLive(_ state: String?) -> Bool {
        liveStates.contains(normalize(state))
    }

    static func isRemoved(_ state: String?) -> Bool {
        removedStates.contains(normalize(state))
    }

    static func isLocked(_ state: String?) -> Bool {
        lockedStates.contains(normalize(state))
    }

    static func isEditable(_ state: String?) -> Bool {
        editableStates.contains(normalize(state))
    }

    static func isCurrentUpdateCandidate(_ state: String?) -> Bool {
        let normalized = normalize(state)
        return !normalized.isEmpty && !publishedStates.contains(normalized)
    }

    static func normalize(_ state: String?) -> String {
        state?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() ?? ""
    }

    static func sortedVersionsByRecency(_ versions: [ASCAppStoreVersion]) -> [ASCAppStoreVersion] {
        versions.sorted { lhs, rhs in
            let dateComparison = compareDates(lhs.attributes.createdDate, rhs.attributes.createdDate)
            if dateComparison != 0 {
                return dateComparison > 0
            }
            return lhs.id > rhs.id
        }
    }

    static func currentLiveVersion(for versions: [ASCAppStoreVersion]) -> ASCAppStoreVersion? {
        let sortedVersions = sortedVersionsByRecency(versions)
        return sortedVersions.first { liveStates.contains(normalize($0.attributes.appStoreState)) }
    }

    static func currentUpdateVersion(for versions: [ASCAppStoreVersion]) -> ASCAppStoreVersion? {
        currentVersionWindow(for: versions).first { version in
            isCurrentUpdateCandidate(version.attributes.appStoreState)
        }
    }

    static func currentEditableVersion(for versions: [ASCAppStoreVersion]) -> ASCAppStoreVersion? {
        currentVersionWindow(for: versions).first { version in
            isEditable(version.attributes.appStoreState)
        }
    }

    static func defaultSelectedVersion(for versions: [ASCAppStoreVersion]) -> ASCAppStoreVersion? {
        let sortedVersions = sortedVersionsByRecency(versions)
        return currentUpdateVersion(for: sortedVersions)
            ?? currentEditableVersion(for: sortedVersions)
            ?? currentLiveVersion(for: sortedVersions)
            ?? sortedVersions.first
    }

    private static func currentVersionWindow(for versions: [ASCAppStoreVersion]) -> ArraySlice<ASCAppStoreVersion> {
        let sortedVersions = sortedVersionsByRecency(versions)
        guard let liveIndex = sortedVersions.firstIndex(where: {
            liveStates.contains(normalize($0.attributes.appStoreState))
        }) else {
            return sortedVersions[...]
        }

        if liveIndex == 0 {
            return []
        }

        return sortedVersions[..<liveIndex]
    }

    private static func compareDates(_ lhs: String?, _ rhs: String?) -> Int {
        let lhsDate = parseDate(lhs)
        let rhsDate = parseDate(rhs)

        switch (lhsDate, rhsDate) {
        case let (.some(lhsDate), .some(rhsDate)):
            if lhsDate > rhsDate { return 1 }
            if lhsDate < rhsDate { return -1 }
            return 0
        case (.some, .none):
            return 1
        case (.none, .some):
            return -1
        case (.none, .none):
            let lhsValue = lhs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rhsValue = rhs?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if lhsValue > rhsValue { return 1 }
            if lhsValue < rhsValue { return -1 }
            return 0
        }
    }

    static func parseDate(_ value: String?) -> Date? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractionalFormatter.date(from: trimmed) {
            return parsed
        }

        let formatter = ISO8601DateFormatter()
        return formatter.date(from: trimmed)
    }
}

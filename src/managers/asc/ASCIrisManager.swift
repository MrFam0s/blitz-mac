import Foundation
import LocalAuthentication
import Security

private let irisFetchCooldown: TimeInterval = 30

protocol IrisFeedbackService {
    func fetchResolutionCenterThreadPages(appId: String) async throws -> [IrisRawPage]
    func fetchMessagesAndRejectionsPages(threadId: String) async throws -> [IrisRawPage]
}
extension IrisService: IrisFeedbackService {}

private struct ASCIrisFeedbackTarget {
    let context: ASCTabReadTarget
    let selectedVersionID: String?
    let resolvedVersionID: String?
    let focusVersionString: String?

    @MainActor init(_ manager: ASCManager, focusVersionString: String?) {
        context = ASCTabReadTarget(manager)
        selectedVersionID = manager.selectedVersionId
        resolvedVersionID = manager.selectedVersion?.id
        self.focusVersionString = focusVersionString
    }

    @MainActor func matches(_ manager: ASCManager) -> Bool {
        context.matches(manager) && manager.selectedVersionId == selectedVersionID
            && manager.selectedVersion?.id == resolvedVersionID
    }
}

// MARK: - Iris Session (Apple ID cookie-based auth for internal APIs)

extension ASCManager {
    func refreshSubmissionFeedbackIfNeeded() {
        guard let appId = app?.id else { return }
        loadCachedFeedback(appId: appId, versionString: feedbackFocusVersion()?.attributes.versionString)
        loadIrisSession()
        if irisSessionState == .valid {
            Task { await fetchRejectionFeedback() }
        }
    }

    /// Loads cached feedback from disk for the given rejected version. No auth needed.
    func loadCachedFeedback(appId: String, versionString: String? = nil) {
        irisLog("ASCManager.loadCachedFeedback: appId=\(appId) version=\(versionString ?? "all")")
        let projection = IrisArchiveStore.loadProjection(appId: appId)
            ?? IrisFeedbackProjection(appId: appId, cycles: [], lastRebuiltAt: ISO8601DateFormatter().string(from: Date()))
        applyIrisProjection(projection, focusVersionString: versionString)
        rebuildSubmissionHistory(appId: appId)
    }

    func cancelIrisFeedbackLoads() {
        for task in irisFetchTasksByAppId.values { task.cancel() }
        irisFetchTasksByAppId.removeAll()
        irisFetchRequestIDsByAppId.removeAll()
        irisLastFetchedAtByAppId.removeAll()
        isLoadingIrisFeedback = false
    }

    func fetchRejectionFeedback(force: Bool = false, using serviceOverride: (any IrisFeedbackService)? = nil) async {
        let currentAppId = app?.id ?? "nil"
        irisLog("ASCManager.fetchRejectionFeedback: irisService=\(irisService != nil), appId=\(currentAppId), force=\(force)")
        guard app?.id != nil else {
            irisLog("ASCManager.fetchRejectionFeedback: missing app id, returning")
            return
        }

        guard let appId = app?.id, let service = serviceOverride ?? irisService else { return }
        let target = ASCIrisFeedbackTarget(self, focusVersionString: feedbackFocusVersion()?.attributes.versionString)
        guard target.matches(self) else { return }
        if let existingTask = irisFetchTasksByAppId[appId] {
            irisLog("ASCManager.fetchRejectionFeedback: joining in-flight fetch for appId=\(appId)")
            await existingTask.value
            return
        }

        if !force,
           let lastFetchedAt = irisLastFetchedAtByAppId[appId],
           Date().timeIntervalSince(lastFetchedAt) < irisFetchCooldown {
            irisLog("ASCManager.fetchRejectionFeedback: skipping cooldown for appId=\(appId)")
            return
        }

        let requestID = UUID()
        let task: Task<Void, Never> = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRejectionFeedbackFetch(appId: appId, service: service, target: target)
        }
        irisFetchRequestIDsByAppId[appId] = requestID
        irisFetchTasksByAppId[appId] = task
        await task.value
        guard irisFetchRequestIDsByAppId[appId] == requestID else { return }
        irisFetchTasksByAppId[appId] = nil
        irisFetchRequestIDsByAppId[appId] = nil
    }

    private func performRejectionFeedbackFetch(
        appId: String,
        service: any IrisFeedbackService,
        target: ASCIrisFeedbackTarget
    ) async {
        guard target.matches(self) else { return }

        isLoadingIrisFeedback = true
        irisFeedbackError = nil

        var completedFetch = false
        defer {
            if target.matches(self) {
                if completedFetch { irisLastFetchedAtByAppId[appId] = Date() }
                isLoadingIrisFeedback = false
                rebuildSubmissionHistory(appId: appId)
                irisLog("ASCManager.fetchRejectionFeedback: done")
            }
        }

        do {
            let threadPages = try await service.fetchResolutionCenterThreadPages(appId: appId)
            guard target.matches(self) else { return }
            var threadsById: [String: IrisResolutionCenterThread] = [:]
            for page in threadPages {
                let pageThreads = try JSONDecoder().decode(IrisListResponse<IrisResolutionCenterThread>.self, from: page.data).data
                _ = try IrisArchiveStore.project(appId: appId, pages: [page])
                try IrisArchiveStore.recordRawResponse(appId: appId, scopeKey: page.url, data: page.data)
                for thread in pageThreads {
                    threadsById[thread.id] = thread
                }
            }
            let threads = threadsById.values.sorted {
                feedbackDate($0.attributes.createdDate) > feedbackDate($1.attributes.createdDate)
            }
            irisLog("ASCManager.fetchRejectionFeedback: got \(threads.count) threads")
            try await withThrowingTaskGroup(of: [IrisRawPage].self) { group in
                for thread in threads {
                    group.addTask {
                        try await service.fetchMessagesAndRejectionsPages(threadId: thread.id)
                    }
                }

                for try await pages in group {
                    guard target.matches(self) else {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    _ = try IrisArchiveStore.project(appId: appId, pages: pages)
                    for page in pages {
                        try IrisArchiveStore.recordRawResponse(appId: appId, scopeKey: page.url, data: page.data)
                    }
                }
            }

            guard target.matches(self) else { return }
            let projection = try IrisArchiveStore.rebuildProjection(appId: appId)
            resolutionCenterThreads = threads
            applyIrisProjection(projection, focusVersionString: target.focusVersionString)
            completedFetch = true
        } catch let error as IrisError {
            guard target.matches(self) else { return }
            irisLog("ASCManager.fetchRejectionFeedback: IrisError: \(error)")
            if case .sessionExpired = error {
                irisSessionState = .expired
                irisSession = nil
                self.irisService = nil
            } else {
                irisFeedbackError = error.localizedDescription
            }
        } catch {
            guard target.matches(self) else { return }
            irisLog("ASCManager.fetchRejectionFeedback: error: \(error)")
            irisFeedbackError = error.localizedDescription
        }
    }

    func feedbackSelection(for version: ASCAppStoreVersion?) -> IrisFeedbackSelection {
        IrisFeedbackSelection(cycles: irisFeedbackCycles, version: version, knownVersions: appStoreVersions)
    }

    func feedbackCycles(forVersionString versionString: String?) -> [IrisFeedbackCycle] {
        guard let versionString else { return irisFeedbackCycles }
        let candidates = releaseVersions.filter { trimmed($0.attributes.versionString) == trimmed(versionString) }
        guard candidates.count == 1 else { return [] }
        return feedbackSelection(for: candidates[0]).matched
    }

    func hasIrisFeedback(for version: ASCAppStoreVersion) -> Bool {
        // Informational app-wide threads are not a rejection event.
        feedbackSelection(for: version).matched.contains {
            !$0.reasons.isEmpty && IrisFeedbackSelection.versionIDs(for: $0, knownVersions: appStoreVersions).count == 1
        }
    }

    func latestFeedbackCycle(forVersionString versionString: String?) -> IrisFeedbackCycle? {
        feedbackCycles(forVersionString: versionString).sorted {
            feedbackDate($0.occurredAt) > feedbackDate($1.occurredAt)
        }.first
    }

    func feedbackDisplayVersion(from versions: [ASCAppStoreVersion]) -> ASCAppStoreVersion? {
        if let rejectedVersion = versions.first(where: {
            isFeedbackRejectedState($0.attributes.appStoreState)
        }) {
            return rejectedVersion
        }
        if let rejectedVersion = latestRejectedSubmissionVersion(from: versions) {
            return rejectedVersion
        }
        for cycle in irisFeedbackCycles where !cycle.reasons.isEmpty {
            let ids = IrisFeedbackSelection.versionIDs(for: cycle, knownVersions: appStoreVersions)
            guard ids.count == 1 else { continue }
            if let version = versions.first(where: { ids.contains($0.id) }) { return version }
        }
        if let rejectedEvent = submissionHistoryEvents.first(where: { $0.eventType == .rejected }) {
            if let versionId = rejectedEvent.versionId {
                return versions.first(where: { $0.id == versionId })
            }
            let candidates = appStoreVersions.filter { $0.attributes.versionString == rejectedEvent.versionString }
            guard candidates.count == 1 else { return nil }
            return versions.first(where: { $0.id == candidates[0].id })
        }
        return nil
    }

    func loadIrisSession() {
        do {
            // Merely opening Overview must not prompt to unlock saved credentials.
            guard let loaded = try webSessionAccess.load() else {
                irisSessionState = .noSession
                irisSession = nil
                irisService = nil
                irisFeedbackError = nil
                return
            }
            irisSession = loaded
            irisService = IrisService(session: loaded)
            irisSessionState = .valid
            irisFeedbackError = nil
        } catch {
            // A locked or unavailable Keychain cannot establish that the account signed out.
            irisSessionState = .unknown
            irisSession = nil
            irisService = nil
            irisFeedbackError = error.localizedDescription
        }
    }

    func clearIrisSession() {
        irisLog("ASCManager.clearIrisSession")
        let currentSession = irisSession
        cancelPendingWebAuth()
        webSessionAccount = nil
        webSessionLastCheckedAt = nil
        webSessionCheckStatus = .unchecked
        webSessionAccess.defaults.removeObject(forKey: ASCWebSessionVerification.defaultsKey)
        IrisSession.delete()
        Self.removeNativeWebSessionExport(email: currentSession?.email)
        irisSession = nil
        irisService = nil
        irisSessionState = .noSession
        resolutionCenterThreads = []
        if let appId = app?.id {
            let projection = IrisArchiveStore.loadProjection(appId: appId)
                ?? IrisFeedbackProjection(appId: appId, cycles: [], lastRebuiltAt: ISO8601DateFormatter().string(from: Date()))
            applyIrisProjection(projection, focusVersionString: feedbackFocusVersion()?.attributes.versionString)
            rebuildSubmissionHistory(appId: appId)
        }
    }

    private func applyIrisProjection(
        _ projection: IrisFeedbackProjection,
        focusVersionString: String?
    ) {
        let sortedCycles = projection.cycles.sorted {
            feedbackDate($0.occurredAt) > feedbackDate($1.occurredAt)
        }
        irisFeedbackCycles = sortedCycles
        // The archive projection is the only source of truth. The thread summaries
        // shown in UI are derived from those cycles so we do not maintain parallel caches.
        resolutionCenterThreads = sortedCycles.compactMap { cycle in
            return IrisResolutionCenterThread(
                id: cycle.id,
                attributes: .init(
                    state: nil,
                    createdDate: cycle.threadCreatedAt ?? cycle.occurredAt,
                    lastMessageResponseDate: cycle.lastMessageAt
                )
            )
        }

        let activeCycle = latestFeedbackCycle(forVersionString: focusVersionString)
            ?? latestFeedbackCycle(forVersionString: nil)

        if activeCycle == nil {
            irisLog("ASCManager.applyIrisProjection: no focused cycle for version \(focusVersionString ?? "all")")
        } else {
            irisLog("ASCManager.applyIrisProjection: loaded \(sortedCycles.count) cycles, active=\(activeCycle?.id ?? "nil")")
        }
    }

    private func feedbackFocusVersion() -> ASCAppStoreVersion? {
        let rejectedVersion = appStoreVersions.first(where: {
            isFeedbackRejectedState($0.attributes.appStoreState)
        })
        let pendingVersion = appStoreVersions.first(where: {
            isFeedbackPendingState($0.attributes.appStoreState)
        })
        return rejectedVersion ?? pendingVersion
    }

    private func isFeedbackRejectedState(_ state: String?) -> Bool {
        let normalized = trimmed(state).uppercased()
        return normalized == "REJECTED" || normalized == "METADATA_REJECTED"
    }

    private func isFeedbackPendingState(_ state: String?) -> Bool {
        let normalized = trimmed(state).uppercased()
        guard !normalized.isEmpty else { return false }
        return normalized != "READY_FOR_SALE"
            && normalized != "REMOVED_FROM_SALE"
            && normalized != "DEVELOPER_REMOVED_FROM_SALE"
    }

    private func feedbackDate(_ iso: String?) -> Date {
        irisArchiveSortDate(iso)
    }
}

struct IrisSession: Codable, Sendable {
    var cookies: [IrisCookie]
    var email: String?
    var capturedAt: Date
    var providerId: Int64? = nil
    var publicProviderId: String? = nil
    var providerName: String? = nil
    var importEvidence: ASCWebSessionImportEvidence? = nil

    func hasVerifiedImport(requireDeveloperPortal: Bool = false) -> Bool {
        guard let email, let provider = publicProviderId, let evidence = importEvidence else { return false }
        return evidence.satisfies(requireDeveloperPortal: requireDeveloperPortal)
            && evidence.appleId.caseInsensitiveCompare(email.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            && evidence.providerId == provider
    }

    struct IrisCookie: Codable, Sendable {
        let name: String
        let value: String
        let domain: String
        let path: String
        var expires: Date? = nil
        var secure: Bool? = nil
        var httpOnly: Bool? = nil
    }

    private static let keychainService = "dev.blitz.iris-session"
    private static let keychainAccount = "iris-cookies"

    /// An automatic check must never open a Keychain access dialog.
    static func loadFromKeychain() throws -> IrisSession? {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecUseAuthenticationContext as String: context,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return try JSONDecoder().decode(IrisSession.self, from: data)
    }

    func save() throws {
        let data = try JSONEncoder().encode(self)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        // Preserve the old native session when an update is denied; never
        // delete the only working copy before a replacement can be saved.
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = updated == errSecItemNotFound ? SecItemAdd(add as CFDictionary, nil) : updated
        guard status == errSecSuccess else {
            throw NSError(domain: "IrisSession", code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("Sitzung konnte nicht im Schlüsselbund gespeichert werden (Status: \(status))")])
        }
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Iris API Response Models

struct IrisResolutionCenterThread: Decodable, Identifiable {
    let id: String
    let attributes: Attributes

    struct Attributes: Decodable {
        let state: String?
        let createdDate: String?
        let lastMessageResponseDate: String?
    }
}

struct IrisResolutionCenterMessage: Decodable, Identifiable {
    let id: String
    let attributes: Attributes
    var relationships: Relationships? = nil

    var sender: IrisFeedbackCycle.Message.Sender {
        guard let actor = relationships?.fromActor?.data else { return .unknown }
        guard actor.type == "actors" else { return .unknown }
        if actor.id == "APPLE" { return .apple }
        if actor.id.hasPrefix("USER:") { return .developer }
        return .unknown
    }

    struct Relationships: Decodable {
        let fromActor: ActorRelationship?

        struct ActorRelationship: Decodable {
            let data: Actor?
        }
        struct Actor: Decodable {
            let type: String
            let id: String
        }
    }

    struct Attributes: Decodable {
        let messageBody: String?
        let createdDate: String?
    }
}

struct IrisReviewRejection: Decodable, Identifiable {
    let id: String
    let attributes: Attributes

    struct Attributes: Decodable {
        let reasons: [Reason]?
    }

    struct Reason: Decodable {
        let reasonSection: String?
        let reasonDescription: String?
        let reasonCode: String?
    }
}

// MARK: - Iris Feedback Cache

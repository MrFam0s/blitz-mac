import Foundation

struct DashboardProjectLink: Codable, Sendable, Equatable, Identifiable {
    let projectId: String
    let targetId: String
    let platform: ProjectPlatform
    var id: String { projectId + ":" + targetId }
}

/// A single app row on the Dashboard > My Apps page.
///
/// Unifies two worlds:
/// - ASC-native apps (what the user has on App Store Connect — the primary list).
/// - Local-only projects that haven't been linked to an ASC record yet.
struct DashboardAppRow: Codable, Identifiable, Sendable, Equatable {
    enum Source: String, Codable, Sendable {
        case asc        // pulled from App Store Connect (may or may not have a local project)
        case localOnly  // local project without a matching ASC app
    }

    let id: String           // bundleId if known, otherwise "local:<projectId>"
    let bundleId: String?
    let name: String
    let source: Source
    let ascAppId: String?
    let linkedProjectId: String?
    let status: ASCDashboardProjectStatus?
    let iconURL: URL?
    var projectLinks: [DashboardProjectLink]? = nil
    /// Store platforms come only from the complete version history. Local rows
    /// use their explicit target; nil is an older cache or missing evidence.
    var platformCodes: [String]? = nil
    var latestVersionCreatedAt: Date? = nil
    /// When Blitz observed a semantic change, not the time of a routine fetch.
    var lastChangedAt: Date? = nil

    var sortDate: Date? { lastChangedAt ?? latestVersionCreatedAt }

    static func asc(
        app: ASCApp,
        status: ASCDashboardProjectStatus?,
        linkedProjectId: String?,
        iconURL: URL?,
        projectLinks: [DashboardProjectLink]? = nil,
        platformCodes: [String]? = nil,
        latestVersionCreatedAt: Date? = nil,
        lastChangedAt: Date? = nil
    ) -> DashboardAppRow {
        DashboardAppRow(
            id: app.bundleId,
            bundleId: app.bundleId,
            name: app.name,
            source: .asc,
            ascAppId: app.id,
            linkedProjectId: linkedProjectId,
            status: status,
            iconURL: iconURL,
            projectLinks: projectLinks,
            platformCodes: platformCodes,
            latestVersionCreatedAt: latestVersionCreatedAt,
            lastChangedAt: lastChangedAt
        )
    }

    static func localOnly(project: Project, target: ProjectReleaseTarget? = nil) -> DashboardAppRow {
        let target = target ?? project.selectedReleaseTarget
        // Legacy metadata resolves to iOS for execution. That compatibility
        // default is not evidence that the project actually targets iOS.
        let explicitPlatform = project.metadata.releaseTargets?.first { $0.id == target?.id }?.platform
            ?? project.metadata.platform
        return DashboardAppRow(
            id: "local:\(project.id)" + (project.releaseTargets.count > 1 ? ":\(target?.id ?? "")" : ""),
            bundleId: target?.bundleIdentifier ?? project.metadata.bundleIdentifier,
            name: project.name + (project.releaseTargets.count > 1 ? " · \(target?.displayName ?? "")" : ""),
            source: .localOnly,
            ascAppId: nil,
            linkedProjectId: project.id,
            status: nil,
            iconURL: nil,
            projectLinks: target.map { [DashboardProjectLink(projectId: project.id, targetId: $0.id, platform: $0.platform)] },
            platformCodes: explicitPlatform.map { [$0.ascPlatformValue] }
        )
    }
}

/// Stable, language-independent fields used to compare successful responses.
/// Icons and query timestamps deliberately do not participate.
private struct DashboardVersionEvidence: Codable, Sendable, Equatable {
    let id: String
    let version: String
    let state: String
    let platform: String
    let createdDate: String?

    static func capture(_ versions: [ASCAppStoreVersion]) -> [DashboardVersionEvidence] {
        versions.map { version in
            let platform = ASCReleaseStatus.normalize(version.attributes.platform)
            return DashboardVersionEvidence(id: version.id, version: version.attributes.versionString,
                state: ASCReleaseStatus.normalize(version.attributes.effectiveState),
                platform: platform.isEmpty ? "UNKNOWN" : platform,
                createdDate: version.attributes.createdDate)
        }.sorted {
            // API page/order changes must not be counted as app changes.
            [$0.id, $0.version, $0.state, $0.platform, $0.createdDate ?? ""]
                .lexicographicallyPrecedes([$1.id, $1.version, $1.state, $1.platform, $1.createdDate ?? ""])
        }
    }

    var parsedCreatedDate: Date? {
        guard let value = createdDate?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let result = formatter.date(from: value) { return result }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

private struct DashboardAppObservation: Codable {
    var name: String
    var versions: [DashboardVersionEvidence]?
    var status: ASCDashboardProjectStatus?
    var lastChangedAt: Date?
    var latestVersionCreatedAt: Date?

    var platformCodes: [String]? {
        versions.map { Array(Set($0.map(\.platform))).sorted() }
    }

    mutating func observe(name: String, versions: [DashboardVersionEvidence]?,
                          status: ASCDashboardProjectStatus?, at date: Date) {
        var changed = self.name != name
        self.name = name
        if let versions {
            if let previous = self.versions, previous != versions { changed = true }
            self.versions = versions
            // Parse timestamps once per successful refresh, not whenever SwiftUI
            // rebuilds or sorts the dashboard rows.
            latestVersionCreatedAt = versions.compactMap(\.parsedCreatedDate).max()
        }
        if let status {
            if var previous = self.status {
                // Older caches have no build baseline. Filling it for the first
                // time must not move every app to the top of the date sort.
                if previous.submittedPlatforms == nil { previous.submittedPlatforms = status.submittedPlatforms }
                if previous.versionsByPlatform == nil { previous.versionsByPlatform = status.versionsByPlatform }
                for (platform, value) in status.versionsByPlatform ?? [:] {
                    if previous.versionsByPlatform?[platform]?.buildID == nil {
                        previous.versionsByPlatform?[platform]?.buildID = value.buildID
                    }
                }
                if previous != status { changed = true }
            }
            self.status = status
        }
        // A missing baseline or a failed read is not a change. Keep successful
        // baselines through failures so recovery itself cannot create activity.
        if changed { lastChangedAt = date }
    }
}

@MainActor
@Observable
final class DashboardSummaryStore {
    static let shared = DashboardSummaryStore()

    private static let freshness: TimeInterval = 120
    private static let statusSchemaVersion = 1

    private struct Snapshot: Codable {
        let statusSchemaVersion: Int?
        let accountKey: String
        let summary: ASCDashboardSummary
        let projectStatuses: [String: ASCDashboardProjectStatus]
        let ascApps: [ASCApp]?
        let appRows: [DashboardAppRow]
        let refreshedAt: Date?
        let unavailableStatusBundleIDs: Set<String>?
        let observations: [String: DashboardAppObservation]?
    }

    var summary = ASCDashboardSummary.empty
    var projectStatuses: [String: ASCDashboardProjectStatus] = [:]
    var ascApps: [ASCApp] = []
    var appRows: [DashboardAppRow] = []
    var hasLoadedSummary = false
    var isLoadingSummary = false
    var loadingSummaryStatusText: String?

    private(set) var iconRefreshRevision = 0
    private(set) var cacheKey: String?
    private(set) var refreshedAt: Date?
    private(set) var loadIssue: DashboardLoadIssue?
    private(set) var isShowingSavedData = false
    private(set) var unavailableStatusBundleIDs: Set<String> = []
    private var revision = 0
    private var loadedAccountKey: String?
    private var observations: [String: DashboardAppObservation] = [:]
    private let cacheURL: URL
    private let accountKeyOverride: String?
    private let now: () -> Date

    init(
        cacheURL: URL? = nil,
        accountKeyOverride: String? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.cacheURL = cacheURL ?? Self.persistentCacheURL()
        self.accountKeyOverride = accountKeyOverride
        self.now = now
        restorePersistentCacheIfPossible()
    }

    static func accountKey(for credentials: ASCCredentials?) -> String? {
        guard let credentials else { return nil }
        return "\(credentials.issuerId):\(credentials.keyId)"
    }

    static func cacheKey(accountKey: String?, credentialActivationRevision: Int) -> String {
        "\(accountKey ?? "no-creds"):\(credentialActivationRevision)"
    }

    func shouldRefresh(for key: String) -> Bool {
        guard loadIssue == nil, !isShowingSavedData, cacheKey == key, let refreshedAt else { return true }
        return Date().timeIntervalSince(refreshedAt) > Self.freshness
    }

    func isLoading(for key: String) -> Bool {
        isLoadingSummary && cacheKey == key
    }

    func beginLoading(for key: String, accountKey: String?) {
        revision += 1
        if shouldResetLoadedState(for: accountKey) {
            reset()
        }
        cacheKey = key
        loadedAccountKey = accountKey
        isLoadingSummary = true
        loadingSummaryStatusText = L10n.tr("Apps aus App Store Connect werden geladen …")
    }

    func store(
        summary: ASCDashboardSummary,
        projectStatuses: [String: ASCDashboardProjectStatus],
        ascApps: [ASCApp],
        appRows: [DashboardAppRow],
        for key: String,
        accountKey: String?,
        unavailableStatusBundleIDs: Set<String> = []
    ) {
        revision += 1
        self.unavailableStatusBundleIDs = unavailableStatusBundleIDs
        loadIssue = unavailableStatusBundleIDs.isEmpty ? nil : .partialStatuses(unavailableStatusBundleIDs.count)
        isShowingSavedData = false
        self.summary = summary
        self.projectStatuses = projectStatuses
        self.ascApps = ascApps
        self.appRows = appRows
        hasLoadedSummary = true
        cacheKey = key
        refreshedAt = now()
        loadedAccountKey = accountKey
        isLoadingSummary = false
        loadingSummaryStatusText = nil
        persistCacheIfPossible(accountKey: accountKey)
    }

    func markEmpty(for key: String, accountKey: String?) {
        revision += 1
        loadIssue = nil
        isShowingSavedData = false
        unavailableStatusBundleIDs = []
        summary = .empty
        projectStatuses = [:]
        ascApps = []
        appRows = []
        observations = [:]
        hasLoadedSummary = true
        cacheKey = key
        refreshedAt = now()
        loadedAccountKey = accountKey
        isLoadingSummary = false
        loadingSummaryStatusText = nil
        persistCacheIfPossible(accountKey: accountKey)
    }

    func markUnavailable(for key: String, accountKey: String?, issue: DashboardLoadIssue = .unavailable) {
        revision += 1
        if shouldResetLoadedState(for: accountKey) {
            reset()
            loadedAccountKey = accountKey
        }
        cacheKey = key
        loadIssue = issue
        isShowingSavedData = hasLoadedSummary
        isLoadingSummary = false
        loadingSummaryStatusText = nil
    }

    func cancelLoading(for key: String) {
        guard cacheKey == key else { return }
        isLoadingSummary = false
        loadingSummaryStatusText = nil
    }

    /// Explicit refresh also updates icons whose project path or remote URL is unchanged.
    func refreshIcons(for projects: [Project]) {
        iconRefreshRevision += 1
        for project in projects {
            ProjectAppIconLoader.invalidate(for: project.id)
        }
    }

    func refresh(
        for key: String,
        accountKey: String?,
        service: any DashboardFetching,
        projects: [Project],
        force: Bool = false
    ) async {
        if isLoading(for: key) || (!force && !shouldRefresh(for: key)) {
            return
        }

        if force { refreshIcons(for: projects) }
        beginLoading(for: key, accountKey: accountKey)
        let token = revision

        let allAscApps: [ASCApp]
        do {
            allAscApps = try await service.fetchAllApps(appStoreStateFilter: nil)
        } catch {
            guard revision == token else { return }
            if Task.isCancelled || error is CancellationError {
                cancelLoading(for: key)
            } else {
                markUnavailable(for: key, accountKey: accountKey, issue: .from(error))
            }
            return
        }

        guard revision == token else { return }
        if Task.isCancelled {
            cancelLoading(for: key)
            return
        }

        if allAscApps.isEmpty {
            markEmpty(for: key, accountKey: accountKey)
            return
        }

        var nextSummary = ASCDashboardSummary.empty
        var nextStatuses: [String: ASCDashboardProjectStatus] = [:]
        var nextIconURLs = currentIconURLsByBundleId()
        var completedCount = 0
        loadingSummaryStatusText = L10n.tr("Apps werden geladen: 0/\(allAscApps.count)…")

        let concurrencyLimit = 6
        var perAppStatuses: [String: ASCDashboardProjectStatus] = [:]
        var perAppVersions: [String: [DashboardVersionEvidence]] = [:]
        await withTaskGroup(of: (String, ASCDashboardProjectStatus?, URL?, [DashboardVersionEvidence]?).self) { group in
            var iterator = allAscApps.makeIterator()

            func enqueueNext() {
                guard let next = iterator.next() else { return }
                let bundleId = next.bundleId
                group.addTask {
                    var status: ASCDashboardProjectStatus?
                    var iconURL: URL?
                    var versionEvidence: [DashboardVersionEvidence]?

                    do {
                        let versions = try await service.fetchDashboardVersions(appId: next.id)
                        versionEvidence = DashboardVersionEvidence.capture(versions)
                        let hasPublishedVersion = versions.contains {
                            ASCReleaseStatus.publishedStates.contains(ASCReleaseStatus.normalize($0.attributes.effectiveState))
                        }
                        if hasPublishedVersion {
                            // Approval/distribution readiness is not proof of a live storefront.
                            let availability = try await service.fetchStoreAvailability(appId: next.id)
                            status = ASCDashboardProjectStatus(versions: versions, availability: availability)
                        } else {
                            status = ASCDashboardProjectStatus(versions: versions)
                        }
                    } catch {
                        status = nil
                    }

                    do {
                        iconURL = try await service.fetchAppStoreIconURL(app: next, dimension: 1024)
                    } catch {
                        iconURL = nil
                    }

                    return (bundleId, status, iconURL, versionEvidence)
                }
            }

            for _ in 0..<min(concurrencyLimit, allAscApps.count) {
                enqueueNext()
            }

            while let result = await group.next() {
                guard revision == token, !Task.isCancelled else { group.cancelAll(); break }
                if let status = result.1 {
                    perAppStatuses[result.0] = status
                }
                if let iconURL = result.2 {
                    nextIconURLs[result.0] = iconURL
                }
                if let versions = result.3 {
                    perAppVersions[result.0] = versions
                }
                completedCount += 1
                loadingSummaryStatusText = L10n.tr("Apps werden geladen: \(completedCount)/\(allAscApps.count)…")
                if Task.isCancelled { break }
                enqueueNext()
            }
        }

        guard revision == token else { return }
        if Task.isCancelled {
            cancelLoading(for: key)
            return
        }

        let unavailable = Set(allAscApps.map(\.bundleId)).subtracting(perAppStatuses.keys)
        let observedAt = now()
        var nextObservations: [String: DashboardAppObservation] = [:]
        for app in allAscApps {
            if let status = perAppStatuses[app.bundleId] ?? projectStatuses[app.bundleId] {
                nextSummary.include(status)
                nextStatuses[app.bundleId] = status
            }
            var observation = observations[app.id] ?? DashboardAppObservation(name: app.name)
            observation.observe(name: app.name, versions: perAppVersions[app.bundleId],
                                status: perAppStatuses[app.bundleId], at: observedAt)
            nextObservations[app.id] = observation
        }
        observations = nextObservations

        store(
            summary: nextSummary,
            projectStatuses: nextStatuses,
            ascApps: allAscApps,
            appRows: rows(
                linking: projects,
                ascApps: allAscApps,
                projectStatuses: nextStatuses,
                iconURLs: nextIconURLs
            ),
            for: key,
            accountKey: accountKey,
            unavailableStatusBundleIDs: unavailable
        )
    }

    private func shouldResetLoadedState(for accountKey: String?) -> Bool {
        loadedAccountKey != accountKey
    }

    private func reset() {
        summary = .empty
        projectStatuses = [:]
        ascApps = []
        appRows = []
        observations = [:]
        hasLoadedSummary = false
        refreshedAt = nil
        loadIssue = nil
        isShowingSavedData = false
        unavailableStatusBundleIDs = []
        loadingSummaryStatusText = nil
    }

    private func restorePersistentCacheIfPossible() {
        guard let accountKey = activeAccountKey(),
              let data = try? Data(contentsOf: cacheURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.accountKey == accountKey else {
            return
        }

        let verifiedSchema = snapshot.statusSchemaVersion == Self.statusSchemaVersion
        refreshedAt = verifiedSchema ? snapshot.refreshedAt : nil
        unavailableStatusBundleIDs = snapshot.unavailableStatusBundleIDs ?? []
        if !unavailableStatusBundleIDs.isEmpty { loadIssue = .partialStatuses(unavailableStatusBundleIDs.count) }
        isShowingSavedData = true
        summary = verifiedSchema ? snapshot.summary : .empty
        projectStatuses = verifiedSchema ? snapshot.projectStatuses : [:]
        ascApps = snapshot.ascApps ?? restoredASCApps(from: snapshot.appRows)
        observations = verifiedSchema ? snapshot.observations ?? [:] : [:]
        // Preserve the warm app/icon list, but never revive pre-availability green badges.
        appRows = verifiedSchema ? snapshot.appRows : snapshot.appRows.map { row in
            DashboardAppRow(id: row.id, bundleId: row.bundleId, name: row.name,
                            source: row.source, ascAppId: row.ascAppId,
                            linkedProjectId: row.linkedProjectId, status: nil, iconURL: row.iconURL)
        }
        if !verifiedSchema {
            unavailableStatusBundleIDs = Set(ascApps.map(\.bundleId))
            loadIssue = nil
        }
        hasLoadedSummary = verifiedSchema
        loadedAccountKey = accountKey
    }

    private func persistCacheIfPossible(accountKey: String?) {
        guard let accountKey else { return }

        let snapshot = Snapshot(
            statusSchemaVersion: Self.statusSchemaVersion,
            accountKey: accountKey,
            summary: summary,
            projectStatuses: projectStatuses,
            ascApps: ascApps,
            appRows: appRows,
            refreshedAt: refreshedAt,
            unavailableStatusBundleIDs: unavailableStatusBundleIDs,
            observations: observations
        )

        do {
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            // A failed cache write should only cost us a warm start, not the dashboard itself.
        }
    }

    private func activeAccountKey() -> String? {
        accountKeyOverride ?? Self.accountKey(for: ASCCredentials.load())
    }

    func rows(linking projects: [Project]) -> [DashboardAppRow] {
        rows(
            linking: projects,
            ascApps: ascApps,
            projectStatuses: projectStatuses,
            iconURLs: currentIconURLsByBundleId()
        )
    }

    func rows(
        linking projects: [Project],
        ascApps: [ASCApp],
        projectStatuses: [String: ASCDashboardProjectStatus],
        iconURLs: [String: URL]
    ) -> [DashboardAppRow] {
        var linkedTargetIds: Set<String> = []
        let ascRows = ascApps.map { app in
            let links = projects.sorted { $0.id < $1.id }.flatMap { project in
                project.releaseTargets.filter { target in
                    guard target.bundleIdentifier == app.bundleId else { return false }
                    guard let binding = target.storeBinding else { return true }
                    return binding.appId == app.id && binding.accountKey == activeAccountKey()
                }.map { DashboardProjectLink(projectId: project.id, targetId: $0.id, platform: $0.platform) }
            }
            linkedTargetIds.formUnion(links.map(\.id))
            let observation = observations[app.id]
            let cachedRow = appRows.first { $0.source == .asc && $0.ascAppId == app.id }
            return DashboardAppRow.asc(
                app: app,
                status: projectStatuses[app.bundleId],
                linkedProjectId: links.first?.projectId,
                iconURL: iconURLs[app.bundleId],
                projectLinks: links,
                platformCodes: observation?.versions != nil ? observation?.platformCodes : cachedRow?.platformCodes,
                latestVersionCreatedAt: observation?.versions != nil ? observation?.latestVersionCreatedAt : cachedRow?.latestVersionCreatedAt,
                lastChangedAt: observation?.lastChangedAt ?? cachedRow?.lastChangedAt
            )
        }

        var localOnlyRows: [DashboardAppRow] = []
        for project in projects {
            for target in project.releaseTargets {
                if !linkedTargetIds.contains(project.id + ":" + target.id) {
                    localOnlyRows.append(DashboardAppRow.localOnly(project: project, target: target))
                }
            }
        }

        return ascRows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            + localOnlyRows.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func restoredASCApps(from rows: [DashboardAppRow]) -> [ASCApp] {
        rows.compactMap { row in
            guard row.source == .asc,
                  let bundleId = row.bundleId,
                  let ascAppId = row.ascAppId else {
                return nil
            }
            return ASCApp(
                id: ascAppId,
                attributes: ASCApp.Attributes(
                    bundleId: bundleId,
                    name: row.name,
                    primaryLocale: nil,
                    vendorNumber: nil,
                    contentRightsDeclaration: nil
                ),
                relationships: nil
            )
        }
    }

    private func currentIconURLsByBundleId() -> [String: URL] {
        var iconURLs: [String: URL] = [:]
        for row in appRows {
            guard row.source == .asc,
                  let bundleId = row.bundleId,
                  let iconURL = row.iconURL else {
                continue
            }
            iconURLs[bundleId] = iconURL
        }
        return iconURLs
    }

    private static func persistentCacheURL() -> URL {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return baseURL
            .appendingPathComponent("Blitz", isDirectory: true)
            .appendingPathComponent("dashboard-my-apps-cache.json")
    }
}

// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

enum DashboardComparisonSource: String, Sendable {
    case appStore, testFlight
}

/// Separate from App Review, store visibility and dashboard change dates.
/// An accepted upload does not guarantee access for any particular tester.
enum DashboardTestFlight: Equatable, Sendable {
    case loading, unavailable
    case loaded([String: DashboardVersionInfo], unavailablePlatforms: Set<String> = [])

    func scoped(to platform: String) -> Self {
        if case let .loaded(_, unavailable) = self, unavailable.contains(platform) { return .unavailable }
        return self
    }

    func version(for platform: String) -> DashboardVersionInfo? {
        guard case let .loaded(versions, unavailable) = self, !unavailable.contains(platform) else { return nil }
        return versions[platform]
    }

    static func select(_ builds: [ASCBuild], appID: String, now: Date = Date()) -> Self {
        var latest: [String: (date: Date, version: DashboardVersionInfo?)] = [:]
        var unavailable: Set<String> = []
        for build in builds {
            guard build.appId == appID else { return .unavailable }
            let attributes = build.attributes
            guard attributes.processingState == "VALID", attributes.expired != true else { continue }
            let expiry = ASCReleaseStatus.parseDate(attributes.expirationDate)
            if let expiry, expiry <= now { continue }
            guard let train = build.preReleaseVersion, train.id == build.relationships?.preReleaseVersion?.data?.id,
                  !train.id.isEmpty, !train.attributes.platform.isEmpty else { return .unavailable }
            let platform = train.attributes.platform
            guard expiry != nil || attributes.expired == false, !build.id.isEmpty,
                  let date = ASCReleaseStatus.parseDate(attributes.uploadedDate),
                  let version = DashboardVersionInfo(version: train.attributes.version,
                      buildNumber: attributes.version, buildID: build.id), version.buildNumber != nil
            else {
                unavailable.insert(platform)
                continue
            }
            if let previous = latest[platform] {
                if previous.date > date { continue }
                if previous.date == date && previous.version != version {
                    // Neither build number nor marketing version establishes upload order.
                    latest[platform] = (date, nil)
                    continue
                }
            }
            latest[platform] = (date, version)
        }
        for (platform, candidate) in latest where candidate.version == nil { unavailable.insert(platform) }
        return .loaded(latest.compactMapValues(\.version), unavailablePlatforms: unavailable)
    }
}

/// Ephemeral and scoped to one successful dashboard refresh and credential activation.
struct DashboardTestFlightRequest: Equatable, Sendable {
    let account: String
    let refreshedAt: Date
    let appIDs: [String]

    func load(fetch: @escaping (String) async throws -> [ASCBuild]) async -> [String: DashboardTestFlight] {
        await withTaskGroup(of: (String, DashboardTestFlight).self) { group in
            var pending = Set(appIDs).makeIterator()
            var results: [String: DashboardTestFlight] = [:]
            func enqueue() {
                guard !Task.isCancelled, let id = pending.next() else { return }
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        return (id, .select(try await fetch(id), appID: id))
                    } catch { return (id, .unavailable) }
                }
            }
            for _ in 0..<min(3, appIDs.count) { enqueue() }
            while let (id, status) = await group.next() {
                guard !Task.isCancelled else { group.cancelAll(); return [:] }
                results[id] = status
                enqueue()
            }
            return results
        }
    }
}

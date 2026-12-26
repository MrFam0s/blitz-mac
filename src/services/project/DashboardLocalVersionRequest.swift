import Foundation

/// Read the linked Xcode app target without running xcodebuild or a build phase.
struct DashboardLocalVersionRequest: Hashable, Sendable {
    let path: String
    let bundleID: String
    let platform: ProjectPlatform?
    let configuration: String

    /// A shared listing can link to two different projects. Never use the first
    /// project or the selected target as a substitute for a platform match.
    static func requests(for row: DashboardAppRow, projects: [Project]) -> [String: Self] {
        var result: [String: Self] = [:]
        for (platform, links) in Dictionary(grouping: row.projectLinks ?? [], by: \.platform) {
            guard links.count == 1, let link = links.first,
                  let project = projects.first(where: { $0.id == link.projectId }),
                  let target = project.releaseTargets.first(where: { $0.id == link.targetId }),
                  target.platform == platform,
                  let bundleID = target.bundleIdentifier, bundleID == row.bundleId else { continue }
            if row.source == .asc {
                guard row.platformCodes?.contains(platform.ascPlatformValue) == true,
                      row.status?.versionsByPlatform?[platform.ascPlatformValue] != nil else { continue }
            }
            // Legacy local-only rows may have no recorded platform.
            let explicitPlatform = row.platformCodes == nil ? nil : platform
            result[explicitPlatform?.ascPlatformValue ?? "UNKNOWN"] = Self(
                path: project.path, bundleID: bundleID, platform: explicitPlatform,
                configuration: target.buildSettings?.configuration ?? "Release")
        }
        return result
    }

    // Keep filesystem traversal off the main actor and read shared projects once.
    nonisolated static func resolve(_ requests: [Self]) async -> [Self: DashboardVersionInfo] {
        var result: [Self: DashboardVersionInfo] = [:]
        for (path, group) in Dictionary(grouping: requests, by: \.path) {
            guard !Task.isCancelled else { break }
            let apps = XcodeProjectDiscovery.applicationConfigurations(in: URL(fileURLWithPath: path), readVersionSettings: true)
            for request in group {
                let matches = apps.filter { app in
                    guard app.configuration == request.configuration, app.concreteBundleIdentifier == request.bundleID else { return false }
                    guard let platform = request.platform else { return true }
                    return ProjectReleaseTargetDiscovery.platforms(app.settings).contains(platform)
                }
                guard matches.count == 1, let app = matches.first, !app.hasUnresolvedTargetBase else { continue }
                func literal(_ key: String) -> String? {
                    guard !app.settings.keys.contains(where: { $0.hasPrefix(key + "[") }) else { return nil }
                    if let number = app.settings[key] as? Double, let integer = Int(exactly: number), integer >= 0 {
                        return String(integer)
                    }
                    guard let value = app.settings[key] as? String,
                          value.range(of: #"^[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil else { return nil }
                    return value
                }
                result[request] = DashboardVersionInfo(version: literal("MARKETING_VERSION"),
                    buildNumber: literal("CURRENT_PROJECT_VERSION"))
            }
        }
        return result
    }
}

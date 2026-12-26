import Foundation

/// Only unlinked rows may use the version declared by an Xcode app target.
/// A refresh re-reads the project without running xcodebuild or a build phase.
struct DashboardLocalVersionRequest: Hashable, Sendable {
    let path: String
    let bundleID: String
    let platform: ProjectPlatform?
    let configuration: String
    let revision: Int

    init?(row: DashboardAppRow, project: Project, revision: Int) {
        guard row.source == .localOnly, row.linkedProjectId == project.id,
              let link = row.projectLinks?.first, let target = project.releaseTargets.first(where: { $0.id == link.targetId }),
              let bundleID = target.bundleIdentifier, bundleID == row.bundleId else { return nil }
        self.path = project.path
        self.bundleID = bundleID
        self.platform = row.platformCodes == nil ? nil : target.platform
        self.configuration = target.buildSettings?.configuration ?? "Release"
        self.revision = revision
    }

    // Keep filesystem traversal off the main actor and read shared projects once.
    nonisolated static func resolve(_ requests: [Self]) async -> [Self: DashboardVersionInfo] {
        var result: [Self: DashboardVersionInfo] = [:]
        for (path, group) in Dictionary(grouping: requests, by: \.path) {
            guard !Task.isCancelled else { break }
            let apps = XcodeProjectDiscovery.applicationConfigurations(in: URL(fileURLWithPath: path))
            for request in group {
                let matches = apps.filter { app in
                    guard app.configuration == request.configuration, app.concreteBundleIdentifier == request.bundleID else { return false }
                    guard let platform = request.platform else { return true }
                    return ProjectReleaseTargetDiscovery.platforms(app.settings).contains(platform)
                }
                guard matches.count == 1, let app = matches.first, !app.hasTargetBaseConfiguration else { continue }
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

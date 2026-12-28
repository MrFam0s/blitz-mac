// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

struct DashboardBuildHistory: Hashable, Sendable {
    let project: DashboardLocalVersionRequest
    let appID: String
    let store: DashboardVersionInfo
    let local: DashboardVersionInfo

    enum Confidence: Sendable { case confirmed, estimated, unknown }

    struct Range: Sendable {
        let git: ProjectGit
        let base: String?
        let head: String
        var commits: [ProjectCommit]
        var hasMore: Bool

        static func load(_ git: ProjectGit, from base: String?, to head: String) async throws -> Self {
            let page = try await ProjectCommitLog.shared.page(git: git, base: base, head: head, offset: 0)
            return Self(git: git, base: base, head: head, commits: page.commits, hasMore: page.hasMore)
        }

        func next() async throws -> Self {
            guard hasMore else { return self }
            let page = try await ProjectCommitLog.shared.page(git: git, base: base, head: head, offset: commits.count)
            return Self(git: git, base: base, head: head, commits: commits + page.commits, hasMore: page.hasMore)
        }
    }

    struct Result: Sendable {
        let confidence: Confidence
        let changedFiles: Int
        let onlyDocumentation: Bool
        var changes: Range
        var newer: Range?
    }

    func load(history: BuildSourceHistory = BuildSourceHistory()) async throws -> Result {
        let git = ProjectGit(path: project.path)
        let snapshot = try await git.snapshot()
        let manifest = git.root.appendingPathComponent("docs/blitz-builds.json")
        let docs = manifest.deletingLastPathComponent()
        let manual = (try? docs.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false
            ? BuildSourceHistory.read([BuildSource].self, at: manifest) ?? [] : []
        let platform = project.platform?.ascPlatformValue ?? ""
        func records(_ number: String) -> [BuildSource] {
            history.records(app: appID, bundle: project.bundleID, platform: platform, number: number)
                + ASCArchiveHistory.records(project: git.root, app: appID, bundle: project.bundleID, platform: platform, number: number)
                + manual.filter { $0.matches(app: appID, bundle: project.bundleID, platform: platform, number: number) }
        }

        var confidence: Confidence = .unknown
        var base: String?
        if let number = store.buildNumber {
            let sources = records(number)
            let exact = sources.filter { store.buildID != nil && $0.buildID == store.buildID }
            // A different Apple ID with a reused number is never a match.
            let candidates = exact.isEmpty ? sources.filter {
                $0.version == store.version && ($0.buildID == nil || store.buildID == nil)
            } : exact
            if let source = Self.unique(candidates), await git.contains(source.commit, in: snapshot.commit) {
                base = source.commit
                // An external CLI archive gives a revision but no byte-for-byte
                // link to the upload. Treat that path as an estimate.
                let uncertain = candidates.contains { $0.dirty || ($0.uploadID != nil && $0.artifactSHA256 == nil) }
                confidence = exact.isEmpty || uncertain ? .estimated : .confirmed
            } else if sources.isEmpty, let tag = await matchingTag(git),
                      await git.contains(tag, in: snapshot.commit) {
                base = tag
                confidence = .estimated
            }
        }

        // If a known export exists, keep later work distinct. An unrecorded
        // working version is compared to HEAD, never called a shipped build.
        var end = snapshot.commit
        if let base, let number = local.buildNumber,
           let source = Self.unique(records(number).filter { $0.version == local.version }),
           !source.dirty, await git.contains(source.commit, in: snapshot.commit),
           await git.contains(base, in: source.commit) {
            end = source.commit
        }
        let changes = try await Range.load(git, from: base, to: end)
        let newer = end == snapshot.commit ? nil : try await Range.load(git, from: end, to: snapshot.commit)
        guard try await git.resolve("HEAD") == snapshot.commit else { throw ProjectGit.Failure.incomplete }
        return Result(confidence: confidence, changedFiles: snapshot.changedFiles,
            onlyDocumentation: snapshot.onlyDocumentation, changes: changes, newer: newer)
    }

    private static func unique(_ sources: [BuildSource]) -> BuildSource? {
        guard let first = sources.first, sources.allSatisfy({ $0.commit == first.commit && $0.version == first.version }) else {
            return nil
        }
        return sources.first(where: \.dirty) ?? first
    }

    /// Older projects may have a conventional release tag. Only use it as
    /// an estimate after checking the matching app target at that revision.
    private func matchingTag(_ git: ProjectGit) async -> String? {
        guard BuildArtifactMetadata.numericComponents(store.version) != nil else { return nil }
        var tags = Set<String>()
        for tag in [store.version, "v" + store.version] {
            if let revision = try? await git.resolve("refs/tags/" + tag) { tags.insert(revision) }
        }
        guard tags.count == 1, let revision = tags.first,
              let listing = try? await git.run(["ls-tree", "-r", "--name-only", "-z", revision, "--", "."]) else { return nil }
        let files = listing.split(separator: "\0").filter {
            $0.hasSuffix(".xcodeproj/project.pbxproj") || $0.hasSuffix(".xcodeproj/project.xcproj")
        }
        guard (1...8).contains(files.count) else { return nil }
        var apps: [XcodeProjectDiscovery.ApplicationConfiguration] = []
        for path in files {
            guard let text = try? await git.run(["cat-file", "blob", "\(revision):./\(path)"]) else { return nil }
            let projectURL = git.root.appendingPathComponent(String(path)).deletingLastPathComponent()
            let historical = XcodeProjectDiscovery.historicalConfigurations(data: Data(text.utf8),
                projectURL: projectURL, modern: path.hasSuffix(".xcproj"))
            apps += historical.filter { $0.settings["PRODUCT_BUNDLE_IDENTIFIER"] != nil }
        }
        guard let value = project.version(in: apps), value.version == store.version,
              value.buildNumber == store.buildNumber else { return nil }
        return revision
    }
}

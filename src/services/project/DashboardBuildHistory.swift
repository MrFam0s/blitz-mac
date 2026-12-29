// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

/// One comparison per platform, against a submitted store build or a verified TestFlight upload.
struct DashboardBuildHistory: Hashable, Sendable {
    let project: DashboardLocalVersionRequest
    let appID: String
    let store: DashboardVersionInfo
    let local: DashboardVersionInfo
    var source: DashboardComparisonSource = .appStore

    enum Result: Sendable {
        case storeAhead
        case unavailable
        case changes(Range)

        var showsPreview: Bool {
            switch self {
            case .storeAhead: true
            case .unavailable: false
            case let .changes(range): !range.commits.isEmpty
            }
        }
    }

    struct Range: Sendable {
        let git: ProjectGit
        let base: String
        let head: String
        var commits: [ProjectCommit]
        var hasMore: Bool

        static func load(_ git: ProjectGit, from base: String, to head: String) async throws -> Self {
            let page = try await ProjectCommitLog.shared.page(git: git, base: base, head: head, offset: 0)
            return Self(git: git, base: base, head: head, commits: page.commits, hasMore: page.hasMore)
        }

        func next() async throws -> Self {
            guard hasMore else { return self }
            let page = try await ProjectCommitLog.shared.page(git: git, base: base, head: head, offset: commits.count)
            return Self(git: git, base: base, head: head, commits: commits + page.commits, hasMore: page.hasMore)
        }
    }

    func load(history: BuildSourceHistory = BuildSourceHistory()) async throws -> Result {
        guard let order = local.compared(to: store), order != .orderedSame else { return .unavailable }
        if order == .orderedAscending {
            // A lower marketing version with a higher build number is ambiguous.
            // For TestFlight only, let proven ancestry settle that case.
            guard source == .testFlight, let lhs = local.buildNumber, let rhs = store.buildNumber,
                  BuildArtifactMetadata.compareNumbers(lhs, rhs) == .orderedDescending else { return .storeAhead }
        }
        guard let number = store.buildNumber, BuildArtifactMetadata.numericComponents(number) != nil,
              let id = store.buildID, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let platform = project.platform?.ascPlatformValue else { return .unavailable }

        let git = ProjectGit(path: project.path)
        let bundle = project.bundleID
        let docs = git.root.appendingPathComponent("docs")
        let manual = (try? docs.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false
            ? BuildSourceHistory.read([BuildSource].self, at: docs.appendingPathComponent("blitz-builds.json")) ?? [] : []
        let receipts = history.records(app: appID, bundle: bundle, platform: platform, number: number)
        let cli = ASCArchiveHistory.records(project: git.root, app: appID, bundle: bundle, platform: platform, number: number)
        let legacy = source == .appStore
            ? try await LegacySubmissionHistory.records(git: git, request: self, number: number, buildID: id) : []
        let exact = (receipts + manual + legacy).filter {
            $0.matches(app: appID, bundle: bundle, platform: platform, number: number) && $0.buildID == id
        }
        // A tag, version number, upload reservation or CLI archive alone cannot
        // prove what Apple received. Conflicting evidence must never widen the range.
        let isBeta = source == .testFlight
        guard let source = exact.first, ProjectGit.validCommit(source.commit),
              !isBeta || source.version == store.version,
              exact.allSatisfy({ !$0.dirty && $0.commit == source.commit && $0.version == source.version &&
                  ($0.uploadID == nil || $0.artifactSHA256 != nil) }),
              cli.filter({ $0.buildID == id }).allSatisfy({ !$0.dirty && $0.commit == source.commit && $0.version == source.version })
        else { return .unavailable }

        // The two comparison sources share the same bounded range logic.
        // Never shift the App Review baseline to a later beta upload.
        let head = try await git.resolve("HEAD")
        guard await git.contains(source.commit, in: head) else { return .unavailable }
        let changes = try await Range.load(git, from: source.commit, to: head)
        guard try await git.resolve("HEAD") == head else { return .unavailable }
        return .changes(changes)
    }
}

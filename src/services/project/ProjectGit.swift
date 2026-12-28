// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

/// Local read-only queries. Never inherit a shell's GIT_DIR, invoke a pager,
/// update the index, run a project's fsmonitor or fetch a missing object.
struct ProjectGit: Sendable {
    enum Failure: Error { case unavailable, incomplete }
    struct Snapshot: Sendable {
        let commit: String
        let changedFiles: Int
        let onlyDocumentation: Bool
        var dirty: Bool { changedFiles != 0 }
    }

    let root: URL
    init(path: String) {
        root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
    }

    static func validCommit(_ value: String) -> Bool {
        (value.utf8.count == 40 || value.utf8.count == 64) &&
            value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func run(_ arguments: [String]) async throws -> String {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-pager", "--no-optional-locks", "-c", "core.fsmonitor=false",
            "-c", "core.hooksPath=/dev/null", "-c", "log.showSignature=false", "-C", root.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0",
            "GIT_ALLOW_PROTOCOL": "", "GIT_NO_REPLACE_OBJECTS": "1"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        return try await withTaskCancellationHandler {
            let text: String = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async { [process] in
                    do {
                        try process.run()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [weak process] in
                            if let process, process.isRunning { process.terminate() }
                        }
                        let output = pipe.fileHandleForReading
                        defer { try? output.close() }
                        var data = Data()
                        while let chunk = try output.read(upToCount: 65536), !chunk.isEmpty {
                            guard data.count + chunk.count <= 12 * 1024 * 1024 else { throw Failure.incomplete }
                            data.append(chunk)
                        }
                        process.waitUntilExit()
                        guard process.terminationStatus == 0 else { throw Failure.unavailable }
                        continuation.resume(returning: String(decoding: data, as: UTF8.self))
                    } catch {
                        if process.isRunning { process.terminate() }
                        continuation.resume(throwing: error)
                    }
                }
            }
            try Task.checkCancellation()
            return text
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    func resolve(_ ref: String) async throws -> String {
        let id = try await run(["rev-parse", "--verify", "--end-of-options", ref + "^{commit}"])
            .trimmingCharacters(in: .newlines)
        guard Self.validCommit(id) else { throw Failure.incomplete }
        return id
    }

    func snapshot() async throws -> Snapshot {
        let head = try await resolve("HEAD")
        let status = try await run(["status", "--porcelain=v1", "--no-renames", "--untracked-files=normal", "-z", "--", "."])
        let entries = status.split(separator: "\0")
        return Snapshot(commit: head, changedFiles: entries.count,
            onlyDocumentation: entries.allSatisfy { ProjectCommit.Kind.classify(String($0.dropFirst(3))) == .documentation })
    }

    func contains(_ revision: String, in head: String) async -> Bool {
        guard Self.validCommit(revision), Self.validCommit(head) else { return false }
        if revision == head { return true }
        return (try? await run(["merge-base", "--is-ancestor", revision, head])) != nil
    }
}

struct ProjectCommit: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case app, documentation, supporting
        static func classify(_ file: String) -> Self {
            let name = file.lowercased()
            let components = name.split(separator: "/")
            let leaf = components.last ?? ""
            if name.hasSuffix(".md") || name.hasSuffix(".rst") || name == "docs/blitz-builds.json" ||
                ["readme", "changelog", "license"].contains(leaf) { return .documentation }
            if ["metadata", ".github", "fastlane", "scripts", "tests"].contains(components.first) ||
                components.contains(where: { $0.hasSuffix("tests") || $0.hasSuffix(".xcodeproj") ||
                    $0.hasSuffix(".xcworkspace") }) || name.hasSuffix(".xcconfig") { return .supporting }
            // Keep unknown files and mixed commits visible. A subject such as
            // "cleanup" is never evidence that a code change is cosmetic.
            return .app
        }
    }
    let id: String
    let date: Date
    let subject: String
    let kind: Kind

    /// A leading NUL introduces each record. Git paths may contain spaces,
    /// tabs and newlines. Keep empty subjects and commits with no paths.
    static func parse(_ raw: String) throws -> [Self] {
        var fields = raw.split(separator: "\0", omittingEmptySubsequences: false)[...]
        var commits: [Self] = []
        while fields.count > 1 {
            guard fields.removeFirst().isEmpty, fields.count >= 3 else { throw ProjectGit.Failure.incomplete }
            let sha = String(fields.removeFirst())
            guard ProjectGit.validCommit(sha), let seconds = TimeInterval(fields.removeFirst()) else {
                throw ProjectGit.Failure.incomplete
            }
            let subject = String(fields.removeFirst().prefix(300))
            var kind: Kind?
            while let next = fields.first, !next.isEmpty {
                let file = fields.removeFirst()
                let category = Kind.classify(String(file.hasPrefix("\n") ? file.dropFirst() : file))
                if kind == nil || category == .app || (kind == .documentation && category == .supporting) {
                    kind = category
                }
            }
            commits.append(Self(id: sha, date: Date(timeIntervalSince1970: seconds),
                subject: subject, kind: kind ?? .supporting))
        }
        return commits
    }
}

/// Only immutable Git ranges are cached. HEAD, the work tree and build
/// receipts are reread on each hover. More pages are loaded on demand.
actor ProjectCommitLog {
    static let shared = ProjectCommitLog()
    private let pageSize: Int
    init(pageSize: Int = 80) { self.pageSize = pageSize }
    struct Page: Sendable {
        let commits: [ProjectCommit]
        let hasMore: Bool
    }
    private struct Key: Hashable {
        let root: URL
        let range: String
        let offset: Int
    }
    private var cache: [Key: Page] = [:]

    func page(git: ProjectGit, base: String?, head: String, offset: Int) async throws -> Page {
        guard ProjectGit.validCommit(head), base.map(ProjectGit.validCommit) ?? true, offset >= 0 else {
            throw ProjectGit.Failure.incomplete
        }
        let range = base.map { $0 + ".." + head } ?? head
        let key = Key(root: git.root, range: range, offset: offset)
        if let page = cache[key] { return page }
        let text = try await git.run(["log", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames",
            "--relative", "--format=%x00%H%x00%ct%x00%s", "--name-only", "-z", "--skip=\(offset)",
            "--max-count=\(pageSize + 1)", range, "--", "."])
        let commits = try ProjectCommit.parse(text)
        let page = Page(commits: Array(commits.prefix(pageSize)), hasMore: commits.count > pageSize)
        if cache.count >= 32 { cache.removeAll(keepingCapacity: true) }
        cache[key] = page
        return page
    }
}

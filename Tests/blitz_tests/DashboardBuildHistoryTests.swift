import Foundation
import Testing
@testable import Blitz

@Suite struct DashboardBuildHistoryTests {
    private struct Fixture {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("Build History " + UUID().uuidString)
        var repo: URL { path.appendingPathComponent("checkout") }
        var git: ProjectGit { ProjectGit(path: repo.path) }
        var history: BuildSourceHistory { .init(root: path.appendingPathComponent("receipts")) }
        var artifact: URL { path.appendingPathComponent("example.ipa") }

        init() async throws {
            try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
            try Data("exported".utf8).write(to: artifact)
            try await run(["init", "-q"])
        }

        func cleanUp() { try? FileManager.default.removeItem(at: path) }

        func run(_ arguments: [String]) async throws {
            try await ProcessRunner.run("/usr/bin/git", arguments: ["-C", repo.path, "-c", "core.hooksPath=/dev/null",
                "-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + arguments,
                environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"],
                inheritEnvironment: false)
        }

        @discardableResult
        func commit(_ subject: String, _ files: [String: String] = ["App.swift": "initial"]) async throws -> String {
            for (file, value) in files {
                let url = repo.appendingPathComponent(file)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(value.utf8).write(to: url)
            }
            try await run(["add", "--all"])
            try await run(["commit", "-qm", subject])
            return try await git.resolve("HEAD")
        }

        func request(buildID: String? = "matched", number: String? = "63", platform: ProjectPlatform = .iOS,
                     version: String = "1.2", app: String = "123") -> DashboardBuildHistory {
            .init(project: .init(path: repo.path, bundleID: "org.example.App", platform: platform, configuration: "Release"),
                appID: app, store: .init(version: version, buildNumber: number, buildID: buildID)!,
                local: .init(version: "1.10", buildNumber: "71")!)
        }

        func record(_ commit: String, number: String = "63", id: String = "matched") -> BuildSource {
            .init(appID: "123", bundleID: "org.example.App", platform: "IOS", version: "1.10",
                  buildNumber: number, commit: commit, dirty: false, buildID: id)
        }

        func publish(_ records: [BuildSource]) throws {
            let docs = repo.appendingPathComponent("docs")
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: docs.appendingPathComponent("blitz-builds.json"))
        }

        var metadata: BuildArtifactMetadata {
            .init(bundleID: "org.example.App", shortVersion: "1.10", buildNumber: "63", platform: .iOS,
                usesNonExemptEncryption: false)
        }
    }

    @Test func exactBuildAcrossDifferentMarketingVersionsAndLaterWork() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("TestFlight build")
        try await f.commit("TestFlight notes", ["docs/Notes.md": "News"])
        try await f.commit("Store text", ["metadata/info.json": "{}"])
        let latest = try await f.commit("Select books · Wörter", ["UI file\nwith space.swift": "books", "README.md": "also docs"])
        try f.publish([f.record(base), f.record(latest, number: "71", id: "other")])
        try await f.commit("New work", ["Fix.swift": "after build"])
        try Data("pending".utf8).write(to: f.repo.appendingPathComponent("draft.swift"))
        let result = try await f.request().load(history: f.history)
        #expect(result.confidence == .confirmed)
        #expect(result.changes.commits.map(\.kind) == [.app, .supporting, .documentation])
        #expect(result.changes.commits.first?.subject == "Select books · Wörter")
        #expect(result.newer?.commits.map(\.subject) == ["New work"])
        #expect(result.changedFiles == 1)
        try await f.run(["add", "draft.swift"])
        try Data("more".utf8).write(to: f.repo.appendingPathComponent("App.swift"))
        let refreshed = try await f.request().load(history: f.history)
        #expect(refreshed.changedFiles == 2)
        #expect(refreshed.changes.commits == result.changes.commits)
    }

    @Test func unverifiedIDsBranchesAndConflictsNeverInventAnExactRange() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("One")
        let head = try await f.commit("Two", ["App.swift": "two"])
        try f.publish([f.record(base)])
        for query in [f.request(app: "999"), f.request(number: nil), f.request(platform: .macOS),
                      f.request(buildID: "wrong", version: "1.10"), f.request(buildID: nil)] {
            let result = try await query.load(history: f.history)
            #expect(result.confidence == .unknown)
            #expect(result.changes.commits.count == 2)
        }
        try f.publish([f.record(head), f.record(base)])
        let conflict = try await f.request().load(history: f.history)
        #expect(conflict.confidence == .unknown)
        try f.publish([f.record("--all")])
        let invalid = try await f.request().load(history: f.history)
        #expect(invalid.confidence == .unknown)
        try f.publish([f.record(head)])
        try await f.run(["checkout", "-q", "--detach", base])
        let ahead = try await f.request().load(history: f.history)
        #expect(ahead.confidence == .unknown)
        #expect(ahead.changes.commits.map(\.id) == [base])
    }

    @Test func uploadUsesArtifactContentAndNeverUploadTimeHead() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("One")
        let original = try await f.git.snapshot()
        try f.history.exported(appID: "123", metadata: f.metadata, artifact: f.artifact, before: original, after: original)
        try await f.commit("Two", ["App.swift": "two"])
        let later = try await f.git.snapshot()
        let unstable = try f.history.exported(appID: "123", metadata: f.metadata, artifact: f.artifact,
            before: original, after: later)
        #expect(unstable == nil)
        let copy = f.path.appendingPathComponent("renamed.ipa")
        try FileManager.default.copyItem(at: f.artifact, to: copy)
        try Data("replaced".utf8).write(to: f.artifact)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: f.artifact, uploadID: "first", buildID: "matched")
        let unmatched = try await f.request().load(history: f.history)
        #expect(unmatched.confidence == .unknown)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: copy, uploadID: "second", buildID: "matched")
        let result = try await f.request().load(history: f.history)
        #expect(result.confidence == .confirmed)
        #expect(result.changes.base == base)
        #expect(result.changes.commits.map(\.id) == [later.commit])
    }

    @Test func pendingUploadAndDirtySourceAreOnlyEstimates() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        try await f.commit("One")
        try Data("local".utf8).write(to: f.repo.appendingPathComponent("draft.swift"))
        let snapshot = try await f.git.snapshot()
        try f.history.exported(appID: "123", metadata: f.metadata, artifact: f.artifact, before: snapshot, after: snapshot)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: f.artifact, uploadID: "upload", buildID: nil)
        let pending = try await f.request(version: "1.10").load(history: f.history)
        #expect(pending.confidence == .estimated)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: f.artifact, uploadID: "upload", buildID: "matched")
        let dirty = try await f.request().load(history: f.history)
        #expect(dirty.confidence == .estimated)
        #expect(dirty.changes.commits.isEmpty)
    }

    @Test func versionTagRequiresAppConfigurationAndBuildMatch() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let json = """
        {"configurations":["Release"],"targets":[{"name":"App","product-type":"application",
          "build-settings":{"PRODUCT_BUNDLE_IDENTIFIER":"org.example.App","SDKROOT":"iphoneos",
          "MARKETING_VERSION":"1.2","CURRENT_PROJECT_VERSION":"21"}}]}
        """
        try await f.commit("Older build", ["App.xcodeproj/project.xcproj": json])
        try await f.run(["tag", "v1.2"])
        try await f.commit("New build", ["App.swift": "new"])
        let result = try await f.request(number: "21").load(history: f.history)
        #expect(result.confidence == .estimated)
        #expect(result.changes.commits.map(\.subject) == ["New build"])
        let wrong = try await f.request().load(history: f.history)
        #expect(wrong.confidence == .unknown)
        let otherPlatform = try await f.request(number: "21", platform: .macOS).load(history: f.history)
        #expect(otherPlatform.confidence == .unknown)
    }

    @Test func cliReceiptsAreScopedAndNeverTreatedAsArtifactDigests() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("Release")
        try await f.commit("Later", ["App.swift": "updated"])
        let dir = f.repo.appendingPathComponent(".blitz/build-history/123-IOS-63-session")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let identity = #""archive_path":"A.xcarchive","bundle_id":"org.example.App","version":"1.10","build_number":"63""#
        let archive = "{\(identity),\"projectCheckout\":{\"revision\":\"\(base)\",\"dirty\":false}}"
        let export = "{\(identity),\"ipa_path\":\"build/App.ipa\"}"
        let upload = #"{"fileName":"App.ipa","uploadId":"reservation","uploaded":true,"buildId":"matched"}"#
        try Data(archive.utf8).write(to: dir.appendingPathComponent("archive.json"))
        try Data(export.utf8).write(to: dir.appendingPathComponent("export.json"))
        try Data(upload.utf8).write(to: dir.appendingPathComponent("upload.json"))
        let bound = try await f.request().load(history: f.history)
        #expect(bound.confidence == .estimated)
        #expect(bound.changes.base == base)
        let reservation = try await f.request(buildID: "reservation").load(history: f.history)
        #expect(reservation.confidence == .unknown)
        try Data(upload.replacingOccurrences(of: "App.ipa", with: "Other.ipa").utf8)
            .write(to: dir.appendingPathComponent("upload.json"))
        let wrong = try await f.request().load(history: f.history)
        #expect(wrong.confidence == .unknown)
    }

    @Test func paginationKeepsTheOriginalHeadAndProjectScope() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let one = try await f.commit("Release")
        let two = try await f.commit("Next", ["App.swift": "next"])
        let three = try await f.commit("Last", ["App.swift": "last"])
        let log = ProjectCommitLog(pageSize: 2)
        let first = try await log.page(git: f.git, base: nil, head: three, offset: 0)
        #expect(first.hasMore)
        #expect(first.commits.map(\.id) == [three, two])
        try await f.commit("Made while viewing", ["New.swift": "after"])
        let next = try await log.page(git: f.git, base: nil, head: three, offset: 2)
        #expect(!next.hasMore)
        #expect(next.commits.map(\.id) == [one])
    }

    @Test func commitsHaveSafeBoundariesAndConservativeCategories() throws {
        #expect(!ProjectGit.validCommit("HEAD"))
        #expect(!ProjectGit.validCommit(String(repeating: "Z", count: 40)))
        #expect(throws: ProjectGit.Failure.self) { try ProjectCommit.parse("garbage\0bad\0") }
        #expect(ProjectCommit.Kind.classify("App/Settings.swift") == .app)
        #expect(ProjectCommit.Kind.classify("AppTests/Example.swift") == .supporting)
        #expect(ProjectCommit.Kind.classify("CHANGELOG.md") == .documentation)
        #expect(ProjectCommit.Kind.classify("App/Localizable.xcstrings") == .app)
        #expect(ProjectCommit.Kind.classify("Unknown.file") == .app)
    }
}

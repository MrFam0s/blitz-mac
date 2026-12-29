import Foundation
import Testing
@testable import Blitz

private extension DashboardBuildHistory.Result {
    var range: DashboardBuildHistory.Range? {
        guard case let .changes(range) = self else { return nil }
        return range
    }

    var isUnavailable: Bool {
        guard case .unavailable = self else { return false }
        return !showsPreview
    }
}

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

        @discardableResult
        func write(_ value: String, to path: String) throws -> URL {
            let url = repo.appendingPathComponent(".blitz").appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(value.utf8).write(to: url)
            return url
        }

        func legacy(_ commit: String, snapshot: Bool = false) -> String {
            let target = #""target":{"appId":"123","bundleId":"org.example.App","platform":"IOS","buildId":"matched"}"#
            let status = #""submissionId":"sent","submissionState":"WAITING_FOR_REVIEW","appleState":"IN_REVIEW""#
            if snapshot {
                return """
                {\(target),\(status),"stage":"submitted","submittedDate":820104681.67,
                 "marketingVersion":"1.2","buildNumber":"63","buildId":"matched",
                 "source":{"revision":"\(commit)","dirty":true,"unrelatedChanges":["AGENTS.md"]},
                 "storeReadback":{"buildId":"matched","state":"WAITING_FOR_REVIEW"}}
                """
            }
            return """
            {\(target),\(status),"submittedDate":"2026-12-21T12:30:34.272Z","state":"submitted",
             "version":"1.2","buildNumber":"63","sourceCommit":"\(commit)",
             "upload":{"uploaded":true,"buildId":"matched"},
             "package":{"CFBundleIdentifier":"org.example.App","CFBundleVersion":"63","CFBundleShortVersionString":"1.2"}}
            """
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
        let range = try #require(result.range)
        #expect(result.showsPreview)
        #expect(range.base == base)
        #expect(range.commits.map(\.kind) == [.app, .app, .supporting, .documentation])
        #expect(range.commits.prefix(2).map(\.subject) == ["New work", "Select books · Wörter"])
        #expect(!range.commits.contains { $0.id == base })
        try await f.run(["add", "draft.swift"])
        try Data("more".utf8).write(to: f.repo.appendingPathComponent("App.swift"))
        let refreshed = try await f.request().load(history: f.history)
        #expect(refreshed.range?.commits == range.commits)
    }

    @Test func betaAndStoreUseDifferentCommitRanges() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let submitted = try await f.commit("App Store")
        let upload = try await f.commit("Beta", ["App.swift": "beta"])
        let new = try await f.commit("After beta", ["App.swift": "changed again"])
        try f.publish([f.record(submitted), f.record(upload, number: "70", id: "beta")])
        let store = try await f.request().load(history: f.history)
        #expect(store.range?.commits.map(\.id) == [new, upload])
        var beta = f.request(buildID: "beta", number: "70", version: "1.10")
        beta.source = .testFlight
        let result = try await beta.load(history: f.history)
        #expect(result.range?.commits.map(\.id) == [new])
        var wrongTrain = f.request(buildID: "beta", number: "70", version: "1.9")
        wrongTrain.source = .testFlight
        let wrong = try await wrongTrain.load(history: f.history)
        #expect(wrong.isUnavailable)
    }

    @Test func linkedProjectInsideRepositoryKeepsItsOwnBetaHistory() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let upload = try await f.commit("TestFlight", ["ios/Example/App.swift": "v1"])
        let link = f.path.appendingPathComponent("Xcode Project")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.repo.appendingPathComponent("ios/Example"))
        let data = try JSONEncoder().encode([f.record(upload)])
        let update = try await f.commit("App change", ["ios/Example/App.swift": "v2",
            "ios/Example/docs/blitz-builds.json": String(decoding: data, as: UTF8.self)])
        try await f.commit("Unrelated", ["other/Tool.swift": "tool"])
        let beta = DashboardBuildHistory(project: .init(path: link.path, bundleID: "org.example.App",
            platform: .iOS, configuration: "Release"), appID: "123", store: f.request(version: "1.10").store,
            local: f.request().local, source: .testFlight)
        let result = try await beta.load(history: f.history)
        #expect(result.range?.commits.map(\.id) == [update])
    }

    @Test func lowerBetaVersionAndLaterBuildRequireVerifiedAncestry() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let uploaded = try await f.commit("Earlier upload")
        let local = try await f.commit("Later development build", ["App.swift": "local"])
        var beta = f.request(version: "2.0")
        beta.source = .testFlight
        let unverified = try await beta.load(history: f.history)
        #expect(unverified.isUnavailable)
        let record = BuildSource(appID: "123", bundleID: "org.example.App", platform: "IOS",
            version: "2.0", buildNumber: "63", commit: uploaded, dirty: false, buildID: "matched")
        try f.publish([record])
        let result = try await beta.load(history: f.history)
        #expect(result.range?.commits.map(\.id) == [local])
    }

    @Test func olderLocalProjectGetsANoticeAndNoCommits() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        for request in [f.request(number: "1", version: "2.0"), f.request(number: "72", version: "1.10")] {
            let result = try await request.load(history: f.history)
            guard case .storeAhead = result else {
                Issue.record("Expected an Apple-ahead notice")
                continue
            }
            #expect(result.showsPreview)
            #expect(result.range == nil)
        }
        let same = try await f.request(number: "071", version: "1.10.0").load(history: f.history)
        #expect(same.isUnavailable)
    }

    @Test func anEmptyRangeDoesNotOpenOnHover() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let only = try await f.commit("Submitted")
        try f.publish([f.record(only)])
        let result = try await f.request().load(history: f.history)
        #expect(result.range?.commits.isEmpty == true)
        #expect(!result.showsPreview)
    }

    @Test func olderReleaseReceiptsStartAfterTheSubmittedCommit() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        try await f.commit("Even older")
        let released = try await f.commit("Previously submitted", ["App.swift":"release"])
        let new = try await f.commit("New icon", ["Icon.png":"new"])
        let path = "store-1.2-63/release-record.json"
        let report = f.legacy(released)
        try f.write(report, to: path)
        let result = try await f.request().load(history: f.history)
        #expect(result.range?.commits.map(\.id) == [new])
        for (field, replacement) in [
            ("org.example.App","org.example.Other"), ("IOS","MAC_OS"), ("123","999"),
            ("matched","another"), ("\"uploaded\":true","\"uploaded\":false"),
            ("WAITING_FOR_REVIEW","READY_FOR_REVIEW"), ("IN_REVIEW","PREPARE_FOR_SUBMISSION"),
            ("2026-12-21T12:30:34.272Z",""), ("\"CFBundleVersion\":\"63\"","\"CFBundleVersion\":\"44\""),
            ("\"state\":\"submitted\"","\"state\":\"submitted\",\"dirty\":true"),
            (released,"--all"), ("\"state\":\"submitted\"","\"state\":\"pending\"")
        ] {
            try f.write(report.replacingOccurrences(of: field, with: replacement), to: path)
            let mismatch = try await f.request().load(history: f.history)
            #expect(mismatch.isUnavailable)
        }
        try f.write(report, to: path)
        try f.publish([f.record(new)])
        let conflicting = try await f.request().load(history: f.history)
        #expect(conflicting.isUnavailable)
    }

    @Test func structuredReleaseReportChecksChangesAndStoreReadback() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("Submitted")
        let next = try await f.commit("New code", ["App.swift":"new"])
        let report = f.legacy(base, snapshot: true)
        let path = "release-1.2-63.json"
        try f.write(report, to: path)
        let valid = try await f.request().load(history: f.history)
        #expect(valid.range?.commits.map(\.id) == [next])
        for bad in [report.replacingOccurrences(of: "AGENTS.md", with: "App.swift"),
                    report.replacingOccurrences(of: "\"AGENTS.md\"", with: ""),
                    report.replacingOccurrences(of: "\"buildId\":\"matched\",\"state\"", with: "\"buildId\":\"wrong\",\"state\"")] {
            try f.write(bad, to: path)
            let rejected = try await f.request().load(history: f.history)
            #expect(rejected.isUnavailable)
        }
    }

    @Test func reportsWithoutNumbersRequireHistoricalXcodeSettings() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let project = "App.xcodeproj/project.xcproj"
        let json = """
        {"configurations":["Release"],"targets":[{"name":"App","product-type":"application",
          "build-settings":{"PRODUCT_BUNDLE_IDENTIFIER":"org.example.App","SDKROOT":"iphoneos",
          "MARKETING_VERSION":"1.2","CURRENT_PROJECT_VERSION":"63"}}]}
        """
        let base = try await f.commit("Submitted", [project: json])
        let next = try await f.commit("Next build", [project: json.replacingOccurrences(of: "63", with: "64")])
        let path = "release-1.2/release-report.json"
        let report = f.legacy(base, snapshot: true)
            .replacingOccurrences(of: #""marketingVersion":"1.2","buildNumber":"63","#, with: "")
        try f.write(report, to: path)
        let result = try await f.request().load(history: f.history)
        #expect(result.range?.commits.map(\.id) == [next])
        try f.write(report.replacingOccurrences(of: base, with: next), to: path)
        let mismatch = try await f.request().load(history: f.history)
        #expect(mismatch.isUnavailable)
    }

    @Test func legacySubmissionLookupDoesNotFollowSymlinks() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("Submitted")
        try await f.commit("Change", ["App.swift":"new"])
        let report = try f.write(f.legacy(base), to: "other/release-record.json")
        let dir = f.repo.appendingPathComponent(".blitz/store-1.2-63")
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: report.deletingLastPathComponent())
        let result = try await f.request().load(history: f.history)
        #expect(result.isUnavailable)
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
            #expect(result.isUnavailable)
        }
        try f.publish([f.record(head), f.record(base)])
        let conflict = try await f.request().load(history: f.history)
        #expect(conflict.isUnavailable)
        try f.publish([f.record("--all")])
        let invalid = try await f.request().load(history: f.history)
        #expect(invalid.isUnavailable)
        try f.publish([f.record(head)])
        try await f.run(["checkout", "-q", "--detach", base])
        let ahead = try await f.request().load(history: f.history)
        #expect(ahead.isUnavailable)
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
        #expect(unmatched.isUnavailable)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: copy, uploadID: "second", buildID: "matched")
        let result = try await f.request().load(history: f.history)
        #expect(result.showsPreview)
        #expect(result.range?.base == base)
        #expect(result.range?.commits.map(\.id) == [later.commit])
    }

    @Test func pendingUploadAndDirtySourceNeverShowCommits() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        try await f.commit("One")
        try Data("local".utf8).write(to: f.repo.appendingPathComponent("draft.swift"))
        let snapshot = try await f.git.snapshot()
        try f.history.exported(appID: "123", metadata: f.metadata, artifact: f.artifact, before: snapshot, after: snapshot)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: f.artifact, uploadID: "upload", buildID: nil)
        let pending = try await f.request(version: "1.10").load(history: f.history)
        #expect(pending.isUnavailable)
        try f.history.uploaded(appID: "123", metadata: f.metadata, snapshot: f.artifact, uploadID: "upload", buildID: "matched")
        let dirty = try await f.request().load(history: f.history)
        #expect(dirty.isUnavailable)
    }

    @Test func evenAnExactVersionTagAloneCannotProveSubmission() async throws {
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
        #expect(result.isUnavailable)
        let wrong = try await f.request().load(history: f.history)
        #expect(wrong.isUnavailable)
        let otherPlatform = try await f.request(number: "21", platform: .macOS).load(history: f.history)
        #expect(otherPlatform.isUnavailable)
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
        #expect(bound.isUnavailable)
        let reservation = try await f.request(buildID: "reservation").load(history: f.history)
        #expect(reservation.isUnavailable)
        try Data(upload.replacingOccurrences(of: "App.ipa", with: "Other.ipa").utf8)
            .write(to: dir.appendingPathComponent("upload.json"))
        let wrong = try await f.request().load(history: f.history)
        #expect(wrong.isUnavailable)
    }

    @Test func paginationKeepsTheOriginalHeadAndProjectScope() async throws {
        let f = try await Fixture()
        defer { f.cleanUp() }
        let base = try await f.commit("Release")
        let one = try await f.commit("First change", ["New.swift":"first"])
        let two = try await f.commit("Next", ["App.swift": "next"])
        let three = try await f.commit("Last", ["App.swift": "last"])
        let log = ProjectCommitLog(pageSize: 2)
        let first = try await log.page(git: f.git, base: base, head: three, offset: 0)
        #expect(first.hasMore)
        #expect(first.commits.map(\.id) == [three, two])
        try await f.commit("Made while viewing", ["New.swift": "after"])
        let next = try await log.page(git: f.git, base: base, head: three, offset: 2)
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

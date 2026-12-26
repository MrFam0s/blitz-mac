import BlitzMCPCommon
import CryptoKit
import Foundation
import Testing
@testable import Blitz

final class ReviewContactFixture: AppReviewLookup, ReviewMessenger {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    deinit { try? FileManager.default.removeItem(at: dir) }
    var targetPlatform = "IOS"
    var target: AppReviewTarget {
        AppReviewTarget(accountKey: "account", appId: "12", bundleId: "org.example.App", platform: targetPlatform,
                        versionId: "version", expectedBuildId: "build", expectedSubmissionId: "submission")
    }
    var state = "UNRESOLVED_ISSUES"
    var date: String? = "2026-11-17T14:15:16.314Z"
    var buildID = "build"
    var platform = "IOS"
    var buildPlatform = "IOS"
    var submissionIDs = ["submission"]
    var relatedVersion = "version"
    var inbox = ReviewInbox(providerId: "provider", threads: [
        .init(id: "thread", revision: "revision", hasDraft: false, canReply: true, messages: [
            .init(id: "question", sender: "apple", date: "2026-11-17T14:16:00Z", text: "Can you clarify this feature?", bodyHash: "")
        ])
    ])
    var sent: [String] = []
    var delivery: ReviewDelivery? = .init(outcome: .confirmed, messageId: "reply")
    let reply = ReviewReply(providerId: "provider", threadId: "thread", revision: "revision", responseBody: "This works offline.")
    private var versionState: String { state == "UNRESOLVED_ISSUES" ? "REJECTED" : state }

    var contact: AppReviewContact {
        AppReviewContact(target: target, api: self, messenger: self, receipts: ReviewReceipts(directory: dir), validate: {})
    }

    func fetchApp(id: String) async throws -> ASCApp {
        .init(id: "12", attributes: .init(bundleId: "org.example.App", name: "Example", primaryLocale: nil,
                                          vendorNumber: nil, contentRightsDeclaration: nil), relationships: nil)
    }

    func fetchAppStoreVersions(appId: String) async throws -> [ASCAppStoreVersion] {
        [.init(id: "version", attributes: .init(versionString: "1.2.1", appStoreState: versionState, releaseType: nil,
                                               createdDate: nil, copyright: nil, platform: platform))]
    }

    func fetchBuildAttachedToVersion(versionId: String) async throws -> ASCBuild? {
        .init(id: buildID, attributes: .init(version: "7", uploadedDate: nil, processingState: "VALID", expirationDate: nil,
                                           expired: nil, minOsVersion: nil, iconAssetToken: nil),
              relationships: .init(app: .init(data: .init(id: "12"))),
              preReleaseVersion: .init(id: "train", attributes: .init(version: "1.2.1", platform: buildPlatform)))
    }

    func fetchReviewSubmissions(appId: String) async throws -> [ASCReviewSubmission] {
        submissionIDs.map { .init(id: $0, attributes: .init(state: state, submittedDate: date, platform: platform)) }
    }

    func fetchReviewSubmissionItems(submissionId: String) async throws -> [ASCReviewSubmissionItem] {
        [.init(id: "item", attributes: .init(state: versionState == "REJECTED" ? "REJECTED" : "READY_FOR_REVIEW",
                                            resolved: nil, createdDate: nil),
               relationships: .init(appStoreVersion: .init(data: .init(type: "appStoreVersions", id: relatedVersion))))]
    }

    func reviewThreads(_ parameters: [String: String]) async throws -> ReviewInbox {
        #expect(parameters["submissionId"] == "submission")
        #expect(parameters["binding"]?.count == 64)
        return inbox
    }

    func reviewReply(_ parameters: [String: String], reply: ReviewReply) async throws -> ReviewDelivery {
        sent.append(reply.responseBody)
        guard let delivery else { throw URLError(.timedOut) }
        return delivery
    }

    func record(_ id: String, _ sender: String, _ body: String) {
        let hash = SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
        let old = inbox.threads[0]
        inbox.threads[0] = .init(id: old.id, revision: old.revision, hasDraft: old.hasDraft, canReply: old.canReply,
                                 messages: old.messages + [.init(id: id, sender: sender, date: "", text: body, bodyHash: hash)])
    }
}

struct AppReviewContactTests {
    @Test func preparingStatusAndExpediteNeverSends() async throws {
        let f = ReviewContactFixture()
        f.state = "WAITING_FOR_REVIEW"
        f.platform = "MAC_OS"
        f.buildPlatform = f.platform
        f.targetPlatform = f.platform
        let info = try await f.contact.current()
        let prepared = try await AppReviewDraft.prepare(info, topic: .status, details: "", language: "de", useAI: false)
        #expect(prepared.outcome == "prepared" && !prepared.sent)
        #expect(prepared.source == "template")
        #expect(prepared.contactURL.absoluteString == "https://developer.apple.com/contact/topic/SC1103/subtopic/30020/solution/CONTACT.EML.GEN/details")
        for fact in ["Example", "macOS 1.2.1 (Build 7)", "org.example.App", "Einreichung submission", "2026", "14:15 UTC"] {
            #expect(prepared.draft.contains(fact))
        }
        let urgent = try await AppReviewDraft.prepare(info, topic: .expedite, details: "Launch on Friday", language: "en", useAI: false)
        #expect(urgent.draft.contains("Launch on Friday"))
        #expect(urgent.contactURL.query == "topic=expedite" && !urgent.sent)
        for topic in [ReviewTopic.expedite, .clarification] {
            await #expect(throws: ReviewContactError.self) {
                try await AppReviewDraft.prepare(info, topic: topic, details: "  ", language: "en", useAI: false)
            }
        }
        #expect(try await !f.contact.read(info).threads[0].canReply)
        await #expect(throws: ReviewContactError.self) { try await f.contact.send(f.reply) }
        #expect(f.sent.isEmpty)
    }

    @Test func requireExactLiveVersionSubmissionBuildAndDate() async throws {
        let changes: [(ReviewContactFixture) -> Void] = [
            { $0.state = "READY_FOR_REVIEW" }, { $0.state = "COMPLETE" }, { $0.date = nil }, { $0.date = "?" },
            { $0.buildID = "new" }, { $0.buildPlatform = "MAC_OS" }, { $0.platform = "MAC_OS" },
            { $0.relatedVersion = "other" }, { $0.submissionIDs = ["submission", "second"] },
            { $0.submissionIDs = ["new"] }, { $0.submissionIDs = [] }
        ]
        for change in changes {
            let f = ReviewContactFixture()
            change(f)
            await #expect(throws: ReviewContactError.self) { try await f.contact.current() }
        }
    }

    @Test func exactReplyRequiresMatchingThreadProviderAndRevision() async throws {
        let f = ReviewContactFixture()
        let info = try await f.contact.current()
        let draft = try await AppReviewDraft.prepare(info, topic: .clarification, details: "", language: "en", useAI: false)
        #expect(!draft.sent && draft.draft.contains("iOS 1.2.1"))
        let original = f.inbox.threads[0]
        for (provider, id, revision, allowed, hasDraft) in [
            ("other", "thread", "revision", true, false), ("provider", "old", "revision", true, false),
            ("provider", "thread", "stale", true, false), ("provider", "thread", "revision", false, false),
            ("provider", "thread", "revision", true, true)
        ] {
            f.inbox = .init(providerId: provider, threads: [.init(id: id, revision: revision, hasDraft: hasDraft,
                                                                canReply: allowed, messages: original.messages)])
            await #expect(throws: ReviewContactError.self) { try await f.contact.send(f.reply) }
        }
        f.inbox.threads = [original]
        f.date = "2026-12-01T10:01:00Z"
        await #expect(throws: ReviewContactError.self) { try await f.contact.send(f.reply, expecting: info) }
        #expect(f.sent.isEmpty)
        #expect(try await f.contact.send(f.reply).verified)
        await #expect(throws: ReviewContactError.self) { try await f.contact.send(f.reply) }
        #expect(f.sent == [f.reply.responseBody])
    }

    @Test func lostReceiptRequiresOneNewExactDeveloperMessageAcrossRestart() async throws {
        let f = ReviewContactFixture()
        f.delivery = nil
        f.record("prior", "developer", f.reply.responseBody)
        let info = try await f.contact.current()
        #expect(try await f.contact.send(f.reply).outcome == .unknown)
        // Each access constructs a new receipts actor reading the same private directory.
        let files = try FileManager.default.contentsOfDirectory(at: f.dir, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let stored = try String(contentsOf: files[0], encoding: .utf8)
        #expect(!stored.contains(f.reply.responseBody))
        f.record("echo", "apple", f.reply.responseBody)
        f.record("different", "developer", "Another developer response")
        let pending = try await f.contact.read(info).threads[0]
        #expect(pending.lastAttempt?.outcome == .unknown && !pending.canReply)
        await #expect(throws: ReviewContactError.self) { try await f.contact.send(f.reply) }
        f.record("new", "developer", f.reply.responseBody)
        let fresh = try await f.contact.read(info).threads[0]
        #expect(fresh.lastAttempt?.verified == true && fresh.lastAttempt?.messageId == "new")
        #expect(f.sent.count == 1)
    }

    @Test func knownIDMayOnlyBeConfirmedByThatMessage() async throws {
        let f = ReviewContactFixture()
        f.delivery = .init(outcome: .sent, messageId: "expected")
        let info = try await f.contact.current()
        #expect(try await !f.contact.send(f.reply).verified)
        f.record("wrong", "developer", f.reply.responseBody)
        #expect(try await f.contact.read(info).threads[0].lastAttempt?.outcome == .sent)
        f.record("expected", "developer", f.reply.responseBody)
        #expect(try await f.contact.read(info).threads[0].lastAttempt?.verified == true)
        #expect(f.sent.count == 1)
    }

    @Test func reviewCommandsAndSchemas() throws {
        let op = UUID().uuidString
        for (command, name) in [("prepare", "store_review_contact_prepare"), ("threads", "store_review_threads_list"),
                                ("reply", "store_review_reply")] {
            let invocation = try BlitzReleaseCLI.parse(["review", command, "--request", "-"])
            #expect(invocation.tool == name)
        }
        #expect(throws: (any Error).self) { try BlitzReleaseCLI.parse(["release", "reply", "--request", "-"]) }
        let target = ["projectId": "p", "appId": "12", "platform": "IOS", "bundleId": "org.example.App"]
        var prepare: [String: Any] = ["accountKey": "a", "target": target, "topic": "status", "language": "de", "useAI": false]
        #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_contact_prepare", prepare) }
        prepare["target"] = target.merging(["versionId": "v"]) { _, new in new }
        try MCPStoreArguments.validate("store_review_contact_prepare", prepare)
        prepare["confirm"] = true
        #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_contact_prepare", prepare) }
        let args: [String: Any] = ["accountKey": "a", "operationId": op, "threadId": "thread", "providerId": "team",
                                   "revision": String(repeating: "a", count: 64), "responseBody": "Message", "confirm": true]
        try MCPStoreArguments.validate("store_review_reply", args)
        let invalid: [(String, Any?)] = [("confirm", false), ("confirm", 1), ("confirm", nil), ("confirm", "true"),
                                        ("responseBody", " \n"), ("responseBody", String(repeating: "a", count: 4001)),
                                        ("revision", "invalid"), ("providerId", nil), ("threadId", "../x"), ("target", target)]
        for (field, value) in invalid {
            var changed = args
            changed[field] = value
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_reply", changed) }
        }
        for verified in [true, false] {
            let receipt = #"{"jsonrpc":"2.0","id":"id","result":{"content":[{"type":"text","text":"{\"verified\":\#(verified)}"}]}}"#
            let result = try BlitzReleaseCLI.output(response: receipt, id: "id", tool: "store_review_reply")
            #expect(result.failed != verified)
        }
    }
}

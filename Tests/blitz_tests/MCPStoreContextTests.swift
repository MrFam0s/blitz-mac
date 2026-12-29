import Foundation
import Testing
@testable import Blitz

struct MCPStoreContextTests {
    let target = ["projectId": "Project", "appId": "12", "bundleId": "org.example.Test", "platform": "IOS"]

    @Test func exactlyOneNamedTargetAndAccount() throws {
        let name = "store_availability_get"
        let op = UUID().uuidString
        try MCPStoreArguments.validate(name, ["target": target, "accountKey": "a"])
        try MCPStoreArguments.validate(name, ["operationId": op, "accountKey": "a"])
        for bad: [String: Any] in [
            ["target": target], ["accountKey": "a"],
            ["target": target, "accountKey": "a", "operationId": op],
            ["operationId": "../other", "accountKey": "a"],
            ["target": target.merging(["appId": "../other"]) { _, new in new }, "accountKey": "a"],
            ["target": target.merging(["projectPath": "/tmp"]) { _, new in new }, "accountKey": "a"],
            ["target": target, "accountKey": "a", "arguments": ["--force"]]
        ] {
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(name, bad) }
        }
    }

    @Test func previewRequiresVersionAndWritesRequireBooleanConsent() throws {
        var args: [String: Any] = ["target": target, "accountKey": "a", "locale": "de-DE", "deviceType": "IPHONE_69"]
        #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_previews_list", args) }
        args["target"] = target.merging(["versionId": "v1"]) { _, new in new }
        try MCPStoreArguments.validate("store_previews_list", args)
        args["filePath"] = "de.mp4"
        for invalid: Any? in [nil, false, 1, "true"] {
            args["confirm"] = invalid
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_preview_upload", args) }
        }
        args["confirm"] = true
        try MCPStoreArguments.validate("store_preview_upload", args)
    }

    @Test func newWritesHaveScopedApprovalCategories() {
        let names = MCPRegistry.storeTools.compactMap { $0["name"] as? String }
        #expect(Set(names).count == 20)
        for name in names {
            #expect(MCPRegistry.allToolNames().filter { $0 == name }.count == 1)
            let category = MCPRegistry.category(for: name)
            if name.hasSuffix("_get") || name.hasSuffix("_list") || ["store_review_contact_prepare", "store_review_contact_open", "store_review_contact_receipt"].contains(name) { #expect(category == .query) }
            else if name == "store_review_contact_send" { #expect(category == .ascReviewContact) }
            else if name == "store_review_reply" { #expect(category == .ascReviewReply) }
            else if name == "store_search_media_set" { #expect(category == .ascSearchMediaMutation) }
            else if name.hasPrefix("store_preview") { #expect(category == .ascPreviewMutation) }
            else if name.hasPrefix("store_china") { #expect(category == .ascComplianceMutation) }
            else if name == "store_customer_review_reply" { #expect(category == .ascCustomerReviewMutation) }
            else if name.hasPrefix("store_iap_") { #expect(category == .ascIAPSaleMutation) }
            else { #expect(category == .ascAvailabilityMutation) }
            if category != .query {
                let request = ApprovalRequest(id: "test", toolName: name, description: "", parameters: [:], category: category)
                #expect(request.requiresApproval(permissionToggles: ["ascScreenshotMutation": true, "ascFormMutation": true]))
                if category == .ascIAPSaleMutation {
                    #expect(request.requiresApproval(permissionToggles: ["ascAvailabilityMutation": true]))
                }
                #expect(!request.requiresApproval(permissionToggles: [category.rawValue: true]))
            }
        }
    }

    @Test func customerReviewsRequireAnExplicitAppTargetAcrossStoreVersions() throws {
        let list = "store_customer_reviews_list"
        let args: [String: Any] = ["target": target, "accountKey": "a"]
        try MCPStoreArguments.validate(list, args)
        for limit in [1, 50, 200] {
            try MCPStoreArguments.validate(list, args.merging(["limit": limit]) { _, new in new })
        }
        for invalid: [String: Any] in [
            ["accountKey": "a", "operationId": UUID().uuidString],
            ["target": target],
            ["target": target.merging(["versionId": "draft"]) { _, new in new }, "accountKey": "a"],
            ["target": target.filter { $0.key != "platform" }, "accountKey": "a"],
            ["target": target.merging(["platform": "Other"]) { _, new in new }, "accountKey": "a"],
            args.merging(["operationId": UUID().uuidString]) { _, new in new },
            args.merging(["confirm": true]) { _, new in new }
        ] {
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(list, invalid) }
        }
        for invalid: Any in [0, 201, true, 3.5, "5", NSNull()] {
            let bad = args.merging(["limit": invalid]) { _, new in new }
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(list, bad) }
        }
    }

    @Test func customerReplyRequiresExactReviewAndExplicitBooleanConfirmation() throws {
        let reply = "store_customer_review_reply"
        let args: [String: Any] = ["target": target, "accountKey": "a", "versionId": "historical-version",
                                   "reviewId": "review-1", "responseBody": "  Danke!\nThank you.  ", "confirm": true]
        try MCPStoreArguments.validate(reply, args)
        try MCPStoreArguments.validate(reply, args.merging(["expectedResponseRevision": "current-revision"]) { _, new in new })
        for required in ["target", "accountKey", "reviewId", "versionId", "responseBody", "confirm"] {
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(reply, args.filter { $0.key != required }) }
        }
        for (key, invalid): (String, Any) in [
            ("reviewId", "a/b"), ("versionId", "../v"), ("confirm", false), ("confirm", 1), ("confirm", "true"),
            ("responseBody", "\n\t "), ("responseBody", "a\u{0}b"), ("responseBody", String(repeating: "a", count: 5971)),
            ("expectedResponseRevision", ""), ("submissionId", "draft")
        ] {
            let bad = args.merging([key: invalid]) { _, new in new }
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate(reply, bad) }
        }
    }

    @Test func customerReviewPayloadIncludesTheVersionAndCurrentReplyRevision() throws {
        let decoder = JSONDecoder()
        let rawReview = #"{"id":"review-1","attributes":{"rating":4,"body":"Good","territory":"DEU"}}"#
        var review = try decoder.decode(ASCCustomerReview.self, from: Data(rawReview.utf8))
        review.versionId = "historical-version"
        let unanswered = MCPExecutor.customerReviewPayload(review)
        #expect(unanswered["response"] is NSNull)
        #expect(unanswered["id"] as? String == review.id)
        #expect(unanswered["versionId"] as? String == "historical-version")
        #expect(unanswered["territory"] as? String == "DEU")
        let rawReply = #"{"type":"customerReviewResponses","id":"response-1","attributes":{"responseBody":"Danke!","state":"PENDING_PUBLISH"}}"#
        let reply = try decoder.decode(ASCCustomerReviewResponse.self, from: Data(rawReply.utf8))
        review.response = reply
        let answered = MCPExecutor.customerReviewPayload(review)
        #expect(JSONSerialization.isValidJSONObject(answered))
        let response = try #require(answered["response"] as? [String: Any])
        #expect(response["revision"] as? String == reply.revision)
        #expect(response["responseBody"] as? String == "Danke!")
        #expect(response["state"] as? String == "PENDING_PUBLISH")
    }

    @Test func stagedFilesAreConfinedAndStable() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("Video DE.mp4")
        try Data("first".utf8).write(to: original)
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked.mp4"), withDestinationURL: original)
        try fm.createSymbolicLink(at: root.appendingPathComponent("folder"), withDestinationURL: root)
        let staged = try MCPStoreFile.stage(relativePath: original.lastPathComponent, projectRoot: root, allowedExtensions: ["mp4"])
        defer { staged.remove() }
        try Data("second".utf8).write(to: original)
        #expect(staged.url.lastPathComponent == original.lastPathComponent)
        #expect(try Data(contentsOf: staged.url) == Data("first".utf8))
        for path in ["../Video DE.mp4", original.path, "linked.mp4", "folder/Video DE.mp4", ".git/a.mp4", "a.mov"] {
            #expect(throws: (any Error).self) { try MCPStoreFile.stage(relativePath: path, projectRoot: root, allowedExtensions: ["mp4"]) }
        }
        #expect(throws: (any Error).self) {
            try MCPStoreFile.stage(relativePath: original.lastPathComponent, projectRoot: root, allowedExtensions: ["mp4"], maxBytes: 2)
        }
    }
}

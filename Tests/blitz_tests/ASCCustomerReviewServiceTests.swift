import Foundation
import Testing
@testable import Blitz

@Suite struct ASCCustomerReviewServiceTests {
    private struct Request {
        let method: String
        let url: URLComponents
        let body: Data?
        func query(_ key: String) -> String? { url.queryItems?.first(where: { $0.name == key })?.value }
    }
    private actor Transport {
        var requests: [Request] = []
        var replies: [String]
        init(_ replies: [String]) { self.replies = replies }
        nonisolated var service: AppStoreConnectService {
            AppStoreConnectService(requestTransport: { method, path, _, body in
                try await self.request(method, path, body)
            })
        }
        func request(_ method: String, _ path: String, _ body: Data?) throws -> ASCDaemonClient.HTTPResponse {
            requests.append(Request(method: method, url: try #require(URLComponents(string: path)), body: body))
            guard !replies.isEmpty else { throw URLError(.badServerResponse) }
            return .init(statusCode: method == "POST" ? 201 : 200, headers: [:], contentType: "application/json", body: Data(replies.removeFirst().utf8))
        }
    }

    private func version(_ id: String, platform: String = "MAC_OS") -> String {
        #"{"id":"\#(id)","type":"appStoreVersions","attributes":{"platform":"\#(platform)","versionString":"1.0"}}"#
    }
    private func review(_ id: String, date: String = "2026-11-29T12:00:00Z", response: String = "null") -> String {
        #"{"type":"customerReviews","id":"\#(id)","attributes":{"rating":4,"createdDate":"\#(date)"},"relationships":{"response":{"data":\#(response)}}}"#
    }
    private func response(_ body: String, id: String = "reply", parent: String? = nil) -> String {
        let relationship = parent.map { #","relationships":{"review":{"data":{"type":"customerReviews","id":"\#($0)"}}}"# } ?? ""
        return #"{"type":"customerReviewResponses","id":"\#(id)","attributes":{"responseBody":"\#(body)","state":"PENDING_PUBLISH"}\#(relationship)}"#
    }
    private let linked = #"{"type":"customerReviewResponses","id":"reply"}"#

    @Test func listsNewestReviewsAcrossPlatformVersionsAndJoinsByRelationship() async throws {
        let transport = Transport([
            #"{"data":[\#(version("v1"))],"links":{"next":"?cursor=versions"}}"#,
            #"{"data":[\#(version("v2"))]}"#,
            #"{"data":[\#(review("old", date: "2026-11-29T13:00:00+02:00"))],"links":{"next":"?cursor=reviews"}}"#,
            #"{"data":[\#(review("oldest", date: "2025-01-01T00:00:00Z"))]}"#,
            #"{"data":[\#(review("new", response: linked))],"included":[\#(response("Developer reply"))]}"#
        ])
        let rows = try await transport.service.fetchCustomerReviews(appId: "app", platform: .macOS, limit: 2)
        #expect(rows.map(\.id) == ["new", "old"])
        #expect(rows.map(\.versionId) == ["v2", "v1"])
        #expect(rows[0].response?.responseBody == "Developer reply")
        #expect(rows[0].response?.state == "PENDING_PUBLISH")
        #expect(rows[1].response == nil)
        let requests = await transport.requests
        #expect(requests.count == 5)
        #expect(requests.prefix(2).allSatisfy { $0.url.path == "/v1/apps/app/appStoreVersions" && $0.query("filter[platform]") == "MAC_OS" })
        #expect(requests.suffix(3).allSatisfy { $0.query("include") == "response" && $0.query("sort") == "-createdDate" })
    }

    @Test func resolvesLinksOnlyWithoutAssumingAnUnansweredReview() async throws {
        let transport = Transport([
            #"{"data":[\#(version("v"))]}"#,
            #"{"data":[{"id":"r","type":"customerReviews","attributes":{"rating":3},"relationships":{"response":{"links":{}}}}]}"#,
            #"{"data":\#(linked)}"#, #"{"data":\#(response("Awaiting publication"))}"#
        ])
        let rows = try await transport.service.fetchCustomerReviews(appId: "app", platform: .macOS)
        #expect(rows.first?.response?.responseBody == "Awaiting publication")
        let requests = await transport.requests
        #expect(requests.map(\.url.path).suffix(2) == ["/v1/customerReviews/r/relationships/response", "/v1/customerReviews/r/response"])
    }

    @Test(arguments: [false, true]) func createsAndEditsWithOneExactApplePost(edit: Bool) async throws {
        let id = edit ? "review-edit" : "review-create"
        let existing = response("Earlier")
        let revision = edit ? try JSONDecoder().decode(ASCCustomerReviewResponse.self, from: Data(existing.utf8)).revision : nil
        let transport = Transport([
            #"{"data":[\#(version("v"))]}"#,
            #"{"data":[],"links":{"next":"?cursor=two"}}"#,
            #"{"data":[\#(review(id, response: edit ? linked : "null"))],"included":[\#(edit ? existing : "")]}"#,
            #"{"data":\#(response(" Thanks! ", id: edit ? "replacement" : "reply", parent: id))}"#
        ])
        let saved = try await transport.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: id,
            responseBody: " Thanks! ", expectedResponseRevision: revision)
        #expect(saved.responseBody == " Thanks! ")
        #expect(saved.id == (edit ? "replacement" : "reply"))
        let requests = await transport.requests
        #expect(requests.map(\.method) == ["GET", "GET", "GET", "POST"])
        let post = try #require(requests.last)
        #expect(post.url.path == "/v1/customerReviewResponses")
        let body = try #require(post.body)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let data = try #require(payload["data"] as? [String: Any])
        #expect(data["type"] as? String == "customerReviewResponses")
        #expect(data["attributes"] as? [String: String] == ["responseBody": " Thanks! "])
        let relationships = try #require(data["relationships"] as? [String: [String: [String: String]]])
        #expect(relationships["review"]?["data"] == ["type": "customerReviews", "id": id])
    }

    @Test(arguments: ["platform", "version", "review", "scope", "duplicate", "stale", "create-existing", "pagination", "conflicting", "orphan", "sharedReply"])
    func refusesUnsafeWrites(kind: String) async throws {
        let id = "review-\(kind)"
        let existing = ["stale", "create-existing", "conflicting", "sharedReply"].contains(kind)
        var row = review(kind == "review" ? "other" : id, response: existing ? linked : "null")
        if kind == "duplicate" { row += "," + row }
        if kind == "sharedReply" { row += "," + review("different", response: linked) }
        let links = kind == "pagination" ? #", "links":{"next":"/v1/appStoreVersions/foreign/customerReviews?cursor=two"}"# : ""
        let included = (existing || kind == "orphan") ? [response("Changed"), kind == "conflicting" ? response("Another") : nil].compactMap { $0 }.joined(separator: ",") : ""
        let transport = Transport([
            #"{"data":[\#(version(kind == "version" ? "another" : "v", platform: kind == "platform" ? "IOS" : "MAC_OS"))]}"#,
            #"{"data":[\#(kind == "pagination" ? "" : row)],"included":[\#(included)]\#(links)}"#
        ])
        do {
            let existingRevision = try JSONDecoder().decode(ASCCustomerReviewResponse.self, from: Data(response("Changed").utf8)).revision
            let expectedRevision = kind == "sharedReply" ? existingRevision : (kind == "stale" ? "previous-revision" : nil)
            _ = try await transport.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: id,
                responseBody: "New", expectedResponseRevision: expectedRevision) {
                    if kind == "scope" { throw CancellationError() }
                }
            Issue.record("Expected rejection for \(kind)")
        } catch { }
        #expect(await transport.requests.allSatisfy { $0.method == "GET" })
    }

    @Test(arguments: ["included", "crossed", "lookup", "receipt"])
    func rejectsReplyWithExplicitlyDifferentParent(source: String) async throws {
        let id = "foreign-parent-\(source)"
        let foreign = response("Proposed", parent: "other-review")
        var replies = [#"{"data":[\#(version("v"))]}"#]
        switch source {
        case "included":
            replies.append(#"{"data":[\#(review(id, response: linked))],"included":[\#(foreign)]}"#)
        case "crossed":
            replies.append(#"{"data":[\#(review(id)),\#(review("another", response: linked))],"included":[\#(response("Existing", parent: id))]}"#)
        case "lookup":
            replies += [#"{"data":[\#(review(id, response: linked))]}"#, #"{"data":\#(foreign)}"#]
        default:
            replies += [#"{"data":[\#(review(id))]}"#, #"{"data":\#(foreign)}"#]
        }
        let transport = Transport(replies)
        do {
            _ = try await transport.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: id,
                responseBody: "Proposed", expectedResponseRevision: nil)
            Issue.record("A contradictory review relationship must never yield a successful reply.")
        } catch let error as CustomerReviewError {
            #expect(error == (source == "receipt" ? .unconfirmed : .incomplete))
            #expect(error.needsRefresh == (source == "receipt"))
        }
        #expect(await transport.requests.filter { $0.method == "POST" }.count == (source == "receipt" ? 1 : 0))
    }

    @Test func concurrentServiceInstancesCannotWriteTheSameReview() async throws {
        let first = Transport([#"{"data":[\#(version("v"))]}"#, #"{"data":[\#(review("concurrent"))]}"#, #"{"data":\#(response("First"))}"#])
        let second = Transport([])
        _ = try await first.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: "concurrent",
            responseBody: "First", expectedResponseRevision: nil) {
                do {
                    _ = try await second.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: "concurrent",
                        responseBody: "Second", expectedResponseRevision: nil)
                    Issue.record("Expected a concurrent reply to be rejected")
                } catch {
                    #expect(L10n.$overrideLanguage.withValue("en") { error.localizedDescription }.contains("already submitting"))
                }
            }
        #expect(await second.requests.isEmpty)
        #expect(await first.requests.filter { $0.method == "POST" }.count == 1)
    }

    @Test func unchangedResponseIsReturnedWithoutAnotherPost() async throws {
        let unchanged = response("Unchanged")
        let expected = try JSONDecoder().decode(ASCCustomerReviewResponse.self, from: Data(unchanged.utf8))
        let transport = Transport([#"{"data":[\#(version("v"))]}"#,
                                   #"{"data":[\#(review("unchanged", response: linked))],"included":[\#(unchanged)]}"#])
        let actual = try await transport.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: "unchanged",
            responseBody: "Unchanged", expectedResponseRevision: expected.revision)
        #expect(actual == expected)
        #expect(await transport.requests.allSatisfy { $0.method == "GET" })
    }

    @Test func unknownWriteResultIsNeverAutomaticallyRetried() async throws {
        let transport = Transport([#"{"data":[\#(version("v"))]}"#, #"{"data":[\#(review("uncertain"))]}"#, #"{"data":{}}"#])
        do {
            _ = try await transport.service.respondToCustomerReview(appId: "app", platform: .macOS, versionId: "v", reviewId: "uncertain",
                responseBody: "New", expectedResponseRevision: nil)
            Issue.record("Invalid receipt must not confirm submission")
        } catch { #expect(L10n.$overrideLanguage.withValue("en") { error.localizedDescription }.contains("unknown")) }
        #expect(await transport.requests.filter { $0.method == "POST" }.count == 1)
    }

    @Test func rejectsBlankAndOversizeResponses() {
        #expect(!ASCCustomerReviewResponse.isValidBody(" \n "))
        #expect(!ASCCustomerReviewResponse.isValidBody("Hello\0there"))
        #expect(ASCCustomerReviewResponse.isValidBody(String(repeating: "🦊", count: 5_970)))
        #expect(!ASCCustomerReviewResponse.isValidBody(String(repeating: "🦊", count: 5_971)))
    }
}

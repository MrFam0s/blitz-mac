import Foundation
import Testing
@testable import Blitz

@MainActor
struct ASCCustomerReviewEditorTests {
    private func manager() throws -> ASCManager {
        let manager = ASCManager()
        manager.app = try JSONDecoder().decode(ASCApp.self, from: Data(#"{"id":"123","attributes":{"name":"App","bundleId":"org.example.app"}}"#.utf8))
        manager.credentials = ASCCredentials(issuerId: "team", keyId: "key", privateKey: "unused")
        manager.releasePlatform = .iOS
        manager.loadedProjectId = "asc:org.example.app"
        let review = ASCCustomerReview(id: "review", attributes: .init(rating: 5, title: "Title", body: "Review",
            reviewerNickname: nil, createdDate: nil, territory: nil), versionId: "version")
        manager.customerReviewList = ASCCustomerReviewList(scope: try #require(manager.customerReviewScope), reviews: [review])
        return manager
    }

    private func savedResponse() throws -> ASCCustomerReviewResponse {
        try JSONDecoder().decode(ASCCustomerReviewResponse.self, from: Data(
            #"{"id":"reply","type":"customerReviewResponses","attributes":{"responseBody":"Thanks","state":"PENDING_PUBLISH"}}"#.utf8))
    }

    @Test func platformPickerAndAccountChangesHideOtherReviews() throws {
        let manager = try manager()
        let response = try savedResponse()
        manager.applyCustomerReviewResponse(response, reviewId: "review", appId: "123", platform: .macOS, accountKey: "team:key")
        #expect(manager.customerReviews.first?.response == nil)
        manager.applyCustomerReviewResponse(response, reviewId: "review", appId: "123", platform: .iOS, accountKey: "team:key")
        #expect(manager.customerReviews.first?.response == response)
        manager.credentials = ASCCredentials(issuerId: "other", keyId: "key", privateKey: "unused")
        #expect(manager.customerReviews.isEmpty)
        manager.loadedTabs.insert(.reviews)
        manager.selectReleasePlatform(.macOS)
        #expect(manager.customerReviews.isEmpty)
        #expect(!manager.hasLoadedTabData(.reviews))
    }

    @Test func enteringReplyEditorPinsAccountTargetAndPriorResponse() async throws {
        let manager = try manager()
        let review = try #require(manager.customerReviews.first)
        let editor = try #require(manager.customerReviewEditor(for: review))
        var requests = 0
        manager.service = AppStoreConnectService(requestTransport: { _, _, _, _ in
            requests += 1
            throw CancellationError()
        })
        manager.applyCustomerReviewResponse(try savedResponse(), reviewId: review.id, appId: "123", platform: .iOS, accountKey: "team:key")
        do {
            try await manager.publishCustomerReviewResponse("Old draft", editor: editor)
            Issue.record("Accepted a stale editor")
        } catch let error as CustomerReviewError {
            #expect(error.needsRefresh)
        }
        let updated = try #require(manager.customerReviews.first)
        let updateEditor = try #require(manager.customerReviewEditor(for: updated))
        #expect(updateEditor.review.response?.responseBody == "Thanks")

        manager.credentials = ASCCredentials(issuerId: "other", keyId: "key", privateKey: "unused")
        await #expect(throws: CancellationError.self) { try await manager.publishCustomerReviewResponse("Another draft", editor: updateEditor) }
        #expect(requests == 0)
    }

    @Test func lateReviewListCannotRestoreDataAfterPlatformSwitchOrWrite() async throws {
        for switchPlatform in [false, true] {
            let manager = try manager()
            let saved = try savedResponse()
            manager.customerReviewList = nil
            let service = AppStoreConnectService(requestTransport: { _, path, _, _ in
                let json: String
                if path.contains("customerReviews") {
                    json = #"{"data":[{"id":"review","type":"customerReviews","attributes":{"rating":5},"relationships":{"response":{"data":null}}}]}"#
                } else {
                    json = #"{"data":[{"id":"version","attributes":{"versionString":"1.0","platform":"IOS"}}]}"#
                }
                await MainActor.run {
                    if switchPlatform {
                        manager.selectReleasePlatform(.macOS)
                    } else {
                        manager.applyCustomerReviewResponse(saved, reviewId: "review", appId: "123", platform: .iOS, accountKey: "team:key")
                    }
                }
                return ASCDaemonClient.HTTPResponse(statusCode: 200, headers: [:], contentType: "application/json",
                                                     body: Data(json.utf8))
            })
            if switchPlatform {
                await #expect(throws: CancellationError.self) { try await manager.loadCustomerReviews(using: service) }
                #expect(manager.customerReviews.isEmpty)
            } else {
                try await manager.loadCustomerReviews(using: service)
                #expect(manager.customerReviews.first?.response == saved)
            }
        }
    }

    @Test func switchingTargetsDuringRemoteValidationBlocksThePost() async throws {
        let manager = try manager()
        let editor = try #require(manager.customerReviewEditor(for: manager.customerReviews[0]))
        var posts = 0
        manager.service = AppStoreConnectService(requestTransport: { method, url, _, _ in
            let json: String
            if method == "POST" {
                posts += 1
                throw CancellationError()
            } else if url.contains("customerReviews") {
                await MainActor.run { manager.selectReleasePlatform(.macOS) }
                json = #"{"data":[{"id":"review","type":"customerReviews","attributes":{"rating":5},"relationships":{"response":{"data":null}}}]}"#
            } else {
                json = #"{"data":[{"id":"version","attributes":{"versionString":"1.0","platform":"IOS"}}]}"#
            }
            return ASCDaemonClient.HTTPResponse(statusCode: 200, headers: [:], contentType: "application/json", body: Data(json.utf8))
        })
        await #expect(throws: CancellationError.self) {
            try await manager.publishCustomerReviewResponse("A draft", editor: editor)
        }
        #expect(posts == 0)
    }

    @Test func versionOnlyChangesKeepDraftTargetAndRefreshUsesCurrentResponse() async throws {
        let manager = try manager()
        let editor = try #require(manager.customerReviewEditor(for: manager.customerReviews[0]))
        manager.prepareForVersionSelection("unrelated-version")
        #expect(manager.customerReviewTarget == editor.target)
        manager.service = AppStoreConnectService(requestTransport: { method, path, _, _ in
            #expect(method == "GET")
            let json = path.contains("customerReviews")
                ? #"{"data":[{"id":"review","type":"customerReviews","attributes":{"rating":5},"relationships":{"response":{"data":{"id":"reply","type":"customerReviewResponses"}}}}],"included":[{"id":"reply","type":"customerReviewResponses","attributes":{"responseBody":"Other reply","state":"PENDING_PUBLISH"}}]}"#
                : #"{"data":[{"id":"version","attributes":{"versionString":"1.0","platform":"IOS"}}]}"#
            return ASCDaemonClient.HTTPResponse(statusCode: 200, headers: [:], contentType: "application/json", body: Data(json.utf8))
        })
        let refreshed = try await manager.refreshCustomerReviewEditor(editor)
        #expect(refreshed.target == editor.target)
        #expect(refreshed.review.response?.responseBody == "Other reply")
        #expect(editor.review.response == nil)
        manager.selectReleasePlatform(.macOS)
        manager.selectReleasePlatform(.iOS)
        #expect(manager.customerReviewTarget != editor.target)
    }

    @Test func storeLinksUseSelectedPlatformAndRejectInvalidAppIDs() {
        #expect(ReviewsView.storeReviewsURL(appId: "123", platform: .iOS)?.absoluteString ==
                "https://appstoreconnect.apple.com/apps/123/distribution/activity/ios/ratingsResponses")
        #expect(ReviewsView.storeReviewsURL(appId: "123", platform: .macOS)?.absoluteString ==
                "https://appstoreconnect.apple.com/apps/123/distribution/activity/macos/ratingsResponses")
        #expect(ReviewsView.storeReviewsURL(appId: "", platform: .macOS) == nil)
        #expect(ReviewsView.storeReviewsURL(appId: "123/456", platform: .iOS) == nil)
        #expect(CustomerReviewRow.responseStatus("NEW_APPLE_STATE") == "NEW_APPLE_STATE")
    }
}

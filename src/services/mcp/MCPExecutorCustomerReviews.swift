import Foundation

extension MCPExecutor {
    static func customerReviewPayload(_ review: ASCCustomerReview) -> [String: Any] {
        [
            "id": review.id,
            "versionId": review.versionId as Any? ?? NSNull(),
            "rating": review.attributes.rating,
            "title": review.attributes.title ?? "",
            "body": review.attributes.body ?? "",
            "reviewerNickname": review.attributes.reviewerNickname ?? "",
            "createdDate": review.attributes.createdDate as Any? ?? NSNull(),
            "territory": review.attributes.territory as Any? ?? NSNull(),
            "response": review.response.map(customerReviewResponsePayload) as Any? ?? NSNull()
        ]
    }

    private static func customerReviewResponsePayload(_ response: ASCCustomerReviewResponse) -> [String: Any] {
        [
            "id": response.id, "responseBody": response.responseBody, "revision": response.revision,
            "lastModifiedDate": response.lastModifiedDate as Any? ?? NSNull(),
            "state": response.state as Any? ?? NSNull()
        ]
    }

    func executeCustomerReviewTool(name: String, arguments: [String: Any], context: MCPStoreContext,
                                   platform: ProjectPlatform) async throws -> [String: Any] {
        guard let target = arguments["target"] as? [String: String] else { throw ReleaseWorkflowError.invalidTarget }
        var result: [String: Any] = ["target": target, "accountKey": context.accountKey]
        switch name {
        case "store_customer_reviews_list":
            let limit = arguments["limit"] as? Int ?? 50
            let reviews = try await context.service.fetchCustomerReviews(appId: context.appID, platform: platform, limit: limit)
            try await context.validate()
            result["reviews"] = reviews.map(Self.customerReviewPayload)
            result["limit"] = limit
        case "store_customer_review_reply":
            guard let reviewId = arguments["reviewId"] as? String, let versionId = arguments["versionId"] as? String,
                  let body = arguments["responseBody"] as? String,
                  try ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: arguments) else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            let response = try await context.service.respondToCustomerReview(appId: context.appID, platform: platform,
                versionId: versionId, reviewId: reviewId, responseBody: body,
                expectedResponseRevision: arguments["expectedResponseRevision"] as? String, validate: context.validate)
            await appState.ascManager.applyCustomerReviewResponse(response, reviewId: reviewId, appId: context.appID,
                platform: platform, accountKey: context.accountKey)
            result["reviewId"] = reviewId
            result["versionId"] = versionId
            result["response"] = Self.customerReviewResponsePayload(response)
        default:
            throw MCPServerService.MCPError.invalidToolArgs
        }
        return mcpJSON(result)
    }
}

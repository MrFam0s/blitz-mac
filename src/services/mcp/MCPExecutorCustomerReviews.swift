import Foundation

extension MCPRegistry {
    static func customerReviewTools() -> [[String: Any]] {
        [
            storeTool(name: "store_customer_reviews_list",
                      description: "Read customer reviews for one app and platform across its Store versions. Each review includes its id, versionId, rating, text, date, territory and current developer response with its revision.",
                      properties: ["limit": ["type": "integer", "minimum": 1, "maximum": 200, "default": 50]],
                      required: [], appTargetOnly: true),
            storeTool(name: "store_customer_review_reply",
                      description: "Send the exact authorized public developer reply to one customer review. Copy the review's id and versionId from store_customer_reviews_list. Omit expectedResponseRevision to create a first response, or pass the listed response revision to authorize replacing that exact response. After an uncertain result, read the review again before taking further action.",
                      properties: [
                        "reviewId": ["type": "string", "minLength": 1],
                        "versionId": ["type": "string", "description": "Store version that owns the customer review, as returned by the list."],
                        "responseBody": ["type": "string", "minLength": 1, "maxLength": ASCCustomerReviewResponse.maxBodyLength],
                        "expectedResponseRevision": ["type": "string", "minLength": 1],
                        "confirm": ["type": "boolean", "enum": [true], "description": "True only when the user authorized this exact public reply to this review."]
                      ], required: ["reviewId", "versionId", "responseBody", "confirm"], appTargetOnly: true)
        ]
    }
}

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

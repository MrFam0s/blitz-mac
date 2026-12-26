import Foundation

extension MCPExecutor {
    func executeReviewContact(name: String, arguments: [String: Any], contact: AppReviewContact) async throws -> [String: Any] {
        func object<T: Encodable>(_ value: T) throws -> [String: Any] {
            guard let result = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            return result
        }
        switch name {
        case "store_review_contact_prepare":
            guard let raw = arguments["topic"] as? String, let topic = ReviewTopic(rawValue: raw) else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            let info = try await contact.current()
            let draft = try await AppReviewDraft.prepare(info, topic: topic, details: arguments["details"] as? String ?? "",
                language: arguments["language"] as? String ?? "en",
                useAI: try ReleaseWorkflowArguments.optionalBoolean("useAI", arguments: arguments))
            try await contact.validate()
            return try mcpJSON(object(draft))
        case "store_review_threads_list":
            let info = try await contact.current()
            var result = try object(await contact.read(info))
            result["submission"] = try object(info)
            return mcpJSON(result)
        case "store_review_reply":
            guard let thread = arguments["threadId"] as? String, let provider = arguments["providerId"] as? String,
                  let revision = arguments["revision"] as? String, let text = arguments["responseBody"] as? String,
                  try ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: arguments) else {
                throw ReleaseWorkflowError.confirmationRequired
            }
            let receipt = try await contact.send(.init(providerId: provider, threadId: thread,
                                                       revision: revision, responseBody: text))
            var result = try object(receipt)
            result["threadId"] = thread
            result["verified"] = receipt.verified
            result["nextAction"] = receipt.verified ? "none" : "read_threads_do_not_retry"
            return mcpJSON(result)
        default:
            throw MCPServerService.MCPError.invalidToolArgs
        }
    }
}

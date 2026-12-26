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
            let form = try ReviewSupportRequest(info, account: contact.target.accountKey, topic: topic, body: draft.draft)
            var result = try object(draft)
            result["revision"] = form.revision
            result["lastAttempt"] = try object(ReviewSupportLedger.shared.receipt(for: form.deliveryKey))
            return mcpJSON(result)
        case "store_review_contact_open", "store_review_contact_send":
            guard let raw = arguments["topic"] as? String, let topic = ReviewTopic(rawValue: raw),
                  let text = arguments["responseBody"] as? String, let revision = arguments["revision"] as? String else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            let info = try await contact.current()
            let form = try ReviewSupportRequest(info, account: contact.target.accountKey, topic: topic, body: text)
            guard form.revision == revision else { throw ReviewContactError.changed }
            if name == "store_review_contact_open" {
                let session = await ReviewSupportSession(request: form, contact: contact)
                let result = try await session.present { [appState] in
                    appState.ascManager.openWebAuth(requireDeveloperPortal: true)
                }
                return mcpJSON(result)
            }
            guard let rawID = arguments["formId"] as? String, let id = UUID(uuidString: rawID),
                  try ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: arguments) else {
                throw ReleaseWorkflowError.confirmationRequired
            }
            let receipt = try await ReviewSupportSession.send(id: id, request: form, contact: contact)
            var result = try object(receipt)
            result["submissionId"] = info.submissionId
            result["verified"] = receipt.verified
            result["nextAction"] = receipt.verified ? "none" : "inspect_receipt_do_not_retry"
            return mcpJSON(result)
        case "store_review_contact_receipt":
            guard let raw = arguments["topic"] as? String, let topic = ReviewTopic(rawValue: raw),
                  let id = arguments["submissionId"] as? String,
                  contact.target.expectedSubmissionId == nil || contact.target.expectedSubmissionId == id else {
                throw ReviewContactError.changed
            }
            try await contact.validate()
            let key = ReviewSupportRequest.key(app: contact.target.appId, version: contact.target.versionId,
                                               submission: id, topic: topic)
            let receipt = try ReviewSupportLedger.shared.receipt(for: key)
            var result = try object(receipt)
            result["submissionId"] = id
            result["verified"] = receipt.verified
            return mcpJSON(result)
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

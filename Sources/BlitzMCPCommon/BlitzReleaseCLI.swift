import Foundation

/// The CLI is a transport adapter. All release decisions remain in the app's
/// shared MCP backend; neither shell interpolation nor a second ASC stack is used.
public enum BlitzReleaseCLI {
    public static let searchMediaHelp = """
    Blitz Neo organic App Store search media

    Usage: blitz-neo search-media <list|set> --request <JSON-file|->

    Supply accountKey and exactly one of operationId or the registered
    target {projectId,releaseTargetId,appId,bundleId,platform,versionId}.
    list  Read searchMedia (slot and revision) for each language and approvedAssets.
    set   One editable draft locale only. Add locale, its unchanged revision,
          mediaType (IMAGE or VIDEO), assetId and confirm=true. Obtain specific
          authorization first. A type change removes the placement before creating
          its replacement. A definite rejection triggers an attempt to restore it.

    After interruption use list first. If pendingChange is present, inspect its
    previous and requested assets. Do not retry an uncertain write. An empty slot
    can be restored explicitly with the original asset and a fresh revision.
    For planned changes pass expectedSearchMedia [{locale,mediaType,assetId}]
    to release prepare. This command never submits the app.
    """

    public static let reviewHelp = """
    Blitz Neo App Review contact

    Usage: blitz-neo review <prepare|open|send|receipt|threads|reply> --request <JSON-file|->

    All commands use accountKey and exactly one of operationId or the registered
    target {projectId,releaseTargetId,appId,bundleId,platform,versionId}.
    Supply a submitted version. Read current release status first.

    prepare  Add topic (status, expedite or clarification), optional language
             (en or de), details and useAI (on-device, with template fallback).
             Expedite requires a real reason in details. Review draft and
             lastAttempt. This command never sends or opens a browser.
    open     Fill Apple's form in Blitz without sending. Use the same scope,
             topic, revision and the exact edited draft as responseBody.
             For complete_contact_sign_in_then_reopen, sign in inside the
             contact window, then repeat open to check the form. Never
             restart general ASC login for this contact challenge.
    send     Only after explicit authorization and ready=true. Use the same
             open request plus formId and confirm=true. Never retry a send.
    receipt  Read the local outcome with topic and submissionId from prepare.
             Only confirmed means Apple acknowledged the new request.
             An unconfirmed click stays unknown, including after a restart.
    threads  Read verified conversations. Check hasDraft, canReply and lastAttempt.
    reply    Only for unresolved issues. Pass providerId, threadId (thread id),
             revision, exact responseBody and confirm=true after explicit approval.
             A reply never resubmits an app or opens a new support case.

    Example: {"accountKey":"ISSUER:KEY","operationId":"UUID","topic":"status"}
    For a reply only confirmed means the reply was read back from Apple.
    After a lost result read receipt (new request) or threads (reply).
    """

    public static let iapHelp = """
    Blitz Neo in-app purchases

    Usage: blitz-neo iap <availability|pause|resume> --request <JSON-file|->

    availability  Read Apple's selection, status, restoreSettings and availabilityDigest.
    pause         Save the selection on this Mac and remove the purchase from sale.
    resume        Restore precisely the saved countries and future-country setting.

    All requests include accountKey, iapId (Apple parent ID), productId (StoreKit ID)
    and either operationId or target {projectId,releaseTargetId,appId,bundleId,platform}.
    Use release targets for registered project bindings. Example read:
    {"accountKey":"ISSUER:KEY","operationId":"UUID","iapId":"123","productId":"org.example.pro"}

    Changes also require confirm=true and the unchanged availabilityDigest from
    a fresh read. Only perform the availableAction with specific authorization.
    Sales affect all platforms of this app. Check customer notices and promotions
    before pausing. Auto-renewable subscriptions use a different workflow.
    After an uncertain change, read availability again before doing anything else.
    A verified selection does not prove that the product is approved or on sale.
    """

    public static let help = """
    Blitz Neo release CLI

    See blitz-neo search-media --help for organic search images and videos.
    Optional expectedSearchMedia on prepare asserts locale, mediaType and assetId.

    Usage: blitz-macos-mcp release <command> --request <JSON-file|->
           blitz-macos-mcp release --help
           blitz-neo review --help   Contact App Review about an existing submission.
           blitz-neo iap --help   Read, pause or restore an in-app purchase.

    Commands:
      targets   List this explicitly named project's configured release targets.
      context   Read the explicitly requested project's current MCP target.
      prepare   Record an exact app/build and selected product versions; no Apple writes.
      prepare-draft-refresh  Renew confirmation for corrected age-rating answers on an unsent draft.
      prepare-resubmission  Plan corrections and resubmission of the same rejected review.
      validate  Refresh readiness and the prepared content fingerprint.
      status    Reconcile a saved operation with Apple; no Apple writes.
      submit    Submit only a validated, unchanged operation with its digest.

    Request files contain the same arguments as get_release_context or
    release_<command> in the MCP tool schema. Use '-' to read JSON from stdin.
    Open Blitz Neo once to install the CLI. Release commands then start Blitz Neo
    in the background when needed. Output is JSON. Authentication is shared with
    Blitz. Keep credentials out of request files. A timeout does not authorize
    a retry: use status with the saved operationId to reconcile the result first.

    A status result can expose resumableSubmissionId for a uniquely verified
    existing, unsubmitted draft. After Apple refuses to add an item with HTTP 409,
    run validate on the same operation and inspect the current blockers before
    continuing. A draft ID alone does not establish readiness. To continue that same authorized release, pass
    it as resumeSubmissionId to submit with the unchanged operationId, accountKey,
    confirmationDigest and confirm=true. This rechecks all release guards and
    submits only that existing draft. It never creates another draft. If the final
    submit has an uncertain outcome, use status on that operation; do not replay it.
    A pending operation for the same app and platform can block preparation before
    Blitz checks a different build. Use ASC's read commands to check the requested
    public version and its attached build separately from the uploaded build.
    After an authorized replacement of an app-only draft, prepare the newly bound
    version/build. Blitz verifies that the old review was cleared before issuing
    a fresh operation. Keep the new operation ID for validation and submission.
    Legacy records without write phases additionally report
    requiresLegacyRecoveryConfirmation. Continue them with
    confirmLegacyDraftRecovery=true only when documented evidence proves that
    the previous run stopped before its final submit. The draft state alone
    cannot prove this. No new user approval is needed for unchanged already
    authorized scope, but an unknown old submit outcome must remain blocked.

    If status provides refreshableSubmissionId, inspect ageRatingCorrection.
    Use prepare-draft-refresh with operationId, accountKey, submissionId set to
    that exact ID, and the old confirmationDigest. This updates only the local
    confirmation. Verify the returned answers and run validate. To submit an
    authorized release, pass its new confirmationDigest, resumeSubmissionId set
    to the same draft ID, and confirm=true to submit.

    prepare-resubmission accepts the previous operationId, accountKey and exact
    submissionId. It reads Apple and creates a new operation/digest for the same
    app/build and complete item set. If rejected items remain, set
    resolveRejectedItems=true only after verifying and authorizing their corrections.
    This records the exact item IDs to resolve but performs no Apple writes.
    Validate and explicitly submit the new operation: only its planned rejected
    items are marked resolved, then that same review is resubmitted. Accepted items
    remain untouched. No replacement draft is created. A reply is not resubmission.
    Historical state=submitted is not a current queue status; inspect reviewOutcome,
    nextAction and submissionState. READY_FOR_REVIEW still needs the final send.
    After uncertainty, read status. Only an explicit resumableResubmissionId allows
    continuation of that same child using resumeSubmissionId and the same digest;
    an uncertain final send never permits replay.

    Preparation and validation do not authorize submission. Submission requires
    the user's instruction for the exact app, version, build and release mode.
    The underlying ASC CLI remains available for builds, uploads and metadata.
    Use targets with projectId first when a project supports several platforms.
    Prepare accepts releaseTargetId; it is required for multiple configured targets.
    Select exactly one target. An omitted ID never adopts the UI selection, and no
    command submits all platforms. Later commands use the saved operation's target.

    Joint app + In-App Purchase/subscription submission:
    Prepare optionally accepts reviewItems, an array of exact metadata versions:
      [{"type":"inAppPurchaseVersions","id":"IAP_VERSION_ID"},
       {"type":"subscriptionGroupVersions","id":"GROUP_VERSION_ID"},
       {"type":"subscriptionVersions","id":"SUBSCRIPTION_VERSION_ID"}]
    For an IAP explicitly being reviewed without sale, include keepOffSale=true
    on that review item. Apple must already show no selected or future countries.
    IDs are version resource IDs, not parent product IDs or productId strings.
    Include only authorized products and required new groups. At most 199 unique
    additional versions are allowed; the app version is added separately. Omitted
    or empty reviewItems keeps app-only behavior. Nothing is auto-selected.
    Preparation binds this exact set, product metadata and review media into the
    immutable operation. Later commands cannot change the set. After a pre-submit
    interruption, explicit continuation may add only missing saved items to that
    same owned draft. Unknown final submit outcomes still permit only status.
    """

    public struct Invocation {
        public let tool: String
        public let requestPath: String
    }

    public enum CLIError: LocalizedError {
        case usage, invalidRequest, oversizedRequest, invalidResponse
        public var errorDescription: String? {
            switch self {
            case .usage: return "Invalid command. Use release --help, review --help or iap --help."
            case .invalidRequest: return "Request must be one JSON object containing tool arguments."
            case .oversizedRequest: return "Request exceeds the 1 MiB limit."
            case .invalidResponse: return "Invalid or mismatched reply. Check the review receipt or thread, release status or iap availability. Do not retry a write."
            }
        }
    }

    public static func parse(_ arguments: [String]) throws -> Invocation {
        let commands = ["targets": "get_release_targets", "context": "get_release_context", "prepare": "release_prepare",
                        "prepare-resubmission": "release_prepare_resubmission", "prepare-draft-refresh": "release_prepare_draft_refresh",
                        "validate": "release_validate", "status": "release_status", "submit": "release_submit"]
        let sales = ["availability": "store_iap_availability_get", "pause": "store_iap_pause", "resume": "store_iap_resume"]
        let review = ["prepare": "store_review_contact_prepare", "open": "store_review_contact_open",
                      "send": "store_review_contact_send", "receipt": "store_review_contact_receipt",
                      "threads": "store_review_threads_list", "reply": "store_review_reply"]
        let search = ["list": "store_search_media_list", "set": "store_search_media_set"]
        let groups = ["release": commands, "iap": sales, "review": review, "search-media": search]
        guard arguments.count == 4, let tool = groups[arguments[0]]?[arguments[1]], arguments[2] == "--request",
              !arguments[3].isEmpty else { throw CLIError.usage }
        return Invocation(tool: tool, requestPath: arguments[3])
    }

    public static func request(_ invocation: Invocation, data: Data, id: String) throws -> String {
        guard data.count <= 1_048_576 else { throw CLIError.oversizedRequest }
        guard let arguments = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CLIError.invalidRequest
        }
        let payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": "tools/call",
                                    "params": ["name": invocation.tool, "arguments": arguments]]
        return String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
    }

    public static func output(response: String, id: String, tool: String? = nil) throws -> (json: String, failed: Bool) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any],
              object["jsonrpc"] as? String == "2.0", object["id"] as? String == id else {
            throw CLIError.invalidResponse
        }
        if let error = object["error"] as? [String: Any] { return (try encode(["error": error]), true) }
        guard let result = object["result"] as? [String: Any] else { throw CLIError.invalidResponse }
        let contents = result["content"] as? [[String: Any]] ?? []
        let messages = contents.compactMap { $0["text"] as? String }
        let failed = result["isError"] as? Bool == true || messages.contains { $0.hasPrefix("Error:") }
        if !failed, messages.count == 1,
           let record = try? JSONSerialization.jsonObject(with: Data(messages[0].utf8)) as? [String: Any] {
            let currentSubmission = record["submissionState"] as? String
            let queueConfirmed = ["WAITING_FOR_REVIEW", "IN_REVIEW", "COMPLETING", "COMPLETE"].contains(currentSubmission ?? "")
            let versionConfirmed = ["WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE",
                                    "PROCESSING_FOR_APP_STORE", "READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "ACCEPTED"]
                .contains(record["appleState"] as? String ?? "")
            let currentConfirmed = queueConfirmed && versionConfirmed &&
                (record["reviewOutcome"] == nil || record["reviewOutcome"] as? String == "submitted")
            let incomplete = ((tool?.hasPrefix("store_iap_") == true || tool == "store_review_reply" || tool == "store_search_media_set") && record["verified"] as? Bool != true)
                || (tool == "store_review_contact_open" && (record["ready"] as? Bool != true || record["formId"] as? String == nil))
                || (tool == "store_review_contact_send" && (record["outcome"] as? String != "confirmed" || record["verified"] as? Bool != true))
                || (tool == "release_submit" && (record["state"] as? String != "submitted" || !currentConfirmed))
                || (tool == "release_validate" && (record["validation"] as? [String: Any])?["ready"] as? Bool != true)
            return (try encode(record), incomplete)
        }
        if failed { return (try encode(result), true) }
        throw CLIError.invalidResponse
    }

    private static func encode(_ value: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    }
}

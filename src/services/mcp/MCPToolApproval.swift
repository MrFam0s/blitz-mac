// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import BlitzMCPCommon

typealias MCPRegistry = BlitzMCPCommon.MCPRegistry

/// Approval policy is owned by the app. The stdio helper only shares the tool descriptions.
extension MCPRegistry {
    /// Determine the category for a given tool name
    static func category(for toolName: String) -> ApprovalRequest.ToolCategory {
        switch toolName {
        // Navigation / read-only
        case "app_get_state", "nav_switch_tab", "nav_list_tabs":
            return .navigation
        case "project_list", "project_get_active", "get_release_context", "get_release_targets", "release_prepare", "release_prepare_resubmission", "release_prepare_draft_refresh", "release_validate", "release_status":
            return .query
        case "simulator_list_devices", "simulator_project_status":
            return .query
        case "settings_get":
            return .query
        case "get_blitz_screenshot", "get_tab_state", "get_rejection_feedback":
            return .query

        // Mutations
        case "project_open", "project_create", "project_import", "project_close":
            return .projectMutation
        case "simulator_select_device", "simulator_repair", "simulator_start", "simulator_set_pose":
            return .simulatorControl
        case "settings_update", "settings_save":
            return .settingsMutation

        // ASC credential pre-fill — no approval needed, user must click Save
        case "asc_set_credentials":
            return .query
        case "store_iap_availability_get", "store_china_declarations_get", "store_previews_list", "store_availability_get", "store_customer_reviews_list": return .query
        case "store_search_media_list": return .query
        case "store_search_media_set": return .ascSearchMediaMutation
        case "store_review_contact_prepare", "store_review_threads_list": return .query
        case "store_review_contact_open", "store_review_contact_receipt": return .query
        case "store_review_contact_send": return .ascReviewContact
        case "store_review_reply": return .ascReviewReply
        case "store_customer_review_reply": return .ascCustomerReviewMutation
        case "store_china_declaration_set": return .ascComplianceMutation
        case "store_iap_pause", "store_iap_resume": return .ascIAPSaleMutation
        case "store_availability_set": return .ascAvailabilityMutation
        case "store_preview_upload", "store_preview_set_poster": return .ascPreviewMutation
        case "asc_fill_form":
            return .ascFormMutation
        case "app_information_switch_localization", "store_listing_switch_localization":
            return .ascFormMutation
        case "asc_select_version":
            return .query
        case "asc_create_version", "release_submit":
            return .ascSubmitMutation
        case "screenshots_switch_localization", "screenshots_put_track_slot",
             "screenshots_remove_track_slot", "screenshots_reorder_track", "screenshots_save":
            return .ascScreenshotMutation
        case "asc_open_submit_preview":
            return .ascSubmitMutation
        case "asc_web_auth":
            return .query  // user-interactive (Apple ID login) — no approval needed
        case "asc_confirm_created_app", "asc_reopen_app_setup":
            return .query // Local setup navigation/readback; no Apple mutation.
        case "asc_create_iap", "asc_create_subscription", "asc_set_app_price":
            return .ascFormMutation

        // Build pipeline tools
        case "app_store_setup_signing", "app_store_build", "app_store_upload":
            return .buildPipeline

        default:
            return .unknown
        }
    }
}

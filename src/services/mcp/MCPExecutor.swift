// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import AppKit
import Foundation
import Security

/// Runs an async operation with a timeout. Throws CancellationError if the deadline is exceeded.
func withThrowingTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw CancellationError()
        }
        guard let result = try await group.next() else {
            throw CancellationError()
        }
        group.cancelAll()
        return result
    }
}

/// Target visible when a release tool is requested, before navigation or approval waits.
/// No credentials are stored; accountKey is the existing non-secret account fingerprint.
struct MCPReleaseRequestTarget: Equatable, Sendable {
    let projectID: String?
    let projectPath: String?
    let bundleID: String?
    let platform: String?
    let appID: String?
    let projectRevision: UUID
    let credentialRevision: Int
    let accountKey: String?
    let selectedVersionID: String?
    var releaseTargetID: String? = nil
    var releaseTargetCount: Int = 1

    func matches(_ current: Self) -> Bool {
        projectID == current.projectID && projectPath == current.projectPath
            && releaseTargetID == current.releaseTargetID && releaseTargetCount == current.releaseTargetCount
            && bundleID == current.bundleID && platform == current.platform
            && projectRevision == current.projectRevision
            && credentialRevision == current.credentialRevision && accountKey == current.accountKey
            && (appID == nil || appID == current.appID)
            && (selectedVersionID == nil || selectedVersionID == current.selectedVersionID)
    }

    /// Only explicit version-selection/create handlers use this after completing
    /// their own verified transition; every other request still matches version.
    func matchesOwner(_ current: Self) -> Bool {
        projectID == current.projectID && projectPath == current.projectPath
            && releaseTargetID == current.releaseTargetID && releaseTargetCount == current.releaseTargetCount
            && bundleID == current.bundleID && platform == current.platform && appID == current.appID
            && projectRevision == current.projectRevision && credentialRevision == current.credentialRevision
            && accountKey == current.accountKey
    }

    @MainActor static func capture(_ appState: AppState) -> Self {
        let project = appState.activeProject
        let manager = appState.ascManager
        return Self(
            projectID: project?.id,
            projectPath: project.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path },
            bundleID: project?.metadata.bundleIdentifier,
            platform: project?.platform.rawValue,
            appID: manager.app?.id,
            projectRevision: manager.projectRevision,
            credentialRevision: manager.credentialActivationRevision,
            accountKey: DashboardSummaryStore.accountKey(for: manager.credentials),
            selectedVersionID: manager.selectedVersionId,
            releaseTargetID: project?.metadata.selectedReleaseTarget?.id,
            releaseTargetCount: project?.metadata.resolvedReleaseTargets.count ?? 0
        )
    }
}

/// Executes MCP tool calls against AppState.
/// Holds pending approval continuations for destructive operations.
actor MCPExecutor {
    @TaskLocal static var approvedReleaseTarget: MCPReleaseRequestTarget?

    @MainActor static func releaseApprovalTargetMatches(_ appState: AppState) -> Bool {
        approvedReleaseTarget.map { $0.matches(.capture(appState)) } ?? true
    }

    @MainActor static func contextAfterVersionTransition(_ versionID: String, appState: AppState) throws -> [String: Any] {
        let current = MCPReleaseRequestTarget.capture(appState)
        guard let previous = approvedReleaseTarget, previous.matchesOwner(current),
              current.selectedVersionID == versionID,
              appState.ascManager.loadedProjectId == current.projectID,
              appState.ascManager.app?.bundleId == current.bundleID else { throw MCPBoundRequestError.targetChanged }
        return try MCPExpectedTarget(captured: current).json
    }

    private struct NavigationState: Sendable {
        let tab: AppTab
        let appSubTab: AppSubTab
    }

    let appState: AppState
    private var targetLease: UUID?
    private static let gateableCategories: [ApprovalRequest.ToolCategory] = [
        .ascFormMutation, .ascScreenshotMutation, .ascSubmitMutation,
        .ascSearchMediaMutation, .ascComplianceMutation, .ascPreviewMutation, .ascAvailabilityMutation, .ascIAPSaleMutation, .ascCustomerReviewMutation, .ascReviewReply, .ascReviewContact,
        .buildPipeline, .projectMutation, .settingsMutation, .simulatorControl,
    ]

    init(appState: AppState) {
        self.appState = appState
    }

    func parseFieldMap(_ rawFields: Any?, applyAliases: Bool) -> [String: String] {
        var fieldMap: [String: String] = [:]
        let mapField: (String) -> String = { field in
            applyAliases ? (Self.fieldAliases[field] ?? field) : field
        }

        if let fieldsArray = rawFields as? [[String: Any]] {
            for item in fieldsArray {
                if let field = item["field"] as? String, let value = item["value"] as? String {
                    fieldMap[mapField(field)] = value
                }
            }
        } else if let fieldsDict = rawFields as? [String: Any] {
            for (key, value) in fieldsDict {
                fieldMap[mapField(key)] = "\(value)"
            }
        } else if let fieldsString = rawFields as? String,
                  let data = fieldsString.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) {
            fieldMap = parseFieldMap(parsed, applyAliases: applyAliases)
        }

        return fieldMap
    }

    /// Execute a tool call, requesting approval if needed.
    func execute(name: String, arguments: [String: Any]) async throws -> [String: Any] {
        let category = MCPRegistry.category(for: name)
        let bound = MCPExpectedTarget.requiresBinding(tool: name, arguments: arguments)
        let changesSelection: Set<String> = ["project_open", "project_close", "project_create", "project_import",
            "asc_set_credentials", "asc_web_auth", "asc_reopen_app_setup", "asc_confirm_created_app", "nav_switch_tab", "release_submit"]
        let needsLease = bound || changesSelection.contains(name) || name == "asc_fill_form"
        guard !needsLease || targetLease == nil else { return mcpText("Error: \(MCPBoundRequestError.busy.localizedDescription)") }
        let lease = needsLease ? UUID() : nil
        if let lease { targetLease = lease }
        defer { if let lease, targetLease == lease { targetLease = nil } }

        let captured: MCPReleaseRequestTarget?
        let scope: MCPMutationScope?
        if bound {
            guard let json = arguments["expectedTarget"] as? [String: Any] else {
                return mcpText("Error: \(MCPBoundRequestError.invalidTarget.localizedDescription)")
            }
            do {
                let expected = try MCPExpectedTarget(json: json)
                let initial = try await MainActor.run { () throws -> MCPReleaseRequestTarget in
                    let current = MCPReleaseRequestTarget.capture(appState)
                    guard expected.matches(current), appState.ascManager.loadedProjectId == expected.projectId,
                          appState.ascManager.app?.bundleId == expected.bundleId else {
                        throw MCPBoundRequestError.targetChanged
                    }
                    return current
                }
                captured = initial
                scope = MCPMutationScope { [appState] in
                    let current = MCPReleaseRequestTarget.capture(appState)
                    guard initial.matches(current), expected.matches(current),
                          appState.ascManager.loadedProjectId == expected.projectId,
                          appState.ascManager.app?.bundleId == expected.bundleId else {
                        throw MCPBoundRequestError.targetChanged
                    }
                }
            } catch { return mcpText("Error: \(error.localizedDescription)") }
        } else if MCPRegistry.isStoreTool(name) {
            try MCPStoreArguments.validate(name, arguments)
            let account = arguments["accountKey"] as? String
            let initial = await MainActor.run { MCPReleaseRequestTarget.capture(appState) }
            guard initial.accountKey == account else { throw ReleaseWorkflowError.accountChanged }
            captured = nil
            scope = MCPMutationScope { [appState] in
                let current = MCPReleaseRequestTarget.capture(appState)
                guard current.accountKey == account, current.credentialRevision == initial.credentialRevision else {
                    throw ReleaseWorkflowError.accountChanged
                }
            }
        } else if name == "asc_fill_form", arguments["tab"] as? String == "settings.bundleId" {
            guard let projectId = arguments["projectId"] as? String, !projectId.isEmpty else {
                return mcpText("Error: settings.bundleId requires the intended projectId. It cannot adopt the current UI selection.")
            }
            let initial = await MainActor.run { MCPReleaseRequestTarget.capture(appState) }
            guard initial.projectID == projectId, initial.projectPath != nil else {
                return mcpText("Error: \(MCPBoundRequestError.targetChanged.localizedDescription)")
            }
            captured = nil
            // This local identity edit may change its own bundle ID. Project,
            // account and load revision must remain the ones named at entry.
            scope = MCPMutationScope { [appState] in
                let current = MCPReleaseRequestTarget.capture(appState)
                guard current.projectID == projectId, current.projectPath == initial.projectPath,
                      current.projectRevision == initial.projectRevision,
                      current.accountKey == initial.accountKey,
                      current.credentialRevision == initial.credentialRevision else {
                    throw MCPBoundRequestError.targetChanged
                }
            }
        } else { captured = nil; scope = nil }
        defer { scope?.finish() }

        do {
            return try await MCPMutationScope.$current.withValue(scope) {
                try await Self.$approvedReleaseTarget.withValue(captured) {
                    try await executeApproved(name: name, arguments: arguments, category: category)
                }
            }
        } catch { return mcpText("Error: \(error.localizedDescription)") }
    }

    private func executeApproved(name: String, arguments: [String: Any], category: ApprovalRequest.ToolCategory) async throws -> [String: Any] {
        // Bind before auto-navigation or an approval wait, not after either.
        var previousNavigation: NavigationState?
        if name == "asc_fill_form" || name == "asc_create_version" || name == "asc_open_submit_preview"
            || MCPAppInformationCompatibility.isLocalizationTool(name)
            || name == "asc_create_iap" || name == "asc_create_subscription" || name == "asc_set_app_price"
            || name == "screenshots_switch_localization"
            || name == "screenshots_put_track_slot"
            || name == "screenshots_remove_track_slot"
            || name == "screenshots_reorder_track"
            || name == "screenshots_save" {
            previousNavigation = try await preNavigateASCTool(name: name, arguments: arguments)
        }
        let description: String
        if name == "store_search_media_set", let locale = arguments["locale"] as? String,
           let kind = arguments["mediaType"] as? String, let asset = arguments["assetId"] as? String {
            let target = arguments["target"] as? [String: String]
            let scope = target.map { [$0["bundleId"], $0["platform"], $0["versionId"]].compactMap { $0 }.joined(separator: " · ") }
                ?? arguments["operationId"] as? String ?? ""
            description = L10n.tr("Suchmedium für \(locale) im Entwurf ändern? Bei einem Typwechsel wird die alte Zuordnung zuerst gelöst. \(scope) · \(kind) · \(asset)")
        } else if name == "store_iap_pause" || name == "store_iap_resume",
           let product = arguments["productId"] as? String, let purchase = arguments["iapId"] as? String {
            description = name == "store_iap_pause"
                ? L10n.tr("Verkauf von „\(product)“ (\(purchase)) in allen Ländern und auf allen Plattformen dieser App pausieren?")
                : L10n.tr("Verkauf von „\(product)“ (\(purchase)) in den gesicherten Ländern auf allen Plattformen dieser App fortsetzen?")
        } else if category == .ascReviewReply || category == .ascReviewContact {
            let target = arguments["target"] as? [String: String]
            let scope = target.map { [$0["bundleId"], $0["platform"], $0["versionId"]].compactMap { $0 }.joined(separator: " · ") }
                ?? arguments["operationId"] as? String ?? ""
            if category == .ascReviewContact {
                let topic = ReviewTopic(rawValue: arguments["topic"] as? String ?? "")?.title ?? ""
                description = L10n.tr("Neue Supportanfrage an Apple senden? \(scope) · \(topic)")
            } else {
                let thread = arguments["threadId"] as? String ?? ""
                description = L10n.tr("Diese Antwort an Apple senden? \(scope) · \(thread)")
            }
        } else if category == .ascCustomerReviewMutation, let target = arguments["target"] as? [String: String],
           let bundle = target["bundleId"], let platform = target["platform"], let reviewId = arguments["reviewId"] as? String {
            if arguments["expectedResponseRevision"] != nil {
                description = L10n.tr("Die öffentliche Antwort auf die Rezension \(reviewId) für \(bundle) (\(platform)) durch diesen Text ersetzen?")
            } else {
                description = L10n.tr("Diese Antwort auf die Rezension \(reviewId) für \(bundle) (\(platform)) zur Veröffentlichung senden?")
            }
        } else {
            description = L10n.tr("Werkzeug „\(name)“ ausführen?")
        }
        let request = ApprovalRequest(id: UUID().uuidString, toolName: name,
            description: description, parameters: arguments.mapValues { "\($0)" }, category: category)
        if request.requiresApproval(permissionToggles: await SettingsService.shared.permissionToggles) {
            let approved = await requestApproval(request)
            guard approved else {
                // Do not clear another project's drafts if the user navigated while waiting.
                if let previousNavigation {
                    try? await MainActor.run {
                        try MCPMutationScope.checkCurrent()
                        appState.activeTab = previousNavigation.tab
                        appState.activeAppSubTab = previousNavigation.appSubTab
                        appState.ascManager.pendingFormValues.removeAll()
                    }
                }
                return mcpText("Error: tool '\(name)' was denied by the user.")
            }
        }
        try await MCPMutationScope.checkBeforeWrite()
        return try await executeTool(name: name, arguments: arguments)
    }

    /// Navigate to the appropriate tab before approval, and set pending form values.
    /// Returns the previous navigation state so we can navigate back if denied.
    private func preNavigateASCTool(name: String, arguments: [String: Any]) async throws -> NavigationState {
        let previousNavigation = await MainActor.run {
            NavigationState(tab: appState.activeTab, appSubTab: appState.activeAppSubTab)
        }

        let targetTab: AppTab?
        let targetAppSubTab: AppSubTab?
        if name == "asc_fill_form" {
            let tab = MCPAppInformationCompatibility.canonicalTabName(arguments["tab"] as? String ?? "")
            switch tab {
            case MCPAppInformationCompatibility.canonicalTab:
                targetTab = .appInformation
            case "monetization":
                targetTab = .monetization
            case "review.ageRating", "review.contact":
                targetTab = .review
            case "settings.bundleId":
                targetTab = .settings
            default:
                targetTab = nil
            }
            targetAppSubTab = nil
        } else if MCPAppInformationCompatibility.isLocalizationTool(name) {
            targetTab = .appInformation
            targetAppSubTab = nil
        } else if name == "asc_create_version" || name == "asc_open_submit_preview" {
            targetTab = .app
            targetAppSubTab = .overview
        } else if name == "screenshots_switch_localization"
                    || name == "screenshots_put_track_slot"
                    || name == "screenshots_remove_track_slot"
                    || name == "screenshots_reorder_track"
                    || name == "screenshots_save" {
            targetTab = .screenshots
            targetAppSubTab = nil
        } else if name == "asc_set_app_price" {
            targetTab = .monetization
            targetAppSubTab = nil
        } else if name == "asc_create_iap" || name == "asc_create_subscription" {
            targetTab = .monetization
            targetAppSubTab = nil
        } else {
            targetTab = nil
            targetAppSubTab = nil
        }

        if let targetTab {
            try await MainActor.run {
                try MCPMutationScope.checkCurrent()
                appState.activeTab = targetTab
                if let targetAppSubTab {
                    appState.activeAppSubTab = targetAppSubTab
                }
            }
            if targetTab == .app, targetAppSubTab == .overview {
                await appState.ascManager.ensureTabData(.app)
            } else if targetTab.isASCTab {
                await appState.ascManager.fetchTabData(targetTab)
            }
        }

        if name == "asc_fill_form",
           let rawTab = arguments["tab"] as? String {
            let fieldMap = parseFieldMap(arguments["fields"], applyAliases: false)
            let tab = MCPAppInformationCompatibility.canonicalTabName(rawTab)

            if !fieldMap.isEmpty {
                let fieldMapCopy = fieldMap
                try await MainActor.run {
                    try MCPMutationScope.checkCurrent()
                    let existing = appState.ascManager.pendingFormValues[tab] ?? [:]
                    appState.ascManager.pendingFormValues[tab] = existing.merging(fieldMapCopy) { _, new in new }
                    appState.ascManager.pendingFormVersion += 1
                }
            }
        }

        return previousNavigation
    }

    // MARK: - Approval Flow

    private func requestApproval(_ request: ApprovalRequest) async -> Bool {
        let result = await MainActor.run { () -> (approved: Bool, approveAll: Bool) in
            NSApp.activate(ignoringOtherApps: true)

            let alert = NSAlert()
            alert.messageText = L10n.tr("Anfrage des KI-Agenten")
            alert.informativeText = request.description
            alert.alertStyle = .informational
            alert.addButton(withTitle: L10n.tr("Erlauben"))
            alert.addButton(withTitle: L10n.tr("Ablehnen"))

            let checkbox = NSButton(checkboxWithTitle: L10n.tr("Alle Blitz-Neo-Aktionen künftig automatisch erlauben"), target: nil, action: nil)
            checkbox.state = .off
            if [.ascCustomerReviewMutation, .ascReviewReply, .ascReviewContact].contains(request.category), let body = request.parameters["responseBody"] {
                let scroll = NSTextView.scrollableTextView()
                let text = scroll.documentView as? NSTextView
                text?.isEditable = false
                text?.font = .systemFont(ofSize: NSFont.systemFontSize)
                text?.string = body
                scroll.widthAnchor.constraint(equalToConstant: 400).isActive = true
                scroll.heightAnchor.constraint(equalToConstant: 140).isActive = true
                let stack = NSStackView(views: [scroll, checkbox])
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.frame.size = stack.fittingSize
                alert.accessoryView = stack
            } else {
                alert.accessoryView = checkbox
            }

            // Auto-deny after 5 minutes
            let timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in
                NSApp.abortModal()
            }

            let response = alert.runModal()
            timer.invalidate()

            if response == .abort {
                return (false, false)
            }
            return (response == .alertFirstButtonReturn, checkbox.state == .on)
        }

        if result.approved && result.approveAll {
            await MainActor.run {
                for category in Self.gateableCategories {
                    SettingsService.shared.permissionToggles[category.rawValue] = true
                }
                SettingsService.shared.save()
            }
        }

        return result.approved
    }

    // MARK: - Tool Dispatch

    func executeTool(name: String, arguments: [String: Any]) async throws -> [String: Any] {
        let startedAt = Date()
        AnalyticsService.trackBlitzManagedMCPToolStart(commandType: name)

        do {
            let result = try await AnalyticsService.withMCPToolContext(commandType: name) {
                try await dispatchTool(name: name, arguments: arguments)
            }
            AnalyticsService.trackBlitzManagedMCPToolCompletion(
                commandType: name,
                success: Self.isSuccessfulAnalyticsResult(result),
                startedAt: startedAt
            )
            return result
        } catch {
            AnalyticsService.trackBlitzManagedMCPToolCompletion(
                commandType: name,
                success: false,
                startedAt: startedAt
            )
            throw error
        }
    }

    private func dispatchTool(name: String, arguments: [String: Any]) async throws -> [String: Any] {
        switch name {
        case let tool where MCPRegistry.isStoreTool(tool):
            return try await executeStoreTool(name: tool, arguments: arguments)
        case "app_get_state":
            return try await executeAppGetState()

        case "nav_switch_tab":
            return try await executeNavSwitchTab(arguments)
        case "nav_list_tabs":
            return await executeNavListTabs()

        case "project_list":
            return await executeProjectList()
        case "project_get_active":
            return await executeProjectGetActive()
        case "project_open":
            return try await executeProjectOpen(arguments)
        case "project_create":
            return try await executeProjectCreate(arguments)
        case "project_import":
            return try await executeProjectImport(arguments)
        case "project_close":
            return await executeProjectClose()

        case "simulator_list_devices", "simulator_project_status", "simulator_repair", "simulator_start", "simulator_select_device":
            return try await executeProjectSimulator(name, arguments)
        case "simulator_set_pose":
            guard let projectId = arguments["projectId"] as? String, let udid = arguments["udid"] as? String,
                  let raw = arguments["pose"] as? String, let pose = SimulatorPose(rawValue: raw) else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            let outcome = try await pose.request(in: appState, projectId: projectId, udid: udid)
            var result = outcome.mcpFields
            result["requestedPose"] = pose.rawValue
            result["udid"] = udid
            result["projectId"] = projectId
            return mcpJSON(result)

        case "settings_get":
            return await executeSettingsGet()
        case "settings_update":
            return await executeSettingsUpdate(arguments)
        case "settings_save":
            return await executeSettingsSave()

        case "get_rejection_feedback":
            return try await executeGetRejectionFeedback(arguments)
        case "get_tab_state":
            return try await executeGetTabState(arguments)
        case "get_release_context":
            return await executeGetReleaseContext(arguments)
        case "get_release_targets":
            return try await executeGetReleaseTargets(arguments)
        case "release_prepare", "release_prepare_resubmission", "release_prepare_draft_refresh", "release_validate", "release_status", "release_submit":
            return try await executeReleaseWorkflow(name: name, arguments: arguments)

        case "asc_set_credentials":
            return await executeASCSetCredentials(arguments)
        case "asc_fill_form":
            return try await executeASCFillForm(arguments)
        case "app_information_switch_localization", "store_listing_switch_localization":
            return try await executeAppInformationSwitchLocalization(arguments)
        case "asc_select_version":
            return try await executeASCSelectVersion(arguments)
        case "asc_create_version":
            return try await executeASCCreateVersion(arguments)
        case "screenshots_switch_localization":
            return try await executeScreenshotsSwitchLocalization(arguments)
        case "screenshots_put_track_slot":
            return try await executeScreenshotsPutTrackSlot(arguments)
        case "screenshots_remove_track_slot":
            return try await executeScreenshotsRemoveTrackSlot(arguments)
        case "screenshots_reorder_track":
            return try await executeScreenshotsReorderTrack(arguments)
        case "screenshots_save":
            return try await executeScreenshotsSave(arguments)
        case "asc_open_submit_preview":
            return await executeASCOpenSubmitPreview()
        case "asc_create_iap":
            return try await executeASCCreateIAP(arguments)
        case "asc_create_subscription":
            return try await executeASCCreateSubscription(arguments)
        case "asc_set_app_price":
            return try await executeASCSetAppPrice(arguments)
        case "asc_web_auth":
            return try await executeASCWebAuth(arguments)
        case "asc_confirm_created_app":
            return await executeASCConfirmCreatedApp(arguments)
        case "asc_reopen_app_setup":
            return await executeASCReopenAppSetup(arguments)

        case "app_store_setup_signing":
            return try await executeSetupSigning(arguments)
        case "app_store_build":
            return try await executeBuildIPA(arguments)
        case "app_store_upload":
            return try await executeUploadToTestFlight(arguments)

        case "get_blitz_screenshot":
            let path = "/tmp/blitz-app-screenshot-\(Int(Date().timeIntervalSince1970)).png"
            let saved = await MainActor.run { () -> Bool in
                guard let window = NSApp.windows.first(where: {
                    $0.title != "Welcome to Blitz Neo" && $0.canBecomeMain && $0.isVisible
                }) ?? NSApp.mainWindow else {
                    return false
                }
                let windowId = CGWindowID(window.windowNumber)
                guard let cgImage = CGWindowListCreateImage(
                    .null,
                    .optionIncludingWindow,
                    windowId,
                    [.boundsIgnoreFraming, .bestResolution]
                ) else {
                    return false
                }
                let bitmap = NSBitmapImageRep(cgImage: cgImage)
                guard let png = bitmap.representation(using: .png, properties: [:]) else {
                    return false
                }
                return ((try? png.write(to: URL(fileURLWithPath: path))) != nil)
            }
            return saved ? mcpText(path) : mcpText("Error: could not capture Blitz Neo window screenshot")

        default:
            throw MCPServerService.MCPError.unknownTool(name)
        }
    }

    /// Check and execute local UI/draft access in one MainActor turn.
    func scopedUI<T>(body: @MainActor @Sendable () throws -> T) async throws -> T {
        try await MainActor.run {
            try MCPMutationScope.checkCurrent()
            return try body()
        }
    }

    // MARK: - Shared Helpers

    func mcpText(_ text: String) -> [String: Any] {
        var result: [String: Any] = ["content": [["type": "text", "text": text]]]
        if text.hasPrefix("Error:") { result["isError"] = true }
        return result
    }

    func mcpJSON(_ value: Any) -> [String: Any] {
        if let data = try? JSONSerialization.data(withJSONObject: value),
           let str = String(data: data, encoding: .utf8) {
            return mcpText(str)
        }
        return mcpText("{}")
    }

    static func isSuccessfulAnalyticsResult(_ response: [String: Any]) -> Bool {
        guard let content = response["content"] as? [[String: Any]] else {
            return true
        }

        for item in content {
            guard item["type"] as? String == "text",
                  let rawText = item["text"] as? String else {
                continue
            }

            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("Error:") {
                return false
            }

            guard let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let success = json["success"] as? Bool else {
                continue
            }
            return success
        }

        return true
    }

    /// Check for ASC write error and return it, clearing pending form values.
    func checkASCWriteError(tab: String) async -> [String: Any]? {
        do { try await MCPMutationScope.checkBeforeWrite() }
        catch { return mcpText("Error: \(error.localizedDescription)") }
        let error = await MainActor.run { () -> String? in
            // A second check shares the same actor turn as clearing the error.
            do { try MCPMutationScope.checkCurrent() }
            catch { return error.localizedDescription }
            let asc = appState.ascManager
            let current = asc.writeError
            if current != nil {
                asc.writeError = nil
                asc.pendingFormValues.removeValue(forKey: tab)
            }
            return current
        }
        guard let error else { return nil }
        return mcpText("Error: \(error)")
    }

    struct BuildContext {
        let project: Project
        let bundleId: String
        let teamId: String
        let accountKey: String
        let service: AppStoreConnectService
    }

    /// Resolve and validate bundle ID + ASC service for build pipeline tools.
    /// Returns `(context, nil)` on success or `(nil, errorResponse)` on failure.
    func requireBuildContext(needsTeamId: Bool = false) async -> (BuildContext?, [String: Any]?) {
        do {
            let context = try await MainActor.run { () throws -> BuildContext in
                try MCPMutationScope.checkCurrent()
                let manager = appState.ascManager
                guard let active = appState.activeProject, manager.loadedProjectId == active.id,
                      let app = manager.app, let service = manager.service,
                      let accountKey = DashboardSummaryStore.accountKey(for: manager.credentials) else {
                    throw MCPBoundRequestError.targetChanged
                }
                let metadata = ProjectStorage().readMetadata(projectId: active.id) ?? active.metadata
                let project = Project(id: active.id, metadata: metadata, path: active.path)
                guard let selected = metadata.selectedReleaseTarget,
                      selected.id == active.selectedReleaseTarget?.id,
                      let bundleID = selected.bundleIdentifier, bundleID == app.bundleId else {
                    throw MCPBoundRequestError.targetChanged
                }
                _ = try RegisteredReleaseTarget.resolve(project: project, releaseTargetID: selected.id,
                    appID: app.id, bundleID: bundleID, platform: selected.platform.ascPlatformValue, accountKey: accountKey)
                let teamID = metadata.teamId ?? ""
                guard !needsTeamId || !teamID.isEmpty else {
                    throw BuildArtifactMetadata.ValidationError(message: L10n.tr("No team ID is set. Run app_store_setup_signing first."))
                }
                return BuildContext(project: project, bundleId: bundleID, teamId: teamID, accountKey: accountKey, service: service)
            }
            return (context, nil)
        } catch { return (nil, mcpText("Error: \(error.localizedDescription)")) }
    }
}

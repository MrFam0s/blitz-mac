import CoreFoundation
import Foundation

enum MCPStoreArguments {
    static func validate(_ name: String, _ args: [String: Any]) throws {
        guard let tool = MCPRegistry.storeTools.first(where: { $0["name"] as? String == name }),
              let schema = tool["inputSchema"] as? [String: Any] else { throw MCPServerService.MCPError.invalidToolArgs }
        try validateObject(args, schema)
        guard (args["operationId"] != nil) != (args["target"] != nil) else { throw ReleaseWorkflowError.invalidTarget }
        if let id = args["operationId"] as? String, UUID(uuidString: id) == nil { throw ReleaseWorkflowError.unknownOperation }
        if let target = args["target"] as? [String: Any] {
            for key in ["releaseTargetId", "appId", "versionId"] {
                if let value = target[key] as? String, !ReleaseWorkflowTarget.validID(value) { throw ReleaseWorkflowError.invalidTarget }
            }
        }
        for key in ["reviewId", "versionId", "iapId", "threadId", "submissionId"] {
            if let id = args[key] as? String, !ReleaseWorkflowTarget.validID(id) { throw ReleaseWorkflowError.invalidTarget }
        }
        if name.hasPrefix("store_review_") {
            if let formID = args["formId"] as? String, UUID(uuidString: formID) == nil {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            if let details = args["details"] as? String, details.unicodeScalars.count > 3000 { throw MCPServerService.MCPError.invalidToolArgs }
            if let revision = args["revision"] as? String, revision.utf8.count != 64 || !revision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) {
                throw MCPServerService.MCPError.invalidToolArgs
            }
        }
        if name == "store_search_media_set" {
            guard let assetId = args["assetId"] as? String, ReleaseWorkflowTarget.validID(assetId),
                  let locale = args["locale"] as? String, SearchMediaSlot.validLocale(locale),
                  let revision = args["revision"] as? String, revision.utf8.count == 64,
                  revision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
        }
        if name.hasPrefix("store_iap_") {
            try IAPSaleArguments.validate(args)
        }
        if args["confirm"] != nil, try !ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: args) {
            throw ReleaseWorkflowError.confirmationRequired
        }
    }

    private static func validateObject(_ args: [String: Any], _ schema: [String: Any]) throws {
        let invalid = MCPServerService.MCPError.invalidToolArgs
        guard let properties = schema["properties"] as? [String: Any],
              Set(args.keys).isSubset(of: properties.keys),
              Set(schema["required"] as? [String] ?? []).isSubset(of: args.keys) else { throw invalid }
        for (key, value) in args {
            guard let field = properties[key] as? [String: Any] else { throw invalid }
            switch field["type"] as? String {
            case "string":
                guard let string = value as? String else { throw invalid }
                if key == "responseBody" {
                    if properties["threadId"] != nil || properties["topic"] != nil {
                        guard ReviewReply.valid(string) else { throw ReviewContactError.invalidText }
                    } else {
                        guard ASCCustomerReviewResponse.isValidBody(string) else { throw invalid }
                    }
                    continue
                }
                guard !string.isEmpty, !string.utf8.contains(0), string == string.trimmingCharacters(in: .whitespacesAndNewlines),
                      (field["enum"] as? [String])?.contains(string) != false else { throw invalid }
            case "boolean": _ = try ReleaseWorkflowArguments.optionalBoolean(key, arguments: args)
            case "integer":
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let integer = value as? Int,
                      integer >= (field["minimum"] as? Int ?? Int.min),
                      integer <= (field["maximum"] as? Int ?? Int.max) else { throw invalid }
            case "array": guard value is [String] else { throw invalid }
            case "object":
                guard let object = value as? [String: Any] else { throw invalid }
                try validateObject(object, field)
            default: throw invalid
            }
        }
    }
}

struct MCPStoreContext {
    let appID: String
    let bundleID: String
    let platform: String
    let accountKey: String
    let versionID: String?
    let projectRoot: URL
    let credentials: ASCCredentials
    let service: AppStoreConnectService
    let validate: () async throws -> Void
}

extension MCPExecutor {
    func executeStoreTool(name: String, arguments: [String: Any]) async throws -> [String: Any] {
        try MCPStoreArguments.validate(name, arguments)
        guard let accountKey = arguments["accountKey"] as? String else { throw ReleaseWorkflowError.invalidTarget }
        let (credentials, revision) = try await MainActor.run { () throws -> (ASCCredentials, Int) in
            guard let creds = appState.ascManager.credentials, DashboardSummaryStore.accountKey(for: creds) == accountKey else {
                throw ReleaseWorkflowError.accountChanged
            }
            return (creds, appState.ascManager.credentialActivationRevision)
        }
        func journal() -> ReleaseWorkflowService {
            ReleaseWorkflowService(directory: BlitzPaths.root.appendingPathComponent("release-operations"),
                                   api: ReleaseWorkflowASCAdapter(credentials: credentials))
        }
        let operation: ReleaseWorkflowRecord?
        let projectID: String, appID: String, bundleID: String, platform: String
        let versionID: String?, selectionID: String?
        if let id = arguments["operationId"] as? String {
            let record = try await journal().loadRecord(operationID: id)
            guard record.target.accountKey == accountKey else { throw ReleaseWorkflowError.accountChanged }
            operation = record
            projectID = record.target.projectID
            appID = record.target.appID
            bundleID = record.target.bundleID
            platform = record.target.platform
            versionID = record.target.versionID
            selectionID = record.target.releaseTargetID
        } else if let target = arguments["target"] as? [String: String], let project = target["projectId"],
                  let app = target["appId"], let bundle = target["bundleId"], let requestedPlatform = target["platform"] {
            operation = nil
            projectID = project
            appID = app
            bundleID = bundle
            platform = requestedPlatform
            versionID = target["versionId"]
            selectionID = target["releaseTargetId"]
        } else { throw ReleaseWorkflowError.invalidTarget }

        let project = try await Self.registeredReleaseProject(projectID)
        if let operation { try RegisteredReleaseTarget.verify(operation.target, project: project) }
        let registered = try RegisteredReleaseTarget.resolve(project: project, releaseTargetID: selectionID, appID: appID,
                                                              bundleID: bundleID, platform: platform, accountKey: accountKey)
        let root = URL(fileURLWithPath: project.path).resolvingSymlinksInPath()
        let service = AppStoreConnectService(credentials: credentials)
        let validate: () async throws -> Void = { [appState] in
            try await MCPMutationScope.checkBeforeWrite()
            try await MainActor.run {
                guard appState.ascManager.credentialActivationRevision == revision,
                      DashboardSummaryStore.accountKey(for: appState.ascManager.credentials) == accountKey else {
                    throw ReleaseWorkflowError.accountChanged
                }
            }
            let current = try await Self.registeredReleaseProject(projectID)
            guard URL(fileURLWithPath: current.path).resolvingSymlinksInPath() == root else { throw ReleaseWorkflowError.identityChanged }
            _ = try RegisteredReleaseTarget.resolve(project: current, releaseTargetID: registered.id, appID: appID,
                                                    bundleID: bundleID, platform: platform, accountKey: accountKey)
        }
        let context = MCPStoreContext(appID: appID, bundleID: bundleID, platform: platform, accountKey: accountKey,
                                      versionID: versionID, projectRoot: root, credentials: credentials, service: service, validate: validate)
        func verifyApp() async throws {
            try await validate()
            let apple = try await service.fetchApp(id: appID)
            guard apple.id == appID, apple.bundleId == bundleID else { throw ReleaseWorkflowError.identityChanged }
        }
        // Private correspondence has independent receipts. It never writes to the release journal.
        if name.hasPrefix("store_review_") {
            guard let versionID else { throw ReleaseWorkflowError.invalidTarget }
            let target = AppReviewTarget(accountKey: accountKey, appId: appID, bundleId: bundleID, platform: platform,
                                         versionId: versionID, expectedBuildId: operation?.target.buildID,
                                         expectedSubmissionId: operation?.submissionID)
            let contact = AppReviewContact(target: target, api: service,
                                           messenger: ASCDaemonClient(credentials: credentials), validate: validate)
            return try await executeReviewContact(name: name, arguments: arguments, contact: contact)
        }
        // Public customer replies have their own review-level write guard, independent of release operations.
        if name.hasPrefix("store_customer_review") {
            try await verifyApp()
            return try await executeCustomerReviewTool(name: name, arguments: arguments, context: context, platform: registered.platform)
        }
        let searchMedia = name.hasPrefix("store_search_media_")
        let preview = name.hasPrefix("store_preview")
        let writing = arguments["confirm"] != nil
        let run = {
            if searchMedia {
                guard let versionID else { throw ReleaseWorkflowError.invalidTarget }
                let api = ReleaseWorkflowASCAdapter(credentials: credentials, validateContext: validate)
                guard let recovery = api.searchRecovery else { throw ReleaseWorkflowError.storage }
                let scope = SearchMediaScope(accountKey: accountKey, appId: appID, bundleId: bundleID,
                                             platform: platform, versionId: versionID)
                let media = SearchMediaService(api: api, scope: scope, expectedBuildId: operation?.target.buildID, recovery: recovery)
                let encoded: Data
                if name == "store_search_media_list" {
                    encoded = try await JSONEncoder().encode(media.list())
                } else {
                    guard name == "store_search_media_set", writing, let locale = arguments["locale"] as? String,
                          let revision = arguments["revision"] as? String, let assetId = arguments["assetId"] as? String,
                          let kind = SearchMediaKind(rawValue: arguments["mediaType"] as? String ?? "") else {
                        throw MCPServerService.MCPError.invalidToolArgs
                    }
                    let receipt = try await media.set(locale: locale, revision: revision,
                                                      asset: .init(mediaType: kind, assetId: assetId))
                    encoded = try JSONEncoder().encode(receipt)
                }
                return self.mcpJSON(try JSONSerialization.jsonObject(with: encoded))
            }
            try await verifyApp()
            if let versionID {
                let versions = try await service.fetchAppStoreVersions(appId: appID)
                guard let version = versions.first(where: { $0.id == versionID }), version.attributes.platform == platform else {
                    throw ReleaseWorkflowError.identityChanged
                }
                if preview && writing && !ASCReleaseStatus.isEditable(version.attributes.effectiveState) { throw ReleaseWorkflowError.unsafeState }
                if let operation {
                    let build = try await service.fetchBuildAttachedToVersion(versionId: versionID)
                    guard build?.id == operation.target.buildID else { throw ReleaseWorkflowError.identityChanged }
                }
            }
            if name.hasPrefix("store_iap_") {
                return try await self.executeIAPSaleTool(name: name, arguments: arguments, context: context)
            }
            if preview { return try await self.executePreviewTool(name: name, arguments: arguments, context: context) }
            if name.hasPrefix("store_china_") { return try await self.executeChinaTool(name: name, arguments: arguments, context: context) }
            return try await self.executeStorefrontTool(name: name, arguments: arguments, context: context)
        }
        // The purchase service takes the same app-wide locks for UI, CLI and MCP.
        if writing && !name.hasPrefix("store_iap_") {
            return try await journal().withStoreEdit(account: accountKey, app: appID, platform: platform, appWide: !preview && !searchMedia,
                                                   operationID: operation?.operationID, edit: run)
        }
        return try await run()
    }
}

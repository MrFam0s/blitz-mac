import Foundation

extension MCPExecutor {
    func executePreviewTool(name: String, arguments: [String: Any], context: MCPStoreContext) async throws -> [String: Any] {
        guard let versionID = context.versionID, let locale = arguments["locale"] as? String,
              let device = arguments["deviceType"] as? String else { throw ReleaseWorkflowError.invalidTarget }
        let previews = try MCPStorePreviews(appID: context.appID, versionID: versionID, platform: context.platform,
                                           locale: locale, deviceType: device) { args, timeout in
            try await context.validate()
            let result = try await context.service.cliExec(args: args, responseTimeoutSeconds: timeout)
            guard result.exitCode == 0 else {
                // A partial media receipt can still identify a stored preview. Verify it against a new list.
                if args.starts(with: ["video-previews", "upload"]),
                   (try? JSONDecoder().decode(MCPStorePreviews.Receipt.self, from: Data(result.stdout.utf8))) != nil {
                    return result.stdout
                }
                throw MCPStorePreviewError("ASC could not complete \(args.prefix(2).joined(separator: " ")) (exit \(result.exitCode)).")
            }
            return result.stdout
        }
        if name == "store_previews_list" { return mcpJSON(try await previews.list()) }
        guard try ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: arguments) else {
            throw ReleaseWorkflowError.confirmationRequired
        }
        let result: [String: Any]
        switch name {
        case "store_preview_upload":
            guard let path = arguments["filePath"] as? String else { throw MCPServerService.MCPError.invalidToolArgs }
            let code = arguments["posterTimeCode"] as? String
            if arguments.keys.contains("posterTimeCode") {
                guard let code else { throw MCPServerService.MCPError.invalidToolArgs }
                try MCPStorePreviews.validateTimeCode(code)
            }
            let file = try MCPStoreFile.stage(relativePath: path, projectRoot: context.projectRoot, allowedExtensions: ["mp4", "m4v", "mov"])
            defer { file.remove() }
            let video = try await MCPStorePreviews.Video.inspect(file.url)
            result = try await previews.upload(video, poster: code)
        case "store_preview_set_poster":
            guard let id = arguments["previewId"] as? String, let code = arguments["posterTimeCode"] as? String else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            result = try await previews.setPoster(previewID: id, code: code)
        default: throw MCPServerService.MCPError.invalidToolArgs
        }
        var response = mcpJSON(result)
        if result["verified"] as? Bool != true { response["isError"] = true }
        return response
    }
}

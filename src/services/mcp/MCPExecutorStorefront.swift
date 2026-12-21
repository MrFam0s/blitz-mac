import Foundation

struct StorefrontSelection {
    let territoryCodes: Set<String>?
    let available: Bool
    let initialFutureAvailability: Bool?

    init(arguments: [String: Any]) throws {
        let invalid = MCPServerService.MCPError.invalidToolArgs
        guard arguments["available"] != nil, try ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: arguments) else { throw invalid }
        available = try ReleaseWorkflowArguments.optionalBoolean("available", arguments: arguments)
        initialFutureAvailability = try arguments["initialAvailableInNewTerritories"] == nil ? nil :
            ReleaseWorkflowArguments.optionalBoolean("initialAvailableInNewTerritories", arguments: arguments)
        if arguments["allCurrentTerritories"] != nil {
            guard try ReleaseWorkflowArguments.optionalBoolean("allCurrentTerritories", arguments: arguments),
                  arguments["territoryCodes"] == nil else { throw invalid }
            territoryCodes = nil
        } else {
            guard let list = arguments["territoryCodes"] as? [String], !list.isEmpty,
                  list.allSatisfy(Self.validCode), Set(list).count == list.count else { throw invalid }
            territoryCodes = Set(list)
        }
    }

    static func validCode(_ value: String) -> Bool {
        value.utf8.count == 3 && value.utf8.allSatisfy { (65...90).contains($0) }
    }
}

extension MCPExecutor {
    func executeStorefrontTool(name: String, arguments: [String: Any], context: MCPStoreContext) async throws -> [String: Any] {
        switch name {
        case "store_availability_get":
            let snapshot = try await context.service.storefronts(appID: context.appID, validate: context.validate)
            return mcpJSON(snapshot.payload)
        case "store_availability_set":
            let selection = try StorefrontSelection(arguments: arguments)
            let result = try await context.service.updateStorefronts(appID: context.appID, selection: selection, validate: context.validate)
            var response = mcpJSON(result)
            if result["verified"] as? Bool != true { response["isError"] = true }
            return response
        default: throw MCPServerService.MCPError.invalidToolArgs
        }
    }
}

import Foundation

enum IAPSaleArguments {
    static func validate(_ arguments: [String: Any]) throws {
        guard let id = arguments["iapId"] as? String, let product = arguments["productId"] as? String,
              ReleaseWorkflowTarget.validID(id), IAPSaleTarget.validProductID(product) else {
            throw MCPServerService.MCPError.invalidToolArgs
        }
        if let digest = arguments["availabilityDigest"] as? String {
            guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
        }
    }
}

extension MCPExecutor {
    func executeIAPSaleTool(name: String, arguments: [String: Any], context: MCPStoreContext) async throws -> [String: Any] {
        guard let id = arguments["iapId"] as? String, let product = arguments["productId"] as? String else {
            throw MCPServerService.MCPError.invalidToolArgs
        }
        let target = IAPSaleTarget(accountKey: context.accountKey, appID: context.appID, bundleID: context.bundleID,
                                   iapID: id, productID: product)
        let service = IAPSaleService(api: ReleaseWorkflowASCAdapter(credentials: context.credentials, validateContext: context.validate))
        if name == "store_iap_availability_get" {
            return try await mcpJSON(service.read(target).payload())
        }
        guard let digest = arguments["availabilityDigest"] as? String,
              let action = ["store_iap_pause": IAPSaleSnapshot.Action.pause, "store_iap_resume": .resume][name],
              try ReleaseWorkflowArguments.optionalBoolean("confirm", arguments: arguments) else {
            throw ReleaseWorkflowError.confirmationRequired
        }
        let result = try await service.change(action, target: target, digest: digest,
                                              platform: context.platform, operationID: arguments["operationId"] as? String)
        return try mcpJSON(result.payload())
    }
}

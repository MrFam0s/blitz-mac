import Foundation

extension MCPRegistry {
    static func iapSaleTools() -> [[String: Any]] {
        let identifiers: [String: Any] = [
            "iapId": ["type": "string", "description": "Apple resource ID of the parent in-app purchase. Never use a version ID."],
            "productId": ["type": "string", "description": "Exact case-sensitive StoreKit product identifier of the same purchase."]
        ]
        let fields = identifiers.merging([
            "availabilityDigest": ["type": "string", "description": "Unchanged digest from a fresh store_iap_availability_get for this product and selection."],
            "confirm": ["type": "boolean", "description": "True only when this specific sale change was authorized."]
        ]) { first, _ in first }
        let required = ["iapId", "productId", "availabilityDigest", "confirm"]
        return [
            storeTool(name: "store_iap_availability_get",
                      description: "Read one purchase's complete country selection, future-country setting, Apple product state and any local restore selection. This is separate from app availability and auto-renewable subscriptions.",
                      properties: identifiers, required: ["iapId", "productId"]),
            storeTool(name: "store_iap_pause",
                      description: "Remove one in-app purchase from sale in all countries across this app's platforms, disable future countries and save its previous selection locally. Requires explicit authorization. Check customer notice and promotions first. Reads back Apple's settings. Never replay an uncertain write.",
                      properties: fields, required: required),
            storeTool(name: "store_iap_resume",
                      description: "Restore only the saved countries and future-country policy for this exact paused purchase, across this app's platforms. Requires explicit authorization. Verify the resulting selection separately from product approval.",
                      properties: fields, required: required)
        ]
    }
}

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

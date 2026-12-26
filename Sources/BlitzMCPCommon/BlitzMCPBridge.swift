// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

/// A stdio client may stay connected across several app launches. Each real
/// call checks for a listener again, without polling or keeping the app alive.
package struct BlitzMCPBridge {
    private let socketPath: String
    private let version: () -> String
    private let launchApp: () throws -> Void

    package init(socketPath: String, version: @escaping () -> String, launchApp: @escaping () throws -> Void) {
        self.socketPath = socketPath
        self.version = version
        self.launchApp = launchApp
    }

    package func response(to line: String) -> String? {
        switch BlitzMCPRequest.parse(line, version: version()) {
        case .local(let response):
            return response
        case .call(let id, let name, _):
            do {
                return try sendToolCall(line, named: name)
            } catch {
                return BlitzMCPRequest.error(id: id, code: -32000, message: error.localizedDescription)
            }
        }
    }

    /// The release CLI and MCP both send the original request once. Only
    /// connection establishment can retry, never a write or an unanswered call.
    package func sendToolCall(_ request: String, named tool: String) throws -> String {
        let responseTimeout: TimeInterval
        switch tool {
        case "store_preview_upload": responseTimeout = 6_120
        case "store_availability_set": responseTimeout = 7_200 // One Apple request per storefront.
        case "store_china_declaration_set", "store_customer_review_reply", "store_review_reply", "store_review_contact_send": responseTimeout = 600
        default: responseTimeout = 300
        }
        guard let response = try BlitzMCPTransport.send(request, socketPath: socketPath,
            startupTimeout: 30, responseTimeout: responseTimeout, onListenerUnavailable: launchApp) else {
            throw BlitzMCPTransport.Failure.outcomeUnknown
        }
        return response
    }
}

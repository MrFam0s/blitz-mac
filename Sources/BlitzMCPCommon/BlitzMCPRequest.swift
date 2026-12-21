// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import CoreFoundation
import Foundation

/// Discovery is independent of the app, even for clients that connect to the
/// socket directly. Only a named tool request with a response ID can execute.
package enum BlitzMCPRequest {
    case local(String?)
    case call(id: Any, name: String, arguments: [String: Any])

    private static let tools = Set(MCPRegistry.allToolNames())

    package static func parse(_ line: String, version: @autoclosure () -> String) -> Self {
        guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
            return .local(error(id: NSNull(), code: -32700, message: "Invalid MCP JSON."))
        }
        guard json["jsonrpc"] as? String == "2.0", let method = json["method"] as? String else {
            return .local(error(id: NSNull(), code: -32600, message: "Invalid MCP request."))
        }
        guard let id = json["id"], !method.hasPrefix("notifications/") else { return .local(nil) }
        guard id is String || (id is NSNumber && CFGetTypeID(id as CFTypeRef) != CFBooleanGetTypeID()) else {
            return .local(error(id: NSNull(), code: -32600, message: "Invalid MCP request ID."))
        }

        let params = json["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return .local(success(id: id, result: [
                "protocolVersion": params["protocolVersion"] as? String ?? "2024-11-05",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "blitz-mcp", "version": version()]
            ]))
        case "ping":
            return .local(success(id: id, result: [:]))
        case "tools/list":
            return .local(success(id: id, result: ["tools": MCPRegistry.allTools()]))
        case "tools/call":
            guard let name = params["name"] as? String, !name.isEmpty,
                  params["arguments"] == nil || params["arguments"] is [String: Any] else {
                return .local(error(id: id, code: -32602, message: "Invalid MCP tool request."))
            }
            guard tools.contains(name) else {
                return .local(error(id: id, code: -32602, message: "Unknown MCP tool: \(name)"))
            }
            return .call(id: id, name: name, arguments: params["arguments"] as? [String: Any] ?? [:])
        default:
            return .local(error(id: id, code: -32601, message: "Unknown MCP method: \(method)"))
        }
    }

    package static func success(id: Any, result: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "result": result]) else {
            return error(id: id, code: -32603, message: "Failed to encode MCP response.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    package static func error(id: Any, code: Int, message: String) -> String {
        let payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"MCP error."}}"#
        }
        return String(decoding: data, as: UTF8.self)
    }
}

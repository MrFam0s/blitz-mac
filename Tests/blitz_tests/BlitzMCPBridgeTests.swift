import BlitzMCPCommon
import Foundation
import Testing
@testable import Blitz

struct BlitzMCPBridgeTests {
    private func decode(_ line: String?) throws -> [String: Any] {
        let response = try #require(line)
        return try #require(JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
    }

    @Test func discoveryIsLocalAndMatchesTheFullAppCatalog() throws {
        // Any attempted socket connection fails, even with Blitz running on this Mac.
        let bridge = BlitzMCPBridge(socketPath: "", version: { "test-build" }, launchApp: {
            Issue.record("Discovery must not launch Blitz")
        })
        let hello = try decode(bridge.response(to:
            #"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"client-version"}}"#))
        #expect(hello["id"] as? Int == 0)
        let result = try #require(hello["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "client-version")
        #expect(result["serverInfo"] as? [String: String] == ["name": "blitz-mcp", "version": "test-build"])
        #expect(result["capabilities"] as? [String: [String: Bool]] == ["tools": ["listChanged": false]])
        #expect(bridge.response(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

        let list = try decode(bridge.response(to: #"{"jsonrpc":"2.0","id":"list","method":"tools/list"}"#))
        #expect(list["id"] as? String == "list")
        let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let expected = try JSONSerialization.data(withJSONObject: MCPRegistry.allTools(), options: .sortedKeys)
        #expect(try JSONSerialization.data(withJSONObject: tools, options: .sortedKeys) == expected)
        let names = Set(tools.compactMap { $0["name"] as? String })
        #expect(names.count == tools.count)
        #expect(names.isSuperset(of: ["project_list", "simulator_project_status", "simulator_select_device"]))
        #expect(names.allSatisfy { MCPRegistry.category(for: $0) != .unknown })

        let pong = try decode(bridge.response(to: #"{"jsonrpc":"2.0","id":42,"method":"ping"}"#))
        #expect((pong["result"] as? [String: Any])?.isEmpty == true)
    }

    @Test func toolCallPreservesTheProjectAndArgumentsForTheApp() throws {
        let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"simulator_project_status","arguments":{"projectId":"Example","profileId":"duo"}}}"#
        guard case let .call(id, name, arguments) = BlitzMCPRequest.parse(line, version: "test") else {
            Issue.record("Expected an app request")
            return
        }
        #expect(id as? Int == 1)
        #expect(name == "simulator_project_status")
        #expect(arguments as? [String: String] == ["projectId": "Example", "profileId": "duo"])
    }

    @Test func malformedCallsNotificationsAndOtherMethodsCannotLaunch() throws {
        let bridge = BlitzMCPBridge(socketPath: "", version: { "test" }, launchApp: {
            Issue.record("Unexpected app launch")
        })
        for line in [
            #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#,
            #"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"release_submit"}}"#,
            #"{"jsonrpc":"2.0","method":"ping"}"#
        ] {
            #expect(bridge.response(to: line) == nil)
        }
        let invalid = [
            ("{", -32700),
            (#"{"id":1,"method":"tools/call","params":{"name":"app_get_state"}}"#, -32600),
            (#"{"jsonrpc":"2.0","id":null,"method":"tools/call","params":{"name":"app_get_state"}}"#, -32600),
            (#"{"jsonrpc":"2.0","id":true,"method":"tools/call","params":{"name":"app_get_state"}}"#, -32600),
            (#"{"jsonrpc":"2.0","id":2,"method":"resources/list"}"#, -32601),
            (#"{"jsonrpc":"2.0","id":3,"method":"tools/call"}"#, -32602),
            (#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"unknown"}}"#, -32602),
            (#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"project_list","arguments":[]}}"#, -32602)
        ]
        for (line, code) in invalid {
            let response = try decode(bridge.response(to: line))
            #expect((response["error"] as? [String: Any])?["code"] as? Int == code)
        }
    }

    @Test func launchErrorIsScopedToTheCallAndDiscoveryStaysUsable() throws {
        enum LaunchError: Error { case unavailable }
        var launches = 0
        let path = "/tmp/blitz-bridge-\(UUID().uuidString).sock"
        let bridge = BlitzMCPBridge(socketPath: path, version: { "test" }, launchApp: {
            launches += 1
            throw LaunchError.unavailable
        })
        let failure = try decode(bridge.response(to:
            #"{"jsonrpc":"2.0","id":"call","method":"tools/call","params":{"name":"project_list"}}"#))
        #expect(launches == 1)
        #expect(failure["id"] as? String == "call")
        #expect((failure["error"] as? [String: Any])?["code"] as? Int == -32000)
        let list = try decode(bridge.response(to: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        #expect(list["result"] != nil)
        #expect(launches == 1)
    }
}

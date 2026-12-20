import Foundation
import Testing
@testable import Blitz

@Suite struct AXeSimulatorScreenshotTests {
    enum Scenario: CaseIterable { case stable, wrongBoot, wrongPanel, rotated, wrongPixels, resizedPNG, captureFailed }
    let udid = "be4aa350-e188-4130-805d-ee27f7fae524"
    let screen = "73CFD4D2-A0D2-4CB5-A911-F613A13217C7"
    let boot = "234:567:890"
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAYAAAADCAIAAAA/Y+msAAAAEUlEQVR4nGNgZGJGQwxECQEADBsAbQyklcYAAAAASUVORK5CYII=")!

    @Test func captureRequiresPanelAndBootSupportBeforeChoosingAXe() async {
        let paths = ["/unrelated/axe", "/old/axe", "/current/axe"]
        var probed: [String] = []
        let axe = AXeSimulator(candidates: paths) { path, args in
            #expect(args == ["--output", "json", "screenshot", "--help-hidden"])
            probed.append(path)
            let usage: String
            switch path {
            case paths[0]: usage = "USAGE: axe <command>"
            case paths[1]: usage = "USAGE: axe screenshot --udid <udid> [--screen-id ID] [--screen-uuid UUID] [--verbose]"
            default: usage = "USAGE: axe screenshot --udid <udid> [--screen-id ID] [--screen-uuid UUID] [--expected-boot BOOT] [--verbose]"
            }
            return #"{"command":"axe","didError":false,"data":{"messages":["\#(usage)"]}}"#
        }
        #expect(await axe.supportedScreenshotExecutable() == paths[2])
        #expect(probed == paths)
        let legacy = AXeSimulator(candidates: [paths[1]], run: axe.run)
        #expect(await legacy.supportedScreenshotExecutable() == nil)
    }

    @Test(arguments: Scenario.allCases)
    func captureIsPinnedToPanelAndBootAndPreservesOriginalPNG(_ scenario: Scenario) async throws {
        var captureFile: URL?
        var captureCount = 0
        let axe = AXeSimulator(candidates: ["/test/axe"]) { _, arguments in
            func response(_ command: String, _ result: [String: Any]) throws -> String {
                let envelope: [String: Any] = ["command": command, "didError": false, "data": ["result": result]]
                return String(decoding: try JSONSerialization.data(withJSONObject: envelope), as: UTF8.self)
            }
            if arguments == ["--output", "json", "displays", "--udid", udid] {
                return try response("displays", ["udid": udid.uppercased(), "activeScreen": ["id": 38, "uuid": screen,
                    "role": "inner", "width": scenario == .resizedPNG ? 3 : 2, "height": 1, "scale": 3, "rotation": 90]])
            }
            if arguments == ["--output", "json", "displays", "--udid", udid, "--verbose"] {
                return try response("displays", ["requestedSimulatorUDID": udid.uppercased(), "bootIdentity": boot,
                    "activePanel": ["identity": ["displayID": 38, "uniqueID": screen]]])
            }
            captureCount += 1
            guard let output = arguments.dropFirst(2).firstIndex(of: "--output"), arguments.indices.contains(output + 1)
            else { throw SimulatorScreen.ScreenError.ambiguous }
            let file = URL(fileURLWithPath: arguments[output + 1])
            captureFile = file
            #expect(arguments == ["--output", "json", "screenshot", "--udid", udid, "--screen-id", "38",
                                  "--screen-uuid", screen, "--expected-boot", boot, "--output", file.path, "--verbose"])
            try png.write(to: file)
            if scenario == .captureFailed {
                let stderr = #"{"command":"screenshot","didError":true,"error":{"code":"timeout","message":"Display did not settle"},"data":{"messages":["diagnostic details"]}}"#
                throw ProcessRunner.ProcessError(command: "axe screenshot", exitCode: 1, stderr: stderr)
            }
            let before: [String: Any] = ["simulatorUDID": udid.uppercased(), "screenID": 38, "screenUniqueID": screen,
                "bootIdentity": boot, "rotation": 90, "scale": 3, "poseRevision": "mechanicalDegrees=90.0"]
            var after = before
            if scenario == .wrongBoot { after["bootIdentity"] = "345:678:901" }
            if scenario == .wrongPanel { after["screenID"] = 1 }
            if scenario == .rotated { after["rotation"] = 270 }
            return try response("screenshot", ["before": ["observation": before], "after": ["observation": after],
                                               "width": scenario == .resizedPNG ? 9 : 6, "height": scenario == .wrongPixels ? 6 : 3])
        }
        if scenario == .stable {
            #expect(try await axe.captureActiveDuoPNG(udid: udid, using: "/test/axe") == png)
        } else if scenario == .captureFailed {
            await #expect {
                try await axe.captureActiveDuoPNG(udid: udid, using: "/test/axe")
            } throws: { error in
                error.localizedDescription == "AXe (timeout): Display did not settle"
            }
        } else {
            await #expect(throws: Error.self) { try await axe.captureActiveDuoPNG(udid: udid, using: "/test/axe") }
        }
        #expect(captureCount == 1)
        let staged = try #require(captureFile)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }

    enum Change: CaseIterable {
        case none, boot, panel, rotated, midRotation, inactive, wrongDevice, failedRead
    }

    @Test(arguments: Change.allCases)
    func duoPreviewAndInputUseTheSameVerifiedDisplay(_ change: Change) async throws {
        var probes = 0
        var captures = 0
        let axe = AXeSimulator(candidates: ["/test/axe"]) { _, args in
            #expect(args.starts(with: ["--output", "json"]))
            if args.suffix(2) == ["screenshot", "--help-hidden"] {
                probes += 1
                return #"{"command":"axe","didError":false,"data":{"messages":["USAGE: axe screenshot --screen-id ID --screen-uuid UUID --expected-boot BOOT --verbose"]}}"#
            }
            #expect(args[3] == "--udid" && args[4] == udid)
            let checkingTouch = captures > 0
            let id = checkingTouch && change == .panel ? 39 : 38
            let rotation = checkingTouch && change == .rotated ? 270 : 90
            let result: [String: Any]
            if args[2] == "displays" {
                if checkingTouch && change == .failedRead { throw SimulatorScreen.ScreenError.ambiguous }
                if args.last == "--verbose" {
                    let angle = checkingTouch && change == .midRotation ? 270 : rotation
                    result = ["requestedSimulatorUDID": udid,
                              "bootIdentity": checkingTouch && change == .boot ? "345:678:901" : boot,
                              "activePanel": ["identity": ["displayID": id, "uniqueID": screen],
                                              "currentOrientation": "rot\(angle)", "pointScale": 3,
                                              "active": !(checkingTouch && change == .inactive)]]
                } else {
                    result = ["udid": checkingTouch && change == .wrongDevice ? UUID().uuidString : udid,
                              "activeScreen": ["id": id, "uuid": screen, "role": "inner",
                                               "width": 2, "height": 1, "scale": 3, "rotation": rotation]]
                }
            } else {
                captures += 1
                #expect(args[2] == "screenshot")
                let index = try #require(args.lastIndex(of: "--output"))
                try png.write(to: URL(fileURLWithPath: args[index + 1]))
                let observation: [String: Any] = ["simulatorUDID": udid, "bootIdentity": boot,
                    "screenID": 38, "screenUniqueID": screen, "rotation": 90, "scale": 3]
                result = ["before": ["observation": observation], "after": ["observation": observation],
                          "width": 6, "height": 3]
            }
            let envelope: [String: Any] = ["command": args[2], "didError": false, "data": ["result": result]]
            return String(decoding: try JSONSerialization.data(withJSONObject: envelope), as: UTF8.self)
        }
        let session = DeviceInteractionService(axe: axe)
        await session.prepareDuoPreview()
        // Even while simctl has no screen descriptors, AXe can identify the active panel.
        let frame = try await session.captureActiveScreen(udid: udid, screens: nil)
        #expect(frame.image.width == 6 && frame.image.height == 3)
        #expect(frame.points == CGSize(width: 2, height: 1))
        let display = try #require(frame.display)
        #expect(await !session.matchesNativeDisplay(udid: udid, points: .zero, display: display))
        #expect(await !session.matchesNativeDisplay(udid: udid, points: frame.points, display: nil))
        let accepts = await session.matchesNativeDisplay(udid: udid, points: frame.points, display: display)
        #expect(accepts == (change == .none))
        #expect(probes == 1 && captures == 1)
        await session.shutdown()
    }

    @MainActor @Test func previewExplainsUnsupportedDiscoveryWithoutLeakingTheHelperCommand() {
        let error = ProcessRunner.ProcessError(command: "/private/path/idb --companion /tmp/test.sock",
            exitCode: 1, stderr: "Simulator does not support accessibility display discovery")
        let message = SimulatorStreamManager.previewErrorMessage(error)
        #expect(message.contains("AXe"))
        #expect(!message.contains("test.sock") && !message.contains("idb"))
        let retry = SimulatorStreamManager.previewErrorMessage(SimulatorScreen.ScreenError.changed)
        #expect(!retry.contains("AXe"))
    }
}

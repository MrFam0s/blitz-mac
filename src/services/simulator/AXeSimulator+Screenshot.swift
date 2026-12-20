// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension AXeSimulator {
    func supportedScreenshotExecutable() async -> String? {
        await supportedExecutable(for: ["screenshot"], requiring: ["--screen-id", "--screen-uuid", "--expected-boot", "--verbose"],
                                  helpFlag: "--help-hidden")
    }

    fileprivate struct Inventory: Decodable {
        struct Screen: Decodable, Equatable {
            let id: Int
            let uuid: UUID
            let role: String
            let width: Double
            let height: Double
            let scale: Double
            let rotation: Int
        }
        let udid: UUID
        let activeScreen: Screen
    }

    /// Two displays (or two boots) can have the same size. Keep the identity
    /// that was verified for the visible frame until the gesture is checked.
    struct DuoDisplay: Equatable {
        fileprivate let udid: UUID
        fileprivate let screen: Inventory.Screen
        fileprivate let bootIdentity: String

        var points: CGSize { CGSize(width: screen.width, height: screen.height) }
    }

    private struct BootInventory: Decodable {
        struct Panel: Decodable {
            struct Identity: Decodable {
                let displayID: Int
                let uniqueID: UUID
            }
            let identity: Identity
            let active: Bool?
            let currentOrientation: String?
            let pointScale: Double?
        }
        let requestedSimulatorUDID: UUID
        let activePanel: Panel
        let bootIdentity: String
    }

    private struct CaptureReceipt: Decodable {
        struct Context: Decodable {
            struct Observation: Decodable, Equatable {
                let simulatorUDID: UUID
                let screenID: Int
                let screenUniqueID: UUID
                let bootIdentity: String
                let rotation: Int
                let scale: Double
                let poseRevision: String?
            }
            let observation: Observation
        }
        let before: Context
        let after: Context
        let width: Int
        let height: Int
    }

    private struct Result<Payload: Decodable>: Decodable { let result: Payload }

    private func result<T: Decodable>(_ path: String, _ args: [String], command: String) async throws -> T {
        try Task.checkCancellation()
        let text = try await runJSON(path, arguments: args)
        try Task.checkCancellation()
        guard let response = try? JSONDecoder().decode(Response<Result<T>>.self, from: Data(text.utf8)),
              !response.didError, response.command == command else { throw SimulatorScreen.ScreenError.ambiguous }
        return response.data.result
    }

    func activeDuoDisplay(udid: String, using path: String) async throws -> DuoDisplay {
        let inventory: Inventory = try await result(path, ["displays", "--udid", udid], command: "displays")
        let screen = inventory.activeScreen
        guard inventory.udid == UUID(uuidString: udid), ["inner", "outer"].contains(screen.role),
              screen.id >= 0, [0, 90, 180, 270].contains(screen.rotation),
              screen.width > 0, screen.height > 0, screen.scale > 0 else { throw SimulatorScreen.ScreenError.ambiguous }
        let boot: BootInventory = try await result(path, ["displays", "--udid", udid, "--verbose"], command: "displays")
        let panel = boot.activePanel
        guard boot.requestedSimulatorUDID == inventory.udid, panel.identity.displayID == screen.id,
              panel.identity.uniqueID == screen.uuid, !boot.bootIdentity.isEmpty, panel.active != false,
              panel.currentOrientation == nil || panel.currentOrientation == "rot\(screen.rotation)",
              panel.pointScale == nil || panel.pointScale == screen.scale else { throw SimulatorScreen.ScreenError.changed }
        return DuoDisplay(udid: inventory.udid, screen: screen, bootIdentity: boot.bootIdentity)
    }

    func captureActiveDuoPNG(udid: String, using path: String) async throws -> Data {
        try await captureActiveDuo(udid: udid, using: path).png
    }

    func captureActiveDuo(udid: String, using path: String) async throws -> (png: Data, display: DuoDisplay) {
        let display = try await activeDuoDisplay(udid: udid, using: path)
        let screen = display.screen
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let receipt: CaptureReceipt = try await result(path, [
            "screenshot", "--udid", udid, "--screen-id", String(screen.id), "--screen-uuid", screen.uuid.uuidString,
            "--expected-boot", display.bootIdentity, "--output", temporary.path, "--verbose"
        ], command: "screenshot")
        let observation = receipt.before.observation
        guard observation == receipt.after.observation, observation.simulatorUDID == display.udid,
              observation.screenID == screen.id, observation.screenUniqueID == screen.uuid,
              observation.bootIdentity == display.bootIdentity, observation.rotation == screen.rotation,
              observation.scale == screen.scale, Double(receipt.width) == screen.width * screen.scale,
              Double(receipt.height) == screen.height * screen.scale else { throw SimulatorScreen.ScreenError.changed }

        let png = try Data(contentsOf: temporary, options: .mappedIfSafe)
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == receipt.width,
              properties[kCGImagePropertyPixelHeight] as? Int == receipt.height else { throw SimulatorScreen.ScreenError.changed }
        return (png, display)
    }
}

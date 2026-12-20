import CoreGraphics
import Foundation
import ImageIO

/// Handles device interactions (tap, swipe, text, button, key) via idb/WDA
actor DeviceInteractionService {
    private let idb = IDBClient()
    private let axe: AXeSimulator
    private var duoExecutable: String?

    init(axe: AXeSimulator = AXeSimulator()) {
        self.axe = axe
    }

    /// Probe once per preview session. Re-measure the active panel for each
    /// frame and touch, even when the window or the app fills only part of it.
    func prepareDuoPreview() async {
        duoExecutable = await axe.supportedScreenshotExecutable()
    }

    func activeScreenSize(udid: String) async throws -> CGSize {
        try await SimctlClient().activeScreenSize(udid: udid, accessibility: idb)
    }

    func captureActiveScreen(udid: String, screens: [SimulatorScreen]?) async throws
        -> (image: CGImage, points: CGSize, display: AXeSimulator.DuoDisplay?) {
        if let duoExecutable {
            let capture = try await axe.captureActiveDuo(udid: udid, using: duoExecutable)
            guard let source = CGImageSourceCreateWithData(capture.png as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw SimulatorScreen.ScreenError.changed }
            return (image, capture.display.points, capture.display)
        }
        let frame = try await SimctlClient().captureActiveScreen(udid: udid, accessibility: idb, screens: screens)
        return (frame.image, frame.points, nil)
    }

    func matchesNativeDisplay(udid: String, points: CGSize, display: AXeSimulator.DuoDisplay?) async -> Bool {
        if let duoExecutable {
            guard let display, display.points == points else { return false }
            return (try? await axe.activeDuoDisplay(udid: udid, using: duoExecutable)) == display
        }
        guard display == nil else { return false }
        return (try? await SimctlClient().activeTouchSize(udid: udid, accessibility: idb)) == points
    }

    func shutdown() async { await idb.shutdown() }

    /// Execute a device action on a simulator via idb
    func execute(_ action: DeviceAction, udid: String) async throws -> String? {
        switch action {
        case .tap(let x, let y, let duration):
            try await idb.tap(udid: udid, x: x, y: y, duration: duration)
            return nil

        case .swipe(let fromX, let fromY, let toX, let toY, let duration, let delta):
            try await idb.swipe(udid: udid, fromX: fromX, fromY: fromY, toX: toX, toY: toY, duration: duration, delta: delta.map { Int($0) })
            return nil

        case .button(let buttonType, _):
            try await idb.pressButton(udid: udid, button: buttonType.rawValue)
            return nil

        case .inputText(let text):
            try await idb.inputText(udid: udid, text: text)
            return nil

        case .key(let keyInput, let duration):
            switch keyInput {
            case .keycode(let code):
                try await idb.pressKey(udid: udid, keycode: code, duration: duration)
            case .character(let char):
                try await idb.inputText(udid: udid, text: char)
            }
            return nil

        case .keySequence(let keys):
            var keycodes: [Int] = []
            for key in keys {
                switch key {
                case .keycode(let code):
                    keycodes.append(code)
                case .character(let char):
                    // Flush any accumulated keycodes first
                    if !keycodes.isEmpty {
                        try await idb.pressKeySequence(udid: udid, keys: keycodes)
                        keycodes = []
                    }
                    try await idb.inputText(udid: udid, text: char)
                }
            }
            if !keycodes.isEmpty {
                try await idb.pressKeySequence(udid: udid, keys: keycodes)
            }
            return nil

        case .describeAll:
            return try await idb.describeAll(udid: udid)

        case .describePoint(let x, let y, _):
            return try await idb.describePoint(udid: udid, x: Int(x), y: Int(y))
        }
    }
}

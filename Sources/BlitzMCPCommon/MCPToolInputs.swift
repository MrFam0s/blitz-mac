// Modified for the AmoSystems Blitz Neo maintenance fork (2026).

// The app and its offline tool schemas use the same raw values.

/// Target platform for a project
package enum ProjectPlatform: String, Codable, Sendable, CaseIterable {
    case iOS
    case macOS
}

// ASC uses a different spelling than the local project platform.
extension ProjectPlatform {
    package var ascPlatformValue: String { self == .macOS ? "MAC_OS" : "IOS" }
}

package enum ScreenshotDeviceType: String, CaseIterable, Identifiable {
    case iPhone = "APP_IPHONE_67"
    case iPhone61 = "APP_IPHONE_61"
    case iPhone65 = "APP_IPHONE_65"
    case iPhoneDuo = "APP_IPHONE_DUO"
    case iPad = "APP_IPAD_PRO_3GEN_129"
    case mac = "APP_DESKTOP"

    package var id: String { rawValue }

    package static func types(for platform: ProjectPlatform) -> [Self] {
        switch platform {
        case .iOS: [.iPhone, .iPhone61, .iPhone65, .iPhoneDuo, .iPad]
        case .macOS: [.mac]
        }
    }
}

package enum SimulatorPose: String, CaseIterable {
    case closed, partiallyOpen, open
}

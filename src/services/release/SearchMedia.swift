import CryptoKit
import Foundation

/// Only the organic search slot of an App Store version localization.
/// App previews, ads, headers and custom product pages use other placements.
enum SearchMediaKind: String, Codable, CaseIterable, Sendable {
    case image = "IMAGE", video = "VIDEO"
    var relationship: String { self == .image ? "image" : "video" }
    var resource: String { self == .image ? "appAssetLibraryImages" : "appAssetLibraryVideos" }
}

struct SearchMediaAsset: Codable, Equatable, Sendable {
    let mediaType: SearchMediaKind
    let assetId: String
}

struct SearchMediaExpectation: Codable, Equatable, Sendable {
    let locale: String
    let mediaType: SearchMediaKind
    let assetId: String

    func check(_ slots: [SearchMediaSlot]) throws {
        let matches = slots.filter { $0.locale == locale }
        guard matches.count == 1, matches[0].state == "ACTIVE",
              matches[0].asset == SearchMediaAsset(mediaType: mediaType, assetId: assetId) else {
            throw SearchMediaError.mismatch(locale)
        }
    }
}

struct SearchMediaSlot: Codable, Equatable, Sendable {
    let locale: String
    let localizationId: String
    var placementId: String?
    var asset: SearchMediaAsset?
    var state: String?

    static let type = "APP_STORE_SEARCH_RESULTS_ASSET"
    static let group = "DEFAULT_PROFILE"

    static func validLocale(_ value: String) -> Bool {
        value.utf8.count <= 40 && value.range(of: #"^[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*$"#, options: .regularExpression) != nil
    }

    static func parse(locale: String, localizationId: String, rows: [[String: Any]]) throws -> Self {
        guard let row = rows.first else { return Self(locale: locale, localizationId: localizationId) }
        guard rows.count == 1, row["type"] as? String == "appAssetLibraryPlacements",
              let id = row["id"] as? String, ReleaseWorkflowTarget.validID(id),
              let attributes = row["attributes"] as? [String: Any],
              attributes["placementType"] as? String == type,
              attributes["placementGroup"] as? String == group,
              let state = attributes["state"] as? String, !state.isEmpty,
              let kind = SearchMediaKind(rawValue: attributes["mediaType"] as? String ?? ""),
              let links = row["relationships"] as? [String: [String: Any]],
              let owner = links["appStoreVersionLocalization"]?["data"] as? [String: Any],
              owner["type"] as? String == "appStoreVersionLocalizations", owner["id"] as? String == localizationId,
              links[kind == .image ? "video" : "image"]?["data"] is NSNull,
              let media = links[kind.relationship]?["data"] as? [String: Any],
              media["type"] as? String == kind.resource, let assetId = media["id"] as? String,
              ReleaseWorkflowTarget.validID(assetId) else { throw SearchMediaError.ambiguous(locale) }
        return Self(locale: locale, localizationId: localizationId, placementId: id,
                    asset: .init(mediaType: kind, assetId: assetId), state: state)
    }
}

enum SearchMediaError: LocalizedError {
    case ambiguous(String), mismatch(String), locked, incompatible, stale, unconfirmed, restored
    var errorDescription: String? {
        switch self {
        case .ambiguous(let locale):
            return L10n.tr("Das Suchmedium für \(locale) ist nicht eindeutig oder noch nicht aktiv. Prüfe die Suchergebnisse in App Store Connect.")
        case .mismatch(let locale):
            return L10n.tr("Das Suchmedium für \(locale) stimmt nicht mit der geplanten Zuordnung überein. Prüfe die Version vor der Einreichung.")
        case .locked:
            return L10n.tr("Suchmedien können nur im bearbeitbaren Versionsentwurf geändert werden.")
        case .incompatible:
            return L10n.tr("Das Medium ist für diese App und den Suchplatz nicht als genehmigt und kompatibel bestätigt.")
        case .stale:
            return L10n.tr("Die Suchplatzierung hat sich geändert. Lies die aktuelle Zuordnung erneut ein.")
        case .unconfirmed:
            return L10n.tr("Der Wechsel des Suchmediums ist ungeklärt. Prüfe die Zuordnung mit „search-media list“, bevor du fortfährst.")
        case .restored:
            return L10n.tr("Apple hat das neue Suchmedium abgelehnt. Die bisherige Zuordnung wurde wiederhergestellt und geprüft.")
        }
    }
}

struct SearchMediaScope: Codable, Equatable {
    let accountKey: String
    let appId: String
    let bundleId: String
    let platform: String
    let versionId: String
}

func searchMediaDigest(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return try SHA256.hash(data: encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
}

/// A write-ahead record for the non-atomic delete/create interval. The same
/// account/app/platform lock protects changes to this file and release checks.
struct SearchMediaRecovery {
    let directory: URL
    struct Intent: Codable, Equatable {
        let scopeDigest: String
        let previous: SearchMediaSlot
        let requested: SearchMediaAsset

        func matches(_ slot: SearchMediaSlot) -> Bool {
            slot.locale == previous.locale && slot.localizationId == previous.localizationId &&
                slot.state == "ACTIVE" && (slot.asset == previous.asset || slot.asset == requested)
        }
    }

    private func location(_ scope: SearchMediaScope) throws -> URL {
        let url = directory.appendingPathComponent(try searchMediaDigest(scope) + ".json")
        for path in [directory, url] {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) != nil {
                throw ReleaseWorkflowError.storage
            }
        }
        return url
    }

    func read(_ scope: SearchMediaScope) throws -> Intent? {
        let file = try location(scope)
        do {
            let intent = try JSONDecoder().decode(Intent.self, from: Data(contentsOf: file))
            guard intent.scopeDigest == (try searchMediaDigest(scope)), intent.previous.asset != nil,
                  intent.previous.placementId != nil else { throw ReleaseWorkflowError.storage }
            return intent
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func save(_ scope: SearchMediaScope, old: SearchMediaSlot, requested: SearchMediaAsset) throws {
        let file = try location(scope)
        let intent = Intent(scopeDigest: try searchMediaDigest(scope), previous: old, requested: requested)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(intent).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        guard try read(scope) == intent else { throw ReleaseWorkflowError.storage }
    }

    func clear(_ scope: SearchMediaScope) throws {
        try FileManager.default.removeItem(at: location(scope))
    }
}

extension ReleaseWorkflowASCAdapter {
    func searchSlots(_ localizations: [[String: Any]]) async throws -> [SearchMediaSlot] {
        var seen = Set<String>(), placements = Set<String>()
        var slots = [SearchMediaSlot]()
        for localization in localizations {
            guard let id = localization["id"] as? String, ReleaseWorkflowTarget.validID(id),
                  let attributes = localization["attributes"] as? [String: Any],
                  let locale = attributes["locale"] as? String, SearchMediaSlot.validLocale(locale),
                  seen.insert(locale.lowercased()).inserted else { throw ReleaseWorkflowAPIError.invalidResponse }
            let rows = try await all("/v1/appStoreVersionLocalizations/\(id)/placements",
                query: ["filter[placementType]": SearchMediaSlot.type, "include": "image,video,appStoreVersionLocalization"])
            let slot = try SearchMediaSlot.parse(locale: locale, localizationId: id, rows: rows)
            if let placement = slot.placementId, !placements.insert(placement).inserted {
                throw SearchMediaError.ambiguous(locale)
            }
            slots.append(slot)
        }
        return slots.sorted { $0.locale < $1.locale }
    }
}

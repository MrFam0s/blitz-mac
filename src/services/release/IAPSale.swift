import CoreFoundation
import CryptoKit
import Foundation

/// A sale change belongs to the parent product, across every platform of one Store app.
/// The caller provides both identifiers so that neither a version nor a name can select a purchase.
struct IAPSaleTarget: Codable, Equatable {
    let accountKey: String
    let appID: String
    let bundleID: String
    let iapID: String
    let productID: String

    static func validProductID(_ productID: String) -> Bool {
        !productID.isEmpty && productID.utf8.count <= 100 &&
            productID.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || [45, 46, 95].contains($0) })
    }

    func validate() throws {
        guard !accountKey.isEmpty, !bundleID.isEmpty, ReleaseWorkflowTarget.validID(appID),
              ReleaseWorkflowTarget.validID(iapID), Self.validProductID(productID) else {
            throw ReleaseWorkflowError.invalidTarget
        }
    }
}

struct IAPSaleSettings: Codable, Equatable {
    let territoryCodes: [String]
    let availableInNewTerritories: Bool

    static let offSale = Self(territoryCodes: [], availableInNewTerritories: false)

    var payload: [String: Any] {
        ["territoryCodes": territoryCodes, "availableInNewTerritories": availableInNewTerritories]
    }

    var isValid: Bool {
        territoryCodes.allSatisfy(StorefrontSelection.validCode) &&
            territoryCodes == Set(territoryCodes).sorted() &&
            (!territoryCodes.isEmpty || !availableInNewTerritories)
    }

    static func futureFlag(_ resource: [String: Any]) throws -> Bool {
        guard let attrs = resource["attributes"] as? [String: Any],
              let flag = attrs["availableInNewTerritories"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw ReleaseWorkflowAPIError.invalidResponse }
        return flag.boolValue
    }
}

private func saleDigest(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return SHA256.hash(data: try encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
}

struct IAPSaleSnapshot: Encodable, Equatable {
    let target: IAPSaleTarget
    let productType: String
    let productState: String
    let availabilityID: String?
    let current: IAPSaleSettings?
    let restore: IAPSaleSettings?

    enum Action: String { case pause, resume }
    var action: Action? {
        guard let current, ["APPROVED", "READY_TO_SUBMIT", "DEVELOPER_REMOVED_FROM_SALE",
                            "PENDING_BINARY_APPROVAL"].contains(productState) else { return nil }
        if current == .offSale { return restore == nil ? nil : .resume }
        return productState == "DEVELOPER_REMOVED_FROM_SALE" ? nil : .pause
    }
    var digest: String { get throws { try saleDigest(self) } }

    func payload() throws -> [String: Any] {
        var result: [String: Any] = [
            "appId": target.appID, "bundleId": target.bundleID, "iapId": target.iapID,
            "productId": target.productID, "productType": productType, "productState": productState,
            "availability": current == nil ? "unconfigured" : current == .offSale ? "offSale" : "selected",
            "availabilityDigest": try digest, "verified": true
        ]
        result["settings"] = current?.payload
        result["restoreSettings"] = restore?.payload
        result["availableAction"] = action?.rawValue
        return result
    }
}

/// A private, device-local recovery record. Only selections read from Apple can be saved.
/// Never infer worldwide availability for products removed on another device.
struct IAPSaleBackup {
    let directory: URL
    private struct Record: Codable {
        let scope: String
        let selection: IAPSaleSettings
        let checksum: String
    }

    private func location(_ target: IAPSaleTarget) throws -> URL {
        let url = directory.appendingPathComponent(try saleDigest(target) + ".json")
        for item in [directory, url] {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: item.path)) != nil {
                throw ReleaseWorkflowError.storage
            }
        }
        return url
    }

    func save(_ selection: IAPSaleSettings, for target: IAPSaleTarget) throws {
        guard selection.isValid, !selection.territoryCodes.isEmpty else { throw ReleaseWorkflowError.storage }
        let url = try location(target)
        let record = Record(scope: try saleDigest(target), selection: selection, checksum: try saleDigest(selection))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard try load(target) == selection else { throw ReleaseWorkflowError.storage }
    }

    func load(_ target: IAPSaleTarget) throws -> IAPSaleSettings? {
        let url = try location(target)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let value = try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
        guard value.scope == (try saleDigest(target)), value.checksum == (try saleDigest(value.selection)),
              value.selection.isValid, !value.selection.territoryCodes.isEmpty else { throw ReleaseWorkflowError.storage }
        return value.selection
    }

    func clear(_ target: IAPSaleTarget) throws {
        try FileManager.default.removeItem(at: location(target))
    }
}

enum IAPSaleError: LocalizedError {
    case unverified
    case mismatch(String)
    case cleanup
    var errorDescription: String? {
        switch self {
        case .unverified: return L10n.tr("Verkaufsänderung unbestätigt. Prüfe zuerst die Verfügbarkeit erneut.")
        case .mismatch(let reason): return L10n.tr("Apple hat die gewünschte Länderauswahl nicht bestätigt.") + " " + reason
        case .cleanup: return L10n.tr("Apple hat die Länder wiederhergestellt. Die lokale Sicherung konnte nicht entfernt werden.")
        }
    }
}

struct IAPSaleService {
    let api: ReleaseWorkflowASCAdapter
    let root: URL

    init(api: ReleaseWorkflowASCAdapter, root: URL = BlitzPaths.root) {
        self.api = api
        self.root = root
    }

    private var backup: IAPSaleBackup { IAPSaleBackup(directory: root.appendingPathComponent("iap-sale-settings")) }

    func read(_ target: IAPSaleTarget) async throws -> IAPSaleSnapshot {
        try target.validate()
        guard target.accountKey == api.accountKey else { throw ReleaseWorkflowError.accountChanged }
        let app = try await api.single("/v1/apps/\(target.appID)")
        guard app["type"] as? String == "apps", app["id"] as? String == target.appID,
              (app["attributes"] as? [String: Any])?["bundleId"] as? String == target.bundleID else {
            throw ReleaseWorkflowError.identityChanged
        }
        let catalog = try await api.all("/v1/apps/\(target.appID)/inAppPurchasesV2")
        let matches = catalog.filter {
            $0["id"] as? String == target.iapID ||
                ($0["attributes"] as? [String: Any])?["productId"] as? String == target.productID
        }
        guard matches.count == 1, let purchase = matches.first, purchase["type"] as? String == "inAppPurchases",
              purchase["id"] as? String == target.iapID, let attrs = purchase["attributes"] as? [String: Any],
              attrs["productId"] as? String == target.productID,
              let kind = attrs["inAppPurchaseType"] as? String,
              ["CONSUMABLE", "NON_CONSUMABLE", "NON_RENEWING_SUBSCRIPTION"].contains(kind),
              let state = attrs["state"] as? String, !state.isEmpty else { throw ReleaseWorkflowError.identityChanged }

        guard let availability = try await api.optionalSingle("/v2/inAppPurchases/\(target.iapID)/inAppPurchaseAvailability") else {
            return .init(target: target, productType: kind, productState: state, availabilityID: nil, current: nil, restore: nil)
        }
        guard availability["type"] as? String == "inAppPurchaseAvailabilities",
              let id = availability["id"] as? String, ReleaseWorkflowTarget.validID(id) else {
            throw ReleaseWorkflowAPIError.invalidResponse
        }
        let resources = try await api.all("/v1/inAppPurchaseAvailabilities/\(id)/availableTerritories")
        let codes = try resources.map { item -> String in
            guard item["type"] as? String == "territories", let code = item["id"] as? String else {
                throw ReleaseWorkflowAPIError.invalidResponse
            }
            return code
        }
        let current = IAPSaleSettings(territoryCodes: codes.sorted(), availableInNewTerritories: try IAPSaleSettings.futureFlag(availability))
        guard current.isValid else { throw ReleaseWorkflowAPIError.invalidResponse }
        return .init(target: target, productType: kind, productState: state, availabilityID: id, current: current,
                     restore: current == .offSale ? try backup.load(target) : nil)
    }

    func change(_ action: IAPSaleSnapshot.Action, target: IAPSaleTarget, digest: String,
                platform: String, operationID: String? = nil) async throws -> IAPSaleSnapshot {
        try target.validate()
        guard api.accountKey == target.accountKey else { throw ReleaseWorkflowError.accountChanged }
        let journal = ReleaseWorkflowService(directory: root.appendingPathComponent("release-operations"), api: api)
        return try await journal.withStoreEdit(account: target.accountKey, app: target.appID, platform: platform,
                                               appWide: true, operationID: operationID, editsProduct: true) {
            let before = try await read(target)
            guard try before.digest == digest else { throw ReleaseWorkflowError.contentChanged }
            guard before.action == action, let current = before.current else { throw ReleaseWorkflowError.unsafeState }
            let desired: IAPSaleSettings
            switch action {
            case .pause:
                try backup.save(current, for: target)
                desired = .offSale
            case .resume:
                guard let restore = before.restore else { throw ReleaseWorkflowError.unsafeState }
                desired = restore
            }

            // One replacement of this purchase's availability. Never delete or recreate a product.
            var failure: Error?
            do {
                try await api.setPurchaseAvailability(target.iapID, selection: desired)
            } catch { failure = error }
            // The response can be lost after Apple accepted a write. Reconcile without replay.
            guard let after = try? await read(target) else { throw IAPSaleError.unverified }
            guard after.current == desired, after.productType == before.productType else {
                if action == .pause, after.current == current,
                   let apiFailure = failure as? ReleaseWorkflowAPIError,
                   case .appleResponse(let error) = apiFailure, (400..<500).contains(error.httpStatus) {
                    try backup.clear(target)
                }
                throw IAPSaleError.mismatch(failure?.localizedDescription ?? "")
            }
            if action == .resume {
                do { try backup.clear(target) } catch { throw IAPSaleError.cleanup }
            }
            return after
        }
    }
}

import Foundation

struct SearchMediaService {
    let api: ReleaseWorkflowASCAdapter
    let scope: SearchMediaScope
    let expectedBuildId: String?
    let recovery: SearchMediaRecovery

    struct Candidate: Encodable {
        let asset: SearchMediaAsset
        let fileName: String?
        let referenceName: String?
    }

    struct Version: Codable, Equatable {
        let version: String
        let state: String
        var editable: Bool { ASCReleaseStatus.isEditable(state) }
    }

    struct Listing: Encodable {
        let versionId: String
        let version: Version
        let editable: Bool
        let searchMedia: [Selection]
        let approvedAssets: [Candidate]
        let pendingChange: SearchMediaRecovery.Intent?
    }

    struct Selection: Encodable {
        let slot: SearchMediaSlot
        let revision: String
    }

    struct Receipt: Encodable {
        let verified: Bool
        let change: String
        let previous: SearchMediaSlot
        let current: SearchMediaSlot
    }

    private struct Revision: Encodable {
        let scope: SearchMediaScope
        let version: Version
        let slot: SearchMediaSlot
        let pendingChange: SearchMediaRecovery.Intent?
    }

    private func version() async throws -> Version {
        guard api.accountKey == scope.accountKey, ReleaseWorkflowTarget.validID(scope.appId),
              ReleaseWorkflowTarget.validID(scope.versionId) else { throw ReleaseWorkflowError.invalidTarget }
        let app = try await api.single("/v1/apps/\(scope.appId)")
        guard app["type"] as? String == "apps", app["id"] as? String == scope.appId,
              (app["attributes"] as? [String: Any])?["bundleId"] as? String == scope.bundleId else {
            throw ReleaseWorkflowError.identityChanged
        }
        let versions = try await api.all("/v1/apps/\(scope.appId)/appStoreVersions")
        guard let row = versions.first(where: { $0["id"] as? String == scope.versionId }),
              row["type"] as? String == "appStoreVersions", let attrs = row["attributes"] as? [String: Any],
              attrs["platform"] as? String == scope.platform, let name = attrs["versionString"] as? String, !name.isEmpty,
              let state = attrs["appVersionState"] as? String ?? attrs["appStoreState"] as? String else {
            throw ReleaseWorkflowError.identityChanged
        }
        if let expectedBuildId {
            let build = try await api.single("/v1/appStoreVersions/\(scope.versionId)/build")
            guard build["id"] as? String == expectedBuildId else { throw ReleaseWorkflowError.identityChanged }
        }
        return Version(version: name, state: state)
    }

    /// The app's own library proves ownership. Apple's reference data, not the
    /// file extension or a fixed size, determines eligibility for organic search.
    private func candidates() async throws -> [Candidate] {
        let library = try await api.single("/v1/apps/\(scope.appId)/assetLibrary")
        guard library["type"] as? String == "appAssetLibraries",
              let id = library["id"] as? String, ReleaseWorkflowTarget.validID(id) else {
            throw ReleaseWorkflowAPIError.invalidResponse
        }
        let reference = try await api.request("GET", "/v1/appAssetLibraryRefData?filter%5BplacementTypes%5D=" + SearchMediaSlot.type)
        guard let rows = reference["data"] as? [[String: Any]], rows.count == 1,
              rows[0]["type"] as? String == "appAssetLibraryRefData",
              let attrs = rows[0]["attributes"] as? [String: Any],
              let features = attrs["features"] as? [[String: Any]],
              let versions = features.first(where: { $0["featureId"] as? String == "APP_STORE_VERSIONS" }),
              let policies = versions["placementPolicies"] as? [[String: Any]],
              let policy = policies.first(where: { $0["placementType"] as? String == SearchMediaSlot.type }),
              let groups = policy["groupLimits"] as? [[String: Any]],
              groups.contains(where: { ($0["groupIds"] as? [String])?.contains(SearchMediaSlot.group) == true &&
                  $0["maxCount"] as? Int == 1 }) else { throw SearchMediaError.incompatible }
        var result: [Candidate] = []
        for kind in SearchMediaKind.allCases {
            guard let specs = attrs[kind.relationship + "Specs"] as? [[String: Any]] else {
                throw ReleaseWorkflowAPIError.invalidResponse
            }
            let eligible = Set(specs.compactMap { spec -> String? in
                guard (spec["compatiblePlacementTypes"] as? [String])?.contains(SearchMediaSlot.type) == true else { return nil }
                return spec["specId"] as? String
            })
            let media = try await api.all("/v1/appAssetLibraries/\(id)/\(kind.relationship)s",
                query: ["filter[category]": "CREATIVE_ASSETS", "filter[state]": "APPROVED"])
            for row in media {
                guard row["type"] as? String == kind.resource, let assetId = row["id"] as? String,
                      let fields = row["attributes"] as? [String: Any], fields["category"] as? String == "CREATIVE_ASSETS",
                      fields["state"] as? String == "APPROVED", let spec = fields["specId"] as? String,
                      eligible.contains(spec) else { continue }
                result.append(Candidate(asset: .init(mediaType: kind, assetId: assetId),
                    fileName: fields["fileName"] as? String, referenceName: fields["referenceName"] as? String))
            }
        }
        return result
    }

    private func localizations() async throws -> [[String: Any]] {
        try await api.all("/v1/appStoreVersions/\(scope.versionId)/appStoreVersionLocalizations")
    }

    func list() async throws -> Listing {
        let version = try await version()
        let slots = try await api.searchSlots(localizations())
        let pending = try recovery.read(scope)
        let selection = try slots.map { slot in
            Selection(slot: slot, revision: try searchMediaDigest(Revision(scope: scope, version: version,
                                                                        slot: slot, pendingChange: pending)))
        }
        return Listing(versionId: scope.versionId, version: version, editable: version.editable,
                       searchMedia: selection, approvedAssets: try await candidates(), pendingChange: pending)
    }

    private func reread(_ slot: SearchMediaSlot, version: Version) async throws -> SearchMediaSlot {
        guard version.editable, try await self.version() == version else { throw SearchMediaError.locked }
        let localized = try await localizations().filter {
            ($0["attributes"] as? [String: Any])?["locale"] as? String == slot.locale
        }
        guard localized.count == 1, localized[0]["id"] as? String == slot.localizationId,
              let current = try await api.searchSlots(localized).first else { throw SearchMediaError.stale }
        return current
    }

    private func place(_ asset: SearchMediaAsset, in slot: SearchMediaSlot, swapping: String? = nil) async throws {
        func link(_ type: String, _ id: String) -> [String: Any] { ["data": ["type": type, "id": id]] }
        var links = [
            "appStoreVersionLocalization": link("appStoreVersionLocalizations", slot.localizationId),
            asset.mediaType.relationship: link(asset.mediaType.resource, asset.assetId)
        ]
        if let swapping { links["placementToSwapOut"] = link("appAssetLibraryPlacements", swapping) }
        let data: [String: Any] = ["type": "appAssetLibraryPlacements",
            "attributes": ["placementType": SearchMediaSlot.type, "placementGroup": SearchMediaSlot.group],
            "relationships": links]
        _ = try await api.request("POST", "/v1/appAssetLibraryPlacements", body: ["data": data])
    }

    /// Called only under ReleaseWorkflowService.withStoreEdit for the selected platform.
    func set(locale: String, revision: String, asset: SearchMediaAsset) async throws -> Receipt {
        let listing = try await list()
        guard listing.editable else { throw SearchMediaError.locked }
        guard let selection = listing.searchMedia.first(where: { $0.slot.locale == locale }),
              selection.revision == revision else { throw SearchMediaError.stale }
        let previous = selection.slot
        let version = listing.version
        let approved = listing.approvedAssets.map(\.asset)
        guard approved.contains(asset), previous.asset == nil || previous.state == "ACTIVE" else {
            throw SearchMediaError.incompatible
        }
        var recovering = false
        if let pending = listing.pendingChange {
            // A fresh read may acknowledge a completed operation. With an empty
            // slot, the only recovery offered is explicitly restoring the original.
            guard previous.localizationId == pending.previous.localizationId, previous.locale == pending.previous.locale,
                  (pending.matches(previous) && asset == previous.asset) ||
                  (previous.asset == nil && asset == pending.previous.asset) else { throw SearchMediaError.unconfirmed }
            recovering = true
        }
        let crossType = previous.asset.map { $0.mediaType != asset.mediaType } ?? false
        if crossType, let old = previous.asset, !approved.contains(old) { throw SearchMediaError.incompatible }
        guard try await reread(previous, version: version) == previous else { throw SearchMediaError.stale }
        if previous.asset == asset {
            if recovering { try recovery.clear(scope) }
            return Receipt(verified: true, change: "unchanged", previous: previous, current: previous)
        }
        if crossType, let id = previous.placementId {
            try recovery.save(scope, old: previous, requested: asset)
            do {
                _ = try await api.request("DELETE", "/v1/appAssetLibraryPlacements/\(id)")
            } catch {
                if Self.rejected(error), (try? await reread(previous, version: version)) == previous {
                    try recovery.clear(scope)
                    throw error
                }
                throw SearchMediaError.unconfirmed
            }
            guard let cleared = try? await reread(previous, version: version), cleared.asset == nil else {
                throw SearchMediaError.unconfirmed
            }
        }
        do {
            try await place(asset, in: previous, swapping: crossType ? nil : previous.placementId)
        } catch {
            // Never undo a concurrent edit or replay a write after an ambiguous response.
            guard let observed = try? await reread(previous, version: version) else { throw SearchMediaError.unconfirmed }
            if observed.asset != asset || observed.state != "ACTIVE" {
                guard Self.rejected(error) else { throw SearchMediaError.unconfirmed }
                guard crossType, let original = previous.asset else { throw error }
                guard observed.asset == nil else { throw SearchMediaError.unconfirmed }
                try await restore(original, slot: observed, version: version)
                throw SearchMediaError.restored
            }
        }
        guard let final = try? await reread(previous, version: version), final.asset == asset, final.state == "ACTIVE" else {
            throw SearchMediaError.unconfirmed
        }
        if crossType || recovering { try recovery.clear(scope) }
        let change = recovering ? "restored" : (crossType ? "mediaTypeChanged" : (previous.asset == nil ? "created" : "swapped"))
        return Receipt(verified: true, change: change, previous: previous, current: final)
    }

    private func restore(_ original: SearchMediaAsset, slot: SearchMediaSlot, version: Version) async throws {
        guard let eligible = try? await candidates(), eligible.contains(where: { $0.asset == original }),
              (try? await reread(slot, version: version)) == slot else { throw SearchMediaError.unconfirmed }
        // Only a read-back can establish that restoration succeeded, even if the response was lost.
        try? await place(original, in: slot)
        guard let restored = try? await reread(slot, version: version),
              restored.asset == original, restored.state == "ACTIVE" else { throw SearchMediaError.unconfirmed }
        try recovery.clear(scope)
    }

    private static func rejected(_ error: Error) -> Bool {
        guard case ReleaseWorkflowAPIError.appleResponse(let response) = error else { return false }
        return (400..<500).contains(response.httpStatus) && response.httpStatus != 408
    }
}

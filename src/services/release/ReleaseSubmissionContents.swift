import Foundation

/// Read the complete content set of a review draft. A matching app item alone
/// never authorizes other products (or events) added by another client.
struct ReleaseSubmissionContents {
    let appItemID: String?
    let reviewItemIDs: [String: String]
    let validSelection: Bool
    let complete: Bool
    let ready: Bool
    let referencesAppVersion: Bool
    let itemStates: [String: String]
    let rejectedItemIDs: [String]
    let canResubmit: Bool
    let canResolve: Bool

    /// One separate Asset Library review may run beside an app update. Only a
    /// submitted, fully identified set of images/videos qualifies. Apple's
    /// appStoreVersionForReview may describe the live version used as context.
    static func isStandaloneMediaReview(_ review: [String: Any], items: [[String: Any]],
                                        target: ReleaseWorkflowTarget) -> Bool {
        guard review["type"] as? String == "reviewSubmissions",
              let id = review["id"] as? String, ReleaseWorkflowTarget.validID(id),
              let attributes = review["attributes"] as? [String: Any],
              attributes["platform"] as? String == target.platform,
              let state = attributes["state"] as? String, ["WAITING_FOR_REVIEW", "IN_REVIEW"].contains(state),
              ASCReleaseStatus.parseDate(attributes["submittedDate"] as? String) != nil,
              let parent = review["relationships"] as? [String: [String: Any]],
              let app = parent["app"]?["data"] as? [String: Any],
              app["type"] as? String == "apps", app["id"] as? String == target.appID,
              !items.isEmpty else { return false }

        let types = ["appAssetLibraryImage": "appAssetLibraryImages", "appAssetLibraryVideo": "appAssetLibraryVideos"]
        var assets: Set<String> = [], itemIDs: Set<String> = []
        for item in items {
            guard item["type"] as? String == "reviewSubmissionItems",
                  let itemID = item["id"] as? String, ReleaseWorkflowTarget.validID(itemID), itemIDs.insert(itemID).inserted,
                  let attributes = item["attributes"] as? [String: Any],
                  let state = attributes["state"] as? String,
                  ["READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW", "ACCEPTED", "APPROVED"].contains(state),
                  let links = item["relationships"] as? [String: [String: Any]],
                  links["appStoreVersion"]?["data"] is NSNull else { return false }
            var found = false
            for (name, link) in links {
                if link["data"] is NSNull { continue }
                guard let resource = link["data"] as? [String: Any],
                      let type = resource["type"] as? String, let relatedID = resource["id"] as? String,
                      ReleaseWorkflowTarget.validID(relatedID) else { return false }
                if name == "reviewSubmission" {
                    guard type == "reviewSubmissions", relatedID == id else { return false }
                    continue
                }
                guard !found, types[name] == type, assets.insert("\(type):\(relatedID)").inserted else { return false }
                found = true
            }
            guard found else { return false }
        }
        return true
    }

    init(items: [[String: Any]], target: ReleaseWorkflowTarget, submissionID: String) {
        let appKey = "appStoreVersions:\(target.versionID)"
        let expected = Set([appKey] + target.reviewItems.map(\.key))
        let relations = ["appStoreVersion": "appStoreVersions", "inAppPurchaseVersion": "inAppPurchaseVersions",
                         "subscriptionVersion": "subscriptionVersions", "subscriptionGroupVersion": "subscriptionGroupVersions"]
        var found: [String: String] = [:]
        var itemIDs: Set<String> = []
        var valid = true, allReady = true, referencesVersion = false
        var states: [String: String] = [:]
        for item in items {
            guard let id = item["id"] as? String, ReleaseWorkflowTarget.validID(id),
                  itemIDs.insert(id).inserted,
                  let relationships = item["relationships"] as? [String: [String: Any]] else {
                valid = false; continue
            }
            if let app = relationships["appStoreVersion"]?["data"] as? [String: Any],
               app["id"] as? String == target.versionID { referencesVersion = true }
            var keys: [String] = []
            for (name, relationship) in relationships {
                if relationship["data"] is NSNull { continue }
                guard let data = relationship["data"] as? [String: Any],
                      let relatedID = data["id"] as? String, ReleaseWorkflowTarget.validID(relatedID),
                      let type = data["type"] as? String else { valid = false; continue }
                if name == "reviewSubmission" {
                    if type != "reviewSubmissions" || relatedID != submissionID { valid = false }
                    continue
                }
                guard relations[name] == type else { valid = false; continue }
                keys.append("\(type):\(relatedID)")
            }
            guard keys.count == 1, let key = keys.first, expected.contains(key), found[key] == nil else {
                valid = false; continue
            }
            found[key] = id
            let state = (item["attributes"] as? [String: Any])?["state"] as? String ?? "UNKNOWN"
            states[id] = state
            if state != "READY_FOR_REVIEW" { allReady = false }
        }
        appItemID = found[appKey]
        reviewItemIDs = found.filter { $0.key != appKey }
        validSelection = valid
        complete = valid && Set(found.keys) == expected
        ready = valid && allReady
        referencesAppVersion = referencesVersion
        itemStates = states
        rejectedItemIDs = states.filter { $0.value == "REJECTED" }.keys.sorted()
        let retained = Set(["READY_FOR_REVIEW", "ACCEPTED", "APPROVED"])
        canResubmit = complete && states.values.allSatisfy { retained.contains($0) }
        canResolve = complete && !rejectedItemIDs.isEmpty && states.values.allSatisfy { retained.contains($0) || $0 == "REJECTED" }
    }
}

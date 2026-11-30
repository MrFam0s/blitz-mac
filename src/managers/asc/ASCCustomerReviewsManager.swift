import Foundation

/// Apple associates reviews with a Store version. The list spans versions of
/// one platform and may also be opened for an app without a local project.
struct ASCCustomerReviewScope: Equatable {
    let accountKey: String
    let appId: String
    let platform: ProjectPlatform
}

struct ASCCustomerReviewList {
    let scope: ASCCustomerReviewScope
    var reviews: [ASCCustomerReview]

    mutating func apply(_ response: ASCCustomerReviewResponse, reviewId: String) {
        if let index = reviews.firstIndex(where: { $0.id == reviewId }) {
            reviews[index].response = response
        }
    }
}

/// A confirmed write may complete while an older page is in flight, including
/// the first load of the tab. Overlay only those receipts on the fetched rows.
final class ASCCustomerReviewLoad {
    let scope: ASCCustomerReviewScope
    var receipts: [String: ASCCustomerReviewResponse] = [:]

    init(scope: ASCCustomerReviewScope) { self.scope = scope }
}

struct ASCCustomerReviewTarget: Equatable {
    let scope: ASCCustomerReviewScope
    let projectId: String?
    let releaseTargetId: String?
    let bundleId: String
    let credentialRevision: Int
    let revision: UUID
}

struct ASCCustomerReviewEditorTarget: Identifiable {
    let target: ASCCustomerReviewTarget
    let appName: String
    let review: ASCCustomerReview
    var id: String { review.id }
}

extension ASCManager {
    var customerReviewScope: ASCCustomerReviewScope? {
        guard let accountKey = DashboardSummaryStore.accountKey(for: credentials),
              let app, let platform = releasePlatform, configuredStoreTargetMatches else { return nil }
        if let state = appState {
            if let projectId = state.activeProjectId {
                guard projectId == loadedProjectId, state.activeProject != nil else { return nil }
            } else if loadedProjectId != "asc:\(app.bundleId)" {
                return nil
            }
        }
        return ASCCustomerReviewScope(accountKey: accountKey, appId: app.id, platform: platform)
    }

    var customerReviewTarget: ASCCustomerReviewTarget? {
        guard let scope = customerReviewScope, let app else { return nil }
        return ASCCustomerReviewTarget(scope: scope, projectId: loadedProjectId, releaseTargetId: loadedReleaseTargetId,
            bundleId: app.bundleId, credentialRevision: credentialActivationRevision, revision: customerReviewTargetRevision)
    }

    var customerReviews: [ASCCustomerReview] {
        guard let customerReviewList, customerReviewList.scope == customerReviewScope else { return [] }
        return customerReviewList.reviews
    }

    func loadCustomerReviews(using service: AppStoreConnectService) async throws {
        guard let scope = customerReviewScope else {
            customerReviewList = nil
            return
        }
        let target = customerReviewTarget
        let load = ASCCustomerReviewLoad(scope: scope)
        customerReviewLoad = load
        defer { if customerReviewLoad === load { customerReviewLoad = nil } }
        var reviews = try await service.fetchCustomerReviews(appId: scope.appId, platform: scope.platform)
        try Task.checkCancellation()
        guard customerReviewTarget == target, customerReviewLoad === load else { throw CancellationError() }
        for index in reviews.indices {
            if let receipt = load.receipts[reviews[index].id] { reviews[index].response = receipt }
        }
        customerReviewList = ASCCustomerReviewList(scope: scope, reviews: reviews)
    }

    func customerReviewEditor(for review: ASCCustomerReview) -> ASCCustomerReviewEditorTarget? {
        guard let target = customerReviewTarget, let app, review.versionId != nil,
              let current = customerReviews.first(where: { $0.id == review.id && $0.versionId == review.versionId }) else { return nil }
        return ASCCustomerReviewEditorTarget(target: target, appName: app.name, review: current)
    }

    func refreshCustomerReviewEditor(_ editor: ASCCustomerReviewEditorTarget) async throws -> ASCCustomerReviewEditorTarget {
        guard let service, customerReviewTarget == editor.target else { throw CancellationError() }
        try await loadCustomerReviews(using: service)
        guard customerReviewTarget == editor.target else { throw CancellationError() }
        guard let fresh = customerReviewEditor(for: editor.review) else { throw CustomerReviewError.wrongTarget }
        return fresh
    }

    func publishCustomerReviewResponse(_ body: String, editor: ASCCustomerReviewEditorTarget) async throws {
        let scope = editor.target.scope
        guard let service, let versionId = editor.review.versionId else { throw CancellationError() }
        let inheritedScope = MCPMutationScope.current
        let writeScope = MCPMutationScope {
            try inheritedScope?.check()
            try Task.checkCancellation()
            guard self.customerReviewTarget == editor.target else { throw CancellationError() }
            guard let current = self.customerReviews.first(where: { $0.id == editor.id && $0.versionId == versionId }),
                  current.response?.revision == editor.review.response?.revision else {
                throw CustomerReviewError.stale
            }
        }
        defer { writeScope.finish() }
        try writeScope.check()
        let response = try await MCPMutationScope.$current.withValue(writeScope) {
            try await service.respondToCustomerReview(
                appId: scope.appId, platform: scope.platform, versionId: versionId, reviewId: editor.id,
                responseBody: body, expectedResponseRevision: editor.review.response?.revision
            )
        }
        applyCustomerReviewResponse(response, reviewId: editor.id, appId: scope.appId, platform: scope.platform, accountKey: scope.accountKey)
    }

    func applyCustomerReviewResponse(_ response: ASCCustomerReviewResponse, reviewId: String,
                                     appId: String, platform: ProjectPlatform, accountKey: String) {
        let scope = ASCCustomerReviewScope(accountKey: accountKey, appId: appId, platform: platform)
        if customerReviewLoad?.scope == scope { customerReviewLoad?.receipts[reviewId] = response }
        if customerReviewList?.scope == scope {
            customerReviewList?.apply(response, reviewId: reviewId)
        }
        for projectId in projectSnapshots.keys where projectSnapshots[projectId]?.customerReviewList?.scope == scope {
            projectSnapshots[projectId]?.customerReviewList?.apply(response, reviewId: reviewId)
        }
    }
}

import Foundation

/// Immutable UI/account identity for asynchronous release operations.
struct ASCReleaseOperationTarget: Equatable {
    let revision: UUID
    let projectId: String?
    let appId: String
    let bundleId: String
    let accountKey: String?
    let credentialRevision: Int
    let versionId: String?
    let platform: ProjectPlatform?
    var releaseTargetID: String? = nil

    @MainActor func matches(_ manager: ASCManager) -> Bool {
        manager.projectRevision == revision && manager.loadedProjectId == projectId
            && manager.loadedReleaseTargetId == releaseTargetID
            && manager.app?.id == appId && manager.app?.bundleId == bundleId && (platform == nil || manager.releasePlatform == platform)
            && DashboardSummaryStore.accountKey(for: manager.credentials) == accountKey
            && manager.credentialActivationRevision == credentialRevision
            && (versionId == nil || manager.selectedVersion?.id == versionId)
    }
    @MainActor func check(_ manager: ASCManager) throws {
        guard !Task.isCancelled, matches(manager) else { throw CancellationError() }
    }
}

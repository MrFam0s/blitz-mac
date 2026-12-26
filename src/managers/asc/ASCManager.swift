import Foundation
import AppKit

@MainActor
@Observable
final class ASCManager {
    nonisolated init() {}

    weak var appState: AppState?

    // Credentials & service
    var credentials: ASCCredentials?
    var service: AppStoreConnectService?

    // App
    var app: ASCApp?

    // Loading / error state
    var isLoadingCredentials = false
    var credentialsError: String?
    var isLoadingApp = false
    // Bumped after saving credentials so gated ASC tabs rerun their initial load task
    // once the credential form disappears and the app lookup has completed.
    var credentialActivationRevision = 0

    // Per-tab data
    var appStoreVersions: [ASCAppStoreVersion] = []
    var localizations: [ASCVersionLocalization] = []
    var selectedAppInformationLocale: String?
    var appInfoLocalizationsByLocale: [String: ASCAppInfoLocalization] = [:]
    var screenshotSetsByLocale: [String: [ASCScreenshotSet]] = [:]
    var screenshotsByLocale: [String: [String: [ASCScreenshot]]] = [:]
    var selectedScreenshotsLocale: String?
    var customerReviewTargetRevision = UUID()
    var customerReviewList: ASCCustomerReviewList?
    @ObservationIgnored var customerReviewLoad: ASCCustomerReviewLoad?
    var builds: [ASCBuild] = []
    var betaGroups: [ASCBetaGroup] = []
    var betaLocalizations: [ASCBetaLocalization] = []
    var betaFeedback: [String: [ASCBetaFeedback]] = [:]  // keyed by build.id
    var selectedBuildId: String?
    var feedbackErrorBuildId: String?
    var selectedTestFlightBuildId: String?
    var selectedTestFlightGroupId: String?
    var testFlightBuildDetailCache = ASCTestFlightDetailCache<ASCTestFlightBuildDetail>()
    var testFlightGroupDetailCache = ASCTestFlightDetailCache<ASCTestFlightGroupDetail>()

    // Monetization data
    var inAppPurchases: [ASCInAppPurchase] = []
    var subscriptionGroups: [ASCSubscriptionGroup] = []
    var subscriptionsPerGroup: [String: [ASCSubscription]] = [:]  // groupId -> subs
    var appPricePoints: [ASCPricePoint] = []  // USA price tiers for the app
    var currentAppPricePointId: String?
    var scheduledAppPricePointId: String?
    var scheduledAppPriceEffectiveDate: String?

    // Creation progress (survives tab switches)
    var createProgress: Double = 0
    var createProgressMessage: String = ""
    var isCreating = false
    internal var createTask: Task<Void, Never>?

    // New data for submission flow
    var appInfo: ASCAppInfo?
    var appInfoLocalization: ASCAppInfoLocalization?
    var ageRatingDeclaration: ASCAgeRatingDeclaration?
    var reviewDetail: ASCReviewDetail?
    var selectedVersionId: String?
    var selectedVersionBuild: ASCBuild?
    // Only verified upload artifacts provide device families, scoped to Apple's build UUID.
    var verifiedDeviceFamiliesByBuildID: [String: Set<Int>] = [:]
    var pendingCredentialValues: [String: String]?  // Pre-fill values for ASC credential form (from MCP)
    var pendingFormValues: [String: [String: String]] = [:]  // tab -> field -> value (for MCP pre-fill)
    var pendingFormVersion: Int = 0  // Incremented when pendingFormValues changes; views watch this
    var pendingCreateValues: [String: String]?  // Pre-fill values for IAP/subscription create forms (from MCP)
    var showSubmitPreview = false
    var showVersionDraftSheet = false
    var showReleaseAutomationSheet = false
    var isSubmitting = false
    var isCreatingVersion = false
    var versionCreationOperation: UUID?
    var submissionError: String?
    var versionCreationError: String?
    var writeError: String?  // Inline error for write operations (does not replace tab content)

    // Review submission history (for rejection tracking)
    var reviewSubmissions: [ASCReviewSubmission] = []
    /// True only after the complete review/item collection was refreshed successfully.
    var reviewSubmissionDataComplete = false
    var reviewSubmissionRefreshID: UUID?
    var reviewSubmissionItemsBySubmissionId: [String: [ASCReviewSubmissionItem]] = [:]
    var latestSubmissionItems: [ASCReviewSubmissionItem] = []
    var submissionHistoryEvents: [ASCSubmissionHistoryEvent] = []

    // Iris (Apple ID session) - rejection feedback from internal API
    enum IrisSessionState { case unknown, noSession, valid, expired }
    var irisSession: IrisSession?
    var irisService: IrisService?
    var irisSessionState: IrisSessionState = .unknown
    var isLoadingIrisFeedback = false
    var irisFeedbackError: String?
    var showAppleIDLogin = false
    var webAuthPresenterID: UUID?
    var webAuthRequiresDeveloperPortal = false
    var webSessionAccount: String?
    var webSessionLastCheckedAt: Date?
    var webSessionCheckStatus: ASCWebSessionVerification.Status = .unchecked
    @ObservationIgnored var webAuthDialogTarget: ASCTabReadTarget?
    @ObservationIgnored var webSessionAccess = ASCWebSessionAccess()
    @ObservationIgnored var webAuthRevision = UUID()
    @ObservationIgnored var pendingWebAuthRequest: UUID?
    @ObservationIgnored var pendingWebAuthContinuation: CheckedContinuation<IrisSession?, Error>?
    var irisFetchTasksByAppId: [String: Task<Void, Never>] = [:]
    var irisFetchRequestIDsByAppId: [String: UUID] = [:]
    var irisLastFetchedAtByAppId: [String: Date] = [:]
    var resolutionCenterThreads: [IrisResolutionCenterThread] = []
    var irisFeedbackCycles: [IrisFeedbackCycle] = []

    var localAppIconStatus: String?
    var remoteBuildIcon: RemoteBuildIcon?

    struct RemoteBuildIcon {
        let appID: String
        let versionID: String
        let attachedBuildID: String?
        let url: URL
    }

    var usesRemoteAppIcon: Bool { loadedProjectId?.hasPrefix("asc:") == true }

    var remoteAppIconURL: URL? {
        guard usesRemoteAppIcon, let icon = remoteBuildIcon, icon.appID == app?.id,
              icon.versionID == selectedVersion?.id, icon.attachedBuildID == selectedVersionBuild?.id
        else { return nil }
        return icon.url
    }

    var appIconStatus: String? {
        usesRemoteAppIcon ? remoteAppIconURL.map { _ in "Build icon" } : localAppIconStatus
    }

    // Monetization status (set after monetization check or setPriceFree success)
    var monetizationStatus: String?
    var privacyPublished: Bool?

    // Build pipeline progress (driven by MCPExecutor)
    enum BuildPipelinePhase: String {
        case idle
        case signingSetup = "Setting up signing…"
        case archiving = "Archiving…"
        case exporting = "Exporting IPA…"
        case uploading = "Uploading to App Store Connect…"
        case processing = "Processing build…"
    }
    var buildPipelinePhase: BuildPipelinePhase = .idle
    var buildPipelineMessage: String = ""

    // Screenshot track state per device type
    var trackSlots: [String: [TrackSlot?]] = [:]      // keyed by locale + ascDisplayType, 10-element arrays
    var savedTrackState: [String: [TrackSlot?]] = [:] // snapshot after last load/save
    var screenshotImageCache: [String: NSImage] = [:] // keyed by track slot id / ASC screenshot id
    var screenshotPreviewFailures: Set<String> = []
    var isSyncing = false

    // Per-tab loading / error
    var isLoadingTab: [AppTab: Bool] = [:]
    var tabError: [AppTab: String] = [:]

    // Shared internal state used by feature extensions.
    var loadedTabs: Set<AppTab> = []
    var tabLoadedAt: [AppTab: Date] = [:]
    @ObservationIgnored var projectSnapshots: [String: ProjectSnapshot] = [:]
    @ObservationIgnored var tabLoadTasks: [AppTab: Task<Void, Never>] = [:]
    @ObservationIgnored var tabHydrationTasks: [AppTab: Task<Void, Never>] = [:]
    var overviewReadinessLoadingFields: Set<String> = []
    var overviewResolvedFields: Set<String> = []
    var overviewFailedFields: Set<String> = []
    var overviewCacheDate: Date?
    var storeAvailability: ASCStoreAvailability?
    var storeAvailabilityUpdatedAt: Date?
    var isStoreAvailabilityLoading = false
    var storeAvailabilityFailed = false
    @ObservationIgnored var storeAvailabilityContext: ASCStoreAvailabilityContext?
    @ObservationIgnored var storeAvailabilityTask: Task<Void, Never>?
    @ObservationIgnored var storeAvailabilityRequestID: UUID?
    @ObservationIgnored var projectRevision = UUID()
    @ObservationIgnored var overviewCache = ASCOverviewCache.shared
    @ObservationIgnored var tabCache = ASCTabCache.shared
    @ObservationIgnored var previewCache = ASCScreenshotPreviewCache.shared
    @ObservationIgnored var tabCacheRestoreTasks: [AppTab: Task<Void, Never>] = [:]
    @ObservationIgnored var tabCacheRestoreAttempted: Set<AppTab> = []
    var tabsNeedingRevalidation: Set<AppTab> = []
    @ObservationIgnored var screenshotLoadTasks: [String: Task<Bool, Never>] = [:]
    @ObservationIgnored var screenshotForcedLoads: Set<String> = []
    var screenshotLoadedAt: [String: Date] = [:]
    @ObservationIgnored var feedbackLoadTasks: [String: Task<Bool, Never>] = [:]
    var feedbackLoadedAt: [String: Date] = [:]
    @ObservationIgnored var iconCheckTask: Task<Void, Never>?
    @ObservationIgnored var iconCheckedAt: Date?
    @ObservationIgnored var restoringCache = false
    var loadingFeedbackBuildIds: Set<String> = []
    var releaseSubmissionOperation: UUID?
    var configuredReleasePlatform: ProjectPlatform?
    var releasePlatform: ProjectPlatform? {
        get { configuredReleasePlatform ?? ASCReleaseStatus.inferredPlatform(from: appStoreVersions) }
        set { configuredReleasePlatform = newValue }
    }
    var loadedProjectId: String?
    var loadedReleaseTargetId: String?
    var pendingBundleIDSetup: PendingBundleIDSetupContext?
    var appCreationFormRequest: AppCreationFormRequest?

    // Submission readiness labels used by both the view model and background hydration.
    static var overviewAllFields: Set<String> {
        overviewLocalizationFieldLabels.union(overviewVersionFieldLabels)
            .union(overviewAppInfoFieldLabels).union(overviewMetadataFieldLabels)
            .union(overviewReviewFieldLabels).union(overviewBuildFieldLabels)
            .union(overviewPricingFieldLabels).union(overviewScreenshotFieldLabels)
            .union(["Content Rights", "App Icon", "Privacy Nutrition Labels"])
    }

    static let overviewWhatsNewFieldLabel = "What's New"
    static let overviewLocalizationFieldLabels: Set<String> = [
        "Description",
        "Keywords",
        "Support URL",
        overviewWhatsNewFieldLabel
    ]
    static let overviewVersionFieldLabels: Set<String> = ["Copyright"]
    static let overviewAppInfoFieldLabels: Set<String> = ["Primary Category"]
    static let overviewMetadataFieldLabels: Set<String> = [
        "App Name",
        "Privacy Policy URL",
        "Age Rating"
    ]
    static let overviewReviewFieldLabels: Set<String> = [
        "Review Contact First Name",
        "Review Contact Last Name",
        "Review Contact Email",
        "Review Contact Phone",
        "Demo Account Name",
        "Demo Account Password"
    ]
    static let overviewBuildFieldLabels: Set<String> = ["Build"]
    static let overviewPricingFieldLabels: Set<String> = [
        "Pricing",
        "In-App Purchases & Subscriptions"
    ]
    static let overviewScreenshotFieldLabels: Set<String> = [
        "Screenshots",
        "Mac Screenshots",
        "iPhone Screenshots",
        "iPhone Duo Screenshots",
        "iPad Screenshots"
    ]
}

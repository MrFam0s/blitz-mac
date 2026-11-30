import Foundation

extension ASCManager {
    func ensureTabData(_ tab: AppTab) async {
        async let availability: Void = refreshStoreAvailabilityIfNeeded()
        await ensureCachedTabData(tab)
        _ = await availability
    }

    private func ensureCachedTabData(_ tab: AppTab) async {
        guard credentials != nil, !restoringCache else { return }

        await restoreTabCacheIfNeeded(tab)
        guard !Task.isCancelled else { return }

        if tab == .reviews, customerReviewList?.scope != customerReviewScope {
            loadedTabs.remove(.reviews)
            tabLoadedAt.removeValue(forKey: .reviews)
        }

        if loadedTabs.contains(tab) {
            if shouldRefreshTabCache(tab) {
                await refreshTabData(tab, forceAvailability: false)
            }
            return
        }

        await fetchTabData(tab)
    }

    func hasLoadedTabData(_ tab: AppTab) -> Bool {
        loadedTabs.contains(tab)
    }

    func isTabLoading(_ tab: AppTab) -> Bool {
        isLoadingTab[tab] == true || isLoadingApp
    }

    func isFeedbackLoading(for buildId: String?) -> Bool {
        guard let buildId, !buildId.isEmpty else {
            return isLoadingTab[.feedback] == true
        }
        return loadingFeedbackBuildIds.contains(buildId)
    }

    @discardableResult
    func fetchApp(bundleId: String, exactName: String? = nil) async -> Bool {
        guard let service else { return false }
        isLoadingApp = true
        let revision = projectRevision
        defer { if projectRevision == revision { isLoadingApp = false } }
        do {
            let fetched = try await service.fetchApp(bundleId: bundleId, exactName: exactName)
            guard projectRevision == revision, !Task.isCancelled else { return false }
            if let projectId = loadedProjectId,
               let target = ProjectStorage().readMetadata(projectId: projectId)?.selectedReleaseTarget,
               let binding = target.storeBinding {
                guard target.id == loadedReleaseTargetId, binding.appId == fetched.id,
                      binding.bundleIdentifier == fetched.bundleId,
                      binding.accountKey == DashboardSummaryStore.accountKey(for: credentials) else {
                    throw ProjectReleaseTargetError.invalid
                }
            }
            app = fetched
            credentialsError = nil
            isLoadingApp = false
            return true
        } catch {
            guard projectRevision == revision, !Task.isCancelled else { return false }
            app = nil
            credentialsError = error.localizedDescription
            isLoadingApp = false
            return false
        }
    }

    func fetchTabData(_ tab: AppTab) async {
        if let task = tabLoadTasks[tab] { await task.value; return }
        guard !loadedTabs.contains(tab) else { return }
        await refreshTabData(tab, forceAvailability: false)
    }

    /// Called after bundle ID setup completes and the app is confirmed in ASC.
    func resetTabState() {
        customerReviewTargetRevision = UUID()
        projectRevision = UUID()
        resetStoreAvailability()
        resetTabCacheTasks()
        cancelBackgroundHydrationTasks()
        for task in tabLoadTasks.values { task.cancel() }
        tabLoadTasks.removeAll()
        tabError.removeAll()
        loadedTabs.removeAll()
        tabLoadedAt.removeAll()
        isLoadingTab.removeAll()
        loadingFeedbackBuildIds = []
    }

    func refreshTabData(_ tab: AppTab, forceAvailability: Bool = true) async {
        if let task = tabLoadTasks[tab] { await task.value; return }
        guard let service, credentials != nil, app != nil, !restoringCache else { return }
        let revision = projectRevision
        let hadLoadedData = loadedTabs.contains(tab)
        cancelBackgroundHydration(for: tab)
        isLoadingTab[tab] = true
        tabError.removeValue(forKey: tab)
        let task = Task { [self] in
            defer {
                if projectRevision == revision {
                    isLoadingTab[tab] = false
                    tabLoadTasks.removeValue(forKey: tab)
                }
            }
            async let availability: Void = refreshStoreAvailability(using: service, force: forceAvailability)
            do {
                try await loadData(for: tab, service: service)
                guard projectRevision == revision, !Task.isCancelled else { return }
                loadedTabs.insert(tab)
                tabLoadedAt[tab] = Date()
                tabsNeedingRevalidation.remove(tab)
                await persistTabCache(tab)
            } catch {
                guard projectRevision == revision, !Task.isCancelled else { return }
                if !hadLoadedData {
                    loadedTabs.remove(tab)
                    tabLoadedAt.removeValue(forKey: tab)
                }
                tabError[tab] = error.localizedDescription
                await logDataFetchFailure("asc_tab_refresh_failed", error: error, metadata: ["tab": tab.rawValue])
            }
            _ = await availability
        }
        tabLoadTasks[tab] = task
        await task.value
    }

    func refreshSubmissionReadinessData() async {
        let revision = projectRevision
        await refreshCurrentApp()
        guard projectRevision == revision, !Task.isCancelled else { return }
        await refreshMonetization()
        guard projectRevision == revision, !Task.isCancelled else { return }
    }

    func syncOverviewSubmissionReadiness(forceRefresh: Bool = false) async {
        let revision = projectRevision
        if forceRefresh {
            await refreshTabData(.app)
        } else {
            await ensureTabData(.app)
        }
        guard projectRevision == revision, !Task.isCancelled else { return }
        await waitForBackgroundHydration(for: .app)
        guard projectRevision == revision, !Task.isCancelled else { return }
        await refreshSubmissionReadinessData()
    }

    func startOverviewReadinessLoading(_ fields: Set<String>) {
        overviewReadinessLoadingFields.formUnion(fields)
    }

    func finishOverviewReadinessLoading(_ fields: Set<String>) {
        overviewReadinessLoadingFields.subtract(fields)
        overviewFailedFields.subtract(fields)
        overviewResolvedFields.formUnion(fields)
    }

    func isCurrentProject(_ projectId: String?) -> Bool {
        guard let projectId else { return false }
        return loadedProjectId == projectId
    }

    private func refreshCurrentApp() async {
        guard let service, let appId = app?.id else { return }
        let revision = projectRevision
        if let refreshedApp = try? await service.fetchApp(id: appId), projectRevision == revision, !Task.isCancelled {
            app = refreshedApp
        }
    }

    private func hydrateMonetizationSecondaryData(
        projectId: String?,
        appId: String,
        groups: [ASCSubscriptionGroup],
        service: AppStoreConnectService
    ) async {
        do {
            let fetchedSubscriptions = try await withThrowingTaskGroup(of: (String, [ASCSubscription]).self) { taskGroup in
                for subscriptionGroup in groups {
                    taskGroup.addTask {
                        let subscriptions = try await service.fetchSubscriptionsInGroup(groupId: subscriptionGroup.id)
                        return (subscriptionGroup.id, subscriptions)
                    }
                }

                var pairs: [(String, [ASCSubscription])] = []
                for try await pair in taskGroup {
                    pairs.append(pair)
                }
                return pairs
            }

            guard !Task.isCancelled, isCurrentProject(projectId) else { return }
            subscriptionsPerGroup = Dictionary(uniqueKeysWithValues: fetchedSubscriptions)
        } catch {
            print("Failed to hydrate monetization subscriptions: \(error)")
        }

        if currentAppPricePointId == nil && scheduledAppPricePointId == nil && monetizationStatus == nil {
            let hasPricing = await fetchPricingConfiguredLogged(
                service: service,
                appId: appId,
                context: "monetization_secondary"
            )
            guard !Task.isCancelled, isCurrentProject(projectId) else { return }
            monetizationStatus = hasPricing ? "Configured" : nil
        }
    }

    private func loadData(for tab: AppTab, service: AppStoreConnectService) async throws {
        guard let appId = app?.id else {
            throw ASCError.notFound("App - check your bundle ID in project settings")
        }

        switch tab {
        case .app:
            let revision = projectRevision
            await loadOverview(using: service)
            guard projectRevision == revision, !Task.isCancelled else { return }
            startBackgroundHydration(for: .app) {
                guard self.projectRevision == revision else { return }
                async let products: Void = self.loadOverviewProducts(service: service, appId: appId, revision: revision)
                await self.refreshReviewSubmissionData(appId: appId, service: service)
                _ = await products
                guard self.projectRevision == revision, !Task.isCancelled else { return }
                self.rebuildSubmissionHistory(appId: appId)
                self.refreshSubmissionFeedbackIfNeeded()
            }

        case .appInformation:
            let revision = projectRevision
            async let appRefreshTask = service.fetchApp(id: appId)
            try await refreshAppInformationMetadata(
                service: service,
                appId: appId,
                preferredVersionId: selectedVersionId,
                preferredLocale: selectedAppInformationLocale
            )
            let refreshedApp = try await appRefreshTask
            guard projectRevision == revision, !Task.isCancelled else { throw CancellationError() }
            app = refreshedApp

        case .screenshots:
            let revision = projectRevision
            let versions = try await service.fetchAppStoreVersions(appId: appId)
            guard projectRevision == revision, !Task.isCancelled else { throw CancellationError() }
            appStoreVersions = versions
            syncSelectedVersion()
            if let selectedVersionId = selectedVersion?.id {
                let values = try await service.fetchLocalizations(versionId: selectedVersionId)
                guard projectRevision == revision, !Task.isCancelled else { throw CancellationError() }
                localizations = values
                let target = values.first { $0.attributes.locale == selectedScreenshotsLocale }
                    ?? primaryVersionLocalization()
                if let target {
                    selectedScreenshotsLocale = target.attributes.locale
                    guard await loadScreenshots(locale: target.attributes.locale, force: true) else {
                        throw ASCError.notFound(tabError[.screenshots] ?? L10n.tr("Screenshots konnten nicht aktualisiert werden"))
                    }
                } else { selectedScreenshotsLocale = nil }
            } else {
                localizations = []
                selectedScreenshotsLocale = nil
            }

        case .review:
            try await loadReviewTab(using: service)

        case .monetization:
            async let pricePointsTask = service.fetchAppPricePoints(appId: appId)
            async let pricingStateTask = fetchAppPricingStateLogged(
                service: service,
                appId: appId,
                context: "monetization_tab_load"
            )
            async let iapTask = service.fetchInAppPurchases(appId: appId)
            async let groupsTask = service.fetchSubscriptionGroups(appId: appId)

            appPricePoints = try await pricePointsTask
            applyAppPricingState(
                await pricingStateTask
                    ?? ASCAppPricingState(
                        currentPricePointId: nil,
                        scheduledPricePointId: nil,
                        scheduledEffectiveDate: nil
                    )
            )
            inAppPurchases = try await iapTask
            let groups = try await groupsTask
            subscriptionGroups = groups

            let projectId = loadedProjectId
            startBackgroundHydration(for: .monetization) {
                await self.hydrateMonetizationSecondaryData(
                    projectId: projectId,
                    appId: appId,
                    groups: groups,
                    service: service
                )
            }

        case .analytics:
            break

        case .reviews:
            try await loadCustomerReviews(using: service)

        case .builds, .groups, .betaInfo, .feedback:
            try await loadTestFlightTab(tab, using: service)

        default:
            break
        }
    }
}

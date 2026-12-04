import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Screenshots Manager
// Extension containing screenshot-related functionality for ASCManager

extension ASCManager {
    nonisolated private static let screenshotDimensionsByDisplayType: [String: [(width: Int, height: Int)]] = [
        "APP_IPHONE_67": [
            (1260, 2736), (1290, 2796), (1320, 2868),
            (2736, 1260), (2796, 1290), (2868, 1320),
        ],
        "APP_IPHONE_61": [(1179, 2556), (1206, 2622), (2556, 1179), (2622, 1206)],
        "APP_IPHONE_65": [(1242, 2688), (1284, 2778), (2688, 1242), (2778, 1284)],
        "APP_IPHONE_DUO": [
            (1398, 2034), (2034, 1398), (2007, 2853), (2853, 2007),
        ],
        "APP_IPAD_PRO_3GEN_129": [
            (2048, 2732), (2064, 2752),
            (2732, 2048), (2752, 2064),
        ],
        "APP_DESKTOP": [
            (1280, 800), (1440, 900), (2560, 1600), (2880, 1800),
        ],
    ]

    struct PreparedTrackUpload {
        let path: String
        let isTemporary: Bool
    }

    // MARK: - Screenshot Data

    func screenshotCacheKey(versionId: String? = nil, locale: String) -> String {
        let resolvedVersionId = versionId ?? selectedVersion?.id ?? "current"
        return "\(resolvedVersionId)::\(locale)"
    }

    func screenshotTrackKey(displayType: String, locale: String, versionId: String? = nil) -> String {
        "\(screenshotCacheKey(versionId: versionId, locale: locale))::\(displayType)"
    }

    func hasTrackState(displayType: String, locale: String = "en-US") -> Bool {
        trackSlots[screenshotTrackKey(displayType: displayType, locale: locale)] != nil
    }

    func trackSlotsForDisplayType(_ displayType: String, locale: String = "en-US") -> [TrackSlot?] {
        trackSlots[screenshotTrackKey(displayType: displayType, locale: locale)]
            ?? Array(repeating: nil, count: 10)
    }

    func savedTrackStateForDisplayType(_ displayType: String, locale: String = "en-US") -> [TrackSlot?] {
        savedTrackState[screenshotTrackKey(displayType: displayType, locale: locale)]
            ?? Array(repeating: nil, count: 10)
    }

    @discardableResult
    func loadScreenshots(locale: String, force: Bool = false) async -> Bool {
        guard let service else { return false }
        let revision = projectRevision
        let cacheKey = screenshotCacheKey(locale: locale)
        if let task = screenshotLoadTasks[cacheKey] {
            let alreadyForced = screenshotForcedLoads.contains(cacheKey)
            let result = await task.value
            guard projectRevision == revision, !Task.isCancelled else { return false }
            if force && !alreadyForced { return await loadScreenshots(locale: locale, force: true) }
            return result
        }
        if force { screenshotForcedLoads.insert(cacheKey) }
        let task = Task { [self] in
            defer { if projectRevision == revision {
                screenshotLoadTasks.removeValue(forKey: cacheKey)
                screenshotForcedLoads.remove(cacheKey)
            } }
            if !force, let date = screenshotLoadedAt[cacheKey], Date().timeIntervalSince(date) < 120,
               let cached = screenshotsByLocale[cacheKey] {
                await hydrateScreenshotImageCache(screenshots: cached, force: false)
                return projectRevision == revision && !Task.isCancelled
            }
            await ensureScreenshotLocalizationsLoaded(service: service)
            guard projectRevision == revision, !Task.isCancelled else { return false }
            guard let loc = localizations.first(where: { $0.attributes.locale == locale }) else {
                tabError[.screenshots] = L10n.tr("Keine Lokalisierung für \(locale) gefunden.")
                return false
            }
            do {
                let previousIDs = screenshotIDs(in: screenshotsByLocale[cacheKey] ?? [:])
                let (sets, shots) = try await fetchScreenshotData(localizationId: loc.id, service: service)
                guard projectRevision == revision, !Task.isCancelled else { return false }
                updateScreenshotCache(locale: locale, sets: sets, screenshots: shots)
                screenshotLoadedAt[cacheKey] = Date()
                tabError.removeValue(forKey: .screenshots)
                await persistTabCache(.screenshots)
                guard projectRevision == revision, !Task.isCancelled else { return false }
                // A metadata refresh does not redownload unchanged image URLs.
                await hydrateScreenshotImageCache(screenshots: shots, previousScreenshotIDs: previousIDs, force: false)
                return projectRevision == revision && !Task.isCancelled
            } catch {
                guard projectRevision == revision, !Task.isCancelled else { return false }
                tabError[.screenshots] = error.localizedDescription
                return false
            }
        }
        screenshotLoadTasks[cacheKey] = task
        return await task.value
    }

    func screenshotSetsForLocale(_ locale: String) -> [ASCScreenshotSet] {
        screenshotSetsByLocale[screenshotCacheKey(locale: locale)] ?? []
    }

    func screenshotsForLocale(_ locale: String) -> [String: [ASCScreenshot]] {
        screenshotsByLocale[screenshotCacheKey(locale: locale)] ?? [:]
    }

    func cachedScreenshotImage(for slotId: String) -> NSImage? {
        screenshotImageCache[slotId]
    }

    func cacheScreenshotImage(_ image: NSImage, for slotId: String) {
        screenshotImageCache[slotId] = image
        screenshotPreviewFailures.remove(slotId)
        syncCachedImage(image, for: slotId, in: &trackSlots)
        syncCachedImage(image, for: slotId, in: &savedTrackState)
    }

    func hydrateScreenshotImageCache(
        screenshots: [String: [ASCScreenshot]],
        previousScreenshotIDs: Set<String> = [],
        force: Bool,
        loader: ((URL) async -> NSImage?)? = nil
    ) async {
        let revision = projectRevision
        let currentScreenshotIDs = screenshotIDs(in: screenshots)
        removeCachedScreenshotImages(for: previousScreenshotIDs.subtracting(currentScreenshotIDs))
        let account = DashboardSummaryStore.accountKey(for: credentials)
        let scope = account.flatMap { account in app.map { "\(account)\u{0}\($0.id)" } }
        let cache = previewCache
        let resolvedLoader = loader ?? { url in
            if let scope, let bytes = await cache.data(scope: scope, url: url, force: force) {
                return Self.decodeScreenshotImage(from: bytes)
            }
            // Missing credentials only occur in isolated previews/tests.
            return scope == nil ? await Self.loadScreenshotImage(from: url) : nil
        }
        let pending = screenshots.values.flatMap { $0 }.filter { force || screenshotImageCache[$0.id] == nil }
        let requestedURLs = Dictionary(pending.map { ($0.id, $0.imageURL) }, uniquingKeysWith: { _, new in new })
        let trackedIDs = Set(screenshotsByLocale.values.flatMap { $0.values.flatMap { $0.map(\.id) } })
        screenshotPreviewFailures.subtract(pending.map(\.id))
        await withTaskGroup(of: (String, NSImage?).self) { group in
            var next = 0
            func enqueue() {
                guard next < pending.count else { return }
                let shot = pending[next]
                next += 1
                group.addTask {
                    guard let url = shot.imageURL else { return (shot.id, nil) }
                    return (shot.id, await resolvedLoader(url))
                }
            }
            for _ in 0..<min(4, pending.count) { enqueue() }
            for await (id, image) in group {
                guard projectRevision == revision, !Task.isCancelled else { group.cancelAll(); continue }
                let current = screenshotsByLocale.values.flatMap { $0.values.flatMap { $0 } }.first { $0.id == id }
                let stillCurrent = !trackedIDs.contains(id) || (current != nil && current?.imageURL == (requestedURLs[id] ?? nil))
                if stillCurrent {
                    if let image {
                        cacheScreenshotImage(image, for: id)
                    } else if (requestedURLs[id] ?? nil) != nil {
                        screenshotPreviewFailures.insert(id)
                    }
                }
                enqueue()
            }
        }
        guard projectRevision == revision, !Task.isCancelled else { return }
        purgeUnreferencedScreenshotImages(keeping: currentScreenshotIDs)
    }

    func updateScreenshotCache(
        locale: String,
        sets: [ASCScreenshotSet],
        screenshots: [String: [ASCScreenshot]]
    ) {
        let cacheKey = screenshotCacheKey(locale: locale)
        let previous = Dictionary((screenshotsByLocale[cacheKey] ?? [:]).values.flatMap { $0 }.map { ($0.id, $0.imageURL) },
                                  uniquingKeysWith: { _, new in new })
        let changed = screenshots.values.flatMap { $0 }.filter { shot in
            previous.keys.contains(shot.id) && (previous[shot.id] ?? nil) != shot.imageURL
        }.map(\.id)
        removeCachedScreenshotImages(for: changed)
        screenshotLoadedAt[cacheKey] = Date()
        screenshotSetsByLocale[cacheKey] = sets
        screenshotsByLocale[cacheKey] = screenshots
        for displayType in trackDisplayTypes(for: locale) {
            loadTrackFromASC(displayType: displayType, locale: locale)
        }
    }

    private func trackDisplayTypes(for locale: String) -> Set<String> {
        let cacheKey = screenshotCacheKey(locale: locale)
        var displayTypes = Set(screenshotSetsForLocale(locale).map(\.attributes.screenshotDisplayType))
        for key in Set(trackSlots.keys).union(savedTrackState.keys) {
            if let displayType = displayType(fromTrackKey: key, cacheKey: cacheKey) {
                displayTypes.insert(displayType)
            }
        }
        return displayTypes
    }

    func orderedKnownScreenshotDisplayTypes(
        for locale: String,
        preferredOrder: [String] = ScreenshotDeviceType.allCases.map(\.rawValue)
    ) -> [String] {
        let known = trackDisplayTypes(for: locale)
        let preferred = preferredOrder.filter { known.contains($0) }
        let remaining = known.subtracting(preferred).sorted()
        return preferred + remaining
    }

    private func displayType(fromTrackKey key: String, cacheKey: String) -> String? {
        let prefix = "\(cacheKey)::"
        guard key.hasPrefix(prefix) else { return nil }
        return String(key.dropFirst(prefix.count))
    }

    func fetchScreenshotData(
        localizationId: String,
        service: AppStoreConnectService
    ) async throws -> ([ASCScreenshotSet], [String: [ASCScreenshot]]) {
        let fetchedSets = try await service.fetchScreenshotSets(localizationId: localizationId)
        let fetchedScreenshots = try await withThrowingTaskGroup(of: (String, [ASCScreenshot]).self) { group in
            for set in fetchedSets {
                group.addTask {
                    let screenshots = try await service.fetchScreenshots(setId: set.id)
                    return (set.id, screenshots)
                }
            }

            var pairs: [(String, [ASCScreenshot])] = []
            for try await pair in group {
                pairs.append(pair)
            }
            return pairs
        }

        return (fetchedSets, Dictionary(uniqueKeysWithValues: fetchedScreenshots))
    }

    func buildTrackSlotsFromASC(
        displayType: String,
        locale: String,
        previousSlots: [TrackSlot?] = []
    ) -> [TrackSlot?] {
        let set = screenshotSetsForLocale(locale).first { $0.attributes.screenshotDisplayType == displayType }
        var slots: [TrackSlot?] = Array(repeating: nil, count: 10)
        if let set, let shots = screenshotsForLocale(locale)[set.id] {
            for (i, shot) in shots.prefix(10).enumerated() {
                let localImage = cachedScreenshotImage(for: shot.id)
                let localPath = resolvedLocalSourcePath(for: shot, previousSlots: previousSlots)
                slots[i] = TrackSlot(
                    id: shot.id,
                    localPath: localPath,
                    localImage: localImage,
                    ascScreenshot: shot,
                    isFromASC: true
                )
            }
        }
        return slots
    }

    private func resolvedLocalSourcePath(for screenshot: ASCScreenshot, previousSlots: [TrackSlot?]) -> String? {
        if let projectId = appState?.activeProjectId,
           let source = screenshot.storedSource(in: BlitzPaths.screenshots(projectId: projectId)) {
            return source.path
        }
        let targetFileName = screenshot.attributes.fileName?.lowercased()

        func matches(_ slot: TrackSlot) -> Bool {
            guard let localPath = slot.localPath,
                  FileManager.default.fileExists(atPath: localPath) else {
                return false
            }
            if slot.id == screenshot.id {
                return true
            }
            let localFileName = URL(fileURLWithPath: localPath).lastPathComponent.lowercased()
            if let targetFileName {
                if slot.ascScreenshot?.attributes.fileName?.lowercased() == targetFileName {
                    return true
                }
                if localFileName == targetFileName {
                    return true
                }
            }
            return false
        }

        if let matched = previousSlots.compactMap({ $0 }).first(where: matches) {
            return matched.localPath
        }

        guard let targetFileName,
              let projectId = appState?.activeProjectId else {
            return nil
        }

        let candidate = BlitzPaths.screenshots(projectId: projectId).appendingPathComponent(targetFileName)
        guard FileManager.default.fileExists(atPath: candidate.path) else {
            return nil
        }
        return candidate.path
    }

    func invalidateStaleTrackSnapshots(displayType: String, locale: String) {
        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        let latestRemoteSlots = buildTrackSlotsFromASC(
            displayType: displayType,
            locale: locale,
            previousSlots: trackSlots[trackKey] ?? []
        )
        let validRemoteIDs = Set(latestRemoteSlots.compactMap { slot -> String? in
            guard let slot, slot.isFromASC else { return nil }
            return slot.id
        })

        let current = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
        let sanitizedCurrent = sanitizeTrackSlots(current, validRemoteScreenshotIDs: validRemoteIDs)

        trackSlots[trackKey] = sanitizedCurrent
        savedTrackState[trackKey] = latestRemoteSlots
        purgeUnreferencedScreenshotImages(keeping: validRemoteIDs)
    }

    private func sanitizeTrackSlots(
        _ slots: [TrackSlot?],
        validRemoteScreenshotIDs: Set<String>
    ) -> [TrackSlot?] {
        let sanitized = slots.compactMap { slot -> TrackSlot? in
            guard let slot else { return nil }
            if slot.isFromASC && !validRemoteScreenshotIDs.contains(slot.id) {
                return nil
            }
            return slot
        }

        var padded = sanitized.map(Optional.some)
        if padded.count > 10 {
            padded = Array(padded.prefix(10))
        }
        while padded.count < 10 {
            padded.append(nil)
        }
        return padded
    }

    private func ensureScreenshotLocalizationsLoaded(service: AppStoreConnectService) async {
        let revision = projectRevision
        if localizations.isEmpty, let appId = app?.id {
            if selectedVersion == nil, let versions = try? await service.fetchAppStoreVersions(appId: appId) {
                guard projectRevision == revision, !Task.isCancelled else { return }
                appStoreVersions = versions
                syncSelectedVersion()
            }
            if let versionId = selectedVersion?.id, let values = try? await service.fetchLocalizations(versionId: versionId) {
                guard projectRevision == revision, !Task.isCancelled else { return }
                localizations = values
            }
        }
    }

    // MARK: - Track Synchronization

    func requiresFullTrackRebuild(current: [TrackSlot?], saved: [TrackSlot?]) -> Bool {
        let currentFilled = current.compactMap { $0 }
        let currentRemoteIds = currentFilled.compactMap { slot -> String? in
            guard slot.isFromASC else { return nil }
            return slot.id
        }
        let currentRemoteIdSet = Set(currentRemoteIds)
        let savedRemainingRemoteIds = saved.compactMap { slot -> String? in
            guard let slot, slot.isFromASC, currentRemoteIdSet.contains(slot.id) else { return nil }
            return slot.id
        }

        if currentRemoteIds != savedRemainingRemoteIds {
            return true
        }

        var sawLocalSlot = false
        for slot in currentFilled {
            if slot.isFromASC {
                if sawLocalSlot {
                    return true
                }
            } else {
                sawLocalSlot = true
            }
        }

        return false
    }

    func prepareTrackUploads(
        current: [TrackSlot?],
        fullRebuild: Bool
    ) async throws -> [PreparedTrackUpload] {
        var uploads: [PreparedTrackUpload] = []
        var completed = false
        defer {
            if !completed { for upload in uploads where upload.isTemporary { try? FileManager.default.removeItem(atPath: upload.path) } }
        }
        uploads.reserveCapacity(current.compactMap { $0 }.count)

        for slot in current {
            guard let slot else { continue }
            // A remembered local source does not make an existing remote asset new.
            if slot.isFromASC && !fullRebuild { continue }
            if slot.isFromASC, let screenshot = slot.ascScreenshot {
                uploads.append(try await stageRemoteScreenshotForReupload(screenshot))
                continue
            }
            if let localPath = slot.localPath {
                guard FileManager.default.fileExists(atPath: localPath) else {
                    throw NSError(
                        domain: "ASCManager",
                        code: 5,
                        userInfo: [
                            NSLocalizedDescriptionKey: L10n.tr("Die lokale Screenshot-Datei fehlt unter \(localPath). Füge sie erneut hinzu und speichere nochmals.")
                        ]
                    )
                }
                uploads.append(PreparedTrackUpload(path: localPath, isTemporary: false))
                continue
            }
            throw NSError(
                domain: "ASCManager", code: 6,
                userInfo: [NSLocalizedDescriptionKey: L10n.tr("A staged screenshot could not be resolved for re-upload. Refresh the screenshots tab and try again.")]
            )
        }

        completed = true
        return uploads
    }

    private func stageRemoteScreenshotForReupload(_ screenshot: ASCScreenshot) async throws -> PreparedTrackUpload {
        guard let downloadURL = screenshot.originalImageURL else {
            throw NSError(
                domain: "ASCManager",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr("Der Original-Screenshot „\(screenshot.attributes.fileName ?? screenshot.id)“ konnte nicht geladen werden. Füge ihn erneut lokal hinzu und speichere nochmals.")
                ]
            )
        }

        let (data, response) = try await URLSession.shared.data(from: downloadURL)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(
                domain: "ASCManager",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey: "Downloading '\(screenshot.attributes.fileName ?? screenshot.id)' failed with status \(http.statusCode)."
                ]
            )
        }

        guard let image = Self.decodeScreenshotImage(from: data) else {
            throw NSError(
                domain: "ASCManager",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr("Der heruntergeladene Screenshot „\(screenshot.attributes.fileName ?? screenshot.id)“ konnte nicht gelesen werden.")
                ]
            )
        }

        if let expectedWidth = screenshot.attributes.imageAsset?.width,
           let expectedHeight = screenshot.attributes.imageAsset?.height {
            let actualSize = Self.pixelDimensions(for: image)
            guard actualSize.width == expectedWidth, actualSize.height == expectedHeight else {
                throw NSError(
                    domain: "ASCManager",
                    code: 4,
                    userInfo: [
                        NSLocalizedDescriptionKey: L10n.tr("Der heruntergeladene Screenshot „\(screenshot.attributes.fileName ?? screenshot.id)“ hat die unerwartete Größe \(actualSize.width)×\(actualSize.height); erwartet wurde \(expectedWidth)×\(expectedHeight).")
                    ]
                )
            }
        }

        let baseName = screenshot.attributes.fileName?.isEmpty == false
            ? screenshot.attributes.fileName!
            : "\(screenshot.id).png"
        let stagedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("blitz-screenshot-\(UUID().uuidString)-\(baseName)")
        try data.write(to: stagedURL, options: .atomic)
        return PreparedTrackUpload(path: stagedURL.path, isTemporary: true)
    }

    func syncTrackToASC(displayType: String, locale: String) async {
        guard !isSyncing else { return }
        guard canEditField("screenshots") else {
            writeError = screenshotEditingMessage
            return
        }
        guard let service else {
            writeError = L10n.tr("App Store Connect ist nicht eingerichtet.")
            return
        }

        let revision = projectRevision
        isSyncing = true
        defer { if projectRevision == revision { isSyncing = false } }
        writeError = nil

        await ensureScreenshotLocalizationsLoaded(service: service)
        guard revision == projectRevision, !Task.isCancelled else { return }
        guard let loc = localizations.first(where: { $0.attributes.locale == locale })
                else {
            writeError = L10n.tr("Keine Lokalisierungen für die Sprache '\(locale)'.")
            return
        }

        let trackKey = screenshotTrackKey(displayType: displayType, locale: loc.attributes.locale)
        let startedAt = Date()

        do {
            let target = try await validateWrite(fields: ["screenshots"], using: service)
            // Refresh the remote baseline before diffing so stale cached ASC IDs
            // don't survive server-side edits made outside Blitz.
            guard await loadScreenshots(locale: loc.attributes.locale, force: true) else {
                throw ASCError.notFound(tabError[.screenshots] ?? L10n.tr("Die aktuellen Screenshots konnten nicht geprüft werden"))
            }
            try checkWriteTarget(target)
            invalidateStaleTrackSnapshots(displayType: displayType, locale: loc.attributes.locale)

            let current = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
            let saved = savedTrackState[trackKey] ?? Array(repeating: nil, count: 10)
            let savedRemoteIds = Set(saved.compactMap { slot -> String? in
                guard let slot, slot.isFromASC else { return nil }
                return slot.id
            })
            let currentRemoteIds = Set(current.compactMap { slot -> String? in
                guard let slot, slot.isFromASC else { return nil }
                return slot.id
            })
            let fullRebuild = requiresFullTrackRebuild(current: current, saved: saved)
            let uploads = try await prepareTrackUploads(current: current, fullRebuild: fullRebuild)
            defer {
                for upload in uploads where upload.isTemporary {
                    try? FileManager.default.removeItem(atPath: upload.path)
                }
            }

            try checkWriteTarget(target)
            _ = try await validateWrite(fields: ["screenshots"], using: service)
            try checkWriteTarget(target)

            let idsToDelete = fullRebuild
                ? savedRemoteIds
                : savedRemoteIds.subtracting(currentRemoteIds)
            for id in idsToDelete {
                try checkWriteTarget(target)
                try await service.deleteScreenshot(screenshotId: id)
            }
            removeCachedScreenshotImages(for: idsToDelete)

            for upload in uploads {
                try checkWriteTarget(target)
                try await service.uploadScreenshot(localizationId: loc.id, path: upload.path, displayType: displayType)
            }

            try checkWriteTarget(target)
            guard await loadScreenshots(locale: loc.attributes.locale, force: true) else {
                throw ASCError.notFound(L10n.tr("Speichern wurde ausgeführt, der Serverstand konnte aber nicht bestätigt werden. Bitte vor einem erneuten Speichern aktualisieren."))
            }
            try checkWriteTarget(target)
            loadTrackFromASC(displayType: displayType, locale: loc.attributes.locale, overwriteUnsaved: true)
            purgeUnreferencedScreenshotImages()
            AnalyticsService.trackBlitzManagedASCUsage(
                commandType: "screenshots.save",
                success: true,
                startedAt: startedAt
            )
        } catch {
            guard revision == projectRevision else { return }
            writeError = error.localizedDescription
            AnalyticsService.trackBlitzManagedASCUsage(
                commandType: "screenshots.save",
                success: false,
                startedAt: startedAt
            )
        }
    }

    // MARK: - Screenshot Deletion

    func deleteScreenshot(screenshotId: String) async throws {
        guard let service else { throw ASCError.notFound(L10n.tr("App Store Connect ist nicht eingerichtet.")) }
        _ = try await validateWrite(fields: ["screenshots"], using: service)
        guard localizations.contains(where: { loc in screenshotsForLocale(loc.attributes.locale).values.joined().contains { $0.id == screenshotId } }) else {
            throw ASCError.notFound(L10n.tr("Der Screenshot gehört nicht zur geladenen Version."))
        }
        try await service.deleteScreenshot(screenshotId: screenshotId)
    }

    // MARK: - Track Management

    /// CoreSimulator can emit fully opaque RGBA. App Store Connect also rejects
    /// the *presence* of an alpha channel, so remove it without changing visible pixels.
    private nonisolated static func opaqueDuoPNG(_ image: CGImage) throws -> Data {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let failure = NSError(domain: "ASCManager", code: 9, userInfo: [
            NSLocalizedDescriptionKey: L10n.tr("Das Duo-Bild konnte nicht als deckendes PNG gespeichert werden.")
        ])
        let rgb = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        let rowBytes = image.width * 4
        let layout = CGBitmapInfo.byteOrder32Big
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: rowBytes, space: rgb,
                                      bitmapInfo: layout.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { throw failure }
        context.setBlendMode(.copy)
        context.draw(image, in: bounds)
        if stride(from: 3, to: rowBytes * image.height, by: 4).contains(where: { bytes[$0] != 255 }) {
            throw NSError(domain: "ASCManager", code: 10, userInfo: [NSLocalizedDescriptionKey:
                L10n.tr("Der Duo-Screenshot enthält transparente Pixel. Exportiere ihn mit einem deckenden Hintergrund.")])
        }
        let png = NSMutableData()
        guard let provider = context.makeImage()?.dataProvider,
              let result = CGImage(width: image.width, height: image.height, bitsPerComponent: 8,
                                   bitsPerPixel: 32, bytesPerRow: rowBytes, space: rgb,
                                   bitmapInfo: layout.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)),
                                   provider: provider, decode: nil, shouldInterpolate: false, intent: image.renderingIntent),
              let encoder = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { throw failure }
        CGImageDestinationAddImage(encoder, result, nil)
        guard CGImageDestinationFinalize(encoder) else { throw failure }
        return png as Data
    }

    /// Keep images immutable across tracks: an outer and an inner capture can share a filename.
    nonisolated static func storeScreenshot(
        from source: URL, in directory: URL, displayType: String, fileName: String? = nil
    ) throws -> URL {
        let original = try Data(contentsOf: source)
        guard let imageSource = CGImageSourceCreateWithData(original as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw NSError(domain: "ASCManager", code: 7, userInfo: [
                NSLocalizedDescriptionKey: L10n.tr("\(source.lastPathComponent): Nicht unterstütztes Format oder Bild nicht lesbar")
            ])
        }
        if let error = validateDimensions(width: image.width, height: image.height, displayType: displayType) {
            throw NSError(domain: "ASCManager", code: 8, userInfo: [NSLocalizedDescriptionKey: error])
        }
        let data: Data
        if displayType == ScreenshotDeviceType.iPhoneDuo.rawValue,
           [.first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly].contains(image.alphaInfo) {
            data = try opaqueDuoPNG(image)
        } else if CGImageSourceGetType(imageSource) as String? == UTType.png.identifier {
            data = original
        } else {
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw NSError(domain: "ASCManager", code: 9, userInfo: [
                    NSLocalizedDescriptionKey: L10n.tr("\(source.lastPathComponent): Umwandlung in PNG fehlgeschlagen")
                ])
            }
            data = png
        }

        let requested = fileName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = requested.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent } ?? source.lastPathComponent
        let basename = (name as NSString).deletingPathExtension
        let pngName = (name as NSString).pathExtension.lowercased() == "png" ? name : basename + ".png"
        let hash = ASCScreenshot.sourceChecksum(data)
        let folder = directory.appendingPathComponent(hash, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(pngName)
        try data.write(to: destination, options: .atomic)
        return destination
    }


    @discardableResult
    func addAssetToTrack(
        displayType: String,
        slotIndex: Int,
        localPath: String,
        locale: String = "en-US"
    ) -> String? {
        guard canEditField("screenshots"), !isSyncing else { return screenshotEditingMessage }
        guard slotIndex >= 0 && slotIndex < 10 else { return "Invalid slot index" }
        guard let image = NSImage(contentsOfFile: localPath) else {
            return "Could not load image"
        }

        var pixelWidth = 0
        var pixelHeight = 0
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            pixelWidth = rep.pixelsWide
            pixelHeight = rep.pixelsHigh
        } else if let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff) {
            pixelWidth = bitmap.pixelsWide
            pixelHeight = bitmap.pixelsHigh
        }

        if let error = Self.validateDimensions(width: pixelWidth, height: pixelHeight, displayType: displayType) {
            return error
        }

        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        var slots = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
        let slot = TrackSlot(
            id: UUID().uuidString,
            localPath: localPath,
            localImage: image,
            ascScreenshot: nil,
            isFromASC: false
        )

        if slots[slotIndex] != nil {
            slots.insert(slot, at: slotIndex)
            let removedSlot = slots.count > 10 ? slots[10] : nil
            slots = Array(slots.prefix(10))
            if let removedSlot {
                removeCachedScreenshotImages(for: [removedSlot.id])
            }
        } else {
            slots[slotIndex] = slot
        }

        while slots.count < 10 { slots.append(nil) }
        trackSlots[trackKey] = slots
        cacheScreenshotImage(image, for: slot.id)
        return nil
    }

    func removeFromTrack(displayType: String, slotIndex: Int, locale: String = "en-US") {
        guard canEditField("screenshots"), !isSyncing else { writeError = screenshotEditingMessage; return }
        guard slotIndex >= 0 && slotIndex < 10 else { return }
        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        var slots = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
        let removed = slots.remove(at: slotIndex)
        slots.append(nil)
        trackSlots[trackKey] = slots
        if let removed {
            removeCachedScreenshotImages(for: [removed.id])
        }
        purgeUnreferencedScreenshotImages()
    }

    func reorderTrack(
        displayType: String,
        fromIndex: Int,
        toIndex: Int,
        locale: String = "en-US"
    ) {
        guard canEditField("screenshots"), !isSyncing else { writeError = screenshotEditingMessage; return }
        guard fromIndex >= 0 && fromIndex < 10 && toIndex >= 0 && toIndex < 10 else { return }
        guard fromIndex != toIndex else { return }
        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        var slots = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
        let item = slots.remove(at: fromIndex)
        slots.insert(item, at: toIndex)
        trackSlots[trackKey] = slots
    }

    @discardableResult
    func reorderTrack(
        displayType: String,
        order: [Int],
        locale: String = "en-US"
    ) -> String? {
        guard canEditField("screenshots"), !isSyncing else { return screenshotEditingMessage }
        guard order.count == 10 else {
            return "Order must contain exactly 10 indexes."
        }
        let expected = Set(0..<10)
        let provided = Set(order)
        guard provided == expected else {
            return "Order must be a permutation of indexes 0 through 9."
        }

        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        let slots = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
        trackSlots[trackKey] = order.map { slots[$0] }
        return nil
    }

    // MARK: - Track Loading

    func loadTrackFromASC(
        displayType: String,
        locale: String = "en-US",
        overwriteUnsaved: Bool = false
    ) {
        if !overwriteUnsaved, hasUnsavedChanges(displayType: displayType, locale: locale) {
            return
        }
        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        let previousSlots = trackSlots[trackKey] ?? []
        let slots = buildTrackSlotsFromASC(displayType: displayType, locale: locale, previousSlots: previousSlots)
        trackSlots[trackKey] = slots
        savedTrackState[trackKey] = slots
        purgeUnreferencedScreenshotImages(keeping: screenshotIDs(in: screenshotsForLocale(locale)))
    }

    // MARK: - Validation

    func hasUnsavedChanges(displayType: String, locale: String = "en-US") -> Bool {
        let trackKey = screenshotTrackKey(displayType: displayType, locale: locale)
        let current = trackSlots[trackKey] ?? Array(repeating: nil, count: 10)
        let saved = savedTrackState[trackKey] ?? Array(repeating: nil, count: 10)
        return zip(current, saved).contains { c, s in c?.id != s?.id }
    }

    /// Validate pixel dimensions for a display type. Returns nil if valid, or an error string.
    nonisolated static func validateDimensions(width: Int, height: Int, displayType: String) -> String? {
        let normalizedDisplayType = displayType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let validDimensions = screenshotDimensionsByDisplayType[normalizedDisplayType] else {
            return nil
        }

        if validDimensions.contains(where: { $0.width == width && $0.height == height }) {
            return nil
        }

        let allowed = screenshotDimensionSummary(displayType: normalizedDisplayType) ?? "a supported screenshot size"
        return "\(width)×\(height) — need \(allowed) for \(screenshotDisplayName(displayType: normalizedDisplayType))"
    }

    nonisolated static func screenshotDimensionSummary(displayType: String) -> String? {
        switch displayType.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "APP_IPHONE_67":
            return "1260×2736, 1290×2796, or 1320×2868 (portrait or landscape)"
        case "APP_IPHONE_61":
            return L10n.tr("1179×2556 oder 1206×2622 (Hoch- oder Querformat)")
        case "APP_IPHONE_65":
            return L10n.tr("1242×2688 oder 1284×2778 (Hoch- oder Querformat)")
        case "APP_IPHONE_DUO":
            return L10n.tr("1398×2034 außen oder 2007×2853 innen (Hoch- oder Querformat)")
        case "APP_IPAD_PRO_3GEN_129":
            return "2048×2732 or 2064×2752 (portrait or landscape)"
        case "APP_DESKTOP":
            return "1280×800, 1440×900, 2560×1600, or 2880×1800"
        default:
            return nil
        }
    }

    nonisolated private static func screenshotDisplayName(displayType: String) -> String {
        switch displayType {
        case "APP_IPHONE_61", "APP_IPHONE_65", "APP_IPHONE_67":
            return "iPhone"
        case "APP_IPHONE_DUO":
            return "iPhone Duo"
        case "APP_IPAD_PRO_3GEN_129":
            return "iPad"
        case "APP_DESKTOP":
            return "Mac"
        default:
            return "this display type"
        }
    }

    private func screenshotIDs(in screenshots: [String: [ASCScreenshot]]) -> Set<String> {
        Set(screenshots.values.flatMap { $0.map(\.id) })
    }

    private func removeCachedScreenshotImages<S: Sequence>(for slotIds: S) where S.Element == String {
        for slotId in slotIds {
            screenshotImageCache.removeValue(forKey: slotId)
            screenshotPreviewFailures.remove(slotId)
            syncCachedImage(nil, for: slotId, in: &trackSlots)
            syncCachedImage(nil, for: slotId, in: &savedTrackState)
        }
    }

    private func purgeUnreferencedScreenshotImages(keeping protectedIDs: Set<String> = []) {
        let referencedTrackIDs = Set(trackSlots.values.flatMap { slots in
            slots.compactMap { $0?.id }
        })
        let referencedSavedIDs = Set(savedTrackState.values.flatMap { slots in
            slots.compactMap { $0?.id }
        })
        let retainedIDs = referencedTrackIDs.union(referencedSavedIDs).union(protectedIDs)
        screenshotImageCache = screenshotImageCache.filter { retainedIDs.contains($0.key) }
        screenshotPreviewFailures.formIntersection(retainedIDs)
    }

    private func syncCachedImage(
        _ image: NSImage?,
        for slotId: String,
        in storage: inout [String: [TrackSlot?]]
    ) {
        for key in Array(storage.keys) {
            guard var slots = storage[key] else { continue }
            var didChange = false
            for index in slots.indices {
                guard var slot = slots[index], slot.id == slotId else { continue }
                slot.localImage = image
                slots[index] = slot
                didChange = true
            }
            if didChange {
                storage[key] = slots
            }
        }
    }

    nonisolated private static func loadScreenshotImage(from url: URL) async -> NSImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            return nil
        }
        return decodeScreenshotImage(from: data)
    }

    nonisolated private static func decodeScreenshotImage(from data: Data) -> NSImage? {
        if let image = NSImage(data: data), !image.representations.isEmpty {
            return image
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    nonisolated private static func pixelDimensions(for image: NSImage) -> (width: Int, height: Int) {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return (rep.pixelsWide, rep.pixelsHigh)
        }
        if let tiff = image.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiff) {
            return (bitmap.pixelsWide, bitmap.pixelsHigh)
        }
        return (Int(image.size.width), Int(image.size.height))
    }
}

import Foundation

extension ASCManager {
    func readinessAgentPrompt(for field: SubmissionReadiness.FieldStatus, localProjectId: String?) -> String? {
        guard let app, loadedProjectId == (localProjectId ?? "asc:\(app.bundleId)") else { return nil }
        var lines = ["Resolve only the \(field.label) field for Apple app ID \(app.id), bundle ID \(app.bundleId)."]
        if let version = selectedVersion {
            lines.append("Selected Store version: \(version.attributes.versionString) (\(version.id)), platform \(version.attributes.platform ?? "unconfirmed").")
        }
        if let build = selectedVersionBuild {
            lines.append("Attached build: \(build.attributes.version) (\(build.id)).")
        }
        if let localProjectId {
            lines.append("Blitz project ID: \(localProjectId).")
        } else {
            lines.append("This Store app has no linked local project. Obtain product evidence from a verified source or the user.")
        }
        lines.append("Read .agents/skills/blitz-release/SKILL.md. Use the local Blitz tools (Codex MCP server `blitz_macos`) or the bundled `~/.blitz/bin/asc` CLI. Verify the app ID and bundle ID before changes. This field correction does not authorize submission.")
        if field.label == "Content Rights" {
            lines.append("Read the current declaration with `~/.blitz/bin/asc apps content-rights view --app \(TerminalLauncher.shellQuote(app.id))`. Verify third-party content and its licensing against the app's evidence; ask the user if the answer is unclear. Read the field back after an authorized change.")
        }
        if let hint = field.hint { lines.append(hint) }
        return lines.joined(separator: "\n")
    }

    /// ASC returns an age rating declaration object with nil fields by default.
    /// Submitting with nil fields later causes a 409.
    var ageRatingIsConfigured: Bool {
        ageRatingDeclaration?.attributes.missingAnswers.isEmpty == true
    }

    private func whatsNewReadinessFields() -> [SubmissionReadiness.FieldStatus] {
        guard selectedVersionRequiresWhatsNew else { return [] }

        // Update versions require release notes for every loaded localization on
        // that version, not just the primary locale used elsewhere in Overview.
        if localizations.isEmpty {
            return [
                SubmissionReadiness.FieldStatus(
                    label: Self.overviewWhatsNewFieldLabel,
                    value: nil,
                    isLoading: overviewReadinessLoadingFields.contains(Self.overviewWhatsNewFieldLabel),
                    loadFailed: overviewFailedFields.contains(Self.overviewWhatsNewFieldLabel),
                    hint: "Fill What's New in Store Listing before submitting this update."
                )
            ]
        }

        let missingLocalizations = selectedVersionLocalizationsMissingWhatsNew()
        if missingLocalizations.isEmpty {
            return [
                SubmissionReadiness.FieldStatus(
                    label: Self.overviewWhatsNewFieldLabel,
                    value: "Configured for \(localizations.count) localization(s)",
                    loadFailed: overviewFailedFields.contains(Self.overviewWhatsNewFieldLabel),
                    hint: "App Store updates require What's New text for each localization on the selected version."
                )
            ]
        }

        return missingLocalizations.map { localization in
            SubmissionReadiness.FieldStatus(
                label: "\(Self.overviewWhatsNewFieldLabel) (\(localization.attributes.locale))",
                value: nil,
                isLoading: overviewReadinessLoadingFields.contains(Self.overviewWhatsNewFieldLabel),
                loadFailed: overviewFailedFields.contains(Self.overviewWhatsNewFieldLabel),
                hint: "Fill What's New for locale \(localization.attributes.locale) in Store Listing before submitting this update."
            )
        }
    }

    var submissionReadiness: SubmissionReadiness {
        submissionReadiness(for: selectedVersionBuild, checkingAttachment: true)
    }

    func submissionReadiness(for build: ASCBuild?, checkingAttachment: Bool = false) -> SubmissionReadiness {
        let localization = primaryVersionLocalization()
        let appInfoLocalization = primaryAppInfoLocalization()
        let review = reviewDetail
        let demoRequired = review?.attributes.demoAccountRequired == true
        let version = selectedVersion
        let readinessLocale = localization?.attributes.locale
        let readinessScreenshotSets = readinessLocale.map(screenshotSetsForLocale) ?? []
        let readinessScreenshots = readinessLocale.map(screenshotsForLocale) ?? [:]

        let privacyUrl: String? = app.map {
            "https://appstoreconnect.apple.com/apps/\($0.id)/distribution/privacy"
        }

        func readinessField(
            label: String,
            value: String?,
            required: Bool = true,
            unverified: Bool = false,
            actionUrl: String? = nil,
            hint: String? = nil
        ) -> SubmissionReadiness.FieldStatus {
            SubmissionReadiness.FieldStatus(
                label: label,
                value: value,
                isLoading: overviewReadinessLoadingFields.contains(label) && (value == nil || value?.isEmpty == true),
                loadFailed: overviewFailedFields.contains(label),
                unverified: unverified,
                required: required,
                actionUrl: actionUrl,
                hint: hint
            )
        }

        var fields: [SubmissionReadiness.FieldStatus] = [
            readinessField(label: "App Name", value: appInfoLocalization?.attributes.name ?? localization?.attributes.title),
            readinessField(label: "Description", value: localization?.attributes.description),
            readinessField(label: "Keywords", value: localization?.attributes.keywords),
            readinessField(label: "Support URL", value: localization?.attributes.supportUrl),
        ]

        fields.append(contentsOf: whatsNewReadinessFields())

        fields.append(contentsOf: [
            readinessField(label: "Privacy Policy URL", value: appInfoLocalization?.attributes.privacyPolicyUrl),
            readinessField(label: "Copyright", value: version?.attributes.copyright),
            readinessField(label: "Content Rights", value: app?.contentRightsDeclaration),
            readinessField(label: "Primary Category", value: appInfo?.primaryCategoryId),
            readinessField(label: "Age Rating", value: ageRatingIsConfigured ? "Configured" : nil),
            readinessField(label: "Pricing", value: monetizationStatus),
            readinessField(label: "Review Contact First Name", value: review?.attributes.contactFirstName),
            readinessField(label: "Review Contact Last Name", value: review?.attributes.contactLastName),
            readinessField(label: "Review Contact Email", value: review?.attributes.contactEmail),
            readinessField(label: "Review Contact Phone", value: review?.attributes.contactPhone),
        ])

        if demoRequired {
            fields.append(readinessField(label: "Demo Account Name", value: review?.attributes.demoAccountName))
            fields.append(readinessField(label: "Demo Account Password", value: review?.attributes.demoAccountPassword))
        }

        fields.append(readinessField(label: "App Icon", value: appIconStatus,
                                     unverified: usesRemoteAppIcon && remoteAppIconURL == nil))

        func screenshotValue(for types: Set<ScreenshotDeviceType>) -> String? {
            let count = readinessScreenshotSets.reduce(0) { total, set in
                guard let type = ScreenshotDeviceType(rawValue: set.attributes.screenshotDisplayType),
                      types.contains(type) else { return total }
                return total + (readinessScreenshots[set.id] ?? []).filter(\.isDelivered).count
            }
            return count > 0 ? "\(count) screenshot(s)" : nil
        }

        if releasePlatform == .macOS {
            fields.append(readinessField(label: "Mac Screenshots", value: screenshotValue(for: [.mac])))
        } else {
            let phone = screenshotValue(for: [.iPhone61, .iPhone65, .iPhone])
            let pad = screenshotValue(for: [.iPad])
            let families = build.flatMap { verifiedDeviceFamiliesByBuildID[$0.id] }

            // Apple doesn't expose UIDeviceFamily on build resources. A source project's
            // current settings may describe a different binary from the one uploaded.
            if families == nil && phone == nil && pad == nil {
                fields.append(readinessField(label: "Screenshots", value: nil))
            }
            func deviceScreenshotField(_ label: String, family: Int, value: String?) -> SubmissionReadiness.FieldStatus {
                let unverified = families == nil && (value == nil || overviewFailedFields.contains(label))
                return readinessField(label: label, value: value, required: families?.contains(family) == true,
                                      unverified: unverified, hint: unverified
                                          ? "App Store Connect does not report UIDeviceFamily. Check the selected build's IPA to determine which device screenshots are required."
                                          : nil)
            }
            if families?.contains(1) != false {
                fields.append(deviceScreenshotField("iPhone Screenshots", family: 1, value: phone))
                fields.append(readinessField(
                    label: "iPhone Duo Screenshots", value: screenshotValue(for: [.iPhoneDuo]),
                    required: false,
                    hint: "Starting in April 2027, Apple requires iPhone Duo screenshots for apps built with the iOS 27.1 SDK or later."
                ))
            }
            if families?.contains(2) != false {
                fields.append(deviceScreenshotField("iPad Screenshots", family: 2, value: pad))
            }
        }

        fields.append(readinessField(label: "Privacy Nutrition Labels",
                                     value: privacyPublished == true ? "Published" : nil,
                                     unverified: privacyPublished == nil,
                                     actionUrl: privacyUrl))
        // The overview depends on the attachment lookup. The picker and the
        // final check independently verify their build, which may be a different one.
        if let build, !checkingAttachment {
            fields.append(.init(label: "Build", value: build.attributes.version))
        } else {
            fields.append(readinessField(label: "Build", value: build?.attributes.version))
        }

        let productField = "In-App Purchases & Subscriptions"
        if overviewReadinessLoadingFields.contains(productField) || overviewFailedFields.contains(productField) {
            fields.append(readinessField(label: productField, value: nil))
        } else {
            let purchaseNames: [String] = inAppPurchases.filter { $0.attributes.state == "READY_TO_SUBMIT" }
                .map { $0.attributes.name ?? $0.attributes.productId ?? $0.id }
            let subscriptions = subscriptionsPerGroup.values.flatMap { $0 }
            let subscriptionNames: [String] = subscriptions.filter { $0.attributes.state == "READY_TO_SUBMIT" }
                .map { $0.attributes.name ?? $0.attributes.productId ?? $0.id }
            let candidates = purchaseNames + subscriptionNames
            if !candidates.isEmpty {
                fields.append(readinessField(
                    label: productField,
                    value: nil,
                    required: false,
                    actionUrl: app.map { "https://appstoreconnect.apple.com/apps/\($0.id)/appstore" },
                    hint: "\(candidates.count) product(s) are ready for selection (\(candidates.sorted().joined(separator: ", "))). "
                        + "Use the asc-iap-attach and blitz-release skills to select the authorized exact IAP, subscription "
                        + "and required group version IDs in release_prepare.reviewItems. The guarded workflow assembles "
                        + "and submits one shared review draft. This overview does not prove product readiness or attachment; "
                        + "release_validate checks the selected versions and first-of-type requirements. Do not include unrelated products."
                ))
            }
        }

        return SubmissionReadiness(fields: fields)
    }
}

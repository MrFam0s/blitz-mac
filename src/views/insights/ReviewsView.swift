import SwiftUI

struct ReviewsView: View {
    var appState: AppState
    @State private var editor: ASCCustomerReviewEditorTarget?

    private var asc: ASCManager { appState.ascManager }

    var body: some View {
        ASCCredentialGate(
            appState: appState,
            ascManager: asc,
            projectId: appState.activeProjectId ?? "",
            bundleId: appState.activeProject?.metadata.bundleIdentifier
        ) {
            ASCTabContent(appState: appState, asc: asc, tab: .reviews,
                          platform: appState.activeProject?.platform ?? .iOS, allowWithoutLocalProject: true) {
                CustomerReviewsContent(asc: asc) { editor = asc.customerReviewEditor(for: $0) }
            }
        }
        .task(id: asc.releaseOperationTarget()) {
            if asc.customerReviewScope != nil { await asc.ensureTabData(.reviews) }
        }
        .onChange(of: asc.customerReviewTarget) { _, current in
            if editor?.target != current { editor = nil }
        }
        .sheet(item: $editor) { selection in
            CustomerReviewReplyEditor(selection: selection, refresh: asc.refreshCustomerReviewEditor,
                                     publish: asc.publishCustomerReviewResponse)
        }
    }

    static func storeReviewsURL(appId: String, platform: ProjectPlatform) -> URL? {
        guard !appId.isEmpty, appId.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let segment = platform == .macOS ? "macos" : "ios"
        return URL(string: "https://appstoreconnect.apple.com/apps/\(appId)/distribution/activity/\(segment)/ratingsResponses")
    }
}

struct CustomerReviewsContent: View {
    let asc: ASCManager
    let onReply: (ASCCustomerReview) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                BlitzFlowLayout {
                    Text(L10n.tr("Bewertungen"))
                        .font(BlitzLayout.pageTitle)
                    ASCReleaseTargetPicker(asc: asc, tab: .reviews)
                }
                if let scope = asc.customerReviewScope,
                   let url = ReviewsView.storeReviewsURL(appId: scope.appId, platform: scope.platform) {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .accessibilityLabel(L10n.tr("Bewertungen in App Store Connect öffnen"))
                    .help(L10n.tr("Bewertungen in App Store Connect öffnen"))
                }
                ASCTabRefreshButton(asc: asc, tab: .reviews, helpText: L10n.tr("Bewertungen aktualisieren"))
            }
            .blitzToolbar()
            Divider()

            if asc.releasePlatform == nil {
                ContentUnavailableView(L10n.tr("Plattform wählen"), systemImage: "rectangle.on.rectangle",
                    description: Text(L10n.tr("Wähle die Plattform aus, deren Bewertungen du sehen möchtest.")))
            } else if asc.customerReviews.isEmpty {
                if asc.isTabLoading(.reviews) {
                    ASCTabLoadingPlaceholder(
                        title: L10n.tr("Bewertungen werden geladen"),
                        message: L10n.tr("Sternebewertungen und Rezensionen werden geladen.")
                    )
                } else {
                    ContentUnavailableView(L10n.tr("Keine Bewertungen"), systemImage: "bubble.left.and.bubble.right",
                        description: Text(L10n.tr("Für diese Plattform wurden keine Kundenbewertungen gefunden.")))
                }
            } else {
                List(asc.customerReviews) { review in
                    CustomerReviewRow(review: review) { onReply(review) }
                        .listRowInsets(EdgeInsets(top: 12, leading: BlitzLayout.pageInset, bottom: 12, trailing: BlitzLayout.pageInset))
                }
                .listStyle(.plain)
            }
        }
    }
}

struct CustomerReviewRow: View {
    let review: ASCCustomerReview
    let onReply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CustomerReviewContent(review: review)
            if let response = review.response {
                VStack(alignment: .leading, spacing: 5) {
                    BlitzFlowLayout(horizontalSpacing: 8, verticalSpacing: 4) {
                        Text(L10n.tr("Entwicklerantwort")).fontWeight(.semibold)
                        if let state = response.state {
                            Text(Self.responseStatus(state)).foregroundStyle(.secondary)
                        }
                        if let date = response.lastModifiedDate {
                            Text(ascShortDate(date)).foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                    Text(response.responseBody)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 7))
            }

            Button(action: onReply) {
                Label(review.response == nil ? L10n.tr("Antworten") : L10n.tr("Antwort bearbeiten"),
                      systemImage: review.response == nil ? "arrowshape.turn.up.left" : "pencil")
            }
            .buttonStyle(.borderless)
            .disabled(review.versionId == nil)
        }
    }

    static func responseStatus(_ state: String) -> String {
        switch state {
        case "PUBLISHED": L10n.tr("Antwort veröffentlicht")
        case "PENDING_PUBLISH": L10n.tr("Antwort wartet auf Veröffentlichung")
        default: state
        }
    }
}

private struct CustomerReviewContent: View {
    let review: ASCCustomerReview

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BlitzFlowLayout(horizontalSpacing: 9, verticalSpacing: 4) {
                HStack(spacing: 2) {
                    ForEach(1...5, id: \.self) { index in
                        Image(systemName: index <= review.attributes.rating ? "star.fill" : "star")
                            .foregroundStyle(index <= review.attributes.rating ? .yellow : .secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.tr("\(review.attributes.rating) von 5 Sternen"))

                if let nickname = review.attributes.reviewerNickname, !nickname.isEmpty {
                    Text(L10n.tr("von \(nickname)"))
                }
                if let territory = review.attributes.territory, !territory.isEmpty {
                    Text(L10n.locale.localizedString(forRegionCode: territory) ?? territory)
                }
                if let date = review.attributes.createdDate {
                    Text(ascShortDate(date))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let title = review.attributes.title, !title.isEmpty {
                Text(title)
                    .font(BlitzLayout.sectionTitle)
                    .textSelection(.enabled)
            }
            if let body = review.attributes.body, !body.isEmpty {
                Text(body)
                    .font(BlitzLayout.bodyFont)
                    .textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CustomerReviewReplyEditor: View {
    @State private var selection: ASCCustomerReviewEditorTarget
    let refresh: (ASCCustomerReviewEditorTarget) async throws -> ASCCustomerReviewEditorTarget
    let publish: (String, ASCCustomerReviewEditorTarget) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var submitting = false
    @State private var needsRefresh = false
    @State private var refreshed = false
    @State private var errorMessage: String?
    @FocusState private var editorFocused: Bool

    init(selection: ASCCustomerReviewEditorTarget,
         refresh: @escaping (ASCCustomerReviewEditorTarget) async throws -> ASCCustomerReviewEditorTarget,
         publish: @escaping (String, ASCCustomerReviewEditorTarget) async throws -> Void) {
        _selection = State(initialValue: selection)
        self.refresh = refresh
        self.publish = publish
        _draft = State(initialValue: selection.review.response?.responseBody ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.tr("Öffentliche Antwort"))
                .font(.title2.bold())
            Text(selection.appName + " · " + selection.target.scope.platform.rawValue)
                .foregroundStyle(.secondary)
            ScrollView {
                CustomerReviewContent(review: selection.review)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 112)
            .padding(10)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 7))
            if refreshed {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.tr("Aktuelle Antwort in App Store Connect")).font(.caption.bold())
                    if let response = selection.review.response {
                        ScrollView {
                            Text(response.responseBody).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 55)
                        if let state = response.state { Text(CustomerReviewRow.responseStatus(state)).font(.caption) }
                    } else {
                        Text(L10n.tr("Zu dieser Rezension liegt noch keine Antwort vor."))
                    }
                }
                .foregroundStyle(.secondary)
            }
            HStack {
                Text(L10n.tr("Deine Antwort")).font(.headline)
                Spacer()
                let count = draft.unicodeScalars.count
                Text(L10n.tr("\(count) / \(ASCCustomerReviewResponse.maxBodyLength) Zeichen"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(count > ASCCustomerReviewResponse.maxBodyLength ? Color.red : .secondary)
            }
            TextEditor(text: $draft)
                .font(BlitzLayout.bodyFont)
                .frame(minHeight: 90, idealHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                .focused($editorFocused)
                .accessibilityLabel(L10n.tr("Deine Antwort"))
                .disabled(submitting)
            if let errorMessage {
                ScrollView {
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 64)
            }

            HStack {
                Spacer()
                if submitting { ProgressView().controlSize(.small).accessibilityLabel(L10n.tr("Antwort wird gesendet")) }
                Button(L10n.tr("Abbrechen")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(submitting)
                if needsRefresh {
                    Button(L10n.tr("Aktuellen Stand laden")) {
                        guard !submitting else { return }
                        submitting = true
                        Task { @MainActor in
                            defer { submitting = false }
                            do {
                                selection = try await refresh(selection)
                                refreshed = true
                                needsRefresh = false
                                errorMessage = nil
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(submitting)
                } else {
                    publishButton
                }
            }
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 540, maxWidth: 680, minHeight: refreshed || errorMessage != nil ? 425 : 345,
               idealHeight: refreshed || errorMessage != nil ? 485 : 390, maxHeight: 620)
        .interactiveDismissDisabled(submitting)
        .onAppear { editorFocused = true }
    }

    private var publishButton: some View {
        Button(selection.review.response == nil ? L10n.tr("Antwort veröffentlichen") : L10n.tr("Antwort aktualisieren")) {
            guard !submitting else { return }
            submitting = true
            errorMessage = nil
            let text = draft
            Task { @MainActor in
                defer { submitting = false }
                do {
                    try await publish(text, selection)
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                    needsRefresh = (error as? CustomerReviewError)?.needsRefresh == true
                }
            }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(submitting || !ASCCustomerReviewResponse.isValidBody(draft) || draft == selection.review.response?.responseBody)
    }
}

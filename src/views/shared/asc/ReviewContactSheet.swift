import SwiftUI

@MainActor
struct ReviewContactButton: View {
    let asc: ASCManager
    let version: ASCAppStoreVersion
    let submissionID: String?
    @State private var presentation: Presentation?

    private struct Presentation: Identifiable {
        let id = UUID()
        let contact: AppReviewContact
    }

    var body: some View {
        Button {
            guard let app = asc.app, let credentials = asc.credentials, let platform = version.attributes.platform,
                  let account = DashboardSummaryStore.accountKey(for: credentials) else { return }
            let captured = ASCTabReadTarget(asc)
            let target = AppReviewTarget(accountKey: account, appId: app.id, bundleId: app.bundleId,
                platform: platform, versionId: version.id, expectedSubmissionId: submissionID)
            presentation = Presentation(contact: AppReviewContact(target: target,
                api: AppStoreConnectService(credentials: credentials), messenger: ASCDaemonClient(credentials: credentials)) {
                try await MainActor.run {
                    guard captured.matches(asc), asc.selectedVersion?.id == target.versionId,
                          asc.app?.bundleId == target.bundleId else { throw ReviewContactError.changed }
                }
            })
        } label: {
            Label(L10n.tr("Apple kontaktieren"), systemImage: "envelope")
        }
        .disabled(asc.credentials == nil || asc.app == nil || version.attributes.platform == nil)
        .sheet(item: $presentation) { sheet in
            ReviewContactSheet(contact: sheet.contact, signIn: {
                asc.openWebAuth(requireDeveloperPortal: true, presenterID: sheet.id)
            }, didReply: {
                Task { await asc.fetchRejectionFeedback(force: true) }
            })
            .appleIDLoginSheet(for: asc, presenterID: sheet.id)
            .onDisappear { asc.dismissWebAuth(in: sheet.id) }
        }
    }
}

extension ReviewDelivery.State {
    var label: String {
        switch self {
        case .confirmed: L10n.tr("Gesendet und im Verlauf bei Apple bestätigt.")
        case .sent: L10n.tr("Gesendet. Die Bestätigung im Verlauf steht aus. Bitte nicht erneut senden.")
        case .unknown: L10n.tr("Versand ungeklärt. Prüfe den Verlauf in App Store Connect. Bitte nicht erneut senden.")
        case .notSent: L10n.tr("Nicht gesendet. Prüfe, ob in App Store Connect ein Entwurf vorliegt.")
        case .blocked: L10n.tr("Nicht gesendet. Lade die Unterhaltung erneut.")
        }
    }
}

@MainActor
struct ReviewContactSheet: View {
    let contact: AppReviewContact
    let signIn: () -> Void
    let didReply: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var info: AppReviewInfo?
    @State private var inbox: ReviewInbox?
    @State private var topic: ReviewTopic = .status
    @State private var selectedID = ""
    @State private var busy = false
    @State private var error: String?
    @State private var needsLogin = false
    @State private var notice: String?
    @State private var result: ReviewDelivery?
    @State private var confirming = false
    @State private var form: ReviewSupportSession?
    @State private var loginAfterPreview = false
    @State private var drafts: [String: String] = [:]
    @State private var urgency = ""
    @State private var previousDraft: String?
    @State private var generatedReason: String?

    private var thread: AppReviewConversation? { inbox?.threads.first(where: { $0.id == selectedID }) }
    private var key: String { topic.rawValue + "/" + selectedID }
    private var text: String { drafts[key] ?? "" }
    private var ready: Bool {
        ReviewReply.valid(text) && (topic != .expedite || generatedReason == urgency)
    }
    private var canReply: Bool {
        topic == .clarification && thread?.canReply == true && result == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.tr("Apple kontaktieren")).font(.title2.bold())
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let info {
                        reference(info)
                        if info.needsClarification {
                            conversations
                        } else {
                            Picker(L10n.tr("Anliegen"), selection: $topic) {
                                Text(ReviewTopic.status.title).tag(ReviewTopic.status)
                                Text(ReviewTopic.expedite.title).tag(ReviewTopic.expedite)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                        if topic == .expedite {
                            Text(L10n.tr("Nur bei echter Dringlichkeit. Nenne zum Beispiel einen kritischen Fehler oder einen konkreten Termin."))
                                .font(.callout).foregroundStyle(.secondary)
                            TextField(L10n.tr("Grund und Auswirkungen"), text: $urgency, axis: .vertical)
                                .lineLimit(2...4).textFieldStyle(.roundedBorder)
                            if generatedReason != urgency {
                                Button(L10n.tr("Entwurf mit Begründung erstellen")) {
                                    run { try await generate(info) }
                                }.disabled(urgency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        if topic != .expedite || generatedReason == urgency {
                            editor
                        }
                    }
                    if let error, info == nil {
                        Text(error).fixedSize(horizontal: false, vertical: true)
                        Button(L10n.tr("Erneut versuchen")) { run { try await load() } }
                    }
                }
                .disabled(busy)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            if let error, info != nil {
                HStack {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                    if needsLogin { Button(L10n.tr("Erneut anmelden"), action: signIn) }
                }
                .font(.callout).padding(.horizontal, 18).padding(.top, 12).disabled(busy)
            } else if let notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.top, 12)
            } else if let state = result?.outcome ?? thread?.lastAttempt?.outcome, result != nil || !canReply {
                Label(state.label, systemImage: state == .confirmed ? "checkmark.circle" : "info.circle")
                    .font(.callout).foregroundStyle(state == .confirmed ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.top, 12)
            }
            HStack {
                Button(L10n.tr("Schließen")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let info {
                    Button(L10n.tr("Anfrage prüfen …")) { run { try await openForm(info) } }
                        .buttonStyle(.bordered)
                        .disabled(!ready || result != nil)
                    if canReply {
                        Button(L10n.tr("Apple antworten …")) { confirming = true }
                            .buttonStyle(.borderedProminent).disabled(!ready)
                    }
                }
            }.padding(18).disabled(busy)
        }
        .frame(width: 570, height: 585)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(busy)
        .task {
            busy = true
            defer { busy = false }
            do { try await load() } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $form, onDismiss: {
            // Keep the editor and its drafts alive. Always open a new preview
            // after login so the account and submission are checked again.
            guard loginAfterPreview else { return }
            loginAfterPreview = false
            signIn()
        }) { session in
            ReviewSupportForm(session: session, close: { form = nil }, signIn: {
                loginAfterPreview = true
                form = nil
            })
            .task { await session.load() }
            .onDisappear {
                session.close()
                if session.phase == .confirmed || session.phase == .unknown {
                    notice = session.phase == .confirmed
                        ? L10n.tr("Apple hat den Eingang der Anfrage bestätigt.")
                        : L10n.tr("Versand ungeklärt. Prüfe Apples Bestätigungs-E-Mail. Bitte nicht erneut senden.")
                }
            }
        }
        .onChange(of: topic) { _, _ in resetNotices() }
        .onChange(of: selectedID) { _, _ in
            resetNotices()
            if let info, drafts[key] == nil { run { try await generate(info) } }
        }
        .alert(L10n.tr("Antwort an Apple senden?"), isPresented: $confirming) {
            Button(L10n.tr("Abbrechen"), role: .cancel) {}
            Button(L10n.tr("Antwort senden")) { run { try await send() } }
        } message: {
            Text(L10n.tr("Die Nachricht wird an die ausgewählte Unterhaltung gesendet. Die App wird dadurch nicht erneut eingereicht."))
        }
    }

    private func reference(_ item: AppReviewInfo) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: "\(item.appName) · \(item.platform == "IOS" ? "iOS" : "macOS") \(item.version) (\(item.build))")
                .font(.headline)
            Text(L10n.tr("Eingereicht am \(ascShortDate(item.submittedDate)) · \(item.submissionId)"))
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private var conversations: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ReviewTopic.clarification.title).font(.headline)
                Spacer()
                Button(L10n.tr("Nachrichten aktualisieren")) { run { try await load() } }
                    .controlSize(.small)
            }
            if let inbox, !inbox.threads.isEmpty {
                if inbox.threads.count > 1 {
                    Picker(L10n.tr("Unterhaltung"), selection: $selectedID) {
                        Text(L10n.tr("Unterhaltung auswählen")).tag("")
                        ForEach(inbox.threads) { row in
                            Text(verbatim: row.id).tag(row.id)
                        }
                    }
                }
                if let thread {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(thread.messages.reversed()) { message in
                                VStack(alignment: .leading, spacing: 3) {
                                    let sender = message.sender == "apple" ? "Apple" : message.sender == "developer" ? L10n.tr("Du") : "—"
                                    Text(verbatim: "\(sender) · \(ascShortDate(message.date))").font(.caption.bold())
                                    Text(verbatim: message.text).font(.callout).textSelection(.enabled)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(10)
                    }.frame(height: 100).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    if thread.hasDraft {
                        Text(L10n.tr("Bei Apple liegt bereits ein Entwurf vor. Blitz überschreibt ihn nicht.")).font(.callout)
                    } else if !thread.canReply && thread.lastAttempt == nil {
                        Text(L10n.tr("Diese Unterhaltung lässt keine direkte Antwort zu.")).font(.callout)
                    }
                }
            } else if inbox != nil {
                Text(L10n.tr("Keine eindeutig zugeordnete Unterhaltung. Nutze das Kontaktformular.")).font(.callout)
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L10n.tr("Entwurf")).font(.headline)
                Spacer()
                if let previousDraft {
                    Button(L10n.tr("Original wiederherstellen")) {
                        drafts[key] = previousDraft
                        self.previousDraft = nil
                        notice = nil
                    }.controlSize(.small)
                } else if AppReviewDraft.canImprove {
                    Button(L10n.tr("Mit KI überarbeiten")) {
                        run {
                            guard let info, let improved = await AppReviewDraft.improveDraft(text, info: info, german: L10n.language == "de") else {
                                notice = L10n.tr("KI nicht verfügbar. Dein Entwurf bleibt erhalten.")
                                return
                            }
                            previousDraft = text
                            drafts[key] = improved
                            notice = L10n.tr("Lokal überarbeitet. Prüfe Fakten und Kennungen vor dem Senden.")
                        }
                    }.controlSize(.small).disabled(!ready)
                }
                Text(verbatim: "\(text.unicodeScalars.count)/4000").font(.caption).monospacedDigit()
                    .foregroundStyle(text.unicodeScalars.count > 4000 ? Color.red : Color.secondary)
            }
            TextEditor(text: Binding(get: { text }, set: { drafts[key] = $0; notice = nil }))
                .font(.body).scrollContentBackground(.hidden).padding(7)
                .frame(height: topic == .status ? 222 : 166)
                .background(.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.secondary.opacity(0.3)))
                .accessibilityLabel(L10n.tr("Entwurf"))
            Text(canReply
                 ? L10n.tr("Die Antwort geht direkt an Apple. Für eine separate Anfrage nutze das Formular.")
                 : L10n.tr("Blitz füllt das Apple-Formular aus. Du prüfst den Text und entscheidest über den Versand."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.disabled(result != nil)
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        notice = nil
        Task {
            defer { busy = false }
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }

    private func resetNotices() {
        previousDraft = nil
        result = nil
        notice = nil
    }

    private func load() async throws {
        let fresh = try await contact.current()
        guard info == nil || info == fresh else { throw ReviewContactError.changed }
        info = fresh
        needsLogin = false
        if fresh.needsClarification {
            topic = .clarification
            inbox = nil
            do {
                let read = try await contact.read(fresh)
                inbox = read
                if !read.threads.contains(where: { $0.id == selectedID }) {
                    selectedID = read.threads.count == 1 ? read.threads[0].id : ""
                }
                result = nil
            } catch {
                needsLogin = true
                self.error = error.localizedDescription
            }
        }
        if drafts[key] == nil { try await generate(fresh) }
    }

    private func generate(_ info: AppReviewInfo) async throws {
        let draft = try await AppReviewDraft.prepare(info, topic: topic, details: topic == .expedite ? urgency : "",
                                                      language: L10n.language, useAI: false)
        drafts[key] = draft.draft
        previousDraft = nil
        if topic == .expedite { generatedReason = urgency }
    }

    private func openForm(_ info: AppReviewInfo) async throws {
        guard ready, try await contact.current() == info else { throw ReviewContactError.changed }
        let request = try ReviewSupportRequest(info, account: contact.target.accountKey, topic: topic, body: text)
        form = ReviewSupportSession(request: request, contact: contact)
    }

    private func send() async throws {
        guard let info, let inbox, let thread, canReply, ready else { throw ReviewContactError.stale }
        let reply = ReviewReply(providerId: inbox.providerId, threadId: thread.id, revision: thread.revision, responseBody: text)
        let receipt = try await contact.send(reply, expecting: info)
        result = receipt
        if receipt.verified { didReply() }
    }
}

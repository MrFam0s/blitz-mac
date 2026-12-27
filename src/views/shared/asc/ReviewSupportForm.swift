import SwiftUI
import WebKit

@MainActor
final class ReviewSupportSession: NSObject, ObservableObject, Identifiable, NSWindowDelegate {
    enum Phase: String {
        case loading, needsLogin, blocked, ready, sending, unknown, confirmed, previous
        var busy: Bool { self == .sending || self == .loading }
    }
    let id = UUID()
    let request: ReviewSupportRequest
    let contact: AppReviewContact
    private let ledger: ReviewSupportLedger
    private let identity: @MainActor () throws -> ReviewSupportIdentity
    private let provider: @MainActor (AppReviewInfo) async throws -> String
    @Published private(set) var phase: Phase = .loading
    @Published private(set) var note: String?
    @Published private(set) var page: ReviewSupportPage?
    @Published private(set) var receipt: ReviewSupportReceipt?
    @Published private(set) var portalLogin: ReviewPortalLogin?
    private var closed = false
    private static var windows: [UUID: NSWindow] = [:]
    private var window: NSWindow? { Self.windows[id] }

    init(request: ReviewSupportRequest, contact: AppReviewContact, ledger: ReviewSupportLedger = .shared,
         provider: @escaping @MainActor (AppReviewInfo) async throws -> String = { try await ReviewSupportIdentity.verifiedProvider($0) },
         identity: @escaping @MainActor () throws -> ReviewSupportIdentity = { try ReviewSupportIdentity.current() }) {
        self.request = request
        self.contact = contact
        self.ledger = ledger
        self.identity = identity
        self.provider = provider
    }

    /// Keep a CLI/MCP preview visible and scoped to one immutable request. A
    /// close, changed account, or relaunch invalidates the ephemeral form ID.
    func present(signIn: @escaping @MainActor () -> Void) async throws -> [String: Any] {
        // A CLI client repeats open after portal sign-in. Keep the same
        // challenge or checked preview and never start a parallel login.
        if let current = Self.windows.values.compactMap({ $0.delegate as? ReviewSupportSession }).first(where: {
            !$0.closed && $0.contact.target == contact.target && $0.request.matches(request)
        }) {
            current.window?.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return try await current.recheckedOpenResult()
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: ReviewSupportForm(
            session: self, close: { [weak self] in self?.window?.close() },
            signIn: { [weak self] in self?.window?.close(); signIn() })))
        w.title = request.topic.title
        w.isReleasedWhenClosed = false
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.delegate = self
        Self.windows[id] = w
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
        await load()
        guard !closed else { throw ReviewContactError.changed }
        return openResult()
    }

    func recheckedOpenResult() async throws -> [String: Any] {
        guard !closed else { throw ReviewContactError.changed }
        guard phase == .ready else { return openResult() }
        guard let page, try identity() == page.identity else { throw ReviewContactError.changed }
        try await contact.verifySupportRequest(request, identity: page.identity, provider: provider)
        guard await page.matches(), !closed, phase == .ready, self.page === page,
              try identity() == page.identity else { throw ReviewContactError.changed }
        let previous = try ledger.receipt(for: request.deliveryKey)
        if previous.outcome != .notSent { show(previous, previous: true) }
        return openResult()
    }

    func openResult() -> [String: Any] {
        var result: [String: Any] = ["outcome": phase.rawValue, "ready": phase == .ready,
            "submissionId": request.submission.submissionId, "topic": request.topic.rawValue,
            "nextAction": phase == .ready ? "approve_exact_text_before_send" :
                (phase == .needsLogin ? "sign_in_and_open_again" : "inspect_form_or_receipt_do_not_send")]
        if portalLogin != nil { result["nextAction"] = "complete_contact_sign_in_then_reopen" }
        if phase == .ready { result["formId"] = id.uuidString }
        if phase == .blocked, let issue = page?.issue { result["formIssue"] = issue.rawValue }
        if phase == .previous { result["lastAttempt"] = receipt?.outcome.rawValue }
        return result
    }

    static func send(id: UUID, request: ReviewSupportRequest, contact: AppReviewContact) async throws -> ReviewSupportReceipt {
        guard let session = windows[id]?.delegate as? ReviewSupportSession,
              session.contact.target == contact.target, session.request.matches(request) else { throw ReviewContactError.changed }
        return try await session.send()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { phase != .sending }
    func windowWillClose(_ notification: Notification) { close() }
    func close() {
        closed = true
        portalLogin?.close()
        portalLogin = nil
        page?.close()
        Self.windows[id] = nil
    }

    private func show(_ result: ReviewSupportReceipt, previous: Bool = false) {
        receipt = result
        if previous {
            phase = .previous
            page?.close()
            page = nil
            return
        }
        switch result.outcome {
        case .unknown: phase = .unknown
        case .confirmed: phase = .confirmed
        case .notSent: phase = .blocked
        }
    }

    func load(preview: ReviewSupportPage? = nil, returningFrom accountBeforeLogin: ReviewSupportIdentity? = nil) async {
        guard !closed, phase == .loading, page == nil else { return }
        do {
            let previous = try ledger.receipt(for: request.deliveryKey)
            guard previous.outcome == .notSent else { show(previous, previous: true); return }
            guard let account = try? identity() else { phase = .needsLogin; return }
            guard accountBeforeLogin == nil || accountBeforeLogin == account else { throw ReviewContactError.changed }
            if accountBeforeLogin != nil {
                // A human may spend minutes in Apple's sign-in. Recheck the
                // live submission, including the build, before filling anything.
                try await contact.verifySupportRequest(request, identity: account, provider: provider)
            } else {
                try await contact.validate()
                guard try await provider(request.submission) == account.provider else { throw ReviewContactError.changed }
                try await contact.validate()
            }
            guard !closed, try identity() == account else { throw ReviewContactError.changed }
            let web = preview ?? ReviewSupportPage(request: request, identity: account)
            guard web.request.matches(request), web.identity == account else { throw ReviewContactError.changed }
            page = web
            let result = try await (preview == nil ? web.load() : web.fill())
            guard !closed, try identity() == account else { throw ReviewContactError.changed }
            switch result {
            case .ready: phase = .ready
            case .login:
                guard accountBeforeLogin == nil else { return portalFailed() }
                web.close()
                portalLogin = ReviewPortalLogin(topic: request.topic, store: web.browser.configuration.websiteDataStore) {
                    [weak self] login, returned in
                    Task { @MainActor in await self?.finishPortalLogin(login, returned: returned) }
                }
                note = L10n.tr("Melde dich für das Kontaktformular bei Apple an. Blitz prüft danach deinen Entwurf erneut.")
                phase = .needsLogin
            case .account:
                note = L10n.tr("Das Apple-Konto oder Team im Formular stimmt nicht eindeutig mit der App überein. Prüfe deine Anmeldung.")
                phase = .needsLogin
            default:
                note = web.issue?.explanation
                phase = .blocked
            }
        } catch {
            phase = (error as? ReviewContactError) == .unavailable ? .needsLogin : .blocked
            note = error.localizedDescription
        }
    }

    private func portalFailed() {
        page?.close()
        page = nil
        phase = .blocked
        note = L10n.tr("Apple hat das Kontaktformular nicht freigegeben. Dein Entwurf bleibt erhalten. Es wurde nichts gesendet.")
    }

    func finishPortalLogin(_ login: ReviewPortalLogin, returned: Bool, preview: ReviewSupportPage? = nil) async {
        guard !closed, phase == .needsLogin, portalLogin === login, let account = page?.identity else { return }
        login.close()
        portalLogin = nil
        guard returned else { return portalFailed() }
        page = nil
        note = nil
        phase = .loading
        await load(preview: preview, returningFrom: account)
    }

    @discardableResult
    func send() async throws -> ReviewSupportReceipt {
        guard !closed, phase == .ready, let page else { throw ReviewContactError.changed }
        phase = .sending
        do {
            try await contact.verifySupportRequest(request, identity: page.identity, provider: provider)
            guard !closed, await page.matches(), try identity() == page.identity else { throw ReviewContactError.changed }
            try await contact.validate()
            let result = try await ledger.dispatch(for: request.deliveryKey) {
                guard !self.closed, (try? self.identity()) == page.identity else { return .init(outcome: .notSent) }
                return await page.send()
            }
            show(result)
            return result
        } catch {
            if let previous = try? ledger.receipt(for: request.deliveryKey), previous.outcome != .notSent {
                show(previous, previous: true)
            } else {
                phase = (error as? ReviewContactError) == .unavailable ? .needsLogin : .blocked
                note = error.localizedDescription
            }
            throw error
        }
    }

    func openSafari() async {
        guard !closed, [.blocked, .needsLogin, .ready].contains(phase) else { return }
        do {
            guard let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari"),
                  try await contact.current() == request.submission, !closed,
                  [.blocked, .needsLogin, .ready].contains(phase),
                  try ledger.receipt(for: request.deliveryKey).outcome == .notSent else {
                throw ReviewContactError.changed
            }
            // Invalidate this preview before handing off to a manual browser.
            portalLogin?.close()
            portalLogin = nil
            phase = .blocked
            page?.close()
            page = nil
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setString(request.body, forType: .string) else { throw CocoaError(.fileWriteUnknown) }
            _ = try await NSWorkspace.shared.open([request.topic.contactURL], withApplicationAt: safari,
                                                  configuration: NSWorkspace.OpenConfiguration())
            note = L10n.tr("Text kopiert. Schließe die Anfrage in Safari ab. Blitz kann den Versand dort nicht prüfen.")
        } catch {
            note = error.localizedDescription
        }
    }
}

/// Display Apple's actual form as a read-only preview. Keeping its controls
/// out of the key loop also prevents Return from bypassing the receipt guard.
private struct ReviewSupportBrowser: NSViewRepresentable {
    let page: ReviewSupportPage
    func makeNSView(context: Context) -> WKWebView { page.browser }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

private struct ReviewPortalBrowser: NSViewRepresentable {
    let login: ReviewPortalLogin
    func makeNSView(context: Context) -> WKWebView { login.browser }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

@MainActor
struct ReviewSupportForm: View {
    @ObservedObject var session: ReviewSupportSession
    let close: () -> Void
    let signIn: () -> Void
    @State private var confirm = false
    @State private var showForm = false
    private var displayingPage: Bool { session.page != nil && (showForm || phase == .unknown || phase == .confirmed) }
    private var phase: ReviewSupportSession.Phase { session.phase }
    private var info: AppReviewInfo { session.request.submission }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.request.topic.title).font(.title2.bold())
                    Text(verbatim: "\(info.appName) · \(info.platform == "IOS" ? "iOS" : "macOS") \(info.version) (\(info.build))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if phase.busy { ProgressView().controlSize(.small) }
                if session.page != nil && [.blocked, .ready].contains(phase) {
                    Button(showForm ? L10n.tr("Nachricht anzeigen") : L10n.tr("Apple-Formular anzeigen")) {
                        showForm.toggle()
                    }.controlSize(.small)
                }
            }.padding(18)
            Divider()
            ZStack {
                if let login = session.portalLogin {
                    ReviewPortalBrowser(login: login)
                        .onAppear { login.start() }
                        .accessibilityLabel(L10n.tr("Anmeldung für das Kontaktformular"))
                } else if let page = session.page {
                    // Keep WebKit mounted while the opaque draft covers the form.
                    ReviewSupportBrowser(page: page)
                        .id(ObjectIdentifier(page))
                        .allowsHitTesting(displayingPage).accessibilityHidden(!displayingPage)
                }
                if session.portalLogin == nil && !displayingPage {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(verbatim: "App ID \(info.appId) · \(info.bundleId)").font(.callout).foregroundStyle(.secondary)
                            Text(verbatim: session.request.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    }.background(.background)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: phase == .confirmed ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(phase == .confirmed ? Color.green : Color.secondary)
                    Text(session.note ?? message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }.font(.callout)
                HStack {
                    Button(L10n.tr("Schließen"), action: close).keyboardShortcut(.cancelAction).disabled(phase == .sending)
                    Spacer()
                    if [.needsLogin, .blocked, .ready].contains(phase) {
                        Button(L10n.tr("Kopieren und in Safari öffnen")) { Task { await session.openSafari() } }
                    }
                    if phase == .needsLogin && session.portalLogin == nil {
                        Button(L10n.tr("Erneut anmelden"), action: signIn).buttonStyle(.borderedProminent)
                    } else if phase == .ready {
                        Button(L10n.tr("Anfrage senden …")) { confirm = true }.buttonStyle(.borderedProminent)
                    }
                }
            }.padding(18)
        }
        .frame(width: 620, height: session.portalLogin == nil ? 565 : 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(phase == .sending)
        .alert(L10n.tr("Anfrage an Apple senden?"), isPresented: $confirm) {
            Button(L10n.tr("Abbrechen"), role: .cancel) {}
            Button(L10n.tr("Anfrage senden")) { Task { try? await session.send() } }
        } message: {
            Text(L10n.tr("Der angezeigte Text eröffnet eine neue Supportanfrage. Die App wird dadurch nicht erneut eingereicht."))
        }
    }

    private var message: String {
        switch phase {
        case .loading: L10n.tr("Apple-Formular wird geladen und ausgefüllt …")
        case .ready: L10n.tr("Formular ausgefüllt und geprüft. Die Anfrage ist noch nicht gesendet.")
        case .needsLogin: L10n.tr("Bitte bestätige das passende Apple-Konto in Blitz und öffne das Formular erneut.")
        case .sending: L10n.tr("Versand läuft. Blitz wartet auf Apples Bestätigung …")
        case .confirmed:
            if let number = session.receipt?.caseId { L10n.tr("Apple hat den Eingang bestätigt. Fallnummer \(number)") }
            else { L10n.tr("Apple hat den Eingang der Anfrage bestätigt.") }
        case .previous:
            if session.receipt?.verified == true {
                L10n.tr("Apple hat eine frühere Anfrage zu diesem Thema bestätigt. Dieser Entwurf wurde nicht gesendet.")
            } else {
                L10n.tr("Der Versand einer früheren Anfrage ist ungeklärt. Prüfe Apples Bestätigungs-E-Mail. Dieser Entwurf wurde nicht gesendet.")
            }
        case .unknown: L10n.tr("Versand ungeklärt. Prüfe Apples Bestätigungs-E-Mail. Bitte nicht erneut senden.")
        case .blocked: L10n.tr("Blitz konnte das Apple-Formular nicht eindeutig prüfen. Es wurde nichts gesendet.")
        }
    }
}

import WebKit

/// All forms use the login sheet's scoped website store. Scripts only run in
/// the main frame of the chosen Apple contact page, never on a sign-in page.
@MainActor
final class ReviewSupportPage: NSObject, WKNavigationDelegate {
    enum Result: String { case loading, ready, blocked, login, account, clicked, confirmed, unknown }
    // Only fixed codes leave the page. Never forward field values or exception text.
    enum Issue: String {
        case page, script, topic, account, appName, appId, platform, message, subject
        case ambiguous, button, destination, extraField, changed, validation, receipt

        var explanation: String {
            switch self {
            case .page, .script: L10n.tr("Blitz konnte die Formularseite nicht vollständig lesen. Es wurde nichts gesendet.")
            case .topic: L10n.tr("Blitz konnte das Thema der Supportanfrage nicht bestätigen. Es wurde nichts gesendet.")
            case .account: L10n.tr("Blitz konnte das Konto im Apple-Formular nicht bestätigen. Es wurde nichts gesendet.")
            case .appName: L10n.tr("Blitz konnte den App-Namen im Formular nicht bestätigen. Es wurde nichts gesendet.")
            case .appId: L10n.tr("Blitz konnte die numerische App-ID im Formular nicht bestätigen. Es wurde nichts gesendet.")
            case .platform: L10n.tr("Blitz konnte die Plattform im Formular nicht bestätigen. Es wurde nichts gesendet.")
            case .message, .subject: L10n.tr("Blitz konnte den Nachrichtentext oder Betreff nicht bestätigen. Es wurde nichts gesendet.")
            case .button, .destination: L10n.tr("Blitz konnte das Ziel der Sendetaste nicht bestätigen. Es wurde nichts gesendet.")
            case .ambiguous, .extraField: L10n.tr("Blitz konnte die Formularfelder nicht eindeutig zuordnen. Es wurde nichts gesendet.")
            case .changed, .validation: L10n.tr("Apple hat die Formularwerte geändert oder noch nicht akzeptiert. Es wurde nichts gesendet.")
            case .receipt: L10n.tr("Das Formular zeigt bereits eine Bestätigung. Blitz hat keine neue Anfrage gesendet.")
            }
        }
    }
    private(set) var issue: Issue?
    struct Observation {
        let state: Result
        var caseId: String?
    }
    private static let script = Bundle.appResources.url(forResource: "ReviewSupportForm", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    let browser: WKWebView
    let request: ReviewSupportRequest
    let identity: ReviewSupportIdentity
    private var failed = false
    private var login = false
    private var clicked = false
    private var closed = false

    init(request: ReviewSupportRequest, identity: ReviewSupportIdentity, testingStore: WKWebsiteDataStore? = nil) {
        self.request = request
        self.identity = identity
        let config = WKWebViewConfiguration()
        config.websiteDataStore = testingStore ?? ASCWebLoginStoreIdentity.websiteStore()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        // The native message preview covers this view while Apple's form loads.
        config.preferences.inactiveSchedulingPolicy = .none
        // Allow scrolling Apple's preview, but never a second interactive
        // submit path (including keyboard activation) outside Blitz's guard.
        config.userContentController.addUserScript(WKUserScript(source: """
            for (const type of ["click", "keydown", "beforeinput", "drop", "paste", "contextmenu"]) {
                window.addEventListener(type, event => {
                    if (event.isTrusted) {
                        event.preventDefault();
                        event.stopImmediatePropagation();
                    }
                }, true);
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        browser = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 640), configuration: config)
        super.init()
        browser.navigationDelegate = self
    }

    func close() {
        closed = true
        browser.stopLoading()
    }

    static func allowed(_ url: URL, topic: ReviewTopic, afterClick: Bool) -> Bool {
        guard url.scheme == "https", url.host == "developer.apple.com", url.user == nil,
              url.password == nil, url.port == nil else { return false }
        if url == topic.contactURL { return true }
        let path = url.standardized.path
        guard afterClick, path.hasPrefix("/contact/") else { return false }
        let base = topic.contactURL.deletingLastPathComponent().path
        let sameTopic = path.hasPrefix(base + "/") && base != "/contact"
        return sameTopic || ["success", "confirmation", "thanks", "thank-you"].contains(url.lastPathComponent)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !closed, let url = action.request.url, let frame = action.targetFrame else {
            decisionHandler(.cancel)
            return
        }
        // Background sign-in frames do not establish that the contact page
        // needs a login. Block subframes and check the visible main form.
        guard frame.isMainFrame else { decisionHandler(.cancel); return }
        let host = url.host ?? ""
        if url.scheme == "https" && (host == "apple.com" || host.hasSuffix(".apple.com")) &&
            (host == "idmsa.apple.com" || host == "account.apple.com" || url.path.contains("/login") ||
             url.path.contains("/signin") || url.path.contains("/authenticate")) {
            login = true
            decisionHandler(.cancel)
            return
        }
        guard Self.allowed(url, topic: request.topic, afterClick: clicked),
              clicked || action.request.httpMethod == "GET" else {
            failed = true
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed = true
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed = true }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true }

    /// The script is synchronous. WebKit's IPC can still stall, so bound the
    /// callback too. A missing callback after dispatch never means "not sent".
    private func evaluate(_ action: String) async -> Observation {
        issue = .page
        guard !closed, let url = browser.url, let script = Self.script,
              Self.allowed(url, topic: request.topic, afterClick: action == "receipt") else {
            return .init(state: .blocked)
        }
        issue = .script
        let info = request.submission
        let data = ["url": request.topic.contactURL.absoluteString, "topic": request.topic.rawValue,
                    "email": identity.email, "team": identity.team ?? "", "name": info.appName,
                    "appId": info.appId, "platform": info.platform == "IOS" ? "iOS" : "macOS",
                    "subject": "\(request.topic.title) · \(info.appName) \(info.version)", "body": request.body]
        return await withCheckedContinuation { continuation in
            var pending = true
            let timeout = Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                guard pending else { return }
                pending = false
                continuation.resume(returning: Observation(state: .unknown))
            }
            browser.callAsyncJavaScript(script, arguments: ["action": action, "request": data],
                                        in: nil, in: .defaultClient) { result in
                guard pending else { return }
                pending = false
                timeout.cancel()
                guard let object = try? result.get() as? [String: String], let raw = object["state"],
                      let state = Result(rawValue: raw) else {
                    continuation.resume(returning: Observation(state: .unknown))
                    return
                }
                self.issue = object["issue"].flatMap(Issue.init(rawValue:))
                continuation.resume(returning: Observation(state: state, caseId: object["caseId"]))
            }
        }
    }

    func load() async throws -> Result {
        guard !closed, !clicked else { return .blocked }
        failed = false
        login = false
        browser.load(URLRequest(url: request.topic.contactURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
        return try await fill()
    }

    func fill(timeout: Duration = .seconds(30)) async throws -> Result {
        let deadline = ContinuousClock.now + timeout
        while !closed && !clicked && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if login { return .login }
            if failed { issue = .page; return .blocked }
            if !browser.isLoading, browser.url != nil {
                let observation = await evaluate("fill")
                switch observation.state {
                case .ready:
                    // Give reactive controls time to validate or replace values.
                    try await Task.sleep(for: .milliseconds(300))
                    if await matches() { return .ready }
                case .loading: break
                default: return observation.state
                }
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        if issue == nil { issue = .page }
        return .blocked
    }

    func matches() async -> Bool {
        guard !closed, !clicked, !login, !failed, !browser.isLoading else { return false }
        return await evaluate("check").state == .ready
    }

    func send(timeout: Duration = .seconds(30)) async -> ReviewSupportReceipt {
        guard !clicked, !closed, !login, !failed, !browser.isLoading, !Task.isCancelled else {
            return .init(outcome: .notSent)
        }
        clicked = true
        // Check all fields again and click in the same JavaScript turn.
        let result = await evaluate("send")
        if [.blocked, .login, .account, .loading].contains(result.state) { return .init(outcome: .notSent) }
        let deadline = ContinuousClock.now + timeout
        while !closed && !Task.isCancelled && ContinuousClock.now < deadline {
            if !browser.isLoading {
                let evidence = await evaluate("receipt")
                if evidence.state == .confirmed {
                    return .init(outcome: .confirmed, caseId: evidence.caseId)
                }
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return .init(outcome: .unknown)
    }
}

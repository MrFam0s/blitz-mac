import WebKit

/// The CLI can have a valid Developer Portal session while WebKit still
/// needs to follow Apple's own sign-in redirect for the contact service.
/// This view receives no message, injected scripts or sign-in credentials
/// from Blitz. It may show Apple's identity pages, never an editable form.
@MainActor
final class ReviewPortalLogin: NSObject, WKNavigationDelegate {
    enum Route { case signIn, contact, denied }

    let browser: WKWebView
    private let topic: ReviewTopic
    private var completion: (@MainActor (ReviewPortalLogin, Bool) -> Void)?
    private var started = false
    private var deadline: Task<Void, Never>?

    init(topic: ReviewTopic, store: WKWebsiteDataStore,
         completion: @escaping @MainActor (ReviewPortalLogin, Bool) -> Void) {
        self.topic = topic
        self.completion = completion
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        browser = WKWebView(frame: CGRect(x: 0, y: 0, width: 620, height: 515), configuration: config)
        super.init()
        browser.navigationDelegate = self
    }

    func start() {
        guard !started, completion != nil else { return }
        started = true
        // Restart at the fixed public URL. Never replay a redirect URL,
        // which may contain a short-lived sign-in challenge.
        armDeadline()
        browser.load(URLRequest(url: topic.contactURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func close() {
        completion = nil
        deadline?.cancel()
        browser.navigationDelegate = nil
        browser.stopLoading()
    }

    private func armDeadline() {
        deadline?.cancel()
        deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            self?.finish(false)
        }
    }

    private func finish(_ returned: Bool) {
        guard let handler = completion else { return }
        close()
        handler(self, returned)
    }

    static func route(_ url: URL?, topic: ReviewTopic) -> Route {
        guard let url, url.scheme == "https", url.port == nil,
              url.user == nil, url.password == nil, let host = url.host else { return .denied }
        if url == topic.contactURL { return .contact }
        if ["idmsa.apple.com", "account.apple.com", "appleid.apple.com"].contains(host) { return .signIn }
        return .denied
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard completion != nil, let frame = action.targetFrame else { decisionHandler(.cancel); return }
        let url = action.request.url
        let route = Self.route(url, topic: topic)
        if !frame.isMainFrame {
            let allowed = route == .signIn || url?.absoluteString == "about:blank"
            decisionHandler(allowed ? .allow : .cancel)
            return
        }
        // An Apple sign-in may POST to Apple ID. Never authorize a write to
        // the support service from this interactive view.
        guard route == .signIn || (route == .contact && action.request.httpMethod == "GET") else {
            decisionHandler(.cancel)
            finish(false)
            return
        }
        armDeadline()
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard completion != nil else { decisionHandler(.cancel); return }
        let route = Self.route(response.response.url, topic: topic)
        if route == .signIn { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        guard response.isForMainFrame else { return }
        // Even a successful return only permits a fresh read-only check.
        // Never render Apple's contact page in the interactive login view.
        finish(route == .contact && (response.response as? HTTPURLResponse)?.statusCode == 200)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        deadline?.cancel() // Do not impose a time limit on typing or two-factor authentication.
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code != .cancelled { finish(false) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(false)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }
}

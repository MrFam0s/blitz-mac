import BlitzMCPCommon
import Foundation
import Testing
import WebKit
@testable import Blitz

@MainActor
struct ReviewSupportTests {
    private let identity = ReviewSupportIdentity(storeID: UUID(), email: "tester@example.invalid", provider: "provider", team: "TEAM123")
    private let body = "Please check this build.\n\n\"Hello\", 'ß' & 👋 <script>test</script>"

    private func request(_ f: ReviewContactFixture, topic: ReviewTopic = .status, text: String? = nil) async throws -> ReviewSupportRequest {
        f.state = topic == .clarification ? "UNRESOLVED_ISSUES" : "IN_REVIEW"
        let info = try await f.contact.current()
        return try ReviewSupportRequest(info, account: f.target.accountKey, topic: topic, body: text ?? body)
    }

    private func html(german: Bool = true, extra: String = "", confirmation: String = "Ihre Nachricht wurde gesendet. Fallnummer 123456789",
                      heading: String? = nil) -> String {
        """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'">
        <main>
        <h3>\(heading ?? (german ? "Status der App-Rezension" : "App Review Status"))</h3>
        <form>
        <label>Name <input value="Test User" disabled></label>
        <label>Apple Account <input value="tester@example.invalid" disabled></label>
        <label for="app">\(german ? "Name der App:" : "App Name")</label><input id="app">
        <label>\(german ? "Apple Account der App" : "Apple ID of App")<input id="id" type="text"></label>
        <label>Verwandte Apps <input id="related"></label>
        <label>\(german ? "Plattform:" : "Platform")<select><option>Auswählen</option><option value="1">iOS</option><option value="2">macOS</option></select></label>
        <textarea aria-label="\(german ? "Nachricht:" : "Message")"></textarea>
        <div style="display:none"><input aria-label="App Name"><button>Send</button></div>
        \(extra)
        <button type="submit">\(german ? "Nachricht senden" : "Send Message")</button>
        </form></main>
        <script>
        window.clicks = 0;
        document.querySelector("form").onsubmit = event => {
            event.preventDefault();
            ++window.clicks;
            document.querySelector("main").innerHTML = "<p>\(confirmation)</p>";
        }
        </script>
        """
    }

    // Only local HTML and a disposable WebKit store. No Apple endpoints,
    // app cookies, real identities or machine-wide browser settings are used.
    private func page(_ request: ReviewSupportRequest, html: String) async throws -> ReviewSupportPage {
        _ = NSApplication.shared
        let p = ReviewSupportPage(request: request, identity: identity, testingStore: .nonPersistent())
        p.browser.loadHTMLString(html, baseURL: request.topic.contactURL)
        for _ in 0..<120 {
            if !p.browser.isLoading, p.browser.url != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(p.browser.url == request.topic.contactURL)
        return p
    }

    @Test func webKitFillsBothLanguagesAndRechecksExactFieldsBeforeOneClick() async throws {
        for german in [true, false] {
            let f = ReviewContactFixture()
            if !german {
                f.targetPlatform = "MAC_OS"
                f.buildPlatform = "MAC_OS"
                f.platform = "MAC_OS"
            }
            let draft = try await request(f)
            let p = try await page(draft, html: html(german: german))
            defer { p.close() }
            try #require(await p.fill(timeout: .seconds(2)) == .ready)
            let fields = try await p.browser.evaluateJavaScript("""
              [app.value, document.getElementById('id').value, related.value,
               document.querySelector('select').value, document.querySelector('textarea').value, String(window.clicks)]
              """) as? [String]
            #expect(fields == ["Example", "12", "", german ? "1" : "2", body, "0"])
            let result = await p.send(timeout: .seconds(2))
            #expect(result.verified && result.caseId == "123456789")
            #expect(await p.send().outcome == .notSent)
            let clicks = try await p.browser.evaluateJavaScript("window.clicks") as? Int
            #expect(clicks == 1)
        }
    }

    @Test func nativePreviewToReceiptWithRechecksAndNoAutomaticSendAfterLogin() async throws {
        for mode in ["success", "account", "build", "login", "closed"] {
            let f = ReviewContactFixture()
            let draft = try await request(f)
            let p = try await page(draft, html: html())
            defer { p.close() }
            let ledger = ReviewSupportLedger(directory: f.dir)
            var signedIn = mode != "login"
            let session = ReviewSupportSession(request: draft, contact: f.contact, ledger: ledger,
                provider: { _ in "provider" }, identity: {
                    guard signedIn else { throw ReviewContactError.unavailable }
                    return self.identity
                })
            await session.load(preview: p)
            if mode == "login" {
                #expect(session.phase == .needsLogin)
                signedIn = true
            } else {
                try #require(session.phase == .ready)
            }
            if mode == "account" { signedIn = false }
            if mode == "build" { f.buildID = "changed" }
            if mode == "closed" { session.close() }
            if mode == "success" {
                let receipt = try await session.send()
                #expect(session.phase == .confirmed)
                #expect(receipt.verified && receipt.caseId == "123456789")
                #expect(try ledger.receipt(for: draft.deliveryKey) == receipt)
                await #expect(throws: ReviewContactError.self) { try await session.send() }
            } else {
                await #expect(throws: ReviewContactError.self) { try await session.send() }
                #expect(try ledger.receipt(for: draft.deliveryKey).outcome == .notSent)
            }
            #expect(try await p.browser.evaluateJavaScript("window.clicks") as? Int == (mode == "success" ? 1 : 0))
            #expect(f.sent.isEmpty)
        }
    }

    @Test func signInOnlyBlocksTheVisibleLoginAndKeepsTheExactDraftForANewPreview() async throws {
        let f = ReviewContactFixture()
        let draft = try await request(f)
        let ledger = ReviewSupportLedger(directory: f.dir)
        var messages: [String] = []
        for extra in ["<input type=password>", "<input disabled value='other@example.test'>",
                      "<iframe hidden src='https://idmsa.apple.com/login'></iframe>"] {
            let p = try await page(draft, html: html(extra: extra))
            let session = ReviewSupportSession(request: draft, contact: f.contact, ledger: ledger,
                provider: { _ in "provider" }, identity: { self.identity })
            defer { session.close() }
            await session.load(preview: p)
            if extra.contains("hidden") {
                #expect(session.phase == .ready)
                #expect(try await p.browser.evaluateJavaScript("document.querySelector('textarea').value") as? String == body)
            } else {
                #expect(session.phase == .needsLogin)
                messages.append(try #require(session.note))
                await #expect(throws: ReviewContactError.self) { try await session.send() }
            }
            #expect(try await p.browser.evaluateJavaScript("window.clicks") as? Int == 0)
            #expect(try ledger.receipt(for: draft.deliveryKey).outcome == .notSent)
        }
        #expect(Set(messages).count == 2)
    }

    @Test func portalSignInRecognizesOnlyAppleIdentityAndTheSelectedContactRoute() throws {
        for topic in ReviewTopic.allCases {
            #expect(ReviewPortalLogin.route(topic.contactURL, topic: topic) == .contact)
            for other in ReviewTopic.allCases where other != topic {
                #expect(ReviewPortalLogin.route(other.contactURL, topic: topic) == .denied)
            }
        }
        let signIn = try #require(URL(string: "https://idmsa.apple.com/IDMSWebAuth/signin.html?path=%2Fcontact%2F"))
        #expect(ReviewPortalLogin.route(signIn, topic: .status) == .signIn)
        #expect(!ReviewSupportPage.allowed(signIn, topic: .status, afterClick: false))
        for link in ["https://idmsa.apple.com.evil.test/", "http://idmsa.apple.com/",
                     "https://evil@account.apple.com/", "https://appleid.apple.com:9999/",
                     "https://developer.apple.com/account/", "https://appstoreconnect.apple.com/",
                     "https://developer.apple.com/contact/thanks", "file:///tmp/login"] {
            #expect(ReviewPortalLogin.route(URL(string: link), topic: .status) == .denied)
        }
    }

    @Test func portalReturnRechecksTheDraftOnceAndCannotSubmitOrRestartLogin() async throws {
        for mode in ["success", "repeated", "cancelled", "closed", "changedBuild", "account", "alreadySent"] {
            let f = ReviewContactFixture()
            let draft = try await request(f)
            let ledger = ReviewSupportLedger(directory: f.dir)
            let initial = try await page(draft, html: html(extra: "<input type=password>"))
            let session = ReviewSupportSession(request: draft, contact: f.contact, ledger: ledger,
                provider: { _ in "provider" }, identity: { self.identity })
            defer { session.close() }
            await session.load(preview: initial)
            let login = try #require(session.portalLogin)
            let duringLogin = try await session.recheckedOpenResult()
            #expect(duringLogin["nextAction"] as? String == "complete_contact_sign_in_then_reopen")
            #expect(session.portalLogin === login)
            #expect(session.openResult()["formId"] == nil)
            #expect(login.browser.configuration.userContentController.userScripts.isEmpty)
            #expect(login.browser.configuration.websiteDataStore === initial.browser.configuration.websiteDataStore)
            await #expect(throws: ReviewContactError.self) { try await session.send() }
            if mode == "closed" { session.close() }
            if mode == "changedBuild" { f.buildID = "another-build" }
            if mode == "alreadySent" {
                _ = try await ledger.dispatch(for: draft.deliveryKey) { .init(outcome: .confirmed) }
            }
            var markup = html(extra: mode == "repeated" ? "<input type=password>" : "")
            if mode == "account" { markup = markup.replacingOccurrences(of: identity.email, with: "different@example.invalid") }
            let after = try await page(draft, html: markup)
            defer { after.close() }
            await session.finishPortalLogin(login, returned: mode != "cancelled", preview: after)
            #expect(session.portalLogin == nil)
            #expect((session.phase == .ready) == (mode == "success"))
            #expect((session.openResult()["formId"] != nil) == (mode == "success"))
            if mode == "repeated" || mode == "cancelled" { #expect(session.phase == .blocked) }
            if mode == "alreadySent" { #expect(session.phase == .previous) }
            let value = try await after.browser.evaluateJavaScript("document.querySelector('textarea').value") as? String
            #expect(value == (mode == "success" ? body : ""))
            let current = session.phase
            await session.finishPortalLogin(login, returned: true, preview: after)
            #expect(session.phase == current)
            #expect(try await after.browser.evaluateJavaScript("window.clicks") as? Int == 0)
            #expect(f.sent.isEmpty)
        }
    }

    @Test func repeatedOpenRechecksTheExistingPreviewWithoutAnotherLoginOrSend() async throws {
        for mode in ["success", "changedBuild", "changedText", "alreadySent"] {
            let f = ReviewContactFixture()
            let draft = try await request(f)
            let ledger = ReviewSupportLedger(directory: f.dir)
            let preview = try await page(draft, html: html())
            let session = ReviewSupportSession(request: draft, contact: f.contact, ledger: ledger,
                provider: { _ in "provider" }, identity: { self.identity })
            defer { session.close() }
            await session.load(preview: preview)
            try #require(session.phase == .ready)
            if mode == "changedBuild" { f.buildID = "another-build" }
            if mode == "changedText" {
                _ = try await preview.browser.evaluateJavaScript("document.querySelector('textarea').value = 'changed'")
            }
            if mode == "alreadySent" {
                _ = try await ledger.dispatch(for: draft.deliveryKey) { .init(outcome: .confirmed) }
            }
            if mode == "changedBuild" || mode == "changedText" {
                await #expect(throws: ReviewContactError.self) { _ = try await session.recheckedOpenResult() }
            } else {
                let current = try await session.recheckedOpenResult()
                #expect((current["formId"] as? String) == (mode == "success" ? session.id.uuidString : nil))
                #expect(session.phase == (mode == "success" ? .ready : .previous))
            }
            #expect(session.portalLogin == nil)
            #expect(try await preview.browser.evaluateJavaScript("window.clicks") as? Int == 0)
            #expect(f.sent.isEmpty)
        }
    }

    @Test func legacyRoutesRequireMatchingAppAndTopic() async throws {
        let f = ReviewContactFixture()
        let expedite = try await request(f, topic: .expedite)
        let picker = "<select><option>request an expedited app review</option></select>"
        let markup = html(german: false, extra: picker, confirmation: "Your message has been sent.",
                          heading: "Contact the App Review Team")
        let page1 = try await page(expedite, html: markup)
        defer { page1.close() }
        try #require(try await page1.fill(timeout: .seconds(2)) == .ready)
        #expect(await page1.send(timeout: .seconds(1)).verified)
        let wrong = try await page(expedite, html: markup.replacingOccurrences(of: "expedited app review", with: "appeal"))
        defer { wrong.close() }
        #expect(try await wrong.fill(timeout: .milliseconds(500)) != .ready)
        let clarification = try await request(f, topic: .clarification)
        let form = html(german: false, heading: "Request Support for an App Rejection or Removal")
        let page2 = try await page(clarification, html: form)
        defer { page2.close() }
        #expect(try await page2.fill(timeout: .seconds(2)) == .ready)
        let unverified = try await page(clarification, html: form.replacingOccurrences(of: "Apple ID of App", with: "Other"))
        defer { unverified.close() }
        #expect(try await unverified.fill(timeout: .milliseconds(500)) != .ready)
    }

    @Test func rejectUnrelatedAccountsFieldsTopicsActionsAndModifiedPreviews() async throws {
        let f = ReviewContactFixture()
        let draft = try await request(f)
        for source in [html(extra: "<input aria-label='App Name'>"), html(extra: "<input required>"),
                       html().replacingOccurrences(of: "tester@", with: "someone@"),
                       html().replacingOccurrences(of: "<form>", with: "<form action='https://example.invalid/'>"),
                       html().replacingOccurrences(of: "id=\"id\"", with: "id=\"id\" value=\"99\""),
                       html(heading: "Request an appeal"),
                       html().replacingOccurrences(of: "id=\"related\"", with: "id=\"related\" value=\"Other App\"")] {
            let p = try await page(draft, html: source)
            defer { p.close() }
            #expect(try await p.fill(timeout: .milliseconds(500)) != .ready)
            #expect(await p.send(timeout: .milliseconds(200)).outcome == .notSent)
            #expect(try await p.browser.evaluateJavaScript("window.clicks") as? Int == 0)
        }
        let p = try await page(draft, html: html())
        defer { p.close() }
        try #require(await p.fill(timeout: .seconds(2)) == .ready)
        _ = try await p.browser.evaluateJavaScript("document.querySelector('textarea').value += ' extra'")
        #expect(await p.matches() == false)
        #expect(await p.send().outcome == .notSent)
        #expect(try await p.browser.evaluateJavaScript("window.clicks") as? Int == 0)
    }

    @Test func onlyPositiveEvidenceAndNoReplayAfterUnknownResult() async throws {
        let f = ReviewContactFixture()
        let draft = try await request(f, text: "Case ID 987654321")
        let p = try await page(draft, html: html(confirmation: "Case ID 987654321"))
        defer { p.close() }
        try #require(await p.fill(timeout: .seconds(2)) == .ready)
        let ledger = ReviewSupportLedger(directory: f.dir)
        let delivery = try await ledger.dispatch(for: draft.deliveryKey) { await p.send(timeout: .milliseconds(200)) }
        #expect(delivery.outcome == .unknown)
        let other = try await request(f, text: "different")
        let reopened = ReviewSupportLedger(directory: f.dir)
        #expect(try reopened.receipt(for: draft.deliveryKey) == delivery)
        await #expect(throws: ReviewContactError.self) {
            try await reopened.dispatch(for: other.deliveryKey) { Issue.record("duplicate send"); return .init(outcome: .unknown) }
        }
        let saved = try FileManager.default.contentsOfDirectory(at: f.dir, includingPropertiesForKeys: nil)
        #expect(saved.count == 1)
        #expect(try !String(contentsOf: saved[0], encoding: .utf8).contains(draft.body))
    }

    @Test func neverAttributeAnEarlierReceiptToANewDraft() async throws {
        for outcome in [ReviewSupportReceipt.Outcome.unknown, .confirmed] {
            let f = ReviewContactFixture()
            let ledger = ReviewSupportLedger(directory: f.dir)
            let draft = try await request(f)
            _ = try await ledger.dispatch(for: draft.deliveryKey) { .init(outcome: outcome) }
            let edited = try await request(f, text: "A new message")
            let session = ReviewSupportSession(request: edited, contact: f.contact, ledger: ledger,
                provider: { _ in Issue.record("prior receipt must short circuit"); return "provider" },
                identity: { self.identity })
            await session.load()
            #expect(session.phase == .previous && session.receipt?.outcome == outcome)
            #expect(session.page == nil)
            await #expect(throws: ReviewContactError.self) { try await session.send() }
        }
    }

    @Test func ledgerReservesBeforeCallingAppleAndReleasesOnlyUnclickedRequests() async throws {
        let f = ReviewContactFixture()
        let ledger = ReviewSupportLedger(directory: f.dir)
        let key = try await request(f).deliveryKey
        #expect(try ledger.receipt(for: key).outcome == .notSent)
        let blocked = try await ledger.dispatch(for: key) { .init(outcome: .notSent) }
        #expect(blocked.outcome == .notSent)
        let success = try await ledger.dispatch(for: key) { () async throws -> ReviewSupportReceipt in
            let pending = try ledger.receipt(for: key)
            #expect(pending.outcome == .unknown)
            await #expect(throws: ReviewContactError.self) {
                try await ledger.dispatch(for: key) { Issue.record("second click"); return .init(outcome: .unknown) }
            }
            return .init(outcome: .confirmed, caseId: "123456789")
        }
        #expect(try ledger.receipt(for: key) == success && success.verified)
        let unknown = try await ledger.dispatch(for: "interrupted") { throw CancellationError() }
        #expect(unknown.outcome == .unknown)
        #expect(try ledger.receipt(for: "interrupted") == unknown)
    }

    @Test func topicURLsAndIdentityAreBoundToTheOriginalSubmission() async throws {
        let f = ReviewContactFixture()
        let draft = try await request(f)
        try await f.contact.verifySupportRequest(draft, identity: identity) { _ in "provider" }
        let other = try await request(f, text: body + " ")
        #expect(!draft.matches(other))
        let expedited = try await request(f, topic: .expedite)
        #expect(!draft.matches(expedited))
        #expect(expedited.revision != draft.revision)
        for topic in ReviewTopic.allCases {
            #expect(ReviewSupportPage.allowed(topic.contactURL, topic: topic, afterClick: false))
        }
        for link in ["https://developer.apple.com.evil.example/contact/", "http://developer.apple.com/contact/",
                     "https://developer.apple.com@evil.example/contact/", "https://developer.apple.com/account/"] {
            #expect(!ReviewSupportPage.allowed(try #require(URL(string: link)), topic: .status, afterClick: true))
        }
        #expect(!ReviewSupportPage.allowed(ReviewTopic.expedite.contactURL, topic: .status, afterClick: false))
        await #expect(throws: ReviewContactError.self) {
            try await f.contact.verifySupportRequest(draft, identity: identity) { _ in "different" }
        }
        f.buildID = "replaced"
        await #expect(throws: ReviewContactError.self) {
            try await f.contact.verifySupportRequest(draft, identity: identity) { _ in "provider" }
        }
        #expect(f.sent.isEmpty)
    }

    @Test func sendRequiresAnOpenMatchingFormAndExplicitBooleanConfirmation() async throws {
        let f = ReviewContactFixture()
        let draft = try await request(f)
        await #expect(throws: ReviewContactError.self) {
            try await ReviewSupportSession.send(id: UUID(), request: draft, contact: f.contact)
        }
        var values: [String: Any] = ["accountKey": "a", "operationId": UUID().uuidString, "topic": "status",
                                     "responseBody": body, "revision": draft.revision]
        try MCPStoreArguments.validate("store_review_contact_open", values)
        #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_contact_send", values) }
        values["formId"] = UUID().uuidString
        values["confirm"] = true
        try MCPStoreArguments.validate("store_review_contact_send", values)
        for tool in ["prepare", "open", "receipt"] {
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_contact_\(tool)", values) }
        }
        for (field, invalid) in [("formId", "bad"), ("responseBody", " "), ("revision", "bad"), ("topic", "appeal"),
                                 ("responseBody", String(repeating: "A", count: 4001)), ("confirm", "true")] {
            var changed = values
            changed[field] = invalid
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_contact_send", changed) }
        }
        for bad: Any? in [nil, false, 1] {
            values["confirm"] = bad
            #expect(throws: (any Error).self) { try MCPStoreArguments.validate("store_review_contact_send", values) }
        }
        for command in ["open", "send", "receipt"] {
            let invocation = try BlitzReleaseCLI.parse(["review", command, "--request", "-"])
            #expect(invocation.tool == "store_review_contact_" + command)
        }
        for value in ["confirmed", "unknown", "notSent"] {
            let response = #"{"jsonrpc":"2.0","id":"id","result":{"content":[{"type":"text","text":"{\"outcome\":\"\#(value)\",\"verified\":true}"}]}}"#
            let result = try BlitzReleaseCLI.output(response: response, id: "id", tool: "store_review_contact_send")
            #expect(result.failed == (value != "confirmed"))
        }
    }
}

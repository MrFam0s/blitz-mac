// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation
import Testing
@testable import Blitz

@MainActor
private final class WebAuthFixture {
    let manager = ASCManager()
    let suite = "blitz-web-check-tests." + UUID().uuidString
    var stored: IrisSession? = IrisSession(cookies: [], email: "fixture@example.test",
        capturedAt: Date(timeIntervalSince1970: 12345), providerId: 7, publicProviderId: "provider-A")
    var presentations = 0
    var saves = 0
    var exports = 0

    init() {
        manager.webSessionAccess.defaults = UserDefaults(suiteName: suite)!
        manager.webSessionAccess.load = { [unowned self] in stored }
        manager.webSessionAccess.save = { [unowned self] in stored = $0; saves += 1 }
        manager.webSessionAccess.export = { [unowned self] _ in exports += 1 }
        manager.webSessionAccess.activate = { [unowned self] in presentations += 1 }
        manager.webSessionAccess.check = { session, portal in Self.evidence(session, portal: portal) }
    }

    nonisolated static func evidence(_ session: IrisSession, portal: Bool) -> ASCWebSessionImportEvidence {
        .init(outcome: "existingVerified", reason: "fixture", appleId: session.email!, providerId: session.publicProviderId!,
            developerTeamId: portal ? "TEAM" : nil, asc: .init(status: .verified, reason: "fixture"),
            developerPortal: .init(status: portal ? .verified : .unverified, reason: "fixture"))
    }

    func waitForLogin() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !manager.showAppleIDLogin && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(manager.showAppleIDLogin)
    }

    func cleanUp() { manager.webSessionAccess.defaults.removePersistentDomain(forName: suite) }
}

@MainActor @Test func webAuthReusesFreshEvidenceAndRemembersOnlyMatchingSession() async throws {
    let f = WebAuthFixture()
    defer { f.cleanUp() }
    let manager = f.manager
    let live = try #require(try await manager.requestWebAuthForMCP(requireDeveloperPortal: true))
    #expect(live.hasVerifiedImport(requireDeveloperPortal: true))
    #expect(!manager.showAppleIDLogin)
    #expect(f.presentations == 0 && f.saves == 0 && f.exports == 1)
    let date = try #require(manager.webSessionLastCheckedAt)
    #expect(manager.webSessionCheckStatus == .verified)
    manager.webSessionLastCheckedAt = nil
    manager.loadWebSessionDisplay()
    #expect(manager.webSessionAccount == "fixture@example.test")
    #expect(manager.webSessionLastCheckedAt == date)
    f.stored?.publicProviderId = "provider-B"
    manager.loadWebSessionDisplay()
    #expect(manager.webSessionLastCheckedAt == nil && manager.webSessionCheckStatus == .unchecked)
    manager.openWebAuth()
    #expect(manager.showAppleIDLogin)
    manager.cancelPendingWebAuth()
}

@MainActor @Test func webAuthTransientErrorAndLockedKeychainNeverPresentLogin() async throws {
    let f = WebAuthFixture()
    defer { f.cleanUp() }
    _ = try await f.manager.checkSavedWebSession()
    #expect(f.exports == 0 && f.saves == 0)
    f.manager.webSessionAccess.check = { _, _ in throw ASCWebAuthenticationError.transport }
    await #expect(throws: ASCWebAuthenticationError.self) { try await f.manager.requestWebAuthForMCP() }
    #expect(f.manager.webSessionCheckStatus == .unavailable)
    f.manager.webSessionAccess.load = { throw CocoaError(.fileReadNoPermission) }
    await #expect(throws: CocoaError.self) { try await f.manager.requestWebAuthForMCP() }
    #expect(f.manager.webSessionAccount == "fixture@example.test")
    #expect(f.presentations == 0 && !f.manager.showAppleIDLogin)
}

@MainActor @Test func contactLoginStaysWithTheEditorUntilVerifiedOrCancelled() async throws {
    let f = WebAuthFixture()
    defer { f.cleanUp() }
    let asc = f.manager
    let editor = UUID()
    asc.openWebAuth(requireDeveloperPortal: true, presenterID: editor)
    #expect(asc.presentsWebAuth(in: editor))
    #expect(!asc.presentsWebAuth(in: nil))
    asc.openWebAuth()
    asc.dismissWebAuth(in: nil)
    asc.dismissWebAuth(in: UUID())
    #expect(asc.presentsWebAuth(in: editor) && asc.webAuthRequiresDeveloperPortal)
    await #expect(throws: MCPBoundRequestError.self) { try await asc.requestWebAuthForMCP() }
    asc.dismissWebAuth(in: editor)
    #expect(!asc.showAppleIDLogin && asc.webAuthPresenterID == nil)
    #expect(f.saves == 0 && f.exports == 0)

    var session = try #require(f.stored)
    session.importEvidence = WebAuthFixture.evidence(session, portal: true)
    asc.openWebAuth(requireDeveloperPortal: true, presenterID: editor)
    asc.setIrisSession(session)
    #expect(!asc.showAppleIDLogin && asc.webAuthPresenterID == nil)
    #expect(f.saves == 1 && f.exports == 1)
    asc.openWebAuth()
    asc.dismissWebAuth(in: editor)
    #expect(asc.presentsWebAuth(in: nil) && !asc.webAuthRequiresDeveloperPortal)
    asc.dismissWebAuth(in: nil)
}

@MainActor @Test func webAuthOnlyPromptsForMissingScopeAndKeepsInteractiveOwner() async throws {
    let f = WebAuthFixture()
    defer { f.cleanUp() }
    f.manager.webSessionAccess.check = { _, portal in
        #expect(portal)
        return nil
    }
    let request = Task { try await f.manager.requestWebAuthForMCP(requireDeveloperPortal: true) }
    // The test observes the actual presentation callback rather than Apple's login UI.
    try await f.waitForLogin()
    #expect(f.manager.webSessionCheckStatus == .signInRequired)
    #expect(f.manager.webAuthRequiresDeveloperPortal)
    await #expect(throws: MCPBoundRequestError.self) { try await f.manager.requestWebAuthForMCP() }
    var session = try #require(f.stored)
    session.importEvidence = WebAuthFixture.evidence(session, portal: true)
    f.manager.setIrisSession(session)
    let verified = try #require(try await request.value)
    #expect(verified.hasVerifiedImport(requireDeveloperPortal: true))
    #expect(f.manager.webSessionCheckStatus == .verified)
    #expect(f.presentations == 1 && f.saves == 1 && f.exports == 1)
}

@MainActor @Test func webAuthCancelledOrStaleTargetCannotReplaceSignIn() async throws {
    let f = WebAuthFixture()
    defer { f.cleanUp() }
    f.manager.webSessionAccess.check = { session, portal in
        await MainActor.run { f.manager.projectRevision = UUID() }
        return WebAuthFixture.evidence(session, portal: portal)
    }
    await #expect(throws: ASCWebAuthenticationError.self) { try await f.manager.requestWebAuthForMCP() }
    #expect(f.presentations == 0 && f.manager.webSessionLastCheckedAt == nil)

    f.stored = nil
    let request = Task { try await f.manager.requestWebAuthForMCP() }
    try await f.waitForLogin()
    request.cancel()
    await #expect(throws: CancellationError.self) { try await request.value }
    #expect(!f.manager.showAppleIDLogin && f.manager.pendingWebAuthRequest == nil)
}

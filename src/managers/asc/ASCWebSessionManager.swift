// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import AppKit
import Foundation

struct ASCWebSessionAccess {
    var load: @MainActor () throws -> IrisSession? = { try IrisSession.loadFromKeychain() }
    var check: @Sendable (IrisSession, Bool) async throws -> ASCWebSessionImportEvidence? = { session, portal in
        try await ASCWebSessionCLIImporter().checkSession(session, requireDeveloperPortal: portal)
    }
    var save: @MainActor (IrisSession) throws -> Void = { try $0.save() }
    var export: @MainActor (IrisSession) throws -> Void = { try ASCManager.exportNativeWebSession($0) }
    var activate: @MainActor () -> Void = { NSApp?.activate(ignoringOtherApps: true) }
    var defaults = UserDefaults.standard
}

/// The preference contains only the displayed account, session identity, check time and result.
struct ASCWebSessionVerification: Codable {
    static let defaultsKey = "appleWebSession.lastCheck"
    enum Status: String, Codable { case unchecked, verified, signInRequired, unavailable }

    struct Account: Equatable, Codable {
        let email: String?
        let provider: String?
        let providerNumber: Int64?
        let capturedAt: Date

        init(_ session: IrisSession) {
            email = session.email?.trimmingCharacters(in: .whitespacesAndNewlines)
            provider = session.publicProviderId
            providerNumber = session.providerId
            capturedAt = session.capturedAt
        }
    }

    var account: Account?
    let checkedAt: Date
    let status: Status
}

extension ASCManager {
    private var savedWebSessionVerification: ASCWebSessionVerification? {
        guard let data = webSessionAccess.defaults.data(forKey: ASCWebSessionVerification.defaultsKey) else { return nil }
        return try? JSONDecoder().decode(ASCWebSessionVerification.self, from: data)
    }

    func loadWebSessionDisplay() {
        let saved = savedWebSessionVerification
        do {
            let account = try webSessionAccess.load().map(ASCWebSessionVerification.Account.init)
            applyWebSessionDisplay(saved?.account == account ? saved : nil, account: account)
        } catch {
            // The keychain can be locked. Display the last observation, without starting an Apple login.
            applyWebSessionDisplay(saved, account: saved?.account)
        }
    }

    private func applyWebSessionDisplay(_ receipt: ASCWebSessionVerification?, account: ASCWebSessionVerification.Account?) {
        webSessionAccount = account?.email
        webSessionLastCheckedAt = receipt?.checkedAt
        webSessionCheckStatus = receipt?.status ?? .unchecked
    }

    private func recordWebCheck(_ status: ASCWebSessionVerification.Status, account: ASCWebSessionVerification.Account?) {
        let receipt = ASCWebSessionVerification(account: account, checkedAt: Date(), status: status)
        if let data = try? JSONEncoder().encode(receipt) {
            webSessionAccess.defaults.set(data, forKey: ASCWebSessionVerification.defaultsKey)
        }
        applyWebSessionDisplay(receipt, account: account)
    }

    /// Check the native and selected CLI session without changing either credential store or presenting UI.
    func checkSavedWebSession(requireDeveloperPortal: Bool = false) async throws -> IrisSession? {
        try Task.checkCancellation()
        guard !showAppleIDLogin else { throw MCPBoundRequestError.busy }
        let target = ASCTabReadTarget(self)
        let revision = webAuthRevision
        let stored: IrisSession?
        do {
            stored = try webSessionAccess.load()
        } catch {
            recordWebCheck(.unavailable, account: savedWebSessionVerification?.account)
            throw error
        }
        let account = stored.map(ASCWebSessionVerification.Account.init)
        guard var session = stored, let email = account?.email, !email.isEmpty,
              let provider = session.publicProviderId, !provider.isEmpty,
              let providerNumber = session.providerId, providerNumber > 0 else {
            recordWebCheck(.signInRequired, account: account)
            return nil
        }

        // Recheck the target after every await, including failures. A cancelled check must
        // never open a login dialog for a project or a newly selected account.
        let result: Result<ASCWebSessionImportEvidence?, Error>
        do {
            result = .success(try await webSessionAccess.check(session, requireDeveloperPortal))
        } catch {
            result = .failure(error)
        }
        try Task.checkCancellation()
        guard revision == webAuthRevision, target.matches(self), !showAppleIDLogin else {
            throw ASCWebAuthenticationError.accountChanged
        }
        let current: ASCWebSessionVerification.Account?
        do {
            current = try webSessionAccess.load().map(ASCWebSessionVerification.Account.init)
        } catch {
            recordWebCheck(.unavailable, account: account)
            throw error
        }
        guard current == account else { throw ASCWebAuthenticationError.accountChanged }
        switch result {
        case .success(nil):
            recordWebCheck(.signInRequired, account: account)
            return nil
        case .success(let evidence?):
            session.importEvidence = evidence
            guard session.hasVerifiedImport(requireDeveloperPortal: requireDeveloperPortal) else {
                recordWebCheck(.unavailable, account: account)
                throw ASCWebAuthenticationError.invalidResponse
            }
            recordWebCheck(.verified, account: account)
            irisSession = session
            irisService = IrisService(session: session)
            irisSessionState = .valid
            return session
        case .failure(let error):
            if !(error is CancellationError) { recordWebCheck(.unavailable, account: account) }
            throw error
        }
    }

    // A login belongs to one sheet. A late dismissal from another window
    // must not cancel a newer login or dismiss the editor underneath it.
    func presentsWebAuth(in presenterID: UUID?) -> Bool {
        showAppleIDLogin && webAuthPresenterID == presenterID
    }

    func dismissWebAuth(in presenterID: UUID?) {
        guard presentsWebAuth(in: presenterID) else { return }
        cancelPendingWebAuth()
    }

    func openWebAuth(requireDeveloperPortal: Bool = false, presenterID: UUID? = nil) {
        guard !showAppleIDLogin else { return }
        webAuthPresenterID = presenterID
        webAuthRevision = UUID()
        webAuthDialogTarget = ASCTabReadTarget(self)
        webAuthRequiresDeveloperPortal = requireDeveloperPortal
        irisFeedbackError = nil
        showAppleIDLogin = true
    }

    func requestWebAuthForMCP(requireDeveloperPortal: Bool = false) async throws -> IrisSession? {
        // Do not steal a manual login, or cancel another caller's approval.
        guard pendingWebAuthRequest == nil, !showAppleIDLogin else { throw MCPBoundRequestError.busy }
        let id = UUID()
        let target = ASCTabReadTarget(self)
        let revision = webAuthRevision
        pendingWebAuthRequest = id
        defer { if pendingWebAuthRequest == id { pendingWebAuthRequest = nil } }

        let checked = try await checkSavedWebSession(requireDeveloperPortal: requireDeveloperPortal)
        try Task.checkCancellation()
        guard pendingWebAuthRequest == id, revision == webAuthRevision, target.matches(self) else {
            throw ASCWebAuthenticationError.accountChanged
        }
        if let checked {
            // Callers such as app creation consume Blitz's private legacy mirror.
            // Recreate it from this freshly verified native session only on a tool request.
            try webSessionAccess.export(checked)
            return checked
        }
        let result: IrisSession? = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pendingWebAuthContinuation = continuation
                openWebAuth(requireDeveloperPortal: requireDeveloperPortal)
                webSessionAccess.activate()
            }
        } onCancel: {
            Task { @MainActor in
                if self.pendingWebAuthRequest == id { self.cancelPendingWebAuth() }
            }
        }
        try Task.checkCancellation()
        guard target.matches(self) else { throw ASCWebAuthenticationError.accountChanged }
        return result
    }

    func cancelPendingWebAuth() {
        webAuthRevision = UUID()
        showAppleIDLogin = false
        webAuthPresenterID = nil
        webAuthDialogTarget = nil
        webAuthRequiresDeveloperPortal = false
        pendingWebAuthRequest = nil
        pendingWebAuthContinuation?.resume(returning: nil)
        pendingWebAuthContinuation = nil
    }

    func setIrisSession(_ session: IrisSession) {
        guard showAppleIDLogin, webAuthDialogTarget?.matches(self) == true else {
            cancelPendingWebAuth()
            return
        }
        defer {
            showAppleIDLogin = false
            webAuthPresenterID = nil
            webAuthRequiresDeveloperPortal = false
            webAuthDialogTarget = nil
            pendingWebAuthContinuation = nil
        }
        do {
            guard session.hasVerifiedImport(requireDeveloperPortal: webAuthRequiresDeveloperPortal) else {
                throw ASCWebAuthenticationError.invalidResponse
            }
            try webSessionAccess.save(session)
            irisSession = session
            irisService = IrisService(session: session)
            irisSessionState = .valid
            recordWebCheck(.verified, account: .init(session))
            // A failure updating the legacy scripts' mirror still fails the tool request.
            try webSessionAccess.export(session)
            pendingWebAuthContinuation?.resume(returning: session)
        } catch {
            irisFeedbackError = error.localizedDescription
            pendingWebAuthContinuation?.resume(throwing: error)
        }
    }
}

import Foundation

/// New Developer Support cases are separate from private App Review replies.
/// Keep the approved message in memory only. Never accept a URL from a client.
struct ReviewSupportRequest: Equatable {
    let submission: AppReviewInfo
    let topic: ReviewTopic
    let body: String
    let revision: String

    init(_ info: AppReviewInfo, account: String, topic: ReviewTopic, body: String) throws {
        guard info.needsClarification == (topic == .clarification) else { throw ReviewContactError.wrongTopic }
        guard !info.appId.isEmpty, info.appId.utf8.allSatisfy({ (48...57).contains($0) }),
              !info.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ["MAC_OS", "IOS"].contains(info.platform) else { throw ReviewContactError.changed }
        guard ReviewReply.valid(body), !body.contains("\r") else { throw ReviewContactError.invalidText }
        submission = info
        self.topic = topic
        self.body = body
        let scope = try info.binding(account: account)
        revision = reviewDigest(Data((scope + "/" + topic.rawValue).utf8))
    }

    var deliveryKey: String {
        Self.key(app: submission.appId, version: submission.versionId, submission: submission.submissionId, topic: topic)
    }

    static func key(app: String, version: String, submission: String, topic: ReviewTopic) -> String {
        // Changing wording, API keys or clients must not bypass an outstanding attempt.
        reviewDigest(Data([app, version, submission, topic.rawValue].joined(separator: "/").utf8))
    }

    func matches(_ other: Self) -> Bool {
        revision == other.revision && body.utf8.elementsEqual(other.body.utf8)
    }
}

struct ReviewSupportReceipt: Codable, Equatable {
    enum Outcome: String, Codable { case notSent, unknown, confirmed }
    let outcome: Outcome
    var caseId: String?
    var verified: Bool { outcome == .confirmed }
}

/// An exclusive write protects concurrent windows and separate processes. Crash,
/// disconnect or an ambiguous Apple page leave an unknown attempt on disk.
struct ReviewSupportLedger {
    static let shared = Self(directory: BlitzPaths.root.appendingPathComponent("review-support-receipts"))
    let directory: URL

    private func url(_ key: String) -> URL {
        directory.appendingPathComponent(reviewDigest(Data(key.utf8)) + ".json")
    }

    func receipt(for key: String) throws -> ReviewSupportReceipt {
        do {
            return try JSONDecoder().decode(ReviewSupportReceipt.self, from: Data(contentsOf: url(key)))
        } catch CocoaError.fileReadNoSuchFile {
            return .init(outcome: .notSent)
        }
    }

    /// The caller can release a reservation only when the page positively
    /// reports it stopped *before* clicking. Errors are always ambiguous.
    @MainActor
    func dispatch(for key: String, click: () async throws -> ReviewSupportReceipt) async throws -> ReviewSupportReceipt {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let unknown = ReviewSupportReceipt(outcome: .unknown)
        try Task.checkCancellation()
        do {
            try JSONEncoder().encode(unknown).write(to: url(key), options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            throw ReviewContactError.duplicate
        }
        do {
            let result = try await click()
            if result.verified {
                try JSONEncoder().encode(result).write(to: url(key), options: .atomic)
            } else if result.outcome == .notSent {
                try FileManager.default.removeItem(at: url(key))
            }
            return result
        } catch {
            return unknown
        }
    }
}

struct ReviewSupportIdentity: Equatable {
    let storeID: UUID
    let email: String
    let provider: String
    let team: String?

    @MainActor static func verifiedProvider(_ info: AppReviewInfo) async throws -> String {
        guard let session = try IrisSession.loadFromKeychain() else { throw ReviewContactError.unavailable }
        return try await IrisService(session: session).confirmSupportApp(info)
    }

    @MainActor static func current() throws -> Self {
        guard let session = try IrisSession.loadFromKeychain(), session.hasVerifiedImport(),
              let email = session.email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty,
              let provider = session.publicProviderId, !provider.isEmpty else { throw ReviewContactError.unavailable }
        return Self(storeID: ASCWebLoginStoreIdentity.current(), email: email, provider: provider,
                    team: session.importEvidence?.developerTeamId)
    }
}

extension AppReviewContact {
    func verifySupportRequest(_ request: ReviewSupportRequest, identity: ReviewSupportIdentity,
                              provider: @MainActor (AppReviewInfo) async throws -> String) async throws {
        try await validate()
        guard try await provider(request.submission) == identity.provider,
              try await current() == request.submission else { throw ReviewContactError.changed }
        try await validate()
        try Task.checkCancellation()
    }
}

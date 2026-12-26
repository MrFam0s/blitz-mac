import CryptoKit
import Foundation

/// A support enquiry is about an existing *submitted* version. No release
/// operation, new Apple review, customer review or status change is involved.
struct AppReviewTarget: Equatable {
    let accountKey: String
    let appId: String
    let bundleId: String
    let platform: String
    let versionId: String
    var expectedBuildId: String? = nil
    var expectedSubmissionId: String? = nil
}

enum ReviewContactError: LocalizedError {
    case inactive, wrongTopic, stale, unavailable, duplicate, invalidText, urgency, changed
    var errorDescription: String? {
        switch self {
        case .inactive: return L10n.tr("Keine eindeutige laufende Einreichung mit Build und Eingangsdatum. Aktualisiere den Prüfstatus.")
        case .wrongTopic: return L10n.tr("Dieses Anliegen passt nicht zum aktuellen Prüfstatus.")
        case .stale: return L10n.tr("Die Unterhaltung hat sich geändert oder enthält einen Entwurf. Lade die Nachrichten erneut.")
        case .unavailable: return L10n.tr("Die Unterhaltung konnte nicht geprüft werden. Prüfe deine Apple-Anmeldung.")
        case .duplicate: return L10n.tr("Zu dieser Unterhaltung liegt bereits ein Versandversuch vor. Prüfe den Verlauf vor weiteren Schritten.")
        case .invalidText: return L10n.tr("Gib eine Nachricht mit höchstens 4.000 Zeichen ein.")
        case .urgency: return L10n.tr("Beschreibe für Apple den dringenden Anlass und die Auswirkungen.")
        case .changed: return L10n.tr("Das Ziel hat sich geändert. Öffne den Kontakt erneut.")
        }
    }
}

struct AppReviewInfo: Codable, Equatable {
    let appId, bundleId, appName, platform, versionId, version, buildId, build: String
    let submissionId, submittedDate, submissionState: String
    var needsClarification: Bool { submissionState == "UNRESOLVED_ISSUES" }

    func binding(account: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return reviewDigest(Data(account.utf8) + (try encoder.encode(self)))
    }
}

private func reviewDigest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

protocol AppReviewLookup: ASCReviewSubmissionDataService, ASCVersionBuildService {
    func fetchApp(id: String) async throws -> ASCApp
    func fetchAppStoreVersions(appId: String) async throws -> [ASCAppStoreVersion]
}
extension AppStoreConnectService: AppReviewLookup {}

extension AppReviewTarget {
    func resolve(using service: AppReviewLookup) async throws -> AppReviewInfo {
        guard ReleaseWorkflowTarget.validID(appId), ReleaseWorkflowTarget.validID(versionId),
              ["IOS", "MAC_OS"].contains(platform), !accountKey.isEmpty, !bundleId.isEmpty else { throw ReleaseWorkflowError.invalidTarget }
        let app = try await service.fetchApp(id: appId)
        guard app.id == appId, app.bundleId == bundleId else { throw ReviewContactError.changed }
        let versions = try await service.fetchAppStoreVersions(appId: appId).filter { $0.id == versionId }
        guard versions.count == 1, let version = versions.first, version.attributes.platform == platform,
              let build = try await service.fetchBuildAttachedToVersion(versionId: versionId),
              ReleaseWorkflowTarget.validID(build.id), !build.attributes.version.isEmpty, !version.attributes.versionString.isEmpty,
              build.appId == appId, build.preReleaseVersion?.attributes.platform == platform,
              build.preReleaseVersion?.attributes.version == version.attributes.versionString,
              expectedBuildId == nil || build.id == expectedBuildId else { throw ReviewContactError.changed }
        let active = try await service.fetchReviewSubmissions(appId: appId).filter {
            ASCReviewSubmission.isActive($0.attributes.state)
                && ($0.attributes.platform == platform || ($0.attributes.platform ?? "").isEmpty)
        }
        var items: [String: [ASCReviewSubmissionItem]] = [:]
        for review in active {
            guard ReleaseWorkflowTarget.validID(review.id), items[review.id] == nil else { throw ReviewContactError.inactive }
            items[review.id] = try await service.fetchReviewSubmissionItems(submissionId: review.id)
        }
        let progress = ASCReviewProgress(version: version, submissions: active, itemsBySubmissionID: items)
        guard [.waitingForReview, .inReview, .needsResolution, .readyToResubmit].contains(progress.phase),
              let id = progress.submissionID, expectedSubmissionId == nil || id == expectedSubmissionId,
              let row = active.first(where: { $0.id == id }),
              let state = row.attributes.state, ["WAITING_FOR_REVIEW","IN_REVIEW","IN_PROGRESS","UNRESOLVED_ISSUES"].contains(state),
              let date = row.attributes.submittedDate, Self.submissionDate(date) != nil,
              let links = items[id]?.filter({ $0.appStoreVersionId == versionId }), links.count == 1,
              links.first?.relationships?.appStoreVersion?.data?.type == "appStoreVersions"
        else { throw ReviewContactError.inactive }
        return AppReviewInfo(appId: appId, bundleId: bundleId, appName: app.name, platform: platform,
                             versionId: versionId, version: version.attributes.versionString,
                             buildId: build.id, build: build.attributes.version, submissionId: id,
                             submittedDate: date, submissionState: state)
    }

    static func submissionDate(_ date: String) -> Date? {
        let parser = ISO8601DateFormatter()
        if let value = parser.date(from: date) { return value }
        parser.formatOptions.insert(.withFractionalSeconds)
        return parser.date(from: date)
    }
}

struct AppReviewConversation: Codable, Identifiable {
    struct Message: Codable, Identifiable {
        let id, sender, date, text, bodyHash: String
    }
    let id, revision: String
    let hasDraft: Bool
    var canReply: Bool
    let messages: [Message]
    var lastAttempt: ReviewDelivery? = nil
}

struct ReviewDelivery: Codable {
    enum State: String, Codable {
        case blocked, notSent, unknown, sent, confirmed
    }
    var outcome: State
    var messageId: String?
    var verified: Bool { outcome == .confirmed && messageId?.isEmpty == false }
}

struct ReviewInbox: Codable {
    let providerId: String
    var threads: [AppReviewConversation]
}

struct ReviewReply {
    let providerId, threadId, revision, responseBody: String
    static func valid(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !text.utf8.contains(0) && text.unicodeScalars.count <= 4000
    }
}

protocol ReviewMessenger {
    func reviewThreads(_ parameters: [String: String]) async throws -> ReviewInbox
    func reviewReply(_ parameters: [String: String], reply: ReviewReply) async throws -> ReviewDelivery
}

/// Persist only fingerprints and receipts. Reserve before dispatch so two chats,
/// a relaunch or an unanswered socket request cannot replay the same reply.
actor ReviewReceipts {
    static let shared = ReviewReceipts(directory: BlitzPaths.root.appendingPathComponent("review-receipts"))
    private let directory: URL
    init(directory: URL) { self.directory = directory }
    private struct Entry: Codable {
        let revision: String
        let bodyHash: String
        let previousIDs: Set<String>
        var delivery: ReviewDelivery
    }
    private func url(_ key: String) -> URL {
        directory.appendingPathComponent(reviewDigest(Data(key.utf8)) + ".json")
    }
    private func entry(_ key: String) throws -> Entry? {
        guard FileManager.default.fileExists(atPath: url(key).path) else { return nil }
        return try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url(key)))
    }
    private func save(_ entry: Entry, _ key: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(entry).write(to: url(key), options: .atomic)
    }

    func reconcile(_ key: String, thread: AppReviewConversation) throws -> AppReviewConversation {
        guard var prior = try entry(key) else { return thread }
        var row = thread
        if !prior.delivery.verified {
            // Recover a lost acknowledgement only from one new developer message
            // with the exact body in this conversation. A previous copy is not proof.
            let matches = row.messages.filter {
                $0.sender == "developer" && $0.bodyHash == prior.bodyHash && !prior.previousIDs.contains($0.id)
                    && (prior.delivery.messageId == nil || prior.delivery.messageId == $0.id)
            }
            if matches.count == 1, let id = matches.first?.id, !id.isEmpty {
                prior.delivery = .init(outcome: .confirmed, messageId: id)
                try save(prior, key)
            }
        }
        row.lastAttempt = prior.delivery
        if !prior.delivery.verified || prior.revision == row.revision { row.canReply = false }
        return row
    }

    func dispatch(key: String, thread: AppReviewConversation, reply: ReviewReply, send: () async throws -> ReviewDelivery) async throws -> ReviewDelivery {
        let hash = reviewDigest(Data(reply.responseBody.utf8))
        let previous = try entry(key)
        if let prior = previous, !prior.delivery.verified || prior.revision == reply.revision || prior.bodyHash == hash {
            throw ReviewContactError.duplicate
        }
        var pending = Entry(revision: reply.revision, bodyHash: hash, previousIDs: Set(thread.messages.map(\.id)),
                            delivery: .init(outcome: .unknown))
        try Task.checkCancellation()
        try save(pending, key)
        let result: ReviewDelivery
        do { result = try await send() }
        catch { return pending.delivery }
        if [.blocked, .notSent].contains(result.outcome) {
            if let previous { try save(previous, key) }
            else { try FileManager.default.removeItem(at: url(key)) }
            return result
        }
        guard result.messageId?.isEmpty == false else { return pending.delivery }
        pending.delivery = result
        try save(pending, key)
        return result
    }
}

struct AppReviewContact {
    let target: AppReviewTarget
    let api: AppReviewLookup
    let messenger: ReviewMessenger
    var receipts: ReviewReceipts = .shared
    let validate: () async throws -> Void

    func current() async throws -> AppReviewInfo {
        try await validate()
        let info = try await target.resolve(using: api)
        try await validate()
        return info
    }

    private func parameters(_ info: AppReviewInfo) throws -> [String: String] {
        ["appId": info.appId, "bundleId": info.bundleId, "versionId": info.versionId,
         "submissionId": info.submissionId, "binding": try info.binding(account: target.accountKey)]
    }
    private func key(_ info: AppReviewInfo, _ thread: String) -> String {
        [info.appId, info.submissionId, thread].joined(separator: "/")
    }

    func read(_ info: AppReviewInfo) async throws -> ReviewInbox {
        try await validate()
        var inbox: ReviewInbox
        do { inbox = try await messenger.reviewThreads(parameters(info)) }
        catch { throw ReviewContactError.unavailable }
        try await validate()
        for i in inbox.threads.indices {
            var row = inbox.threads[i]
            if !info.needsClarification || row.hasDraft { row.canReply = false }
            inbox.threads[i] = try await receipts.reconcile(key(info, row.id), thread: row)
        }
        return inbox
    }

    func send(_ reply: ReviewReply, expecting expected: AppReviewInfo? = nil) async throws -> ReviewDelivery {
        guard ReviewReply.valid(reply.responseBody) else { throw ReviewContactError.invalidText }
        let info = try await current()
        guard expected == nil || info == expected else { throw ReviewContactError.changed }
        guard info.needsClarification else { throw ReviewContactError.wrongTopic }
        let inbox = try await read(info)
        let matches = inbox.threads.filter { $0.id == reply.threadId }
        guard reply.providerId == inbox.providerId, matches.count == 1, let row = matches.first,
              row.canReply, !row.hasDraft, row.revision == reply.revision else { throw ReviewContactError.stale }
        let params = try parameters(info)
        try await validate()
        return try await receipts.dispatch(key: key(info, row.id), thread: row, reply: reply) {
            try await messenger.reviewReply(params, reply: reply)
        }
    }
}

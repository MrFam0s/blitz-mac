import CryptoKit
import Foundation

struct ASCCustomerReviewResponse: Identifiable, Equatable, Decodable {
    let id: String
    let responseBody: String
    let lastModifiedDate: String?
    let state: String?
    private let reviewId: String?

    fileprivate func verified(for review: String) throws -> Self {
        guard reviewId == nil || reviewId == review else { throw CustomerReviewError.incomplete }
        return self
    }

    static let maxBodyLength = MCPRegistry.reviewReplyMaxLength
    static func isValidBody(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.unicodeScalars.count <= maxBodyLength && !text.utf8.contains(0)
    }

    // A change to the text is detectable even when Apple omits its timestamp.
    var revision: String {
        let fields: [String?] = [id, responseBody, lastModifiedDate, state]
        let data = try! JSONEncoder().encode(fields)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private enum CodingKeys: String, CodingKey { case id, type, attributes }
    private struct Attributes: Decodable {
        let responseBody: String
        let lastModifiedDate: String?
        let state: String?
    }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        guard try fields.decode(String.self, forKey: .type) == "customerReviewResponses", !id.isEmpty else {
            throw CustomerReviewError.incomplete
        }
        let attributes = try fields.decode(Attributes.self, forKey: .attributes)
        responseBody = attributes.responseBody
        lastModifiedDate = attributes.lastModifiedDate
        state = attributes.state
        if let parent = try ReviewRelationship.review.linkage(in: decoder) {
            guard let resource = parent.data, resource.type == "customerReviews", ReleaseWorkflowTarget.validID(resource.id) else {
                throw CustomerReviewError.incomplete
            }
            reviewId = resource.id
        } else {
            reviewId = nil
        }
    }
}

enum CustomerReviewError: LocalizedError {
    case incomplete, wrongTarget, stale, busy, invalidBody, unconfirmed

    var needsRefresh: Bool { self == .stale || self == .unconfirmed }

    var errorDescription: String? {
        switch self {
        case .incomplete: L10n.tr("Apple returned incomplete or conflicting review data. Refresh the reviews.")
        case .wrongTarget: L10n.tr("This review could not be verified for the specified app, platform and version.")
        case .stale: L10n.tr("The response changed. Refresh the review before editing it.")
        case .busy: L10n.tr("Blitz is already submitting a response to this review.")
        case .invalidBody: L10n.tr("Enter a response of 1 to 5,970 characters.")
        case .unconfirmed: L10n.tr("The result of submitting the response is unknown. Refresh the review before trying again.")
        }
    }
}

private actor ReviewResponseWrites {
    static let shared = ReviewResponseWrites()
    private var inFlight: Set<String> = []

    func withReview(_ id: String, perform: () async throws -> ASCCustomerReviewResponse) async throws -> ASCCustomerReviewResponse {
        guard inFlight.insert(id).inserted else { throw CustomerReviewError.busy }
        defer { inFlight.remove(id) }
        return try await perform()
    }
}

private enum ReviewRelationship: String, CodingKey {
    case review, response
    private enum Resource: String, CodingKey { case relationships }
    private enum Linkage: String, CodingKey { case data }

    // Links alone leave the relationship unknown. An explicit null establishes absence.
    func linkage(in decoder: Decoder) throws -> ASCSingleResponse<ASCResourceIdentifier?>? {
        let fields = try decoder.container(keyedBy: Resource.self)
        guard fields.contains(.relationships) else { return nil }
        let relationships = try fields.nestedContainer(keyedBy: Self.self, forKey: .relationships)
        guard relationships.contains(self) else { return nil }
        let relationship = try relationships.nestedContainer(keyedBy: Linkage.self, forKey: self)
        guard relationship.contains(.data) else { return nil }
        return try relationships.decode(ASCSingleResponse<ASCResourceIdentifier?>.self, forKey: self)
    }
}

private struct ReviewResource: Decodable {
    let review: ASCCustomerReview
    let responseLinkage: ASCSingleResponse<ASCResourceIdentifier?>?

    private enum CodingKeys: String, CodingKey { case type }
    init(from decoder: Decoder) throws {
        review = try ASCCustomerReview(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard try fields.decode(String.self, forKey: .type) == "customerReviews", ReleaseWorkflowTarget.validID(review.id) else {
            throw CustomerReviewError.incomplete
        }
        responseLinkage = try ReviewRelationship.response.linkage(in: decoder)
    }
}

private struct ReviewPage: Decodable {
    let data: [ReviewResource]
    let included: [ASCCustomerReviewResponse]?
    let links: ASCPaginatedResponse<ASCCustomerReview>.Links?

    func linkedResponses() throws -> [String: ASCCustomerReviewResponse] {
        var responses: [String: ASCCustomerReviewResponse] = [:]
        for reply in included ?? [] {
            guard responses.updateValue(reply, forKey: reply.id) == nil else { throw CustomerReviewError.incomplete }
        }
        let links = data.compactMap { $0.responseLinkage?.data?.id }
        let unique = Set(links)
        guard unique.count == links.count else { throw CustomerReviewError.incomplete }
        if data.allSatisfy({ $0.responseLinkage != nil }), !Set(responses.keys).isSubset(of: unique) {
            throw CustomerReviewError.incomplete
        }
        for row in data {
            if let id = row.responseLinkage?.data?.id, let response = responses[id] {
                _ = try response.verified(for: row.review.id)
            }
        }
        return responses
    }
}

extension AppStoreConnectService {
    private func reviewVersions(appId: String, platform: ProjectPlatform) async throws -> [String] {
        guard ReleaseWorkflowTarget.validID(appId) else { throw ASCError.invalidURL }
        let query = [URLQueryItem(name: "filter[platform]", value: platform.ascPlatformValue),
                     URLQueryItem(name: "fields[appStoreVersions]", value: "platform,versionString"),
                     URLQueryItem(name: "limit", value: "200")]
        let versions = try await getAllPages("apps/\(appId)/appStoreVersions", queryItems: query, as: ASCAppStoreVersion.self)
        guard versions.allSatisfy({ $0.attributes.platform == platform.ascPlatformValue && ReleaseWorkflowTarget.validID($0.id) }) else {
            throw CustomerReviewError.wrongTarget
        }
        return versions.map(\.id)
    }

    func fetchCustomerReviews(appId: String, platform: ProjectPlatform, limit: Int = 50) async throws -> [ASCCustomerReview] {
        guard (1...200).contains(limit) else { throw ASCError.notFound(L10n.tr("Review limit must be between 1 and 200.")) }
        let versions = try await reviewVersions(appId: appId, platform: platform)
        var reviews: [String: ASCCustomerReview] = [:]
        for version in versions {
            // Even an older app version can receive a new customer review. The top
            // N from every version suffice for the newest N across the platform.
            for review in try await versionReviews(version, limit: limit) {
                guard reviews.updateValue(review, forKey: review.id) == nil else { throw CustomerReviewError.incomplete }
            }
        }
        let dated: [(review: ASCCustomerReview, date: Date)] = reviews.values.map { review in
            (review, ASCReleaseStatus.parseDate(review.attributes.createdDate) ?? .distantPast)
        }
        let ordered = dated.sorted { lhs, rhs in
            if lhs.date == rhs.date { return lhs.review.id < rhs.review.id }
            return lhs.date > rhs.date
        }
        return ordered.prefix(limit).map(\.review)
    }

    private func versionReviews(_ version: String, limit: Int, matching reviewID: String? = nil) async throws -> [ASCCustomerReview] {
        let endpoint = "/v1/appStoreVersions/\(version)/customerReviews"
        let query = [URLQueryItem(name: "include", value: "response"), URLQueryItem(name: "sort", value: "-createdDate"),
                     URLQueryItem(name: "limit", value: String(limit))]
        var next: String? = endpoint
        var pages: Set<String> = []
        var rows: [ASCCustomerReview] = []
        var ids: Set<String> = []
        while let page = next {
            try Task.checkCancellation()
            let url = try paginationPath(page, queryItems: query, endpoint: endpoint)
            guard pages.insert(url).inserted else { throw CustomerReviewError.incomplete }
            let response = try await get(url, as: ReviewPage.self)
            let included = try response.linkedResponses()
            for resource in response.data where reviewID == nil || resource.review.id == reviewID {
                guard ids.insert(resource.review.id).inserted else { throw CustomerReviewError.incomplete }
                var review = resource.review
                review.versionId = version
                review.response = try await resolveResponse(for: resource, included: included)
                rows.append(review)
            }
            if rows.count >= limit || (reviewID != nil && !rows.isEmpty) { break }
            next = response.links?.next
        }
        return rows
    }

    private func resolveResponse(for resource: ReviewResource, included: [String: ASCCustomerReviewResponse]) async throws -> ASCCustomerReviewResponse? {
        let linkage: ASCSingleResponse<ASCResourceIdentifier?>
        if let supplied = resource.responseLinkage {
            linkage = supplied
        } else {
            linkage = try await get("customerReviews/\(resource.review.id)/relationships/response", as: ASCSingleResponse<ASCResourceIdentifier?>.self)
        }
        guard let identifier = linkage.data else { return nil }
        guard identifier.type == "customerReviewResponses", !identifier.id.isEmpty else { throw CustomerReviewError.incomplete }
        if let reply = included[identifier.id] { return try reply.verified(for: resource.review.id) }
        let reply = try await get("customerReviews/\(resource.review.id)/response", as: ASCSingleResponse<ASCCustomerReviewResponse>.self).data
        guard reply.id == identifier.id else { throw CustomerReviewError.incomplete }
        return try reply.verified(for: resource.review.id)
    }

    func respondToCustomerReview(appId: String, platform: ProjectPlatform, versionId: String, reviewId: String,
                                 responseBody: String, expectedResponseRevision: String?, validate: () async throws -> Void = {}) async throws -> ASCCustomerReviewResponse {
        guard ReleaseWorkflowTarget.validID(versionId), ReleaseWorkflowTarget.validID(reviewId) else { throw ASCError.invalidURL }
        guard ASCCustomerReviewResponse.isValidBody(responseBody) else { throw CustomerReviewError.invalidBody }
        return try await ReviewResponseWrites.shared.withReview(reviewId) {
            guard try await reviewVersions(appId: appId, platform: platform).contains(versionId),
                  let review = try await versionReviews(versionId, limit: 200, matching: reviewId).first else {
                throw CustomerReviewError.wrongTarget
            }
            guard review.response?.revision == expectedResponseRevision else { throw CustomerReviewError.stale }
            let payload: [String: Any] = ["data": ["type": "customerReviewResponses", "attributes": ["responseBody": responseBody],
                                                    "relationships": ["review": ["data": ["type": "customerReviews", "id": reviewId]]]]]
            try await validate()
            try Task.checkCancellation()
            if let existing = review.response, existing.responseBody == responseBody { return existing }
            // Apple uses this single POST for both creation and replacement.
            do {
                let receipt = try await post(path: "customerReviewResponses", body: payload)
                let reply = try JSONDecoder().decode(ASCSingleResponse<ASCCustomerReviewResponse>.self, from: receipt).data
                guard reply.responseBody == responseBody else { throw CustomerReviewError.unconfirmed }
                return try reply.verified(for: reviewId)
            } catch let error as ASCError {
                if case let .httpError(code, _) = error, (400..<500).contains(code) { throw error }
                throw CustomerReviewError.unconfirmed
            } catch let error as MCPBoundRequestError { throw error }
            catch is CancellationError { throw CancellationError() }
            catch { throw CustomerReviewError.unconfirmed }
        }
    }
}

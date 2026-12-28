import Foundation

extension AppStoreConnectService {
    /// Fetch the attached builds with the version history. The latest upload
    /// may belong to a different version, platform or TestFlight build.
    func fetchDashboardVersions(appId: String) async throws -> [ASCAppStoreVersion] {
        let endpoint = "/v1/apps/\(appId)/appStoreVersions"
        let query = [
            URLQueryItem(name: "limit", value: "200"),
            URLQueryItem(name: "include", value: "build"),
            URLQueryItem(name: "fields[builds]", value: "version"),
        ]
        var next: String? = endpoint
        var visited = Set<String>()
        var versions: [ASCAppStoreVersion] = []
        while let page = next {
            try Task.checkCancellation()
            let path = try paginationPath(page, queryItems: query, endpoint: endpoint)
            guard visited.insert(path).inserted else { throw ASCError.notFound("Repeated version-history page.") }
            let response: DashboardVersionPage
            do {
                response = try await get(path, as: DashboardVersionPage.self)
            } catch ASCError.httpError(let code, _) where visited.count == 1 && (code == 400 || code == 403) {
                // Preserve version/status access if Apple refuses the optional build expansion.
                return try await fetchAppStoreVersions(appId: appId)
            }
            versions.append(contentsOf: response.versions)
            next = response.links?.next
        }
        return versions
    }
}

private struct DashboardVersionPage: Decodable {
    struct Version: Decodable {
        let id: String
        let attributes: ASCAppStoreVersion.Attributes
        let relationships: Relationships?
        struct Relationships: Decodable { let build: ASCToOneRelationship? }
    }

    struct Included: Decodable {
        let type: String
        let id: String
        let attributes: Attributes?
        struct Attributes: Decodable { let version: String? }
    }

    let data: [Version]
    let included: [Included]?
    let links: ASCPaginatedResponse<Version>.Links?

    var versions: [ASCAppStoreVersion] {
        let builds = Dictionary(grouping: (included ?? []).filter { $0.type == "builds" }, by: \.id)
        return data.map { version in
            var result = ASCAppStoreVersion(id: version.id, attributes: version.attributes)
            if let ref = version.relationships?.build?.data, ref.type == "builds", !ref.id.isEmpty,
               let matches = builds[ref.id], matches.count == 1 {
                result.attachedBuildNumber = matches.first?.attributes?.version
                result.attachedBuildID = ref.id
            }
            return result
        }
    }
}

import Foundation
import Testing
@testable import Blitz

struct ASCRemoteIconTests {
    let app = ASCApp(id: "app", attributes: .init(bundleId: "org.example.app", name: "App",
        primaryLocale: nil, vendorNumber: nil, contentRightsDeclaration: nil), relationships: nil)
    let version = ASCAppStoreVersion(id: "store", attributes: .init(versionString: "1.3.1",
        appStoreState: "PREPARE_FOR_SUBMISSION", releaseType: nil, createdDate: nil, copyright: nil, platform: "IOS"))

    private func response(_ json: String, status: Int = 200) -> ASCDaemonClient.HTTPResponse {
        .init(statusCode: status, headers: [:], contentType: "application/json", body: Data(json.utf8))
    }

    private func upload(appId: String = "app", platform: String = "IOS", train: String = "1.3.1") -> String {
        """
        {"data":[{"id":"build","attributes":{"version":"31","processingState":"VALID","expired":false,
         "iconAssetToken":{"templateUrl":"https://example.org/token-{w}.{f}","width":152,"height":152}},
         "relationships":{"app":{"data":{"id":"\(appId)"}},"preReleaseVersion":{"data":{"id":"train"}}}}],
         "included":[{"id":"train","type":"preReleaseVersions","attributes":{"platform":"\(platform)","version":"\(train)"}}]}
        """
    }

    private let icons = """
        {"data":[
          {"id":"watch","attributes":{"iconType":"WATCH_APP_STORE","masked":true,
           "iconAsset":{"width":2048,"height":2048,"templateUrl":"https://example.org/watch-{w}.{f}"}}},
          {"id":"small","attributes":{"iconType":"APP_STORE","masked":true,
           "iconAsset":{"width":152,"height":152,"templateUrl":"https://example.org/small-{w}.{f}"}}},
          {"id":"unmasked","attributes":{"iconType":"APP_STORE","masked":false,
           "iconAsset":{"width":1024,"height":1024,"templateUrl":"https://example.org/unmasked-{w}.{f}"}}},
          {"id":"masked","attributes":{"iconType":"APP_STORE","masked":true,
           "iconAsset":{"width":1024,"height":1024,"templateUrl":"https://example.org/masked-{w}.{f}"}}}]}
        """

    @Test func noAppIconReferenceUsesLatestValidUploadAndFullResolutionStoreIcon() async throws {
        for scopeToVersion in [false, true] {
            var paths = [String]()
            let service = AppStoreConnectService(requestTransport: { method, raw, _, _ in
                #expect(method == "GET")
                let url = try #require(URLComponents(string: raw))
                paths.append(url.path)
                if url.path == "/v1/builds" {
                    let items = Dictionary(uniqueKeysWithValues: (url.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                    #expect(items["filter[app]"] == "app")
                    #expect(items["filter[expired]"] == "false")
                    #expect(items["filter[processingState]"] == "VALID")
                    #expect(items["sort"] == "-uploadedDate")
                    #expect(items["limit"] == "1")
                    #expect(items["filter[preReleaseVersion.platform]"] == (scopeToVersion ? "IOS" : nil))
                    #expect(items["filter[preReleaseVersion.version]"] == (scopeToVersion ? "1.3.1" : nil))
                    return self.response(self.upload())
                }
                return self.response(self.icons)
            })
            let url: URL?
            if scopeToVersion {
                url = try await service.fetchVersionIconURL(appId: app.id, version: version, attachedBuild: nil)
            } else {
                url = try await service.fetchAppStoreIconURL(app: app)
            }
            #expect(url?.absoluteString == "https://example.org/masked-1024.png")
            #expect(paths == ["/v1/builds", "/v1/builds/build/icons"])
        }
    }

    @Test func fallbackNeverUsesAnotherAppPlatformOrVersion() async throws {
        for mismatch in [upload(appId: "other"), upload(platform: "MAC_OS"), upload(train: "1.3.2")] {
            let service = AppStoreConnectService(requestTransport: { _, raw, _, _ in
                #expect(URLComponents(string: raw)?.path == "/v1/builds")
                return self.response(mismatch)
            })
            await #expect(throws: ASCError.self) {
                try await service.fetchVersionIconURL(appId: app.id, version: version, attachedBuild: nil)
            }
        }
    }

    @Test func publishedAppKeepsApplesExactIconRelationship() async throws {
        let encoded = Data("build store APP_STORE false".utf8).base64EncodedString()
        let published = ASCApp(id: app.id, attributes: app.attributes,
            relationships: .init(appStoreIcon: .init(data: .init(id: encoded, type: "appStoreIcons"))))
        var paths = [String]()
        let service = AppStoreConnectService(requestTransport: { _, raw, _, _ in
            let path = try #require(URLComponents(string: raw)?.path)
            paths.append(path)
            if path == "/v1/appStoreVersions/store/build" {
                return self.response(#"{"data":{"id":"published","attributes":{"version":"24"}}}"#)
            }
            return self.response(self.icons)
        })
        let url = try await service.fetchAppStoreIconURL(app: published)
        #expect(url?.absoluteString == "https://example.org/unmasked-1024.png")
        #expect(paths == ["/v1/appStoreVersions/store/build", "/v1/builds/published/icons"])
    }

    @Test func attachedBuildStaysAuthoritativeAndItsTokenRetainsNativeSize() async throws {
        let attached = try JSONDecoder().decode(ASCBuildListResponse.self, from: Data(upload().utf8)).builds[0]
        for status in [200, 403] {
            let service = AppStoreConnectService(requestTransport: { _, raw, _, _ in
                #expect(URLComponents(string: raw)?.path == "/v1/builds/build/icons")
                return self.response(#"{"data":[]}"#, status: status)
            })
            let url = try await service.fetchVersionIconURL(appId: app.id, version: version, attachedBuild: attached)
            #expect(url?.absoluteString == "https://example.org/token-152.png")
        }
    }

    @Test func emptyAndInaccessibleAssetDataAreDistinguished() async throws {
        let build = try JSONDecoder().decode(ASCBuild.self, from: Data(#"{"id":"attached","attributes":{"version":"1"}}"#.utf8))
        let empty = AppStoreConnectService(requestTransport: { _, _, _, _ in self.response(#"{"data":[]}"#) })
        #expect(try await empty.fetchVersionIconURL(appId: app.id, version: version, attachedBuild: build) == nil)
        #expect(try await empty.fetchAppStoreIconURL(app: app) == nil)
        let unavailable = AppStoreConnectService(requestTransport: { _, _, _, _ in self.response("", status: 503) })
        await #expect(throws: ASCError.self) {
            try await unavailable.fetchVersionIconURL(appId: app.id, version: version, attachedBuild: build)
        }
    }
}

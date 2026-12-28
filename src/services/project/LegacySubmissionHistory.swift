// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

/// Earlier app projects saved release reports before Blitz wrote its own
/// receipts. Only read fixed, version-scoped locations in the linked checkout.
enum LegacySubmissionHistory {
    private struct Target: Decodable {
        let appId, bundleId, platform, buildId: String
    }
    private struct Upload: Decodable {
        let uploaded: Bool
        let buildId: String
    }
    private struct Package: Decodable {
        let CFBundleIdentifier, CFBundleVersion, CFBundleShortVersionString: String
    }
    private struct Readback: Decodable {
        let buildId, state: String
    }
    private struct Source: Decodable {
        let revision: String
        let dirty: Bool
        let unrelatedChanges, uncommittedOnly: [String]?

        var hasUnverifiedChanges: Bool {
            let paths = (unrelatedChanges ?? []) + (uncommittedOnly ?? [])
            // Some project agents explicitly recorded their own untracked
            // instructions. No other exception to a dirty archive is inferred.
            if paths.isEmpty { return dirty }
            return !paths.allSatisfy { $0 == "AGENTS.md" || $0 == "CLAUDE.md" }
        }
    }

    private struct Record: Decodable {
        let target: Target
        let submissionId, submissionState: String
        let status, state, stage, appleState: String?
        let appId, bundleId, platform, buildId: String?
        let marketingVersion, version, buildNumber: String?
        let sourceCommit: String?
        let package: Package?
        let upload, uploadReceipt: Upload?
        let storeReadback: Readback?
        let appleVerified, dirty: Bool?

        // The formats use either a full SHA or a structured checkout, and
        // either an ISO date or a Foundation reference-date timestamp.
        let source: Checkout?
        let submittedDate: Timestamp

        enum Checkout: Decodable {
            case revision(String), checkout(Source)
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let sha = try? value.decode(String.self) { self = .revision(sha) }
                else { self = .checkout(try value.decode(Source.self)) }
            }
        }

        struct Timestamp: Decodable {
            let valid: Bool
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let seconds = try? value.decode(Double.self) {
                    valid = seconds.isFinite && seconds > 0
                } else {
                    let text = try value.decode(String.self)
                    valid = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)) != nil ||
                        (try? Date.ISO8601FormatStyle().parse(text)) != nil
                }
            }
        }

        func match(_ request: DashboardBuildHistory, number: String, id: String) -> BuildSource? {
            guard target.appId == request.appID, target.bundleId == request.project.bundleID,
                  target.platform == request.project.platform?.ascPlatformValue, target.buildId == id,
                  appId == nil || appId == target.appId, bundleId == nil || bundleId == target.bundleId,
                  platform == nil || platform == target.platform, buildId == nil || buildId == id,
                  version == nil || version == request.store.version,
                  marketingVersion == nil || marketingVersion == request.store.version,
                  buildNumber == nil || buildNumber == number,
                  !submissionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, submittedDate.valid,
                  ["WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES", "COMPLETE"].contains(submissionState),
                  ASCReleaseStatus.hasAppReviewEvidence(appleState ?? status ?? ""),
                  [state, status, stage].compactMap({ $0 }).allSatisfy({ $0 == "submitted" || ASCReleaseStatus.hasAppReviewEvidence($0) }),
                  [upload, uploadReceipt].compactMap({ $0 }).allSatisfy({ $0.uploaded && $0.buildId == id }),
                  appleVerified != false else { return nil }

            if let readback = storeReadback {
                guard readback.buildId == id, ASCReleaseStatus.hasAppReviewEvidence(readback.state) else { return nil }
            }
            if let package {
                guard package.CFBundleIdentifier == target.bundleId, package.CFBundleVersion == number,
                      package.CFBundleShortVersionString == request.store.version else { return nil }
            }

            let revision: String
            var unverified = dirty == true
            switch source {
            case .checkout(let checkout):
                revision = checkout.revision
                unverified = unverified || checkout.hasUnverifiedChanges
            case .revision(let sha):
                guard appleVerified == true, uploadReceipt != nil else { return nil }
                revision = sha
            case nil:
                guard let sourceCommit, package != nil, upload != nil else { return nil }
                revision = sourceCommit
            }
            guard ProjectGit.validCommit(revision), sourceCommit == nil || sourceCommit == revision else { return nil }
            return BuildSource(appID: target.appId, bundleID: target.bundleId, platform: target.platform,
                version: request.store.version, buildNumber: number, commit: revision, dirty: unverified, buildID: id)
        }
    }

    static func records(git: ProjectGit, request: DashboardBuildHistory, number: String, buildID: String) async throws -> [BuildSource] {
        let version = request.store.version
        let root = git.root.appendingPathComponent(".blitz")
        guard BuildArtifactMetadata.numericComponents(version) != nil,
              BuildArtifactMetadata.numericComponents(number) != nil, isDirectory(root) else { return [] }
        let suffix = "\(version)-\(number)"
        var files = [root.appendingPathComponent("release-\(suffix).json")]
        for (folder, file) in [("store-\(suffix)", "release-record.json"),
                               ("release-\(suffix)", "release-report.json"), ("release-\(version)", "release-report.json")] {
            let directory = root.appendingPathComponent(folder)
            if isDirectory(directory) { files.append(directory.appendingPathComponent(file)) }
        }

        var records: [BuildSource] = []
        for url in files {
            try Task.checkCancellation()
            guard let report = BuildSourceHistory.read(Record.self, at: url),
                  let match = report.match(request, number: number, id: buildID) else { continue }
            // A folder name is not evidence for reports without version fields.
            if report.buildNumber == nil || (report.version == nil && report.marketingVersion == nil) {
                guard let info = try await historicalVersion(git, request.project, match.commit),
                      info.version == version, info.buildNumber == number else { continue }
            }
            records.append(match)
        }
        return records
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink == false
    }

    private static func historicalVersion(_ git: ProjectGit, _ project: DashboardLocalVersionRequest,
                                          _ revision: String) async throws -> DashboardVersionInfo? {
        let listing = try await git.run(["ls-tree", "-r", "--name-only", "-z", revision, "--", "."])
        let files = listing.split(separator: "\0").filter {
            $0.hasSuffix(".xcodeproj/project.pbxproj") || $0.hasSuffix(".xcodeproj/project.xcproj")
        }
        guard (1...8).contains(files.count) else { return nil }
        var apps: [XcodeProjectDiscovery.ApplicationConfiguration] = []
        for path in files {
            let text = try await git.run(["cat-file", "blob", "\(revision):./\(path)"])
            let projectURL = git.root.appendingPathComponent(String(path)).deletingLastPathComponent()
            apps += XcodeProjectDiscovery.historicalConfigurations(data: Data(text.utf8), projectURL: projectURL,
                modern: path.hasSuffix(".xcproj"))
        }
        return project.version(in: apps)
    }
}

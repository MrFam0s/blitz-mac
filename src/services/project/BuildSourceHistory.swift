// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import CryptoKit
import Foundation

/// A build number alone is not unique. Apple can even attach a TestFlight
/// build to a draft whose marketing version differs from the binary's.
struct BuildSource: Codable, Equatable, Sendable {
    let appID: String
    let bundleID: String
    let platform: String
    let version: String
    let buildNumber: String
    let commit: String
    let dirty: Bool
    var artifactSHA256: String?
    var uploadID: String?
    var buildID: String?

    func matches(app: String, bundle: String, platform code: String, number: String) -> Bool {
        appID == app && bundleID == bundle && platform == code && buildNumber == number
    }
}

/// Receipts are local, optional evidence. No metadata failure may fail a
/// successful export, delay a retry decision, or initiate a second upload.
struct BuildSourceHistory: Sendable {
    let root: URL
    init(root: URL = BlitzPaths.buildHistory) { self.root = root }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func directory(_ app: String, _ bundle: String, _ platform: String, _ build: String) -> URL {
        let key = [app, bundle, platform, build].joined(separator: "\u{0}")
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(name, isDirectory: true)
    }

    private func save(_ source: BuildSource) throws {
        let dir = directory(source.appID, source.bundleID, source.platform, source.buildNumber)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(source)
        // Different exports of the same version must never overwrite one another.
        try data.write(to: dir.appendingPathComponent(UUID().uuidString + ".json"), options: .atomic)
    }

    static func read<T: Decodable>(_ type: T.Type, at file: URL) -> T? {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size <= 1_048_576,
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func records(app: String, bundle: String, platform: String, number: String) -> [BuildSource] {
        let dir = directory(app, bundle, platform, number)
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap { Self.read(BuildSource.self, at: $0) }
            .filter { $0.matches(app: app, bundle: bundle, platform: platform, number: number) }
    }

    @discardableResult
    func exported(appID: String, metadata: BuildArtifactMetadata, artifact: URL,
                  before: ProjectGit.Snapshot?, after: ProjectGit.Snapshot?) throws -> BuildSource? {
        guard let before, let after, before.commit == after.commit else { return nil }
        let source = BuildSource(appID: appID, bundleID: metadata.bundleID, platform: metadata.platform.ascPlatformValue,
            version: metadata.shortVersion, buildNumber: metadata.buildNumber, commit: before.commit,
            dirty: before.dirty || after.dirty, artifactSHA256: try Self.digest(artifact))
        try save(source)
        return source
    }

    /// The upload can occur on a different day, checkout or branch. Never
    /// assign the uploading process's HEAD to a prebuilt file.
    func uploaded(appID: String, metadata: BuildArtifactMetadata, snapshot: URL,
                  uploadID: String?, buildID: String?) throws {
        guard buildID != nil || uploadID != nil else { return }
        let records = records(app: appID, bundle: metadata.bundleID,
            platform: metadata.platform.ascPlatformValue, number: metadata.buildNumber)
        guard !records.isEmpty else { return }
        let digest = try Self.digest(snapshot)
        let matches = records.filter { $0.artifactSHA256 == digest && $0.version == metadata.shortVersion }
        guard var source = matches.first, matches.allSatisfy({ $0.commit == source.commit }) else { return }
        source = matches.first(where: \.dirty) ?? source
        source.uploadID = uploadID
        source.buildID = buildID
        try save(source)
    }
}

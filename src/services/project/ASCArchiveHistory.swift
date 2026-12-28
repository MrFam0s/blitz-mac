// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Foundation

/// Read the official ASC CLI's JSON receipts, never a command, script or
/// artifact path supplied by a checkout. Sessions must use separate folders.
enum ASCArchiveHistory {
    private struct Checkout: Decodable { let revision: String; let dirty: Bool }
    private struct Artifact: Decodable {
        let archive_path: String
        let bundle_id: String
        let version: String
        let build_number: String
        let projectCheckout: Checkout?
        let ipa_path: String?
        let pkg_path: String?
    }
    private struct Upload: Decodable {
        let uploaded: Bool
        let buildId: String?
        let uploadId: String
        let fileName: String
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink == false
    }

    static func records(project: URL, app: String, bundle: String, platform: String, number: String) -> [BuildSource] {
        let blitz = project.appendingPathComponent(".blitz")
        let directory = blitz.appendingPathComponent("build-history")
        // Directory enumeration can canonicalize /var to /private/var on
        // macOS. Check each component itself, not path spelling.
        guard isDirectory(blitz), isDirectory(directory),
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]) else { return [] }
        let prefix = "\(app)-\(platform)-\(number)-"
        return urls.filter { $0.lastPathComponent.hasPrefix(prefix) }.compactMap { folder in
            guard isDirectory(folder),
                  let archive = BuildSourceHistory.read(Artifact.self, at: folder.appendingPathComponent("archive.json")),
                  archive.bundle_id == bundle, archive.build_number == number,
                  let checkout = archive.projectCheckout, ProjectGit.validCommit(checkout.revision) else { return nil }
            var source = BuildSource(appID: app, bundleID: bundle, platform: platform, version: archive.version,
                buildNumber: number, commit: checkout.revision, dirty: checkout.dirty)
            guard let export = BuildSourceHistory.read(Artifact.self, at: folder.appendingPathComponent("export.json")),
                  archive.archive_path == export.archive_path, !archive.archive_path.isEmpty,
                  export.bundle_id == bundle, export.build_number == number, export.version == archive.version,
                  let path = platform == "MAC_OS" ? export.pkg_path : export.ipa_path,
                  let upload = BuildSourceHistory.read(Upload.self, at: folder.appendingPathComponent("upload.json")),
                  upload.uploaded, !upload.fileName.isEmpty, upload.fileName == (path as NSString).lastPathComponent
            else { return source }
            source.uploadID = upload.uploadId
            source.buildID = upload.buildId
            return source
        }
    }
}

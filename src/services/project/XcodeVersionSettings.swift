import Foundation

/// Read a simple target xcconfig for the dashboard. Never search by filename,
/// follow includes, invoke a build or expand variables from the environment.
enum XcodeVersionSettings {
    static func read(reference: String, objects: [String: [String: Any]], mainGroup: String,
                     root: URL, overrides: [String: Any]) -> [String: Any]? {
        guard let url = fileURL(reference: reference, objects: objects, mainGroup: mainGroup, root: root),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= 256 * 1024,
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var base: [String: String] = [:]
        for raw in contents.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") { continue }
            // Includes, conditional keys, continuations and duplicates need Xcode.
            guard let separator = line.firstIndex(of: "="), !line.hasSuffix("\\"),
                  !line.contains("/*"), !line.contains("*/") else { return nil }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil,
                  base[key] == nil else { return nil }
            let value = line[line.index(after: separator)...].components(separatedBy: "//")[0]
            base[key] = value.trimmingCharacters(in: .whitespaces)
        }

        var settings = overrides
        let keys = ["PRODUCT_BUNDLE_IDENTIFIER", "MARKETING_VERSION", "CURRENT_PROJECT_VERSION",
                    "SDKROOT", "SUPPORTED_PLATFORMS", "SUPPORTS_MACCATALYST",
                    "IPHONEOS_DEPLOYMENT_TARGET", "MACOSX_DEPLOYMENT_TARGET"]
        for key in keys where settings[key] == nil { settings[key] = base[key] }
        // A single, literal bundle-ID alias is common in shared app/test configs.
        // An explicitly configured target setting has priority over the file.
        let identity = "PRODUCT_BUNDLE_IDENTIFIER"
        if let value = settings[identity] as? String,
           (value.hasPrefix("$(") && value.hasSuffix(")")) || (value.hasPrefix("${") && value.hasSuffix("}")) {
            let alias = String(value.dropFirst(2).dropLast())
            guard let literal = base[alias], !overrides.keys.contains(where: { $0.hasPrefix(alias + "[") }) else { return nil }
            settings[identity] = overrides[alias] ?? literal
        }
        return settings
    }

    private static func fileURL(reference: String, objects: [String: [String: Any]], mainGroup: String,
                                root: URL) -> URL? {
        guard objects[reference]?["isa"] as? String == "PBXFileReference",
              let path = objects[reference]?["path"] as? String, path.hasSuffix(".xcconfig") else { return nil }
        var id = reference
        var visited = Set<String>()
        var components: [String] = []
        while true {
            guard visited.insert(id).inserted, let object = objects[id] else { return nil }
            let path = object["path"] as? String ?? ""
            guard !path.hasPrefix("/"), !path.contains("$") else { return nil }
            if !path.isEmpty { components.append(path) }
            let tree = object["sourceTree"] as? String ?? "<group>"
            guard tree == "<group>" || tree == "SOURCE_ROOT" else { return nil }
            if id == mainGroup || tree == "SOURCE_ROOT" { break }
            let parents = objects.filter { _, item in
                item["isa"] as? String == "PBXGroup" && (item["children"] as? [String])?.contains(id) == true
            }
            guard parents.count == 1, let parent = parents.keys.first else { return nil }
            id = parent
        }
        let directory = root.standardizedFileURL.resolvingSymlinksInPath()
        let url = directory.appendingPathComponent(components.reversed().joined(separator: "/"))
            .standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(directory.path + "/"), url.pathExtension == "xcconfig" else { return nil }
        return url
    }
}

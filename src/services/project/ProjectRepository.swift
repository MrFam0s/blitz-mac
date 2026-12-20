// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import Darwin
import Foundation

/// Repository for `~/.blitz/projects` metadata and symlink registration.
struct ProjectRepository {
    let baseDirectory: URL
    private var metadataHydrator: ProjectMetadataHydrator { ProjectMetadataHydrator() }

    func listProjects() async -> [Project] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }

        var projects: [Project] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        for entry in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }

            let metadataFile = metadataURL(for: entry.lastPathComponent)
            guard let data = try? Data(contentsOf: metadataFile),
                  let decodedMetadata = try? decoder.decode(BlitzProjectMetadata.self, from: data) else {
                continue
            }

            let hydrated = hydratedMetadataIfNeeded(
                decodedMetadata,
                projectId: entry.lastPathComponent,
                projectDirectory: entry
            )

            projects.append(
                Project(
                    id: entry.lastPathComponent,
                    metadata: hydrated,
                    path: entry.path
                )
            )
        }

        return projects.sorted { ($0.metadata.lastOpenedAt ?? .distantPast) > ($1.metadata.lastOpenedAt ?? .distantPast) }
    }

    func readMetadata(projectId: String) -> BlitzProjectMetadata? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: metadataURL(for: projectId)),
              let metadata = try? decoder.decode(BlitzProjectMetadata.self, from: data) else {
            return nil
        }

        return hydratedMetadataIfNeeded(
            metadata,
            projectId: projectId,
            projectDirectory: baseDirectory.appendingPathComponent(projectId)
        )
    }

    /// Reserves the destination exclusively before the first metadata write.
    func createProject(metadata: BlitzProjectMetadata) throws -> String {
        let reserved = try ProjectCreationReservation.reserve(name: metadata.name, in: baseDirectory)
        try writeMetadataToDirectory(reserved.directory, metadata: metadata)
        return reserved.id
    }

    func readMetadataFromDirectory(_ directory: URL) throws -> BlitzProjectMetadata? {
        let file = directory.appendingPathComponent(".blitz/project.json")
        do {
            _ = try FileManager.default.attributesOfItem(atPath: file.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BlitzProjectMetadata.self, from: Data(contentsOf: file))
    }

    /// Re-import only changes choices visible in the import form, never the saved name or unrelated settings.
    func metadataForImport(directory: URL, type: ProjectType, platform: ProjectPlatform, selectedBundleID: String?,
                           releaseTargetId: String? = nil, addingReleaseTarget: Bool = false,
                           selectedBuildSettings: BuildSettings? = nil) throws -> BlitzProjectMetadata {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProjectSetupService.SetupError(message: L10n.tr("Wähle zum Importieren einen vorhandenen Projektordner aus."))
        }
        var metadata = try readMetadataFromDirectory(directory) ?? BlitzProjectMetadata(
            name: directory.lastPathComponent, type: type, platform: platform, createdAt: Date()
        )
        metadata.type = type
        let selected = selectedBundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if addingReleaseTarget {
            guard let selected, !selected.isEmpty else { throw ProjectReleaseTargetError.invalid }
            let target = ProjectReleaseTarget(platform: platform, bundleIdentifier: selected,
                buildSettings: selectedBuildSettings)
            try metadata.upsertReleaseTarget(target)
        } else {
            let target = try metadata.resolveReleaseTarget(id: releaseTargetId)
            try metadata.selectReleaseTarget(id: target.id)
            if let binding = target.storeBinding,
               let selected, !selected.isEmpty, selected != binding.bundleIdentifier {
                throw ProjectReleaseTargetError.boundIdentity
            }
            metadata.platform = platform
            if let selected, !selected.isEmpty { metadata.bundleIdentifier = selected }
            if let selectedBuildSettings { metadata.buildSettings = selectedBuildSettings }
        }
        metadata.lastOpenedAt = Date()
        return metadataHydrator.hydrate(metadata, projectDirectory: directory).metadata
    }

    func writeMetadata(projectId: String, metadata: BlitzProjectMetadata) throws {
        try writeMetadataToDirectory(baseDirectory.appendingPathComponent(projectId), metadata: metadata)
    }

    func writeMetadataToDirectory(_ dir: URL, metadata: BlitzProjectMetadata) throws {
        let blitzDir = dir.appendingPathComponent(".blitz")
        try FileManager.default.createDirectory(at: blitzDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var migrated = metadata
        migrated.materializeReleaseTargets()
        try migrated.validateReleaseTargetConfiguration()
        let encoded = try encoder.encode(migrated)
        let file = blitzDir.appendingPathComponent("project.json")
        try ProjectMetadataAccess.locked(blitzDir) {
            var json = try ProjectMetadataAccess.object(encoded)
            if FileManager.default.fileExists(atPath: file.path) {
                let current = try ProjectMetadataAccess.object(Data(contentsOf: file))
                // Only ProjectSimulatorStore edits existing selections. A stale non-simulator
                // write (e.g. lastOpenedAt) must not resurrect the previous UDID.
                for key in ProjectMetadataAccess.keys { json[key] = current[key] }
                let known = Set(BlitzProjectMetadata.CodingKeys.allCases.map(\.rawValue))
                for (key, value) in current where !known.contains(key) { json[key] = value }
            }
            try ProjectMetadataAccess.encode(json).write(to: file, options: .atomic)
        }
    }

    func deleteProject(projectId: String) throws {
        let projectDir = baseDirectory.appendingPathComponent(projectId)
        let path = projectDir.path
        var isSymlink = false
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           attrs[.type] as? FileAttributeType == .typeSymbolicLink {
            isSymlink = true
        }

        if isSymlink {
            unlink(path)
        } else {
            try FileManager.default.removeItem(at: projectDir)
        }
    }

    /// Validates `.blitz/project.json` exists, registers a symlink under
    /// `~/.blitz/projects/` if needed, and returns the project ID.
    func openProject(at url: URL) throws -> String {
        let metadataFile = url.appendingPathComponent(".blitz/project.json")
        guard FileManager.default.fileExists(atPath: metadataFile.path) else {
            throw ProjectOpenError.notABlitzProject
        }

        var folderName = url.lastPathComponent
        let existingDir = baseDirectory.appendingPathComponent(folderName)

        if FileManager.default.fileExists(atPath: existingDir.path) {
            let resolvedExisting = existingDir.resolvingSymlinksInPath().path
            let resolvedNew = url.resolvingSymlinksInPath().path
            if resolvedExisting == resolvedNew {
                updateLastOpened(projectId: folderName)
                return folderName
            }

            var counter = 2
            while FileManager.default.fileExists(
                atPath: baseDirectory.appendingPathComponent("\(folderName)-\(counter)").path
            ) {
                counter += 1
            }
            folderName = "\(folderName)-\(counter)"
        }

        let symlinkDir = baseDirectory.appendingPathComponent(folderName)
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: url)

        updateLastOpened(projectId: folderName)
        return folderName
    }

    func updateLastOpened(projectId: String) {
        guard var metadata = readMetadata(projectId: projectId) else { return }
        metadata.lastOpenedAt = Date()
        do {
            try writeMetadata(projectId: projectId, metadata: metadata)
        } catch {
            print("[ProjectRepository] Failed to update lastOpenedAt for \(projectId): \(error)")
        }
    }

    func clearRecentProjects() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }

        for entry in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let projectId = entry.lastPathComponent
            guard var metadata = readMetadata(projectId: projectId) else { continue }
            metadata.lastOpenedAt = nil
            try? writeMetadata(projectId: projectId, metadata: metadata)
        }
    }

    private func metadataURL(for projectId: String) -> URL {
        baseDirectory
            .appendingPathComponent(projectId)
            .appendingPathComponent(".blitz/project.json")
    }

    private func hydratedMetadataIfNeeded(
        _ metadata: BlitzProjectMetadata,
        projectId: String,
        projectDirectory: URL
    ) -> BlitzProjectMetadata {
        let result = metadataHydrator.hydrate(metadata, projectDirectory: projectDirectory)
        if result.didChange {
            try? writeMetadata(projectId: projectId, metadata: result.metadata)
        }
        return result.metadata
    }
}

enum ProjectOpenError: LocalizedError {
    case notABlitzProject

    var errorDescription: String? {
        switch self {
        case .notABlitzProject:
            return L10n.tr("Kein Blitz-Neo-Projekt. Der ausgewählte Ordner enthält keine Datei .blitz/project.json. Füge externe Projekte über „Importieren“ hinzu.")
        }
    }
}

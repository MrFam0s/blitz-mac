import Foundation

extension MCPExecutor {
    // MARK: - Project Tools

    func executeProjectList() async -> [String: Any] {
        await appState.projectManager.loadProjects()
        let projects = await MainActor.run {
            appState.projectManager.projects.map { project -> [String: Any] in
                ["id": project.id, "name": project.name, "path": project.path, "type": project.type.rawValue]
            }
        }
        return mcpJSON(["projects": projects])
    }

    func executeProjectGetActive() async -> [String: Any] {
        let result = await MainActor.run { () -> [String: Any]? in
            guard let project = appState.activeProject else { return nil }
            return ["id": project.id, "name": project.name, "path": project.path, "type": project.type.rawValue]
        }
        if let result {
            return mcpJSON(result)
        }
        return mcpText("No active project")
    }

    func executeProjectOpen(_ args: [String: Any]) async throws -> [String: Any] {
        guard let projectId = args["projectId"] as? String else {
            throw MCPServerService.MCPError.invalidToolArgs
        }
        let storage = ProjectStorage()
        storage.updateLastOpened(projectId: projectId)
        await MainActor.run { appState.activeProjectId = projectId }
        await appState.projectManager.loadProjects()
        return mcpText("Opened project: \(projectId)")
    }

    func executeProjectCreate(_ args: [String: Any]) async throws -> [String: Any] {
        guard let name = args["name"] as? String,
              let typeStr = args["type"] as? String else {
            throw MCPServerService.MCPError.invalidToolArgs
        }

        let storage = ProjectStorage()
        guard let projectType = ProjectType(rawValue: typeStr), projectType != .flutter,
              let platform = ProjectPlatform(rawValue: (args["platform"] as? String) ?? "iOS"),
              platform == .iOS || projectType == .swift else {
            throw MCPServerService.MCPError.invalidToolArgs
        }
        let metadata = BlitzProjectMetadata(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            type: projectType,
            platform: platform,
            createdAt: Date(),
            lastOpenedAt: Date()
        )
        guard await MainActor.run(body: { !appState.projectSetup.isSettingUp }) else {
            return mcpText("Another project is being created. Wait for it to finish before creating a new project.")
        }
        let projectId = try storage.createProject(metadata: metadata)
        let projectDir = storage.baseDirectory.appendingPathComponent(projectId)
        let (whitelistBlitzMCP, allowASCCLICalls) = await MainActor.run {
            (
                SettingsService.shared.whitelistBlitzMCPTools,
                SettingsService.shared.allowASCCLICalls
            )
        }
        storage.ensureMCPConfig(
            projectId: projectId,
            whitelistBlitzMCP: whitelistBlitzMCP,
            allowASCCLICalls: allowASCCLICalls
        )
        await appState.projectManager.loadProjects()

        await MainActor.run { appState.activeProjectId = projectId }
        // Scaffold the project reserved by this call, never the current selection after a delay.
        let errorMsg = await appState.projectSetup.setup(
            projectId: projectId,
            projectName: metadata.name,
            projectPath: projectDir.path,
            projectType: projectType,
            platform: platform
        )
        if let errorMsg {
            return mcpText("Created project '\(name)' but setup failed: \(errorMsg)")
        }
        await appState.projectManager.loadProjects()
        return mcpText("Created project '\(name)' (type: \(typeStr), id: \(projectId)) — setup complete")
    }

    func executeProjectImport(_ args: [String: Any]) async throws -> [String: Any] {
        guard let path = args["path"] as? String else {
            throw MCPServerService.MCPError.invalidToolArgs
        }

        let url = URL(fileURLWithPath: path)
        let storage = ProjectStorage()
        let projectId = try storage.openProject(at: url)
        let (whitelistBlitzMCP, allowASCCLICalls) = await MainActor.run {
            (
                SettingsService.shared.whitelistBlitzMCPTools,
                SettingsService.shared.allowASCCLICalls
            )
        }
        storage.ensureMCPConfig(
            projectId: projectId,
            whitelistBlitzMCP: whitelistBlitzMCP,
            allowASCCLICalls: allowASCCLICalls
        )
        await appState.projectManager.loadProjects()
        await MainActor.run { appState.activeProjectId = projectId }

        return mcpText("Imported project from '\(path)' (id: \(projectId))")
    }

    func executeProjectClose() async -> [String: Any] {
        await MainActor.run {
            appState.activeProjectId = nil
            appState.activeTab = .dashboard
        }
        return mcpText("Project closed")
    }

    // MARK: - Simulator Tools

    @MainActor
    func executeProjectSimulator(_ name: String, _ arguments: [String: Any]) async throws -> [String: Any] {
        let manager = appState.simulatorManager
        let previous = manager.selectedDeviceID
        let visibleIOS = appState.activeProject?.platform == .iOS ? appState.activeProjectId : nil
        let result = try await manager.simulatorTool(name, arguments, activeProjectID: visibleIOS)
        if name != "simulator_list_devices", name != "simulator_project_status",
           let id = result["projectId"] as? String, id == appState.activeProjectId,
           result["profileId"] as? String == ProjectSimulatorProfile.primary,
           let previous, previous != manager.selectedDeviceID, appState.simulatorStream.isPreviewing(previous) {
            await appState.simulatorStream.stopStreaming()
        }
        return await mcpJSON(result)
    }

    // MARK: - Settings Tools

    func executeSettingsGet() async -> [String: Any] {
        let settings = await MainActor.run { () -> [String: Any] in
            [
                "showCursor": appState.settingsStore.showCursor,
                "cursorSize": appState.settingsStore.cursorSize,
                "defaultSimulatorUDID": appState.settingsStore.defaultSimulatorUDID ?? ""
            ]
        }
        return mcpJSON(settings)
    }

    func executeSettingsUpdate(_ args: [String: Any]) async -> [String: Any] {
        await MainActor.run {
            if let cursor = args["showCursor"] as? Bool { appState.settingsStore.showCursor = cursor }
            if let size = args["cursorSize"] as? Double { appState.settingsStore.cursorSize = size }
        }
        return mcpText("Settings updated")
    }

    func executeSettingsSave() async -> [String: Any] {
        await MainActor.run { appState.settingsStore.save() }
        return mcpText("Settings saved to disk")
    }
}

extension SimulatorManager {
    func simulatorTool(_ name: String, _ args: [String: Any], activeProjectID: String?) async throws -> [String: Any] {
        let listing = name == "simulator_list_devices"
        let selecting = name == "simulator_select_device"
        let keys = ["projectId", "profileId"] + (selecting ? ["udid", "purpose", "pinnedRuntime"] : [])
        guard args.allSatisfy({ keys.contains($0.key) && $0.value is String }) else {
            throw MCPServerService.MCPError.invalidToolArgs
        }
        let profileID = args["profileId"] as? String ?? ProjectSimulatorProfile.primary
        guard let id = args["projectId"] as? String ?? (listing ? activeProjectID : nil) else {
            guard listing, args.isEmpty else { throw MCPServerService.MCPError.invalidToolArgs }
            let choices = try await coordinator.service.inventory().choices(minimum: nil)
            return ["devices": choices.map { $0.simulatorPayload.merging(["isSelectedForProject": false]) { _, v in v } }]
        }
        let operation: SimulatorOperation
        switch name {
        case "simulator_project_status", "simulator_list_devices": operation = .status
        case "simulator_start": operation = .start
        case "simulator_repair": operation = .repair
        case "simulator_select_device":
            let purpose = (args["purpose"] as? String).flatMap(ProjectSimulatorProfile.Purpose.init(rawValue:))
            guard let udid = args["udid"] as? String, args["purpose"] == nil || purpose != nil else {
                throw MCPServerService.MCPError.invalidToolArgs
            }
            operation = .select(udid: udid, purpose: purpose, pinnedRuntime: args["pinnedRuntime"] as? String)
        default: throw MCPServerService.MCPError.invalidToolArgs
        }
        do {
            let project = try coordinator.store.registered(id)
            let result = try await perform(operation, project: project, profileID: profileID)
            var response = result.payload
            if listing {
                response["choices"] = nil
                response["devices"] = result.choices.map { device in
                    var item = device.simulatorPayload
                    item["isSelectedForProject"] = result.action == .none && result.device?.udid == device.udid
                    return item
                }
            }
            return response
        } catch {
            let reason = SimulatorProblem.classify(error)
            guard operation == .status, reason == .permission || reason == .changed || reason == .transition else {
                throw reason
            }
            return ["projectId": id, "profileId": profileID, "diagnosis": reason.rawValue,
                    "message": reason.message, "proposedAction": "retry", "devices": [], "choices": []]
        }
    }
}

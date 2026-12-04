import Foundation
import AppKit

struct TerminalStartupProcess {
    let executable: String
    let args: [String]
    let execName: String?
}

/// A multiline request must reach the interactive agent as one paste, followed
/// by one Enter. Never type it line-by-line or route it through a shell command.
enum TerminalAgentPromptInput {
    static func bytes(for prompt: String) -> [UInt8] {
        let normalized = prompt.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let text = normalized.unicodeScalars.map { scalar -> String in
            if (scalar.value < 0x20 && scalar != "\n" && scalar != "\t") || scalar.value == 0x7f {
                // Untrusted names/paths may contain control characters. Keep
                // them visible without allowing an embedded paste terminator.
                return String(format: "\\u%04X", scalar.value)
            }
            return String(scalar)
        }.joined()
        return Array(("\u{1b}[200~" + text + "\u{1b}[201~\r").utf8)
    }
}

/// Opening the panel is navigation, not a new task. Codex owns history lookup
/// and its no-history fallback; Blitz only supplies the real project directory.
struct TerminalOpeningOptions {
    let projectPath: String?
    let prompt: String?
    let resumeLastSession: Bool

    init(projectPath: String?, agent: AIAgent, defaultPrompt: String?) {
        let directory = Self.canonicalProjectDirectory(projectPath)
        self.projectPath = directory
        self.prompt = agent == .codex ? nil : defaultPrompt
        self.resumeLastSession = agent == .codex && directory != nil
    }

    // The shared workspace provides Blitz routing for an unlinked Store app or the dashboard.
    // It is only a working directory, never a project identifier for Codex resume.
    static func workingDirectory(for projectPath: String?, agentSession: Bool = true) -> String {
        projectPath ?? (agentSession ? BlitzPaths.mcps.path : FileManager.default.homeDirectoryForCurrentUser.path)
    }

    static func canonicalProjectDirectory(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return url.path
    }

    static func codexReuseKey(projectPath: String?, agent: AIAgent) -> String? {
        guard agent == .codex, let path = canonicalProjectDirectory(projectPath) else { return nil }
        return "terminal:codex:\(path)"
    }
}

/// Prefer an installed monospace Nerd Font so shell prompt icons and Powerline
/// separators render without installing fonts or changing the user's shell.
@MainActor
enum TerminalFont {
    static let resolved: NSFont = {
        let names = ["JetBrainsMonoNFM-Regular", "MesloLGS-NF-Regular",
                     "HackNFM-Regular", "FiraCodeNFM-Reg"]
        for name in names {
            if let font = NSFont(name: name, size: 13) { return font }
        }
        return NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    }()
}

/// A single terminal session backed by a pseudo-terminal process.
/// The `terminalView` is created once and reused across show/hide cycles.
@MainActor
final class TerminalSession: Identifiable {
    let id = UUID()
    var title: String
    let terminalView: BlitzTerminalView
    private(set) var isTerminated = false

    init(
        title: String,
        projectPath: String?,
        startupProcess: TerminalStartupProcess? = nil,
        onTerminated: @escaping (UUID) -> Void,
        onTitleChanged: @escaping (UUID, String) -> Void
    ) {
        self.title = title

        let termView = BlitzTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        termView.nativeBackgroundColor = NSColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
        termView.nativeForegroundColor = NSColor.white
        termView.font = TerminalFont.resolved
        self.terminalView = termView

        let sessionId = id
        termView.onProcessTerminated = { _ in onTerminated(sessionId) }
        termView.onTitleChanged = { newTitle in onTitleChanged(sessionId, newTitle) }

        let directory = projectPath.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        let cwd = TerminalOpeningOptions.workingDirectory(for: directory, agentSession: startupProcess != nil)

        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var env = ProcessInfo.processInfo.environment
        if startupProcess != nil {
            env = LoginShellEnvironment.mergedEnvironment(
                baseEnvironment: env,
                shellPath: shell
            )
        }
        env["TERM"] = "xterm-256color"
        let authEnvironment = ASCAuthBridge().environmentOverrides(
            forLaunchPath: startupProcess == nil ? projectPath : cwd,
            baseEnvironment: env
        )
        for (key, value) in authEnvironment {
            env[key] = value
        }
        if startupProcess != nil {
            for (key, value) in AnalyticsService.agentSessionEnvironment() {
                env[key] = value
            }
        }
        let envPairs = env.map { "\($0.key)=\($0.value)" }

        if let startupProcess {
            // Launch built-in AI sessions directly under the PTY instead of typing into a shell.
            // This removes shell startup noise and avoids parent-shell job-control interference.
            termView.startProcess(
                executable: startupProcess.executable,
                args: startupProcess.args,
                environment: envPairs,
                execName: startupProcess.execName,
                currentDirectory: cwd
            )
        } else {
            let shellName = (shell as NSString).lastPathComponent
            termView.startProcess(
                executable: shell,
                args: ["-l"],
                environment: envPairs,
                execName: "-\(shellName)",
                currentDirectory: cwd
            )
        }
    }

    func terminate() {
        guard !isTerminated else { return }
        isTerminated = true
        terminalView.terminate()
    }

    func markTerminated() {
        isTerminated = true
    }

    func sendAgentPrompt(_ prompt: String) {
        guard !isTerminated else { return }
        let data = TerminalAgentPromptInput.bytes(for: prompt)
        terminalView.send(source: terminalView, data: data[...])
    }

    /// Send a command string to the shell (types it and presses Enter).
    func sendCommand(_ command: String) {
        guard !isTerminated else { return }
        let data = Array((command + "\n").utf8)
        terminalView.send(source: terminalView, data: data[...])
    }
}

/// Manages terminal session lifecycle. Lives on AppState to persist across all views.
@MainActor
@Observable
final class TerminalManager {
    var sessions: [TerminalSession] = []
    var activeSessionId: UUID?

    private var sessionCounter = 0
    private var agentSessionRegistry = AgentSessionRegistry()

    nonisolated static func agentStartupProcess(
        agent: AIAgent,
        prompt: String? = nil,
        skipPermissions: Bool = false,
        resumeLastSession: Bool = false
    ) -> TerminalStartupProcess {
        var commandParts = [shellQuote(agent.cliCommand)]
        // An explicit task always starts fresh, even if a caller also asks to resume.
        if agent == .codex, resumeLastSession, prompt?.isEmpty != false {
            commandParts += [shellQuote("resume"), shellQuote("--last")]
        }
        if skipPermissions, let flag = agent.skipPermissionsFlag {
            commandParts.append(shellQuote(flag))
        }
        if let prompt, !prompt.isEmpty {
            commandParts.append(shellQuote(prompt))
        }

        let script = guardedStartupScript(command: commandParts.joined(separator: " "))

        return TerminalStartupProcess(
            executable: "/bin/sh",
            args: ["-c", script],
            execName: "/bin/sh"
        )
    }

    nonisolated static func guardedStartupScript(command: String) -> String {
        """
        cleanup() {
            status=$?
            trap - EXIT HUP INT TERM
            trap '' HUP INT TERM
            kill -HUP 0 >/dev/null 2>&1 || true
            kill -TERM 0 >/dev/null 2>&1 || true
            wait >/dev/null 2>&1 || true
            exit "$status"
        }
        trap cleanup EXIT HUP INT TERM
        /usr/bin/python3 - <<'PY' &
        import os
        import signal
        import time

        stop = False
        parent_pid = os.getppid()
        leader = os.getpgrp()

        def end(*_):
            global stop
            stop = True

        for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
            signal.signal(sig, end)

        while not stop:
            if os.getppid() != parent_pid:
                break
            try:
                current = os.tcgetpgrp(0)
                if current != leader:
                    os.tcsetpgrp(0, leader)
            except Exception:
                pass
            time.sleep(0.05)
        PY
        \(command)
        """
    }

    nonisolated private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    var activeSession: TerminalSession? {
        guard let id = activeSessionId else { return nil }
        return sessions.first { $0.id == id }
    }

    @discardableResult
    func createSession(projectPath: String?) -> TerminalSession {
        sessionCounter += 1
        let session = TerminalSession(
            title: "Terminal \(sessionCounter)",
            projectPath: projectPath,
            onTerminated: { [weak self] id in
                self?.sessions.first { $0.id == id }?.markTerminated()
            },
            onTitleChanged: { [weak self] id, newTitle in
                self?.sessions.first { $0.id == id }?.title = newTitle
            }
        )
        sessions.append(session)
        activeSessionId = session.id
        return session
    }

    @discardableResult
    func openAgentSession(
        projectPath: String?,
        agent: AIAgent,
        defaultPrompt: String? = nil,
        skipPermissions: Bool = false
    ) -> TerminalSession {
        let options = TerminalOpeningOptions(
            projectPath: projectPath, agent: agent, defaultPrompt: defaultPrompt
        )
        if let key = TerminalOpeningOptions.codexReuseKey(projectPath: options.projectPath, agent: agent),
           let id = agentSessionRegistry.existing(
                for: key,
                activeIDs: Set(sessions.filter { !$0.isTerminated }.map(\.id)),
                preferredID: activeSessionId
           ),
           let existing = sessions.first(where: { $0.id == id }) {
            activeSessionId = id
            return existing
        }
        return createAgentSession(
            projectPath: options.projectPath,
            agent: agent,
            prompt: options.prompt,
            skipPermissions: skipPermissions,
            resumeLastSession: options.resumeLastSession
        )
    }

    @discardableResult
    func createAgentSession(
        projectPath: String?,
        agent: AIAgent,
        prompt: String? = nil,
        skipPermissions: Bool = false,
        reuseKey: String? = nil,
        resumeLastSession: Bool = false
    ) -> TerminalSession {
        if let reuseKey,
           let id = agentSessionRegistry.reuse(
                for: reuseKey,
                activeIDs: Set(sessions.filter { !$0.isTerminated }.map(\.id)),
                prompt: prompt,
                deliverPrompt: { [sessions] id, request in
                    sessions.first(where: { $0.id == id })?.sendAgentPrompt(request)
                }
           ),
           let existing = sessions.first(where: { $0.id == id }) {
            activeSessionId = id
            return existing
        }
        sessionCounter += 1

        let session = TerminalSession(
            title: "\(agent.displayName) \(sessionCounter)",
            projectPath: projectPath,
            startupProcess: Self.agentStartupProcess(
                agent: agent,
                prompt: prompt,
                skipPermissions: skipPermissions,
                resumeLastSession: resumeLastSession
            ),
            onTerminated: { [weak self] id in
                self?.sessions.first { $0.id == id }?.markTerminated()
            },
            onTitleChanged: { [weak self] id, newTitle in
                self?.sessions.first { $0.id == id }?.title = newTitle
            }
        )
        sessions.append(session)
        activeSessionId = session.id
        if let reuseKey { agentSessionRegistry.register(session.id, for: reuseKey) }
        // Explicit AI actions also count as the project's live Codex session.
        if let key = TerminalOpeningOptions.codexReuseKey(projectPath: projectPath, agent: agent) {
            agentSessionRegistry.register(session.id, for: key)
        }
        return session
    }

    func closeSession(_ id: UUID) {
        sessions.first { $0.id == id }?.terminate()
        sessions.removeAll { $0.id == id }
        if activeSessionId == id {
            activeSessionId = sessions.last?.id
        }
    }

    func closeAllSessions() {
        sessions.forEach { $0.terminate() }
        sessions.removeAll()
        activeSessionId = nil
        sessionCounter = 0
    }
}

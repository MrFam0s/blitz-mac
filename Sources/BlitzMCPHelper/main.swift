// Modified for the AmoSystems Blitz Neo maintenance fork (2026).
import AppKit
import BlitzMCPCommon
import Darwin
import Foundation

@main
struct BlitzMCPHelper {
    private static let bundleID = "org.amosystems.BlitzNeo"

    private enum HelperError: LocalizedError {
        case writeFailed, appNotInstalled, launchFailed
        var errorDescription: String? {
            switch self {
            case .writeFailed: return "Could not write the MCP response. Reconcile before retrying."
            case .appNotInstalled: return "Blitz Neo was not found in Applications. Open your installed copy to use this tool."
            case .launchFailed: return "macOS could not open Blitz Neo. Allow this command to open the installed app or open Blitz Neo manually."
            }
        }
    }

    static func main() async {
        let bridge = BlitzMCPBridge(
            socketPath: BlitzMCPTransportPaths.socket.path,
            version: { installedApp?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development" },
            launchApp: launchAppIfNeeded
        )
        let arguments = Array(CommandLine.arguments.dropFirst())
        if !arguments.isEmpty {
            if arguments == ["search-media", "--help"] {
                print(BlitzReleaseCLI.searchMediaHelp)
                return
            }
            if arguments == ["review", "--help"] {
                print(BlitzReleaseCLI.reviewHelp)
                return
            }
            if arguments == ["iap", "--help"] {
                print(BlitzReleaseCLI.iapHelp)
                return
            }
            if arguments == ["--help"] || arguments == ["release", "--help"] {
                print(BlitzReleaseCLI.help)
                return
            }
            do {
                let invocation = try BlitzReleaseCLI.parse(arguments)
                let input: FileHandle
                if invocation.requestPath == "-" { input = .standardInput }
                else { input = try FileHandle(forReadingFrom: URL(fileURLWithPath: invocation.requestPath)) }
                defer { if invocation.requestPath != "-" { try? input.close() } }
                var data = Data()
                while let part = try input.read(upToCount: 65_536), !part.isEmpty {
                    data.append(part)
                    guard data.count <= 1_048_576 else { throw BlitzReleaseCLI.CLIError.oversizedRequest }
                }
                let id = UUID().uuidString
                let request = try BlitzReleaseCLI.request(invocation, data: data, id: id)
                let response = try bridge.sendToolCall(request, named: invocation.tool)
                let output = try BlitzReleaseCLI.output(response: response, id: id, tool: invocation.tool)
                print(output.json)
                if output.failed { exit(1) }
            } catch {
                log(error.localizedDescription)
                exit(1)
            }
            return
        }
        do {
            for try await line in FileHandle.standardInput.bytes.lines {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if let response = bridge.response(to: trimmed) {
                    try writeLine(response, to: STDOUT_FILENO)
                }
            }
        } catch {
            log("MCP helper stopped: \(error.localizedDescription)")
            exit(1)
        }
    }

    private static var installedApp: Bundle? {
        // Launch Services may also know about mounted DMGs and backups.
        let directories = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        return directories.lazy.compactMap { Bundle(url: $0.appendingPathComponent("Blitz Neo.app")) }
            .first { $0.bundleIdentifier == bundleID }
    }

    private static func launchAppIfNeeded() throws {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty { return }
        guard let app = installedApp else { throw HelperError.appNotInstalled }
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-g", app.bundleURL.path]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        do { try launcher.run() } catch { throw HelperError.launchFailed }
        launcher.waitUntilExit()
        guard launcher.terminationStatus == 0 else { throw HelperError.launchFailed }
    }

    private static func log(_ message: String) {
        try? writeLine(message, to: STDERR_FILENO)
    }

    private static func writeLine(_ line: String, to fd: Int32) throws {
        let data = Data((line + "\n").utf8)
        try data.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var bytesWritten = 0
            while bytesWritten < rawBuffer.count {
                let nextPointer = baseAddress.advanced(by: bytesWritten)
                let result = Darwin.write(fd, nextPointer, rawBuffer.count - bytesWritten)
                if result <= 0 {
                    throw HelperError.writeFailed
                }
                bytesWritten += result
            }
        }
    }
}

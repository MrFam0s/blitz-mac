import Darwin
import Foundation
import Testing
import BlitzMCPCommon

struct BlitzMCPTransportTests {
    @Test(arguments: [true, false])
    func largeUTF8ReplySurvivesImmediatePeerClose(fragmented: Bool) async throws {
        let path = "/tmp/blitz-large-\(UUID().uuidString).sock"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { Darwin.close(listener); unlink(path) }
        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            path.withCString { destination.copyBytes(from: UnsafeRawBufferPointer(start: $0, count: path.utf8.count + 1)) }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bound == 0)
        try #require(Darwin.listen(listener, 2) == 0)
        let response = "{\"description\":\"" + String(repeating: "üÖ💡—ß", count: fragmented ? 30_000 : 4_000) + "\"}"
        let server = Task.detached {
            let client = Darwin.accept(listener, nil, nil)
            guard client >= 0 else { return }
            defer { Darwin.close(client) }
            var noSignal: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            // The unfragmented reply fits in the sender's buffer. Closing right
            // after write leaves bytes to drain from a socket whose peer is gone.
            var sendBuffer: Int32 = 262_144
            _ = setsockopt(client, SOL_SOCKET, SO_SNDBUF, &sendBuffer, socklen_t(MemoryLayout<Int32>.size))
            var buffer = [UInt8](repeating: 0, count: 4096)
            _ = Darwin.read(client, &buffer, buffer.count)
            let data = Data((response + "\n").utf8)
            data.withUnsafeBytes { raw in
                var sent = 0
                while sent < raw.count {
                    // The other fixture splits Unicode scalars across chunks.
                    let chunk = fragmented ? min(4093, raw.count - sent) : raw.count - sent
                    let count = Darwin.write(client, raw.baseAddress!.advanced(by: sent), chunk)
                    guard count > 0 else { return }
                    sent += count
                }
            }
        }
        let received = try BlitzMCPTransport.send("{\"method\":\"tools/list\"}", socketPath: path,
            startupTimeout: 2, responseTimeout: 3)
        await server.value
        #expect(received == response)
    }

    @Test func saturatedSocketQueueRespectsStartupDeadline() async throws {
        let path = "/tmp/blitz-backlog-\(UUID().uuidString).sock"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        var queued: [Int32] = []
        defer {
            queued.forEach { Darwin.close($0) }
            Darwin.close(listener)
            unlink(path)
        }
        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            path.withCString { destination.copyBytes(from: UnsafeRawBufferPointer(start: $0, count: path.utf8.count + 1)) }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bound == 0)
        try #require(Darwin.listen(listener, 1) == 0)
        try #require(fcntl(listener, F_SETFL, O_NONBLOCK) == 0)
        var encounteredFullQueue = false
        for _ in 0..<32 {
            let client = socket(AF_UNIX, SOCK_STREAM, 0)
            try #require(client >= 0)
            guard fcntl(client, F_SETFL, O_NONBLOCK) == 0 else {
                Darwin.close(client)
                Issue.record("Could not configure backlog fixture")
                return
            }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(client, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if connected == 0 { queued.append(client) }
            else if errno == EINPROGRESS || errno == EALREADY {
                encounteredFullQueue = true
                queued.append(client)
            } else {
                encounteredFullQueue = true
                Darwin.close(client)
            }
        }
        try #require(!queued.isEmpty && encounteredFullQueue)
        // Unstick the original blocking-connect implementation after one second
        // so this regression fails by elapsed time rather than hanging the suite.
        let drain = Task.detached {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            while true {
                let client = Darwin.accept(listener, nil, nil)
                guard client >= 0 else { return }
                Darwin.close(client)
            }
        }
        let started = ContinuousClock.now
        #expect(throws: BlitzMCPTransport.Failure.self) {
            try BlitzMCPTransport.send("{}", socketPath: path,
                startupTimeout: 0.15, responseTimeout: 0.15)
        }
        let elapsed = ContinuousClock.now - started
        drain.cancel()
        await drain.value
        #expect(elapsed < .milliseconds(800))
    }

    @Test(arguments: [true, false], [true, false])
    func sendsOnceWithExistingOrStartedListener(alreadyListening: Bool, reply: Bool) async throws {
        try await checkSingleSend(alreadyListening: alreadyListening, reply: reply, viaBridge: false)
    }

    @Test(arguments: [true, false], [true, false])
    func stdioLaunchesOnlyForMissingListenerAndNeverReplays(alreadyListening: Bool, reply: Bool) async throws {
        try await checkSingleSend(alreadyListening: alreadyListening, reply: reply, viaBridge: true)
    }

    private func checkSingleSend(alreadyListening: Bool, reply: Bool, viaBridge: Bool) async throws {
        let path = "/tmp/blitz-transport-\(UUID().uuidString).sock"
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { Darwin.close(listener); unlink(path) }
        let request = #"{"jsonrpc":"2.0","id":"original","method":"tools/call","params":{"name":"simulator_project_status","arguments":{"projectId":"example"}}}"#
        func startServer() throws -> Task<Int, Never> {
            var address = sockaddr_un()
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { destination in
                path.withCString { destination.copyBytes(from: UnsafeRawBufferPointer(start: $0, count: path.utf8.count + 1)) }
            }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            try #require(bound == 0)
            try #require(Darwin.listen(listener, 2) == 0)
            return Task.detached { () -> Int in
                var wait = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
                guard poll(&wait, 1, 2000) == 1 else { return 0 }
                let client = Darwin.accept(listener, nil, nil)
                guard client >= 0 else { return 0 }
                var buffer = [UInt8](repeating: 0, count: 4096)
                let count = Darwin.read(client, &buffer, buffer.count)
                #expect(count > 0 && String(decoding: buffer.prefix(max(0, count)), as: UTF8.self) == request + "\n")
                if reply {
                    let response = Data("{\"received\":true}\n".utf8)
                    response.withUnsafeBytes { _ = Darwin.write(client, $0.baseAddress, $0.count) }
                }
                Darwin.close(client) // Lost reply must not cause a second request.
                wait.revents = 0
                if poll(&wait, 1, 500) == 1 {
                    let duplicate = Darwin.accept(listener, nil, nil)
                    if duplicate >= 0 { Darwin.close(duplicate); return 2 }
                }
                return 1
            }
        }

        var launches = 0
        var server = alreadyListening ? try startServer() : nil
        let onUnavailable = {
            launches += 1
            if server == nil {
                server = try startServer()
            }
        }
        if viaBridge {
            let bridge = BlitzMCPBridge(socketPath: path, version: { "test" }, launchApp: onUnavailable)
            let response = try #require(bridge.response(to: request))
            if reply {
                #expect(response == "{\"received\":true}")
            } else {
                let error = try #require(JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
                #expect(error["id"] as? String == "original")
                #expect((error["error"] as? [String: Any])?["message"] as? String ==
                    BlitzMCPTransport.Failure.outcomeUnknown.localizedDescription)
            }
        } else if reply {
            #expect(try BlitzMCPTransport.send(request, socketPath: path,
                startupTimeout: 2, responseTimeout: 1, onListenerUnavailable: onUnavailable) == "{\"received\":true}")
        } else {
            #expect(throws: BlitzMCPTransport.Failure.outcomeUnknown) {
                try BlitzMCPTransport.send(request, socketPath: path,
                    startupTimeout: 2, responseTimeout: 1, onListenerUnavailable: onUnavailable)
            }
        }
        #expect(launches == (alreadyListening ? 0 : 1))
        let startedServer = try #require(server)
        #expect(await startedServer.value == 1)
    }

    @Test func missingListenerTriggersSingleLaunchUntilDeadline() {
        let path = "/tmp/blitz-missing-\(UUID().uuidString).sock"
        var launches = 0
        #expect(throws: BlitzMCPTransport.Failure.unavailable) {
            try BlitzMCPTransport.send("{}", socketPath: path, startupTimeout: 0.25,
                responseTimeout: 1, onListenerUnavailable: { launches += 1 })
        }
        #expect(launches == 1)
    }

    @Test(.enabled(if: geteuid() != 0)) func deniedSocketAccessDoesNotLaunchListener() throws {
        let directory = "/tmp/blitz-denied-\(UUID().uuidString)"
        try #require(mkdir(directory, 0) == 0)
        defer { rmdir(directory) }
        var launches = 0
        #expect(throws: BlitzMCPTransport.Failure.accessDenied) {
            try BlitzMCPTransport.send("{}", socketPath: directory + "/socket", startupTimeout: 1,
                responseTimeout: 1, onListenerUnavailable: { launches += 1 })
        }
        #expect(launches == 0)
    }

    @Test func launchFailureIsReturnedToCaller() {
        enum LaunchError: Error { case failed }
        let path = "/tmp/blitz-launch-error-\(UUID().uuidString).sock"
        var launches = 0
        #expect(throws: LaunchError.self) {
            try BlitzMCPTransport.send("{}", socketPath: path, startupTimeout: 1,
                responseTimeout: 1, onListenerUnavailable: {
                    launches += 1
                    throw LaunchError.failed
                })
        }
        #expect(launches == 1)
    }
}

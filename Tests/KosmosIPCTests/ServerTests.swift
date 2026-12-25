import Darwin
import Foundation
import Testing
@testable import KosmosIPC

@Suite struct ServerTests {
    @Test func answersCommands() async throws {
        let test = try TestServer()
        defer { test.stop() }
        let path = test.socketPath
        #expect(try await offPool { try IPCClient.send(["ping"], socketPath: path) } == Response(stdout: "pong"))
        #expect(try await offPool { try IPCClient.send(["fail"], socketPath: path) }
            == Response(exitCode: 3, stdout: "partial", stderr: "failed"))
        #expect(try await offPool { try IPCClient.send(["say", "héllo \"wörld\"", ""], socketPath: path) }.stdout
            == "say héllo \"wörld\" ")
    }

    @Test func answersBadRequestsWithAnError() async throws {
        let test = try TestServer()
        defer { test.stop() }
        let path = test.socketPath
        let cases: [([UInt8], String)] = [
            (frame(Array("{not json".utf8)), "malformed message: expected a key at byte 1"),
            ([0xFF, 0xFF, 0xFF, 0xFF], "exceeds the limit"),
            (frame(Array(#"{"protocol":9,"args":["ping"]}"#.utf8)), "this CLI speaks protocol 9"),
        ]
        for (bytes, message) in cases {
            let body = try #require(try await offPool {
                let connection = try ClientConnection(socketPath: path)
                try connection.write(bytes, deadline: .now + .seconds(5))
                return try connection.readFrame(deadline: .now + .seconds(5))
            })
            let response = try Response(decoding: body)
            #expect(response.exitCode == 1)
            #expect(response.stderr.hasPrefix("kosmos: "))
            #expect(response.stderr.contains(message))
        }
    }

    @Test func rejectsClientsOfAnotherUser() async throws {
        let test = try TestServer(allowedUID: getuid() + 1)
        defer { test.stop() }
        let path = test.socketPath
        await #expect(throws: IPCError.closed) {
            try await offPool { try IPCClient.send(["ping"], socketPath: path) }
        }
        #expect(test.log.all == ["rejected a client from pid \(getpid()) with uid \(getuid())"])
    }

    @Test func closesAClientThatSendsNoRequest() async throws {
        let test = try TestServer()
        defer { test.stop() }
        let path = test.socketPath
        let start = ContinuousClock.now
        let frame = try await offPool {
            let connection = try ClientConnection(socketPath: path)
            return try connection.readFrame(deadline: .now + .seconds(5))
        }
        #expect(frame == nil)
        #expect(ContinuousClock.now - start >= .milliseconds(900))
    }

    @Test func slowCommandDoesNotHoldUpOtherClients() async throws {
        let gate = Gate()
        let handler: @MainActor ([String]) async -> Response = { args in
            if args == ["slow"] {
                await gate.wait()
                return Response(stdout: "done")
            }
            return await testCommands(args)
        }
        let test = try TestServer(handler: handler)
        defer { test.stop() }
        let path = test.socketPath
        async let slow = offPool { try IPCClient.send(["slow"], socketPath: path) }
        try await waitUntil { await gate.isWaiting }
        #expect(try await offPool { try IPCClient.send(["ping"], socketPath: path) }.stdout == "pong")
        await gate.open()
        #expect(try await slow.stdout == "done")
    }

    @Test func survivesAClientThatLeavesBeforeItsResponse() async throws {
        let gate = Gate()
        let handler: @MainActor ([String]) async -> Response = { args in
            await gate.wait()
            return await testCommands(args)
        }
        let test = try TestServer(handler: handler)
        defer { test.stop() }
        let path = test.socketPath
        let connection = try await offPool {
            let connection = try ClientConnection(socketPath: path)
            try connection.write(frame(Request(args: ["ping"]).encoded), deadline: .now + .seconds(5))
            return connection
        }
        try await waitUntil { await gate.isWaiting }
        _ = consume connection
        await gate.open()
        // Writing the response to the closed socket must fail with EPIPE instead of raising
        // SIGPIPE, which would end this process.
        async let next = offPool { try IPCClient.send(["ping"], socketPath: path) }
        try await waitUntil { await gate.isWaiting }
        await gate.open()
        #expect(try await next.stdout == "pong")
    }

    @Test func replacesAStaleSocketAndRestarts() async throws {
        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/ipc.sock"

        // A server that died without cleaning up leaves a bound socket file with no listener.
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(try withSocketAddress(path) { bind(fd, $0, $1) } == 0)
        close(fd)
        await #expect(throws: IPCError.notRunning(socketPath: path)) {
            try await offPool { try IPCClient.send(["ping"], socketPath: path) }
        }

        let first = try IPCServer(socketPath: path, log: { _ in }, handler: testCommands)
        #expect(try await offPool { try IPCClient.send(["ping"], socketPath: path) }.stdout == "pong")
        first.stop()
        #expect(access(path, F_OK) != 0)

        let second = try IPCServer(socketPath: path, log: { _ in }, handler: testCommands)
        defer { second.stop() }
        #expect(try await offPool { try IPCClient.send(["ping"], socketPath: path) }.stdout == "pong")
    }

    @Test func checksTheSocketDirectory() throws {
        #expect(throws: IPCError.unsafeDirectory("the socket path must be absolute: ipc.sock")) {
            try IPCServer(socketPath: "ipc.sock", log: { _ in }, handler: testCommands)
        }
        #expect(throws: IPCError.unsafeDirectory("/usr belongs to uid 0, not \(getuid())")) {
            try IPCServer(socketPath: "/usr/ipc.sock", log: { _ in }, handler: testCommands)
        }

        let directory = makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        chmod(directory, 0o755)
        let server = try IPCServer(socketPath: directory + "/ipc.sock", log: { _ in }, handler: testCommands)
        server.stop()
        var info = stat()
        stat(directory, &info)
        #expect(info.st_mode & 0o777 == 0o700)
    }
}

@Suite struct HeldRequestTests {
    @Test func aHeldResponseKeepsTheConnectionForTheClientsNextRequest() async throws {
        let ends = Lines()
        let test = try peekServer(ends: ends, note: "kosmos: ended early")
        defer { test.stop() }
        let path = test.socketPath
        try await offPool {
            let (response, held) = try IPCClient.open(["peek", "5"], socketPath: path, timeout: .seconds(5))
            #expect(response == Response(stdout: "ignored", held: true))
            let end = try #require(held)
            #expect(ends.all.isEmpty)
            #expect(try end.end(["ended", "3"]) == Response(stderr: "kosmos: ended early"))
            #expect(ends.all == ["ended 3"])
            // Other clients go on meanwhile, and get no hold.
            let (plain, none) = try IPCClient.open(["ping"], socketPath: path, timeout: .seconds(5))
            #expect(plain == Response(stdout: "pong") && none == nil)
        }
    }

    @Test func aClientThatClosesReleasesTheHold() async throws {
        let ends = Lines()
        let test = try peekServer(ends: ends)
        defer { test.stop() }
        let path = test.socketPath
        var held = try await offPool { try IPCClient.open(["peek", "5"], socketPath: path, timeout: .seconds(5)).held }
        #expect(held != nil)
        held = nil
        try await waitUntil { ends.all == ["closed"] }
        // send closes the connection on return.
        #expect(try await offPool { try IPCClient.send(["peek", "5"], socketPath: path) }.held)
        try await waitUntil { ends.all == ["closed", "closed"] }
    }

    @Test func aClientGoneBeforeItsHeldResponseReleasesTheHold() async throws {
        let gate = Gate()
        let ends = Lines()
        let test = try TestServer(replying: { _ in
            await gate.wait()
            return Reply(Response()) { args in
                ends.append(args == nil ? "closed" : "ended")
                return Response()
            }
        })
        defer { test.stop() }
        let path = test.socketPath
        let connection = try await offPool {
            let connection = try ClientConnection(socketPath: path)
            try connection.write(frame(Request(args: ["peek", "5"]).encoded), deadline: .now + .seconds(5))
            return connection
        }
        try await waitUntil { await gate.isWaiting }
        _ = consume connection
        await gate.open()
        try await waitUntil { ends.all == ["closed"] }
    }

    @Test func aResponseCarriesHeldOnlyWhenHeld() throws {
        #expect(String(decoding: Response(stdout: "x").encoded, as: UTF8.self) == #"{"exitCode":0,"stderr":"","stdout":"x"}"#)
        let held = Response(held: true)
        #expect(String(decoding: held.encoded, as: UTF8.self) == #"{"exitCode":0,"held":true,"stderr":"","stdout":""}"#)
        #expect(try Response(decoding: held.encoded) == held)
    }
}

/// Holds a command on the main actor until the test opens it.
@MainActor final class Gate {
    private var waiter: CheckedContinuation<Void, Never>?

    var isWaiting: Bool { waiter != nil }

    func wait() async {
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        waiter?.resume()
        waiter = nil
    }
}

import Darwin
import Foundation
import Testing
@testable import ClaudeMonitorCore

struct SystemProcessTableTests {
    private let table = SystemProcessTable()

    @Test func childOfThisProcessIsListedWithItsArgumentsAndFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemProcessTableTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sleep = try spawn("/bin/sleep", ["30"], folder: folder)
        defer { ProcessTree.end(sleep) }
        let child = sleep.processIdentifier

        #expect(table.childPIDs(of: getpid()).contains(child))
        #expect(table.arguments(pid: child) == ["/bin/sleep", "30"])
        #expect(table.currentDirectory(pid: child) == realPath(folder))
        let entry = try #require(table.entry(pid: child))
        #expect(entry.identity.pid == child)
        #expect(entry.isSessionLeader == false)
        let parent = try #require(table.entry(pid: getpid()))
        #expect(entry.terminalForegroundGroupID == parent.terminalForegroundGroupID)
    }

    @Test func childInNewSessionIsSessionLeaderWithoutTerminal() throws {
        let pid = try spawnInNewSession("/bin/sleep", ["/bin/sleep", "30"])
        defer {
            kill(pid, SIGKILL)
            waitpid(pid, nil, 0)
        }

        let entry = try #require(table.entry(pid: pid))
        #expect(entry.isSessionLeader)
        #expect(entry.terminalForegroundGroupID == nil)
    }

    @Test func processOnPseudoTerminalIsSessionLeaderInForeground() throws {
        let script = try spawn("/usr/bin/script", ["-q", "/dev/null", "/bin/sleep", "30"], folder: nil)
        defer { ProcessTree.end(script) }

        let sleep = try #require(waitForChild(of: script.processIdentifier))
        let entry = try #require(table.entry(pid: sleep))
        #expect(entry.isSessionLeader)
        #expect(entry.terminalForegroundGroupID == entry.processGroupID)
    }

    @Test func emptyFirstArgumentIsKept() throws {
        let pid = try spawnWithArgumentVector(
            "/bin/sleep", ["", "30"], environment: ["CLAUDE_MONITOR_TEST=environment"]
        )
        // The PID stays reserved for this child until waitpid reaps it.
        defer {
            kill(pid, SIGKILL)
            waitpid(pid, nil, 0)
        }

        #expect(table.arguments(pid: pid) == ["", "30"])
    }

    @Test func standardOutputFileIsFound() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemProcessTableTests-\(UUID().uuidString).output")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let sleep = try spawn(
            "/bin/sleep", ["30"], folder: nil, standardOutput: FileHandle(forWritingTo: file)
        )
        defer { ProcessTree.end(sleep) }

        #expect(table.standardOutputPath(pid: sleep.processIdentifier) == realPath(file))
    }

    @Test func standardOutputPipeHasNoPath() throws {
        let sleep = try spawn("/bin/sleep", ["30"], folder: nil, standardOutput: Pipe())
        defer { ProcessTree.end(sleep) }

        #expect(table.standardOutputPath(pid: sleep.processIdentifier) == nil)
    }

    @Test func missingProcessHasNoData() {
        #expect(table.entry(pid: Int32.max) == nil)
        #expect(table.arguments(pid: Int32.max) == nil)
        #expect(table.currentDirectory(pid: Int32.max) == nil)
        #expect(table.standardOutputPath(pid: Int32.max) == nil)
        #expect(table.childPIDs(of: Int32.max).isEmpty)
    }

    private func spawn(
        _ path: String,
        _ arguments: [String],
        folder: URL?,
        standardOutput: Any = FileHandle.nullDevice
    ) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    /// Starts `path` with `arguments` as its full argument vector, including the first argument.
    private func spawnWithArgumentVector(_ path: String, _ arguments: [String], environment: [String]) throws -> pid_t {
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0) } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, path, nil, nil, argv, envp)
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EINVAL) }
        return pid
    }

    /// Starts `path` with `arguments` as its full argument vector in a new session with no controlling terminal.
    private func spawnInNewSession(_ path: String, _ arguments: [String]) throws -> pid_t {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor: Int32 in 0...2 {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_RDWR, 0)
        }
        let argv = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let result = posix_spawn(&pid, path, &actions, &attributes, argv, environ)
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EINVAL) }
        return pid
    }

    private func realPath(_ url: URL) -> String? {
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func isReadySleep(_ pid: Int32) -> Bool {
        table.arguments(pid: pid) == ["/bin/sleep", "30"] && table.entry(pid: pid)?.isSessionLeader == true
    }

    private func waitForChild(of pid: Int32) -> Int32? {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            for child in table.childPIDs(of: pid) where isReadySleep(child) { return child }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }
}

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
        defer { stop(sleep) }
        let child = sleep.processIdentifier

        #expect(table.childPIDs(of: getpid()).contains(child))
        #expect(table.arguments(pid: child) == ["/bin/sleep", "30"])
        #expect(table.currentDirectory(pid: child) == realPath(folder))
        let entry = try #require(table.entry(pid: child))
        #expect(entry.identity.pid == child)
        #expect(entry.isSessionLeader == false)
        #expect(entry.terminalForegroundGroupID == nil)
    }

    @Test func processOnPseudoTerminalIsSessionLeaderInForeground() throws {
        let script = try spawn("/usr/bin/script", ["-q", "/dev/null", "/bin/sleep", "30"], folder: nil)
        defer { stop(script) }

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

    @Test func missingProcessHasNoData() {
        #expect(table.entry(pid: Int32.max) == nil)
        #expect(table.arguments(pid: Int32.max) == nil)
        #expect(table.currentDirectory(pid: Int32.max) == nil)
        #expect(table.childPIDs(of: Int32.max).isEmpty)
    }

    private func spawn(_ path: String, _ arguments: [String], folder: URL?) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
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

    private func realPath(_ url: URL) -> String? {
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func stop(_ process: Process) {
        for child in table.childPIDs(of: process.processIdentifier) { kill(child, SIGKILL) }
        process.terminate()
        process.waitUntilExit()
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

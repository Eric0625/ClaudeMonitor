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

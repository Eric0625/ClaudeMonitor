import Darwin
import Foundation
import Testing
@testable import ClaudeMonitorCore

/// Terminal commands of real shells on pseudo terminals. This test process is the Claude app of the scan.
struct PseudoTerminalCommandTests {
    private let table = SystemProcessTable()

    @Test func interruptStopsForegroundCommandOfRealShell() throws {
        let script = try startShell("set -m; /bin/sleep 30; /bin/sleep 31")
        defer { end(script) }
        let shell = try #require(waitForShell(of: script))
        try #require(waitUntil { foregroundArguments(of: shell) == ["/bin/sleep", "30"] })

        let scanner = BackgroundCommandScanner(processTable: table)
        let terminals = scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [getpid()]).terminals
        let command = try #require(terminals.first { $0.group.shell.pid == shell })
        #expect(command.text == "sleep 30")
        try #require(table.childPIDs(of: shell).contains(command.group.processGroupID))

        let result = scanner.interrupt(command.group) { group in
            killpg(group, SIGINT) == 0 ? 0 : errno
        }
        #expect(result == .sent)
        #expect(waitUntil { foregroundArguments(of: shell) == ["/bin/sleep", "31"] })
    }

    @Test func subshellJobShowsCommandOfItsChild() throws {
        let script = try startShell("set -m; (/bin/sleep 20; true); true")
        defer { end(script) }
        let shell = try #require(waitForShell(of: script))
        try #require(waitUntil {
            guard let group = table.entry(pid: shell)?.terminalForegroundGroupID else { return false }
            return table.childPIDs(of: group).contains { table.arguments(pid: $0) == ["/bin/sleep", "20"] }
        })

        let terminals = BackgroundCommandScanner(processTable: table)
            .scan(idleSessionPIDs: [], claudeAppPIDs: [getpid()]).terminals
        #expect(terminals.filter { $0.group.shell.pid == shell }.map(\.text) == ["sleep 20"])
    }

    /// Starts `bash -c command` on a new pseudo terminal with `script`.
    private func startShell(_ command: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/bash", "--norc", "--noprofile", "-c", command]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    /// The bash child of `script` when it leads its own session.
    private func waitForShell(of script: Process) -> Int32? {
        var shell: Int32?
        _ = waitUntil {
            shell = table.childPIDs(of: script.processIdentifier).first { pid in
                table.entry(pid: pid)?.isSessionLeader == true && table.arguments(pid: pid)?.first == "/bin/bash"
            }
            return shell != nil
        }
        return shell
    }

    /// The arguments of the leader of the foreground process group of the shell's terminal.
    private func foregroundArguments(of shell: Int32) -> [String]? {
        table.entry(pid: shell)?.terminalForegroundGroupID.flatMap { table.arguments(pid: $0) }
    }

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    /// Kills the process and all its descendants. Stops each parent first so that no child PID is reused before its kill.
    private func end(_ process: Process) {
        if process.isRunning {
            let pid = process.processIdentifier
            kill(pid, SIGSTOP)
            killDescendants(of: pid)
            kill(pid, SIGKILL)
        }
        process.waitUntilExit()
    }

    private func killDescendants(of pid: Int32) {
        for child in table.childPIDs(of: pid) {
            kill(child, SIGSTOP)
            killDescendants(of: child)
            kill(child, SIGKILL)
        }
    }
}

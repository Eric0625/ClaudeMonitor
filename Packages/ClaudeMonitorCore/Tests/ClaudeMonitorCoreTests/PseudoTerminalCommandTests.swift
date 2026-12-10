import Darwin
import Foundation
import Testing
@testable import ClaudeMonitorCore

/// Terminal commands of real shells on pseudo terminals. This test process is the Claude app of the scan.
struct PseudoTerminalCommandTests {
    private let table = SystemProcessTable()

    @Test func interruptStopsForegroundCommandOfRealShell() throws {
        let script = try startShell("set -m; /bin/sleep 30; /bin/sleep 31")
        defer { ProcessTree.end(script) }
        let shell = try #require(waitForShell(of: script))
        try #require(waitUntil { foregroundArguments(of: shell) == ["/bin/sleep", "30"] })

        let scanner = BackgroundCommandScanner(processTable: table)
        let terminals = scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [getpid()]).terminals
        let command = try #require(terminals.first { $0.group.shell.pid == shell })
        #expect(command.text == "sleep 30")
        try #require(table.childPIDs(of: shell).contains(command.group.processGroupID))

        let result = scanner.interrupt(command) { group in
            killpg(group, SIGINT) == 0 ? 0 : errno
        }
        #expect(result == .sent)
        #expect(waitUntil { foregroundArguments(of: shell) == ["/bin/sleep", "31"] })
    }

    @Test func commandThatIgnoresInterruptKeepsItsTerminalCommand() throws {
        let script = try startShell(#"set -m; trap "" INT; /bin/sleep 30; /bin/sleep 31"#)
        defer { ProcessTree.end(script) }
        let shell = try #require(waitForShell(of: script))
        try #require(waitUntil { foregroundArguments(of: shell) == ["/bin/sleep", "30"] })
        let scanner = BackgroundCommandScanner(processTable: table)
        let command = try #require(terminalCommand(ofShell: shell, scanner: scanner))
        try #require(command.text == "sleep 30")
        try #require(table.childPIDs(of: shell).contains(command.group.processGroupID))

        let result = scanner.interrupt(command) { group in
            killpg(group, SIGINT) == 0 ? 0 : errno
        }
        Thread.sleep(forTimeInterval: 0.3)

        #expect(result == .sent)
        let current = terminalCommand(ofShell: shell, scanner: scanner)
        #expect(current?.group == command.group)
        #expect(current?.text == "sleep 30")
    }

    @Test func interruptSkipsSubshellJobWhoseCommandChanged() throws {
        let script = try startShell("set -m; (/bin/sleep 600; /bin/sleep 30; true); true")
        defer { ProcessTree.end(script) }
        let shell = try #require(waitForShell(of: script))
        let scanner = BackgroundCommandScanner(processTable: table)
        var confirmed: TerminalCommand?
        try #require(waitUntil {
            confirmed = terminalCommand(ofShell: shell, scanner: scanner)
            return confirmed?.text == "sleep 600"
        })
        let firstGroup = try #require(confirmed?.group.processGroupID)
        let sleep600 = try #require(table.childPIDs(of: firstGroup).first {
            table.arguments(pid: $0) == ["/bin/sleep", "600"]
        })
        kill(sleep600, SIGTERM)
        var current: TerminalCommand?
        try #require(waitUntil {
            current = terminalCommand(ofShell: shell, scanner: scanner)
            return current?.text == "sleep 30"
        })
        let kept = try #require(confirmed)
        let changed = try #require(current)
        try #require(changed.group == kept.group)
        let sleep30 = try #require(table.childPIDs(of: kept.group.processGroupID).first {
            table.arguments(pid: $0) == ["/bin/sleep", "30"]
        })

        var signals: [Int32] = []
        let keptResult = scanner.interrupt(kept) { group in
            signals.append(group)
            return killpg(group, SIGINT) == 0 ? 0 : errno
        }
        #expect(keptResult == .commandChanged)
        #expect(signals.isEmpty)
        Thread.sleep(forTimeInterval: 0.2)
        #expect(table.arguments(pid: sleep30) == ["/bin/sleep", "30"])

        let result = scanner.interrupt(changed) { group in
            killpg(group, SIGINT) == 0 ? 0 : errno
        }
        #expect(result == .sent)
    }

    @Test func subshellJobShowsCommandOfItsChild() throws {
        let script = try startShell("set -m; (/bin/sleep 20; true); true")
        defer { ProcessTree.end(script) }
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

    private func terminalCommand(ofShell shell: Int32, scanner: BackgroundCommandScanner) -> TerminalCommand? {
        scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [getpid()]).terminals.first { $0.group.shell.pid == shell }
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
}

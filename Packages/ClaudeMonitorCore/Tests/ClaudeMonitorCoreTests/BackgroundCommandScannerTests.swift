import Darwin
import Foundation
import Testing
@testable import ClaudeMonitorCore

private enum GroupChange: CaseIterable {
    case foregroundGroup
    case leaderRestarted
    case shellGone
    case shellRestarted
}

@Suite struct BackgroundCommandScannerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func makeTable() -> FakeProcessTable {
        let table = FakeProcessTable()
        table.addProcess(pid: 1, parent: 0, startedAt: at(0), arguments: ["Claude"])
        table.addProcess(pid: 2, parent: 1, startedAt: at(1), arguments: ["Claude Helper"])
        table.addProcess(pid: 10, parent: 1, startedAt: at(2), arguments: ["claude"])
        return table
    }

    private func addClaudeShell(_ table: FakeProcessTable, pid: Int32, command: String, startedAt: Date) {
        table.addProcess(
            pid: pid, parent: 10, startedAt: startedAt,
            arguments: Fixture.claudeShellArguments(command: command)
        )
    }

    private func addTerminal(
        _ table: FakeProcessTable,
        shell: Int32 = 3,
        parent: Int32 = 2,
        leader: Int32 = 40,
        leaderStartedAt: Date? = nil,
        leaderDirectory: String? = "/Users/me/code/action-cards-web-sdk",
        shellDirectory: String? = nil
    ) {
        table.addProcess(
            pid: shell, parent: parent, startedAt: at(3), arguments: ["-zsh"],
            processGroupID: shell, isSessionLeader: true, terminalForegroundGroupID: leader,
            directory: shellDirectory
        )
        table.addProcess(
            pid: leader, parent: shell, startedAt: leaderStartedAt ?? at(30),
            arguments: ["/opt/homebrew/bin/npm", "run", "start"],
            processGroupID: leader, directory: leaderDirectory
        )
    }

    private func scan(_ table: FakeProcessTable, apps: [Int32] = [1]) -> BackgroundScan {
        BackgroundCommandScanner(processTable: table).scan(idleSessionPIDs: [10], claudeAppPIDs: apps)
    }

    @Test func keepsOnlyClaudeShellChildren() {
        let table = makeTable()
        table.addProcess(pid: 11, parent: 10, startedAt: at(5), arguments: ["mcpbridge"])
        table.addProcess(pid: 12, parent: 10, startedAt: at(6), arguments: ["git", "status"])
        table.addProcess(pid: 13, parent: 10, startedAt: at(7), arguments: ["zsh", "-c", "echo"])
        addClaudeShell(table, pid: 14, command: "sleep 600", startedAt: at(8))
        #expect(scan(table).commandsBySessionPID[10]?.map(\.text) == ["sleep 600"])
    }

    @Test func ordersSessionCommandsOldestFirst() {
        let table = makeTable()
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(20))
        addClaudeShell(table, pid: 12, command: "tail -f log", startedAt: at(5))
        #expect(scan(table).commandsBySessionPID[10]?.map(\.text) == ["tail -f log", "sleep 600"])
    }

    @Test func sessionWithoutClaudeShellHasNoKey() {
        let table = makeTable()
        table.addProcess(pid: 11, parent: 10, startedAt: at(5), arguments: ["mcpbridge"])
        #expect(scan(table).commandsBySessionPID[10] == nil)
    }

    @Test func reusesCachedTextForSameProcess() {
        let table = makeTable()
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(5))
        table.addProcess(pid: 12, parent: 10, startedAt: at(6), arguments: ["mcpbridge"])
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessionPIDs: [10], claudeAppPIDs: [1])
        let second = scanner.scan(idleSessionPIDs: [10], claudeAppPIDs: [1])
        #expect(second.commandsBySessionPID[10]?.map(\.text) == ["sleep 600"])
        #expect(table.argumentReads.filter { $0 == 11 }.count == 1)
        #expect(table.argumentReads.filter { $0 == 12 }.count == 1)
    }

    @Test func rereadsTextWhenPIDIsReused() {
        let table = makeTable()
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(5))
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessionPIDs: [10], claudeAppPIDs: [1])
        table.removeProcess(pid: 11)
        addClaudeShell(table, pid: 11, command: "sleep 900", startedAt: at(50))
        let scan = scanner.scan(idleSessionPIDs: [10], claudeAppPIDs: [1])
        #expect(scan.commandsBySessionPID[10]?.map(\.text) == ["sleep 900"])
    }

    @Test func findsTerminalCommandOfClaudeApp() {
        let table = makeTable()
        addTerminal(table)
        let shell3 = ProcessIdentity(pid: 3, startedAt: at(3))
        let leader40 = ProcessIdentity(pid: 40, startedAt: at(30))
        #expect(scan(table).terminals == [
            TerminalCommand(
                group: TerminalForegroundGroup(shell: shell3, processGroupID: 40, leader: leader40),
                text: "npm run start",
                folderName: "action-cards-web-sdk"
            )
        ])
    }

    @Test func idleTerminalShellHasNoCommand() {
        let table = makeTable()
        addTerminal(table)
        table.setForegroundGroup(3, ofShell: 3)
        #expect(scan(table).terminals.isEmpty)
    }

    @Test func shellOutsideClaudeAppIsIgnored() {
        let table = makeTable()
        addTerminal(table, parent: 99)
        #expect(scan(table).terminals.isEmpty)
    }

    @Test func noClaudeAppMeansNoTerminalCommands() {
        let table = makeTable()
        addTerminal(table)
        #expect(scan(table, apps: []).terminals.isEmpty)
    }

    @Test func foregroundGroupWithoutLeaderIsIgnored() {
        let table = makeTable()
        addTerminal(table)
        table.removeProcess(pid: 40)
        #expect(scan(table).terminals.isEmpty)
    }

    @Test func folderFallsBackToShellFolder() {
        let table = makeTable()
        addTerminal(table, leaderDirectory: nil, shellDirectory: "/Users/me/code/web")
        #expect(scan(table).terminals.first?.folderName == "web")
    }

    @Test func terminalCommandsLongestRunningFirst() {
        let table = makeTable()
        addTerminal(table, shell: 3, leader: 40, leaderStartedAt: at(60))
        addTerminal(table, shell: 4, leader: 41, leaderStartedAt: at(20))
        #expect(scan(table).terminals.map(\.group.leader.pid) == [41, 40])
    }

    @Test func cachesTerminalTextAndForgetsUnseenProcesses() {
        let table = makeTable()
        addTerminal(table)
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [1])
        _ = scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [1])
        #expect(table.argumentReads.filter { $0 == 40 }.count == 1)
        _ = scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [])
        _ = scanner.scan(idleSessionPIDs: [], claudeAppPIDs: [1])
        #expect(table.argumentReads.filter { $0 == 40 }.count == 2)
    }

    private func firstGroup(_ table: FakeProcessTable) throws -> TerminalForegroundGroup {
        try #require(scan(table).terminals.first?.group)
    }

    @Test func interruptSignalsUnchangedGroupOnce() throws {
        let table = makeTable()
        addTerminal(table)
        let group = try firstGroup(table)
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(group) {
            signals.append($0)
            return 0
        }
        #expect(result == .sent)
        #expect(signals == [40])
    }

    @Test(arguments: GroupChange.allCases)
    private func interruptSkipsChangedGroup(_ change: GroupChange) throws {
        let table = makeTable()
        addTerminal(table)
        let group = try firstGroup(table)
        switch change {
        case .foregroundGroup:
            table.setForegroundGroup(41, ofShell: 3)
        case .leaderRestarted:
            table.removeProcess(pid: 40)
            table.addProcess(pid: 40, parent: 3, startedAt: at(90), arguments: ["vim"], processGroupID: 40)
        case .shellGone:
            table.removeProcess(pid: 3)
        case .shellRestarted:
            table.removeProcess(pid: 3)
            table.addProcess(
                pid: 3, parent: 2, startedAt: at(95), arguments: ["-zsh"],
                processGroupID: 3, isSessionLeader: true, terminalForegroundGroupID: 40
            )
        }
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(group) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptReportsSignalFailure() throws {
        let table = makeTable()
        addTerminal(table)
        let group = try firstGroup(table)
        let result = BackgroundCommandScanner(processTable: table).interrupt(group) { _ in EPERM }
        #expect(result == .failed(errno: EPERM))
    }
}

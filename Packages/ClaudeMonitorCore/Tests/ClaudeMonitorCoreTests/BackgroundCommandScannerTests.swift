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
    private let session = SessionProcess(pid: 10, sessionId: "7632f4e4-0000-40b8-831b-10fc79b1785d")
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    private func makeTable() -> FakeProcessTable {
        let table = FakeProcessTable()
        table.addProcess(pid: 1, parent: 0, startedAt: at(0), arguments: ["/sbin/launchd"])
        table.addProcess(pid: 5, parent: 1, startedAt: at(0), arguments: ["Claude"])
        table.addProcess(pid: 2, parent: 5, startedAt: at(1), arguments: ["Claude Helper"])
        table.addProcess(pid: 10, parent: 5, startedAt: at(2), arguments: ["claude"])
        return table
    }

    private func addClaudeShell(_ table: FakeProcessTable, pid: Int32, command: String, startedAt: Date) {
        table.addProcess(
            pid: pid, parent: 10, startedAt: startedAt,
            arguments: Fixture.claudeShellArguments(command: command)
        )
    }

    private static let taskOutput = Fixture.taskOutputPath(sessionId: "7632f4e4-0000-40b8-831b-10fc79b1785d")

    /// Adds a Claude Code shell with `launchd` as its parent.
    private func addDetachedShell(
        _ table: FakeProcessTable,
        pid: Int32,
        command: String,
        startedAt: Date,
        processGroupID: Int32? = nil,
        outputPath: String? = taskOutput
    ) {
        table.addProcess(
            pid: pid, parent: 1, startedAt: startedAt,
            arguments: Fixture.claudeShellArguments(command: command),
            processGroupID: processGroupID, outputPath: outputPath
        )
    }

    private func addTerminal(
        _ table: FakeProcessTable,
        shell: Int32 = 3,
        parent: Int32 = 2,
        leader: Int32 = 40,
        leaderStartedAt: Date? = nil,
        leaderArguments: [String] = ["/opt/homebrew/bin/npm", "run", "start"],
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
            arguments: leaderArguments,
            processGroupID: leader, directory: leaderDirectory
        )
    }

    private func scan(_ table: FakeProcessTable, apps: [Int32] = [5]) -> BackgroundScan {
        BackgroundCommandScanner(processTable: table).scan(idleSessions: [session], claudeAppPIDs: apps)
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
        _ = scanner.scan(idleSessions: [session], claudeAppPIDs: [5])
        let second = scanner.scan(idleSessions: [session], claudeAppPIDs: [5])
        #expect(second.commandsBySessionPID[10]?.map(\.text) == ["sleep 600"])
        #expect(table.argumentReads.filter { $0 == 11 }.count == 1)
        #expect(table.argumentReads.filter { $0 == 12 }.count == 1)
    }

    @Test func rereadsTextWhenPIDIsReused() {
        let table = makeTable()
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(5))
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessions: [session], claudeAppPIDs: [5])
        table.removeProcess(pid: 11)
        addClaudeShell(table, pid: 11, command: "sleep 900", startedAt: at(50))
        let scan = scanner.scan(idleSessions: [session], claudeAppPIDs: [5])
        #expect(scan.commandsBySessionPID[10]?.map(\.text) == ["sleep 900"])
    }

    @Test func detachedShellBelongsToSessionOfItsTaskOutput() {
        let table = makeTable()
        let other = SessionProcess(pid: 12, sessionId: "c5d08bfb-0000-441f-803c-7f9127b3e49f")
        table.addProcess(pid: 12, parent: 5, startedAt: at(2), arguments: ["claude"])
        addDetachedShell(table, pid: 30, command: "python3 -m http.server", startedAt: at(4))
        addDetachedShell(
            table, pid: 31, command: "npm start", startedAt: at(5),
            outputPath: Fixture.taskOutputPath(sessionId: "c5d08bfb-0000-441f-803c-7f9127b3e49f")
        )

        let commands = BackgroundCommandScanner(processTable: table)
            .scan(idleSessions: [session, other], claudeAppPIDs: []).commandsBySessionPID

        #expect(commands == [
            10: [BackgroundCommand(shell: ProcessIdentity(pid: 30, startedAt: at(4)), text: "python3 -m http.server")],
            12: [BackgroundCommand(shell: ProcessIdentity(pid: 31, startedAt: at(5)), text: "npm start")],
        ])
    }

    @Test func childAndDetachedShellsAreOrderedOldestFirst() {
        let table = makeTable()
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(20))
        addDetachedShell(table, pid: 30, command: "tail -f log", startedAt: at(5))
        addDetachedShell(table, pid: 31, command: "npm start", startedAt: at(30))
        #expect(scan(table).commandsBySessionPID[10]?.map(\.text) == ["tail -f log", "sleep 600", "npm start"])
    }

    @Test(arguments: [
        nil,
        "/dev/null",
        "/tmp/server.log",
        Fixture.taskOutputPath(sessionId: "c5d08bfb-0000-441f-803c-7f9127b3e49f"),
        "/private/tmp/claude-501/web/7632f4e4-0000-40b8-831b-10fc79b1785d/tasks/server.log",
        "/private/tmp/claude-501/web/7632f4e4-0000-40b8-831b-10fc79b1785d/results/bq89l9xnm.output",
        "/private/tmp/claude-501/web/7632f4e4-0000-40b8-831b-10fc79b1785d/tasks/old/bq89l9xnm.output",
        "bq89l9xnm.output",
    ])
    func detachedShellWithoutTaskOutputOfSessionIsIgnored(_ outputPath: String?) {
        let table = makeTable()
        addDetachedShell(table, pid: 30, command: "npm start", startedAt: at(4), outputPath: outputPath)
        #expect(scan(table).commandsBySessionPID.isEmpty)
    }

    /// A command such as `(npm start; echo done) &` leaves a subshell with the arguments and the output of its Claude Code shell.
    @Test func subshellThatOutlivesItsShellIsIgnored() {
        let table = makeTable()
        addDetachedShell(table, pid: 30, command: "(npm start; echo done) &", startedAt: at(4), processGroupID: 29)
        #expect(scan(table).commandsBySessionPID.isEmpty)
    }

    @Test func detachedProcessThatIsNotClaudeShellIsIgnored() {
        let table = makeTable()
        table.addProcess(
            pid: 30, parent: 1, startedAt: at(4), arguments: ["python3", "-m", "http.server"], outputPath: Self.taskOutput
        )
        #expect(scan(table).commandsBySessionPID.isEmpty)
    }

    @Test func sessionWithoutSessionIDHasNoDetachedCommand() {
        let table = makeTable()
        addDetachedShell(table, pid: 30, command: "npm start", startedAt: at(4))
        let scan = BackgroundCommandScanner(processTable: table)
            .scan(idleSessions: [SessionProcess(pid: 10, sessionId: nil)], claudeAppPIDs: [])
        #expect(scan.commandsBySessionPID.isEmpty)
    }

    @Test func readsArgumentsOfDetachedShellOnceAndOfNoOtherLaunchdChild() {
        let table = makeTable()
        addDetachedShell(table, pid: 30, command: "npm start", startedAt: at(4))
        table.addProcess(pid: 31, parent: 1, startedAt: at(4), arguments: ["Mail"], outputPath: "/dev/null")
        addDetachedShell(
            table, pid: 32, command: "sleep 600", startedAt: at(4),
            outputPath: Fixture.taskOutputPath(sessionId: "c5d08bfb-0000-441f-803c-7f9127b3e49f")
        )
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessions: [session], claudeAppPIDs: [])
        let second = scanner.scan(idleSessions: [session], claudeAppPIDs: [])
        #expect(second.commandsBySessionPID[10]?.map(\.text) == ["npm start"])
        #expect(table.argumentReads == [30])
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

    @Test func subshellJobShowsCommandOfOldestChildInGroup() {
        let table = makeTable()
        addTerminal(table, leaderArguments: ["-zsh"])
        table.addProcess(pid: 41, parent: 40, startedAt: at(30), arguments: ["vim"], processGroupID: 99)
        table.addProcess(pid: 42, parent: 40, startedAt: at(32), arguments: ["tee", "log"], processGroupID: 40)
        table.addProcess(
            pid: 43, parent: 40, startedAt: at(31), arguments: ["/opt/homebrew/bin/npm", "start"],
            processGroupID: 40, directory: "/Users/me/code/app"
        )
        let shell3 = ProcessIdentity(pid: 3, startedAt: at(3))
        let leader40 = ProcessIdentity(pid: 40, startedAt: at(30))
        #expect(scan(table).terminals == [
            TerminalCommand(
                group: TerminalForegroundGroup(shell: shell3, processGroupID: 40, leader: leader40),
                text: "npm start",
                folderName: "action-cards-web-sdk"
            )
        ])
    }

    @Test func subshellChildrenWithSameStartUseLowerPID() {
        let table = makeTable()
        addTerminal(table, leaderArguments: ["-zsh"])
        table.addProcess(pid: 42, parent: 40, startedAt: at(31), arguments: ["tee", "log"], processGroupID: 40)
        table.addProcess(pid: 41, parent: 40, startedAt: at(31), arguments: ["npm", "start"], processGroupID: 40)
        #expect(scan(table).terminals.map(\.text) == ["npm start"])
    }

    @Test func subshellJobWithoutChildInGroupShowsFallback() {
        let table = makeTable()
        addTerminal(table, leaderArguments: ["-zsh"])
        table.addProcess(pid: 41, parent: 40, startedAt: at(31), arguments: ["vim"], processGroupID: 99)
        #expect(scan(table).terminals.map(\.text) == ["Terminal command"])
        #expect(scan(table).terminals.map(\.group.leader.pid) == [40])
    }

    @Test func leaderWithOwnArgumentsKeepsItsTextWhenItHasChildren() {
        let table = makeTable()
        addTerminal(table)
        table.addProcess(pid: 41, parent: 40, startedAt: at(31), arguments: ["node", "server.js"], processGroupID: 40)
        #expect(scan(table).terminals.map(\.text) == ["npm run start"])
    }

    @Test func interruptSignalsGroupOfSubshellJob() throws {
        let table = makeTable()
        addTerminal(table, leaderArguments: ["-zsh"])
        table.addProcess(pid: 41, parent: 40, startedAt: at(31), arguments: ["npm", "start"], processGroupID: 40)
        let command = try firstCommand(table)
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .sent)
        #expect(signals == [40])
    }

    @Test func readsTerminalTextOnEachScan() {
        let table = makeTable()
        addTerminal(table)
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessions: [], claudeAppPIDs: [5])
        _ = scanner.scan(idleSessions: [], claudeAppPIDs: [5])
        #expect(table.argumentReads.filter { $0 == 40 }.count == 2)
    }

    @Test func forgetsCachedTextOfUnseenProcesses() {
        let table = makeTable()
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(5))
        let scanner = BackgroundCommandScanner(processTable: table)
        _ = scanner.scan(idleSessions: [session], claudeAppPIDs: [])
        _ = scanner.scan(idleSessions: [], claudeAppPIDs: [])
        _ = scanner.scan(idleSessions: [session], claudeAppPIDs: [])
        #expect(table.argumentReads.filter { $0 == 11 }.count == 2)
    }

    @Test func failedArgumentReadIsReadAgain() {
        let table = makeTable()
        table.addProcess(pid: 11, parent: 10, startedAt: at(5), arguments: nil)
        let scanner = BackgroundCommandScanner(processTable: table)
        let first = scanner.scan(idleSessions: [session], claudeAppPIDs: [])
        #expect(first.commandsBySessionPID[10] == nil)
        addClaudeShell(table, pid: 11, command: "sleep 600", startedAt: at(5))
        let second = scanner.scan(idleSessions: [session], claudeAppPIDs: [])
        #expect(second.commandsBySessionPID[10]?.map(\.text) == ["sleep 600"])
    }

    @Test func findsTerminalShellThatIsDirectChildOfClaudeApp() {
        let table = makeTable()
        addTerminal(table, parent: 5)
        #expect(scan(table).terminals.map(\.group.shell.pid) == [3])
    }

    @Test(arguments: [Int32(0), 1])
    func foregroundGroupOfSystemProcessHasNoRow(_ groupID: Int32) {
        let table = makeTable()
        addTerminal(table, leader: groupID)
        #expect(scan(table).terminals.isEmpty)
    }

    @Test func leaderOutsideForegroundGroupHasNoRow() {
        let table = makeTable()
        addTerminal(table)
        table.removeProcess(pid: 40)
        table.addProcess(pid: 40, parent: 3, startedAt: at(30), arguments: ["vim"], processGroupID: 99)
        #expect(scan(table).terminals.isEmpty)
    }

    @Test func interruptSkipsLeaderOfAnotherProcessGroup() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        table.removeProcess(pid: 40)
        table.addProcess(pid: 40, parent: 3, startedAt: at(30), arguments: ["vim"], processGroupID: 99)
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptSkipsNewLeaderWithSamePIDAndArguments() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        table.removeProcess(pid: 40)
        table.addProcess(
            pid: 40, parent: 3, startedAt: at(90), arguments: ["/opt/homebrew/bin/npm", "run", "start"],
            processGroupID: 40
        )
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptSkipsLeaderWithSameArgumentsInAnotherProcessGroup() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        table.removeProcess(pid: 40)
        table.addProcess(
            pid: 40, parent: 3, startedAt: at(30), arguments: ["/opt/homebrew/bin/npm", "run", "start"],
            processGroupID: 99
        )
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test(arguments: [Int32(0), 1])
    func interruptSkipsSystemProcessGroup(_ groupID: Int32) {
        let table = makeTable()
        table.addProcess(
            pid: 3, parent: 2, startedAt: at(3), arguments: ["-zsh"],
            processGroupID: 3, isSessionLeader: true, terminalForegroundGroupID: groupID
        )
        table.addProcess(pid: groupID, parent: 3, startedAt: at(30), arguments: ["x"], processGroupID: groupID)
        let command = TerminalCommand(
            group: TerminalForegroundGroup(
                shell: ProcessIdentity(pid: 3, startedAt: at(3)),
                processGroupID: groupID,
                leader: ProcessIdentity(pid: groupID, startedAt: at(30))
            ),
            text: "x",
            folderName: ""
        )
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    private func firstCommand(_ table: FakeProcessTable) throws -> TerminalCommand {
        try #require(scan(table).terminals.first)
    }

    @Test func interruptSignalsUnchangedGroupOnce() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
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
        let command = try firstCommand(table)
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
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptSkipsSubshellJobWhoseOldestChildChanged() throws {
        let table = makeTable()
        addTerminal(table, leaderArguments: ["-zsh"])
        table.addProcess(
            pid: 41, parent: 40, startedAt: at(31), arguments: ["npm", "run", "build"], processGroupID: 40
        )
        let command = try firstCommand(table)
        try #require(command.text == "npm run build")
        table.removeProcess(pid: 41)
        table.addProcess(
            pid: 42, parent: 40, startedAt: at(60), arguments: ["npm", "run", "deploy"], processGroupID: 40
        )
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptSkipsLeaderThatRanExec() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        table.setArguments(["node", "server.js"], ofProcess: 40)
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptSkipsLeaderWithUnreadableArguments() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        try #require(command.text == "npm run start")
        table.setArguments(nil, ofProcess: 40)
        var signals: [Int32] = []
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) {
            signals.append($0)
            return 0
        }
        #expect(result == .commandChanged)
        #expect(signals.isEmpty)
    }

    @Test func interruptReportsSignalFailure() throws {
        let table = makeTable()
        addTerminal(table)
        let command = try firstCommand(table)
        let result = BackgroundCommandScanner(processTable: table).interrupt(command) { _ in EPERM }
        #expect(result == .failed(errno: EPERM))
    }
}

import Foundation
import Testing
@testable import ClaudeMonitorCore

@MainActor
struct BackgroundRowTests {
    private let busyID = SessionID(Fixture.busySessionID)

    private func idleHarness() throws -> MonitorHarness {
        let harness = try MonitorHarness()
        try harness.completeTurn(pid: 100, from: 10, to: 23)
        return harness
    }

    private func addTerminal(_ harness: MonitorHarness, command: [String] = ["/opt/homebrew/bin/npm", "run", "start"]) {
        let table = harness.processTable
        table.addProcess(
            pid: 3, parent: 1, startedAt: Fixture.date(3), arguments: ["-zsh"],
            processGroupID: 3, isSessionLeader: true, terminalForegroundGroupID: 40
        )
        table.addProcess(
            pid: 40, parent: 3, startedAt: Fixture.date(30), arguments: command,
            processGroupID: 40, directory: "/Users/me/code/web"
        )
    }

    @Test func idleSessionWithBackgroundShellMovesToBackground() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.sessions.map(\.id) == [busyID])
        #expect(state.background.sessions.first?.commands.map(\.text) == ["sleep 600"])
        #expect(state.background.sessions.first?.commands.first?.startedAt == Fixture.date(50))
        #expect(state.recentlyFinished.isEmpty)
    }

    @Test func sideChatBackgroundRowOpensParent() throws {
        let harness = try MonitorHarness()
        try harness.folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: [:])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.idleSessionID)]
        )
        try harness.completeTurn(pid: 100, from: 10, to: 23)
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        let row = try #require(harness.monitor.panelState.background.sessions.first)
        #expect(row.sideChat == SideChatInfo(parentTitle: "Card stop position fix"))
        #expect(row.openTarget == SessionOpenTarget(sessionID: SessionID(Fixture.idleSessionID), isArchived: false))
    }

    @Test(arguments: ["busy", "waiting"])
    func sessionInTurnHasNoBackgroundRow(status: String) throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: status, at: 10)
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        #expect(harness.monitor.panelState.background.isEmpty)
    }

    @Test func twoShellsMakeOneRowWithBothCommands() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)
        harness.addClaudeShell(sessionPID: 100, shellPID: 201, command: "tail -f log", startedAt: 60)

        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.sessions.count == 1)
        #expect(state.background.sessions.first?.commands.map(\.text) == ["sleep 600", "tail -f log"])
    }

    @Test func backgroundRowsAreOrderedByFirstCommandStart() throws {
        let harness = try idleHarness()
        try harness.writeSession("session-idle", pid: 99, status: "busy", at: 30)
        harness.refresh()
        try harness.writeSession("session-idle", pid: 99, status: "idle", at: 40)
        harness.refresh()
        harness.addClaudeShell(sessionPID: 99, shellPID: 201, command: "tail -f log", startedAt: 60)
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.sessions.map(\.id) == [busyID, SessionID(Fixture.idleSessionID)])
    }

    @Test func sessionInNewTurnMovesFromBackgroundToRunning() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)
        harness.refresh()
        #expect(harness.monitor.panelState.background.sessions.map(\.id) == [busyID])

        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 70)
        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.running.map(\.id) == [busyID])
        #expect(state.background.isEmpty)
        #expect(!state.recentlyFinished.map(\.sessionID).contains(busyID))
    }

    @Test func endedShellReturnsSessionToRecentlyFinished() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)
        harness.refresh()

        harness.processTable.removeProcess(pid: 200)
        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.isEmpty)
        #expect(state.recentlyFinished.map(\.sessionID) == [busyID])
        #expect(state.recentlyFinished.first?.isUnread == true)
    }

    @Test func backgroundCommandStaysInBackgroundWhenNewProcessTakesOverSession() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)
        harness.refresh()
        let commands = try #require(harness.monitor.panelState.background.sessions.first?.commands)

        harness.processes.startTimes[100] = nil
        try harness.writeSession("session-busy", pid: 101, status: "idle", at: 60)
        harness.addDetachedClaudeShell(
            sessionId: Fixture.busyCodeSessionID, shellPID: 200, command: "sleep 600", startedAt: 50
        )
        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.sessions.map(\.id) == [busyID])
        #expect(state.background.sessions.first?.commands == commands)
        #expect(!state.recentlyFinished.map(\.sessionID).contains(busyID))

        harness.processTable.removeProcess(pid: 200)
        harness.refresh()

        #expect(harness.monitor.panelState.background.isEmpty)
    }

    @Test(arguments: ["busy", "waiting"])
    func sessionInTurnHasNoBackgroundRowForDetachedCommand(status: String) throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: status, at: 10)
        harness.addDetachedClaudeShell(
            sessionId: Fixture.busyCodeSessionID, shellPID: 200, command: "sleep 600", startedAt: 5
        )

        harness.refresh()

        #expect(harness.monitor.panelState.background.isEmpty)
        #expect(harness.monitor.panelState.running.map(\.id) == [busyID])
    }

    @Test func terminalCommandShowsInBackground() throws {
        let harness = try MonitorHarness()
        harness.claudeAppPIDs = [1]
        addTerminal(harness)

        harness.refresh()

        #expect(harness.monitor.panelState.background.terminals.map(\.text) == ["npm run start"])
    }

    @Test func sentInterruptKeepsTerminalRowUntilProcessTableChanges() throws {
        let harness = try MonitorHarness()
        harness.claudeAppPIDs = [1]
        addTerminal(harness)
        harness.refresh()
        let command = try #require(harness.monitor.panelState.background.terminals.first)

        let result = harness.monitor.interruptTerminalCommand(command, sendSignal: { _ in 0 })
        harness.refresh()

        #expect(result == .sent)
        #expect(harness.monitor.panelState.background.terminals == [command])

        harness.processTable.removeProcess(pid: 40)
        harness.processTable.setForegroundGroup(3, ofShell: 3)
        harness.refresh()

        #expect(harness.monitor.panelState.background.terminals.isEmpty)
    }

    @Test func backgroundRowKeepsUnreadTurn() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        #expect(harness.monitor.panelState.background.sessions.first?.isUnread == true)
    }

    @Test func openingBackgroundRowMarksTurnRead() throws {
        let harness = try idleHarness()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)
        harness.refresh()

        harness.monitor.markViewed(busyID)

        #expect(harness.monitor.panelState.background.sessions.first?.isUnread == false)
    }

    @Test func unreadBadgeCountsBackgroundRows() throws {
        let harness = try idleHarness()
        try harness.writeSession("session-idle", pid: 101, status: "busy", at: 30)
        harness.refresh()
        try harness.writeSession("session-idle", pid: 101, status: "idle", at: 40)
        harness.refresh()
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.sessions.count == 1)
        #expect(state.recentlyFinished.count == 1)
        #expect(state.icon.unreadCount == 2)
    }

    @Test func recentlyFinishedSkipsBackgroundSessions() throws {
        let harness = try MonitorHarness()
        for index in 0..<11 {
            let pid = Int32(300 + index)
            let hostID = "local_11111111-0000-4000-8000-\(String(format: "%012d", index))"
            try harness.writeSession("session-busy", pid: pid, status: "idle", at: 0, overrides: ["sessionId": hostID, "hostSessionId": hostID])
        }
        harness.refresh()
        for index in 0..<11 {
            let pid = Int32(300 + index)
            let hostID = "local_11111111-0000-4000-8000-\(String(format: "%012d", index))"
            let overrides: [String: Any] = ["sessionId": hostID, "hostSessionId": hostID]
            try harness.writeSession("session-busy", pid: pid, status: "busy", at: TimeInterval(10 + index), overrides: overrides)
            harness.refresh()
            try harness.writeSession("session-busy", pid: pid, status: "idle", at: TimeInterval(100 + index), overrides: overrides)
            harness.refresh()
        }
        let backgroundID = SessionID("local_11111111-0000-4000-8000-000000000003")
        harness.addClaudeShell(sessionPID: 303, shellPID: 900, command: "sleep 600", startedAt: 500)

        harness.refresh()

        let state = harness.monitor.panelState
        #expect(state.background.sessions.map(\.id) == [backgroundID])
        #expect(state.recentlyFinished.count == 10)
        #expect(!state.recentlyFinished.map(\.sessionID).contains(backgroundID))
    }

    @Test func sessionIdleSinceLaunchShowsAsRead() throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: 0)
        harness.addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)

        harness.refresh()

        #expect(harness.monitor.panelState.background.sessions.first?.isUnread == false)
    }
}

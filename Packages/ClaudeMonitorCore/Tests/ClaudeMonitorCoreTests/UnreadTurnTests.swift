import Foundation
import Testing
@testable import ClaudeMonitorCore

@MainActor
struct UnreadTurnTests {
    private let busyID = SessionID(Fixture.busySessionID)

    private func harnessWithFinishedTurn(endingAt end: TimeInterval = 95) throws -> MonitorHarness {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        harness.refresh()
        try harness.completeTurn(pid: 100, from: 0, to: end)
        return harness
    }

    private func isUnread(_ harness: MonitorHarness) -> Bool? {
        harness.monitor.panelState.recentlyFinished.first { $0.sessionID == busyID }?.isUnread
    }

    @Test func turnWithoutFocusTimeIsUnread() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.folder.writeDesktopMetadata(hostSessionId: Fixture.busySessionID, overrides: ["lastFocusedAt": NSNull()])
        harness.refresh()

        #expect(isUnread(harness) == true)
    }

    @Test func turnWithoutDesktopMetadataIsUnread() throws {
        let harness = try harnessWithFinishedTurn()

        #expect(isUnread(harness) == true)
    }

    @Test func turnFocusedInClaudeBeforeItEndedIsUnread() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(50)]
        )
        harness.refresh()

        #expect(isUnread(harness) == true)
    }

    @Test func turnFocusedInClaudeAfterItEndedIsRead() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(120)]
        )
        harness.refresh()

        #expect(isUnread(harness) == false)
    }

    @Test func openingFromPanelMarksTurnReadAtOnce() throws {
        let harness = try harnessWithFinishedTurn()
        #expect(isUnread(harness) == true)

        harness.monitor.markViewed(busyID)

        #expect(isUnread(harness) == false)
    }

    @Test func turnEndingInFocusedSessionWhileClaudeIsFrontmostIsRead() throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        harness.refresh()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(isUnread(harness) == false)
        #expect(harness.notifications.posted.isEmpty)
    }

    @Test func turnEndingWhileClaudeIsNotFrontmostIsUnread() throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        harness.refresh()
        harness.isClaudeFrontmost = false

        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(isUnread(harness) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    @Test func turnEndingWhileOtherSessionIsFocusedIsUnread() throws {
        let harness = try MonitorHarness()
        let otherID = "local_other-session"
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.writeSession("session-busy", pid: 101, status: "idle", at: -60, overrides: ["hostSessionId": otherID])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-5)]
        )
        harness.refresh()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(isUnread(harness) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    // MARK: Return to Claude with the session still shown

    private let otherID = SessionID("local_other-session")

    /// A focused at -10, B at -20. Both turns end while Claude is in the background.
    private func harnessWithTwoUnreadSessions(metadataReloadInterval: TimeInterval = 0) throws -> MonitorHarness {
        let harness = try MonitorHarness(metadataReloadInterval: metadataReloadInterval)
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.writeSession("session-busy", pid: 101, status: "idle", at: -60, overrides: ["hostSessionId": otherID.rawValue])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20)]
        )
        harness.refresh()
        harness.isClaudeFrontmost = false
        try harness.completeTurn(pid: 100, from: 0, to: 95)
        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)
        return harness
    }

    private func isUnread(_ harness: MonitorHarness, _ id: SessionID) -> Bool? {
        harness.monitor.panelState.recentlyFinished.first { $0.sessionID == id }?.isUnread
    }

    private func refresh(_ harness: MonitorHarness, times: Int) {
        for _ in 0..<times {
            harness.refresh()
        }
    }

    @Test func returningToClaudeWithSessionStillFocusedMarksTurnReadAfterDwell() throws {
        let harness = try harnessWithTwoUnreadSessions()

        harness.isClaudeFrontmost = true
        harness.refresh()
        refresh(harness, times: 6)
        #expect(isUnread(harness, busyID) == true)

        harness.refresh()

        #expect(isUnread(harness, busyID) == false)
        #expect(isUnread(harness, otherID) == true)
    }

    @Test func leavingClaudeBeforeDwellKeepsTurnUnread() throws {
        let harness = try harnessWithTwoUnreadSessions()

        harness.isClaudeFrontmost = true
        refresh(harness, times: 5)
        harness.isClaudeFrontmost = false
        harness.refresh()
        harness.isClaudeFrontmost = true
        refresh(harness, times: 5)

        #expect(isUnread(harness, busyID) == true)
    }

    @Test func refreshGapRestartsDwell() throws {
        let harness = try harnessWithTwoUnreadSessions()

        harness.isClaudeFrontmost = true
        harness.refresh()
        harness.refresh(advancingClockBy: 30)
        refresh(harness, times: 6)
        #expect(isUnread(harness, busyID) == true)

        harness.refresh()

        #expect(isUnread(harness, busyID) == false)
    }

    @Test func clockMovingBackRestartsDwell() throws {
        let harness = try harnessWithTwoUnreadSessions()

        harness.isClaudeFrontmost = true
        harness.refresh()
        harness.refresh(advancingClockBy: -3600)
        refresh(harness, times: 7)

        #expect(isUnread(harness, busyID) == false)
    }

    @Test func shownSessionWithoutLiveProcessKeepsOtherSessionUnread() throws {
        let harness = try harnessWithTwoUnreadSessions()
        try harness.folder.removeSession(pid: 100)
        harness.refresh()

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness, otherID) == true)
        #expect(isUnread(harness, busyID) == false)
    }

    /// The focus write of B lands just after a read of its file.
    @Test func focusWriteJustAfterMetadataReadKeepsPreviouslyShownSessionUnread() throws {
        let harness = try harnessWithTwoUnreadSessions(metadataReloadInterval: 5)
        harness.refresh(advancingClockBy: 6)

        harness.isClaudeFrontmost = true
        harness.refresh()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20), "lastActivityAt": Fixture.epochMilliseconds(97)]
        )
        harness.refresh(advancingClockBy: 1.0625)
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(300)]
        )
        harness.refresh(advancingClockBy: 0.9375)
        refresh(harness, times: 10)

        #expect(isUnread(harness, busyID) == true)
        #expect(isUnread(harness, otherID) == false)
    }

    @Test func openingOtherSessionFromPanelKeepsPreviouslyShownSessionUnread() throws {
        let harness = try harnessWithTwoUnreadSessions()

        harness.monitor.markViewed(otherID)
        harness.isClaudeFrontmost = true
        harness.refresh()
        harness.refresh()
        harness.refresh()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(200)]
        )
        for _ in 0..<10 {
            harness.refresh()
        }

        #expect(isUnread(harness, busyID) == true)
        #expect(isUnread(harness, otherID) == false)
    }

    @Test func focusSwitchHiddenByMetadataReloadIntervalKeepsPreviouslyShownSessionUnread() throws {
        let harness = try harnessWithTwoUnreadSessions(metadataReloadInterval: 5)
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20), "lastActivityAt": Fixture.epochMilliseconds(96)]
        )
        harness.refresh(advancingClockBy: 6)

        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(200)]
        )
        harness.isClaudeFrontmost = true
        for _ in 0..<12 {
            harness.refresh()
        }

        #expect(isUnread(harness, busyID) == true)
        #expect(isUnread(harness, otherID) == false)
    }

    @Test func returningToClaudeWithOtherSessionFocusedKeepsTurnUnread() throws {
        let harness = try harnessWithTwoUnreadSessions()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-5)]
        )

        harness.isClaudeFrontmost = true
        for _ in 0..<10 {
            harness.refresh()
        }

        #expect(isUnread(harness, busyID) == true)
    }

    @Test func turnEndingInSessionNeverFocusedIsUnread() throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.folder.writeDesktopMetadata(hostSessionId: Fixture.busySessionID, overrides: ["lastFocusedAt": NSNull()])
        harness.refresh()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(isUnread(harness) == true)
    }

    @Test func newTurnAfterViewIsUnreadAgain() throws {
        let harness = try harnessWithFinishedTurn()
        harness.monitor.markViewed(busyID)

        try harness.completeTurn(pid: 100, from: 200, to: 260)

        #expect(isUnread(harness) == true)
    }

    // MARK: Menu bar icon

    @Test func iconShowsUnreadCountWhenNoSessionRuns() throws {
        let harness = try harnessWithFinishedTurn()

        #expect(harness.monitor.panelState.icon == StatusIconState(activity: .noSessions, unreadCount: 1))
    }

    @Test func iconShowsRunningAndUnreadCounts() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.writeSession("session-idle", pid: 101, status: "busy", at: 100)
        harness.refresh()

        #expect(harness.monitor.panelState.icon == StatusIconState(activity: .running(count: 1), unreadCount: 1))
    }

    @Test func iconShowsWaitingAndUnreadCounts() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.writeSession("session-waiting", pid: 101)
        harness.refresh()

        #expect(harness.monitor.panelState.icon == StatusIconState(activity: .waiting(runningCount: 1), unreadCount: 1))
    }

    @Test func openingFromPanelClearsUnreadCount() throws {
        let harness = try harnessWithFinishedTurn()

        harness.monitor.markViewed(busyID)

        #expect(harness.monitor.panelState.icon.unreadCount == 0)
    }

    @Test func turnReadInClaudeIsNotCounted() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(120)]
        )
        harness.refresh()

        #expect(harness.monitor.panelState.icon == StatusIconState(activity: .noSessions, unreadCount: 0))
    }

    @Test func unsupportedFormatHidesUnreadCount() throws {
        let harness = try harnessWithFinishedTurn()
        try harness.folder.removeSession(pid: 100)
        try harness.folder.writeRawSession(pid: 101, contents: Fixture.data("session-unsupported"))
        harness.refresh()

        #expect(harness.monitor.panelState.icon == StatusIconState(activity: .unsupported, unreadCount: 0))
    }
}

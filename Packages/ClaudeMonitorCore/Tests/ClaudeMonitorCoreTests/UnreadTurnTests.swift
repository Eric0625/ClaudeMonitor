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

    /// Two turns that end while Claude is in the background.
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

    @Test func refreshGapOfThreeSecondsKeepsDwell() throws {
        let harness = try harnessWithTwoUnreadSessions()

        harness.isClaudeFrontmost = true
        harness.refresh()
        harness.refresh(advancingClockBy: 3)
        refresh(harness, times: 3)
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

    /// `otherID` opens after about five seconds, just after a read of its file.
    @Test func sessionShownForFiveSecondsStaysUnread() throws {
        let harness = try harnessWithTwoUnreadSessions(metadataReloadInterval: 5)
        harness.refresh(advancingClockBy: 6)

        harness.isClaudeFrontmost = true
        harness.refresh()
        refresh(harness, times: 5)
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20), "lastActivityAt": Fixture.epochMilliseconds(97)]
        )
        harness.refresh()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(300)]
        )
        refresh(harness, times: 10)

        #expect(isUnread(harness, busyID) == true)
        #expect(isUnread(harness, otherID) == false)
    }

    @Test func shownSessionWithoutTurnOrLiveProcessKeepsOtherSessionUnread() throws {
        let harness = try MonitorHarness()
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
        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)
        try harness.folder.removeSession(pid: 100)
        harness.refresh()

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness, otherID) == true)
    }

    @Test func focusMovingToOtherSessionRestartsDwell() throws {
        let harness = try harnessWithTwoUnreadSessions()
        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        try harness.folder.removeSession(pid: 100)
        try FileManager.default.removeItem(
            at: harness.folder.writeDesktopMetadata(hostSessionId: Fixture.busySessionID)
        )
        refresh(harness, times: 2)

        #expect(isUnread(harness, otherID) == true)
    }

    @Test func returningToClaudeWithOtherSessionFocusedKeepsTurnUnread() throws {
        let harness = try harnessWithTwoUnreadSessions()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-5)]
        )

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness, busyID) == true)
    }

    @Test func turnEndingAfterFocusSwitchHiddenByMetadataReloadIntervalIsUnread() throws {
        let harness = try MonitorHarness(metadataReloadInterval: 5)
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
        harness.isClaudeFrontmost = true
        harness.refresh(advancingClockBy: 6)
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20), "lastActivityAt": Fixture.epochMilliseconds(5)]
        )
        harness.refresh()
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(8)]
        )

        try harness.completeTurn(pid: 100, from: 0, to: 9)

        #expect(isUnread(harness, busyID) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    /// `busyID` is shown, and its process stopped before the monitor started.
    private func harnessLaunchedWhileShownSessionIsStopped() throws -> MonitorHarness {
        let harness = try MonitorHarness()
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
        return harness
    }

    @Test func sessionShownAtLaunchWithoutLiveProcessKeepsOtherSessionUnread() throws {
        let harness = try harnessLaunchedWhileShownSessionIsStopped()
        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness, otherID) == true)
    }

    @Test func turnEndingWhileSessionShownAtLaunchHasNoLiveProcessIsUnread() throws {
        let harness = try harnessLaunchedWhileShownSessionIsStopped()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)

        #expect(isUnread(harness, otherID) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    @Test func readTurnIsNotCheckedAgainWithLatestMetadata() throws {
        let fileManager = CountingFileManager()
        let harness = try MonitorHarness(metadataFileManager: fileManager)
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
        try harness.completeTurn(pid: 100, from: 0, to: 95)
        harness.isClaudeFrontmost = true
        refresh(harness, times: 2)
        fileManager.attributeReads = 0
        harness.refresh()
        let readsDuringDwell = fileManager.attributeReads
        refresh(harness, times: 6)
        #expect(isUnread(harness, busyID) == false)

        fileManager.attributeReads = 0
        harness.refresh()

        // One read checks that the turn is still unread.
        #expect(fileManager.attributeReads <= readsDuringDwell + 1)
    }

    @Test func stoppedSessionsAreNotCheckedOnEveryRefresh() throws {
        let fileManager = CountingFileManager()
        let harness = try MonitorHarness(metadataFileManager: fileManager)
        for index in 0..<50 {
            let id = "local_stopped-\(index)"
            try harness.writeSession("session-busy", pid: Int32(1000 + index), status: "idle", at: -60, overrides: ["hostSessionId": id])
            try harness.folder.writeDesktopMetadata(hostSessionId: id, overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-100 - Double(index))])
        }
        harness.refresh()
        for index in 0..<50 {
            try harness.folder.removeSession(pid: Int32(1000 + index))
        }
        harness.isClaudeFrontmost = true
        refresh(harness, times: 2)

        fileManager.attributeReads = 0
        harness.refresh()

        #expect(fileManager.attributeReads < 10)
    }

    // MARK: Side chat in the side pane of the shown session

    private let sideChatID = SessionID("local_side-chat")

    /// The side chat is focused 15 ms after its parent.
    private func harnessWithFocusedSideChat() throws -> MonitorHarness {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.writeSession("session-busy", pid: 102, status: "idle", at: -60, overrides: ["hostSessionId": sideChatID.rawValue])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: sideChatID.rawValue,
            overrides: [
                "lastFocusedAt": Fixture.epochMilliseconds(-9.985),
                "spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.busySessionID),
            ]
        )
        harness.refresh()
        return harness
    }

    @Test func parentOfFocusedSideChatBecomesReadAfterDwell() throws {
        let harness = try harnessWithFocusedSideChat()
        try harness.completeTurn(pid: 100, from: 0, to: 95)

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness) == false)
    }

    @Test func turnEndingInParentOfFocusedStoppedSideChatIsRead() throws {
        let harness = try harnessWithFocusedSideChat()
        try harness.folder.removeSession(pid: 102)
        harness.refresh()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(isUnread(harness) == false)
        #expect(harness.notifications.posted.isEmpty)
    }

    @Test func turnEndingInFocusedSideChatIsRead() throws {
        let harness = try harnessWithFocusedSideChat()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 102, from: 0, to: 95, hostSessionId: sideChatID.rawValue)

        #expect(isUnread(harness, sideChatID) == false)
        #expect(harness.notifications.posted.isEmpty)
    }

    @Test func turnEndingInOlderSideChatOfShownSessionIsUnread() throws {
        let harness = try harnessWithFocusedSideChat()
        let newerSideChatID = "local_newer-side-chat"
        try harness.writeSession("session-busy", pid: 103, status: "idle", at: -60, overrides: ["hostSessionId": newerSideChatID])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: newerSideChatID,
            overrides: [
                "lastFocusedAt": Fixture.epochMilliseconds(-5),
                "spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.busySessionID),
            ]
        )
        harness.refresh()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 102, from: 0, to: 95, hostSessionId: sideChatID.rawValue)

        #expect(isUnread(harness, sideChatID) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    @Test func turnEndingInSideChatFocusedBeforeItsParentIsUnread() throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.writeSession("session-busy", pid: 102, status: "idle", at: -60, overrides: ["hostSessionId": sideChatID.rawValue])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: sideChatID.rawValue,
            overrides: [
                "lastFocusedAt": Fixture.epochMilliseconds(-20),
                "spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.busySessionID),
            ]
        )
        harness.refresh()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 102, from: 0, to: 95, hostSessionId: sideChatID.rawValue)

        #expect(isUnread(harness, sideChatID) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    /// Side chat focus written after the focus of `otherID`.
    private func harnessWithSideChatFocusWrittenAfterOtherSession() throws -> MonitorHarness {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        try harness.writeSession("session-busy", pid: 101, status: "idle", at: -60, overrides: ["hostSessionId": otherID.rawValue])
        try harness.writeSession("session-busy", pid: 102, status: "idle", at: -60, overrides: ["hostSessionId": sideChatID.rawValue])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-9.7)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: sideChatID.rawValue,
            overrides: [
                "lastFocusedAt": Fixture.epochMilliseconds(-9.4),
                "spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.busySessionID),
            ]
        )
        harness.refresh()
        return harness
    }

    @Test func turnEndingInParentAfterUserMovedToOtherSessionIsUnread() throws {
        let harness = try harnessWithSideChatFocusWrittenAfterOtherSession()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(isUnread(harness) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    @Test func parentStaysUnreadWhileUserIsOnOtherSession() throws {
        let harness = try harnessWithSideChatFocusWrittenAfterOtherSession()
        try harness.completeTurn(pid: 100, from: 0, to: 95)

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness) == true)
    }

    @Test func turnEndingInSideChatAfterUserMovedToOtherSessionIsUnread() throws {
        let harness = try harnessWithSideChatFocusWrittenAfterOtherSession()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 102, from: 0, to: 95, hostSessionId: sideChatID.rawValue)

        #expect(isUnread(harness, sideChatID) == true)
        #expect(harness.notifications.posted.count == 1)
    }

    /// Side chat in the main pane, because its parent is archived.
    private func harnessWithSideChatOfArchivedParent() throws -> MonitorHarness {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 101, status: "idle", at: -60, overrides: ["hostSessionId": otherID.rawValue])
        try harness.writeSession("session-busy", pid: 102, status: "idle", at: -60, overrides: ["hostSessionId": sideChatID.rawValue])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-30), "isArchived": true]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: sideChatID.rawValue,
            overrides: [
                "lastFocusedAt": Fixture.epochMilliseconds(-10),
                "spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.busySessionID),
            ]
        )
        harness.refresh()
        return harness
    }

    @Test func turnEndingInSideChatOfArchivedParentIsRead() throws {
        let harness = try harnessWithSideChatOfArchivedParent()
        harness.isClaudeFrontmost = true

        try harness.completeTurn(pid: 102, from: 0, to: 95, hostSessionId: sideChatID.rawValue)

        #expect(isUnread(harness, sideChatID) == false)
        #expect(harness.notifications.posted.isEmpty)
    }

    @Test func sideChatOfArchivedParentBecomesReadAfterDwell() throws {
        let harness = try harnessWithSideChatOfArchivedParent()
        try harness.completeTurn(pid: 102, from: 0, to: 95, hostSessionId: sideChatID.rawValue)
        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness, sideChatID) == false)
        #expect(isUnread(harness, otherID) == true)
    }

    @Test func otherSessionBecomesReadAfterDwellWhileParentWithoutLiveProcessStaysUnread() throws {
        let harness = try harnessWithSideChatFocusWrittenAfterOtherSession()
        try harness.completeTurn(pid: 100, from: 0, to: 95)
        try harness.folder.removeSession(pid: 100)
        harness.refresh()
        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness) == true)
        #expect(isUnread(harness, otherID) == false)
    }

    @Test func otherSessionStaysUnreadWhileParentWithoutLiveProcessShowsFocusedSideChat() throws {
        let harness = try MonitorHarness()
        try harness.writeSession("session-busy", pid: 101, status: "idle", at: -60, overrides: ["hostSessionId": otherID.rawValue])
        try harness.writeSession("session-busy", pid: 102, status: "idle", at: -60, overrides: ["hostSessionId": sideChatID.rawValue])
        try harness.folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-10)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: otherID.rawValue,
            overrides: ["lastFocusedAt": Fixture.epochMilliseconds(-20)]
        )
        try harness.folder.writeDesktopMetadata(
            hostSessionId: sideChatID.rawValue,
            overrides: [
                "lastFocusedAt": Fixture.epochMilliseconds(-9.985),
                "spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.busySessionID),
            ]
        )
        harness.refresh()
        try harness.completeTurn(pid: 101, from: 0, to: 96, hostSessionId: otherID.rawValue)

        harness.isClaudeFrontmost = true
        refresh(harness, times: 10)

        #expect(isUnread(harness, otherID) == true)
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

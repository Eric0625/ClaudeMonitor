import Foundation
import Testing
@testable import ClaudeMonitorCore

@MainActor
struct SideChatRowTests {
    private let parentTitle = "Card stop position fix"

    private func harness(
        sideChatOverrides: [String: Any],
        parentOverrides: [String: Any] = [:]
    ) throws -> MonitorHarness {
        let harness = try MonitorHarness()
        try harness.folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: parentOverrides)
        try harness.folder.writeDesktopMetadata(hostSessionId: Fixture.busySessionID, overrides: sideChatOverrides)
        return harness
    }

    private var sideChatOverrides: [String: Any] {
        ["spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.idleSessionID)]
    }

    @Test func runningSideChatRowHasParentTitle() throws {
        let harness = try harness(sideChatOverrides: sideChatOverrides)
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.sideChat == SideChatInfo(parentTitle: parentTitle))
    }

    @Test func finishedSideChatRowHasParentTitle() throws {
        let harness = try harness(sideChatOverrides: sideChatOverrides)
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: 0)
        harness.refresh()
        try harness.completeTurn(pid: 100, from: 10, to: 23)

        #expect(harness.monitor.panelState.recentlyFinished.first?.sideChat == SideChatInfo(parentTitle: parentTitle))
    }

    @Test func sideChatWithArchivedParentHasNoParentTitle() throws {
        let harness = try harness(sideChatOverrides: sideChatOverrides, parentOverrides: ["isArchived": true])
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.sideChat == SideChatInfo(parentTitle: nil))
    }

    @Test func mainSessionRowHasNoSideChatData() throws {
        let harness = try harness(sideChatOverrides: [:])
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.sideChat == nil)
    }

    // MARK: The "btw: " title prefix that Claude gives a side chat

    private var prefixedSideChatOverrides: [String: Any] {
        sideChatOverrides.merging(["title": "btw: what does this mean"]) { _, new in new }
    }

    @Test func runningSideChatRowTitleHasNoBtwPrefix() throws {
        let harness = try harness(sideChatOverrides: prefixedSideChatOverrides)
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.title == "what does this mean")
    }

    @Test func finishedSideChatRowTitleHasNoBtwPrefix() throws {
        let harness = try harness(sideChatOverrides: prefixedSideChatOverrides)
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: 0)
        harness.refresh()
        try harness.completeTurn(pid: 100, from: 10, to: 23)

        #expect(harness.monitor.panelState.recentlyFinished.first?.title == "what does this mean")
    }

    @Test func sideChatNotificationKeepsBtwPrefix() throws {
        let harness = try harness(sideChatOverrides: prefixedSideChatOverrides)
        try harness.writeSession("session-busy", pid: 100, status: "idle", at: -60)
        harness.refresh()
        harness.isClaudeFrontmost = false
        try harness.completeTurn(pid: 100, from: 0, to: 95)

        #expect(harness.notifications.posted.count == 1)
        #expect(harness.notifications.posted.first?.body.hasPrefix("btw: what does this mean · ") == true)
    }

    @Test func sideChatTitleThatIsOnlyThePrefixIsKept() throws {
        let harness = try harness(sideChatOverrides: sideChatOverrides.merging(["title": "btw:"]) { _, new in new })
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.title == "btw:")
    }

    @Test func mainSessionRowTitleKeepsBtwPrefix() throws {
        let harness = try harness(sideChatOverrides: ["title": "btw: notes"])
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.title == "btw: notes")
    }

    @Test func sessionStartedFromAnotherSessionHasNoSideChatData() throws {
        let harness = try harness(
            sideChatOverrides: ["spawnedFrom": Fixture.sideSessionSpawnedFrom(parent: Fixture.idleSessionID)]
        )
        try harness.writeSession("session-busy", pid: 100, status: "busy", at: 0)

        harness.refresh()

        #expect(harness.monitor.panelState.running.first?.sideChat == nil)
    }
}

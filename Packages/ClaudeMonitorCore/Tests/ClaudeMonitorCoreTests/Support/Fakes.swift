import Foundation
@testable import ClaudeMonitorCore

final class FakeProcessInspector: ProcessInspector {
    var startTimes: [Int32: Date] = [:]

    func processStartTime(pid: Int32) -> Date? {
        startTimes[pid]
    }
}

final class FakeProcessTable: ProcessTable {
    private struct Record {
        var parent: Int32
        var entry: ProcessEntry
        var arguments: [String]?
        var directory: String?
        var outputPath: String?
    }

    private var records: [Int32: Record] = [:]
    private(set) var argumentReads: [Int32] = []

    func addProcess(
        pid: Int32,
        parent: Int32,
        startedAt: Date,
        arguments: [String]?,
        processGroupID: Int32? = nil,
        isSessionLeader: Bool = false,
        terminalForegroundGroupID: Int32? = nil,
        directory: String? = nil,
        outputPath: String? = nil
    ) {
        let entry = ProcessEntry(
            identity: ProcessIdentity(pid: pid, startedAt: startedAt),
            processGroupID: processGroupID ?? pid,
            isSessionLeader: isSessionLeader,
            terminalForegroundGroupID: terminalForegroundGroupID
        )
        records[pid] = Record(parent: parent, entry: entry, arguments: arguments, directory: directory, outputPath: outputPath)
    }

    func removeProcess(pid: Int32) {
        records[pid] = nil
    }

    func setForegroundGroup(_ groupID: Int32, ofShell pid: Int32) {
        records[pid]?.entry.terminalForegroundGroupID = groupID
    }

    /// Changes the arguments and keeps the identity, as `exec` does.
    func setArguments(_ arguments: [String]?, ofProcess pid: Int32) {
        records[pid]?.arguments = arguments
    }

    func childPIDs(of pid: Int32) -> [Int32] {
        records.filter { $0.value.parent == pid }.map(\.key).sorted()
    }

    func entry(pid: Int32) -> ProcessEntry? {
        records[pid]?.entry
    }

    func arguments(pid: Int32) -> [String]? {
        argumentReads.append(pid)
        return records[pid]?.arguments
    }

    func currentDirectory(pid: Int32) -> String? {
        records[pid]?.directory
    }

    func standardOutputPath(pid: Int32) -> String? {
        records[pid]?.outputPath
    }
}

final class RecordingNotificationPoster: NotificationPosting {
    private(set) var posted: [TurnNotification] = []

    func post(_ notification: TurnNotification) {
        posted.append(notification)
    }
}

/// Counts the reads of file attributes, one for each metadata file check.
final class CountingFileManager: FileManager, @unchecked Sendable {
    var attributeReads = 0

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        attributeReads += 1
        return try super.attributesOfItem(atPath: path)
    }
}

final class TestClock {
    var now: Date

    init(now: Date) {
        self.now = now
    }
}

final class FrontmostState {
    var isClaudeFrontmost = false
}

final class ClaudeAppState {
    var pids: [Int32] = []
}

/// A monitor that reads a fixture folder, with a fake process table and notification center.
@MainActor
final class MonitorHarness {
    let folder: FixtureFolder
    let processes = FakeProcessInspector()
    let processTable = FakeProcessTable()
    let notifications = RecordingNotificationPoster()
    let clock = TestClock(now: Fixture.baseTime)
    let frontmost = FrontmostState()
    private let claudeAppState = ClaudeAppState()
    let monitor: SessionMonitor

    var isClaudeFrontmost: Bool {
        get { frontmost.isClaudeFrontmost }
        set { frontmost.isClaudeFrontmost = newValue }
    }

    var claudeAppPIDs: [Int32] {
        get { claudeAppState.pids }
        set { claudeAppState.pids = newValue }
    }

    init(
        visibleSurfaces: Set<SessionSurface> = [.desktop],
        metadataReloadInterval: TimeInterval = 0,
        metadataFileManager: FileManager = .default
    ) throws {
        let folder = try FixtureFolder()
        self.folder = folder
        let clock = self.clock
        let frontmost = self.frontmost
        let claudeAppState = self.claudeAppState
        monitor = SessionMonitor(
            configuration: SessionMonitor.Configuration(
                sessionsDirectory: folder.sessionsDirectory,
                desktopSessionsDirectory: folder.desktopSessionsDirectory,
                visibleSurfaces: visibleSurfaces,
                metadataReloadInterval: metadataReloadInterval
            ),
            processInspector: processes,
            processTable: processTable,
            notificationPoster: notifications,
            now: { clock.now },
            isClaudeFrontmost: { frontmost.isClaudeFrontmost },
            claudeAppProcessIDs: { claudeAppState.pids },
            metadataFileManager: metadataFileManager
        )
    }

    /// Writes the session file and marks its process as running.
    func writeSession(
        _ fixture: String,
        pid: Int32,
        status: String? = nil,
        at seconds: TimeInterval? = nil,
        overrides: [String: Any] = [:]
    ) throws {
        var values = overrides
        if let status {
            values["status"] = status
        }
        if let seconds {
            values["statusUpdatedAt"] = Fixture.epochMilliseconds(seconds)
            values["updatedAt"] = Fixture.epochMilliseconds(seconds)
        }
        if values["status"] != nil, values["status"] as? String != "waiting", values["waitingFor"] == nil {
            values["waitingFor"] = NSNull()
        }
        try folder.writeSession(fixture, pid: pid, overrides: values)
        processes.startTimes[pid] = Fixture.processStart
    }

    /// Adds a Claude Code shell as a child of the session process, with its start `seconds` after the fixture base time.
    func addClaudeShell(sessionPID: Int32, shellPID: Int32, command: String, startedAt seconds: TimeInterval) {
        processTable.addProcess(
            pid: shellPID, parent: sessionPID, startedAt: Fixture.date(seconds),
            arguments: Fixture.claudeShellArguments(command: command)
        )
    }

    /// Adds a Claude Code shell whose session process ended. Its parent is `launchd`, and its output goes to a task file of the session.
    func addDetachedClaudeShell(sessionId: String, shellPID: Int32, command: String, startedAt seconds: TimeInterval) {
        processTable.addProcess(
            pid: shellPID, parent: 1, startedAt: Fixture.date(seconds),
            arguments: Fixture.claudeShellArguments(command: command),
            outputPath: Fixture.taskOutputPath(sessionId: sessionId)
        )
    }

    /// Writes `busy` at `start` and `idle` at `end`, with a read after each write.
    func completeTurn(pid: Int32, from start: TimeInterval, to end: TimeInterval, hostSessionId: String? = nil) throws {
        let overrides: [String: Any] = hostSessionId.map { ["hostSessionId": $0] } ?? [:]
        try writeSession("session-busy", pid: pid, status: "busy", at: start, overrides: overrides)
        refresh()
        try writeSession("session-busy", pid: pid, status: "idle", at: end, overrides: overrides)
        refresh()
    }

    @discardableResult
    func refresh(advancingClockBy seconds: TimeInterval = 1) -> [SessionEvent] {
        clock.now = clock.now.addingTimeInterval(seconds)
        return monitor.refresh()
    }
}

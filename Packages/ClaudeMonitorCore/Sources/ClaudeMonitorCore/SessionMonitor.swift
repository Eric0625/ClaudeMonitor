import Foundation
import Observation

/// Reads the session files, sends events to the store and notifications, and publishes the panel state.
@MainActor
@Observable
public final class SessionMonitor {
    public struct Configuration: Sendable {
        public var sessionsDirectory: URL
        public var desktopSessionsDirectory: URL
        public var visibleSurfaces: Set<SessionSurface>
        /// The maximum number of sessions in "Recently finished".
        public var recentlyFinishedLimit: Int
        /// The minimum time between two reads of the same desktop metadata file.
        ///
        /// The monitor ignores this time when it starts, and when it reads the focus again before it marks a turn read.
        public var metadataReloadInterval: TimeInterval
        /// The time that Claude must stay in front with the same session in its main pane before the latest turn of that session is read.
        ///
        /// A focused side chat counts as its parent session.
        /// The monitor reads the latest focus again before it marks the turn.
        /// Thus Claude showed the session for at least this time minus the delay before Claude writes `lastFocusedAt`.
        /// This is true only when Claude starts the process of a newly selected session before it writes `lastFocusedAt`.
        /// A newly selected session with a stopped process is not a candidate for the focus until its process starts.
        public var focusDwellInterval: TimeInterval

        public init(
            sessionsDirectory: URL,
            desktopSessionsDirectory: URL,
            visibleSurfaces: Set<SessionSurface> = [.desktop],
            recentlyFinishedLimit: Int = 10,
            metadataReloadInterval: TimeInterval = 5,
            focusDwellInterval: TimeInterval = 7
        ) {
            self.sessionsDirectory = sessionsDirectory
            self.desktopSessionsDirectory = desktopSessionsDirectory
            self.visibleSurfaces = visibleSurfaces
            self.recentlyFinishedLimit = recentlyFinishedLimit
            self.metadataReloadInterval = metadataReloadInterval
            self.focusDwellInterval = focusDwellInterval
        }

        public init(paths: ClaudePaths) {
            self.init(sessionsDirectory: paths.sessionsDirectory, desktopSessionsDirectory: paths.desktopSessionsDirectory)
        }
    }

    public private(set) var panelState = PanelState.empty

    @ObservationIgnored private let reader: SessionDirectoryReader
    @ObservationIgnored private let filter: LiveSessionFilter
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let metadataReader: DesktopMetadataReader
    @ObservationIgnored private let notificationService: NotificationService
    @ObservationIgnored private let recentlyFinishedLimit: Int
    @ObservationIgnored private let isClaudeFrontmost: @MainActor () -> Bool
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let focusDwellInterval: TimeInterval
    @ObservationIgnored private let scanner: BackgroundCommandScanner
    @ObservationIgnored private let claudeAppProcessIDs: @MainActor () -> [Int32]
    @ObservationIgnored private var backgroundScan = BackgroundScan(commandsBySessionPID: [:], terminals: [])
    @ObservationIgnored private var formatSupport = SessionFormatSupport.supported
    /// The end time of the latest turn that the user saw, for each session.
    @ObservationIgnored private var viewedTurnEnds: [SessionID: Date] = [:]
    @ObservationIgnored private var focusStreak: FocusStreak?
    /// Live sessions and the main session that Claude shows, also after its process stops.
    @ObservationIgnored private var focusCandidateIDs: Set<SessionID> = []
    /// The first refresh finds the shown session in the metadata files that changed last, because it can have no live process.
    @ObservationIgnored private var needsFocusScan = true

    /// The session in the main pane of Claude, and the focused side chat in its side pane.
    private struct ShownSessions {
        var main: SessionID
        var sideChat: SessionID?

        var ids: Set<SessionID> {
            Set([main, sideChat].compactMap { $0 })
        }
    }

    /// The main session while Claude is in front.
    private struct FocusStreak {
        var id: SessionID
        var since: Date
        var lastRefreshAt: Date
    }

    /// A longer gap, such as sleep, can hide a focus change.
    private static let maxFocusRefreshGap: TimeInterval = 3

    public convenience init(
        configuration: Configuration,
        processInspector: ProcessInspector,
        processTable: ProcessTable,
        notificationPoster: NotificationPosting,
        now: @escaping @MainActor () -> Date,
        isClaudeFrontmost: @escaping @MainActor () -> Bool,
        claudeAppProcessIDs: @escaping @MainActor () -> [Int32]
    ) {
        self.init(
            configuration: configuration,
            processInspector: processInspector,
            processTable: processTable,
            notificationPoster: notificationPoster,
            now: now,
            isClaudeFrontmost: isClaudeFrontmost,
            claudeAppProcessIDs: claudeAppProcessIDs,
            metadataFileManager: .default
        )
    }

    init(
        configuration: Configuration,
        processInspector: ProcessInspector,
        processTable: ProcessTable,
        notificationPoster: NotificationPosting,
        now: @escaping @MainActor () -> Date,
        isClaudeFrontmost: @escaping @MainActor () -> Bool,
        claudeAppProcessIDs: @escaping @MainActor () -> [Int32],
        metadataFileManager: FileManager
    ) {
        scanner = BackgroundCommandScanner(processTable: processTable)
        self.claudeAppProcessIDs = claudeAppProcessIDs
        self.isClaudeFrontmost = isClaudeFrontmost
        self.now = now
        focusDwellInterval = configuration.focusDwellInterval
        reader = SessionDirectoryReader(directory: configuration.sessionsDirectory)
        filter = LiveSessionFilter(processInspector: processInspector, visibleSurfaces: configuration.visibleSurfaces)
        store = SessionStore()
        recentlyFinishedLimit = configuration.recentlyFinishedLimit
        metadataReader = DesktopMetadataReader(
            rootDirectory: configuration.desktopSessionsDirectory,
            reloadInterval: configuration.metadataReloadInterval,
            now: { MainActor.assumeIsolated { now() } },
            fileManager: metadataFileManager
        )
        notificationService = NotificationService(poster: notificationPoster)
    }

    /// Reads all session files once. The first call is the baseline and shows no notification.
    @discardableResult
    public func refresh() -> [SessionEvent] {
        let scan = reader.read()
        let events = store.apply(filter.liveSessions(from: scan.records))
        let idleSessions = store.sessions.values.map(\.record).filter { $0.status == .idle }
            .map { SessionProcess(pid: $0.pid, sessionId: $0.sessionId) }
        backgroundScan = scanner.scan(idleSessions: idleSessions, claudeAppPIDs: claudeAppProcessIDs())
        let shown = updateFocusCandidates()
        let seenIDs = markTurnsSeenAsTheyEnded(events)
        // The user saw these turns end in Claude.
        let unseenEvents = events.filter { !seenIDs.contains($0.sessionID) }
        notificationService.handle(unseenEvents) { id in
            store.sessions[id].map { title(for: $0.record) } ?? id.rawValue
        }
        markFocusedTurnSeenAfterDwell(mainID: shown?.main)
        formatSupport = scan.formatSupport
        publishPanelState()
        return events
    }

    /// Marks the latest finished turn of the session as read. Call it when the user opens the session from this app.
    public func markViewed(_ id: SessionID) {
        guard let turn = store.recentTurns.first(where: { $0.sessionID == id }) else { return }
        viewedTurnEnds[id] = turn.endedAt
        publishPanelState()
    }

    /// Calls `sendSignal` with the process group ID only when the same group with the same leader is still in the foreground of the Terminal tab and runs the same command text. `sendSignal` returns 0 or an `errno` value.
    public func interruptTerminalCommand(
        _ command: TerminalCommand,
        sendSignal: (Int32) -> Int32
    ) -> TerminalInterruptResult {
        scanner.interrupt(command, sendSignal: sendSignal)
    }

    /// A side chat opens its parent session, because Claude shows the side chat in the side pane of the parent.
    public func openTarget(for id: SessionID) -> SessionOpenTarget {
        let metadata = metadataReader.metadata(for: id)
        if let parentID = sideChatParentID(of: metadata) {
            return SessionOpenTarget(sessionID: parentID, isArchived: false)
        }
        return SessionOpenTarget(sessionID: id, isArchived: metadata?.isArchived ?? false)
    }

    /// The unarchived parent that shows the side chat in its side pane.
    private func sideChatParentID(of metadata: DesktopSessionMetadata?) -> SessionID? {
        guard
            let parentID = metadata?.sideChatParentID,
            let parent = metadataReader.metadata(for: parentID),
            !parent.isArchived
        else {
            return nil
        }
        return parentID
    }

    /// `nil` for a session that is not a side chat.
    private func sideChatInfo(for id: SessionID) -> SideChatInfo? {
        guard let parentID = metadataReader.metadata(for: id)?.sideChatParentID else { return nil }
        let parent = metadataReader.metadata(for: parentID)
        let title = parent.flatMap { $0.isArchived ? nil : $0.title?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return SideChatInfo(parentTitle: title?.isEmpty == false ? title : nil)
    }

    /// A turn that ends in the session that Claude shows in front is read.
    /// - Returns: The sessions whose turns the user saw end.
    private func markTurnsSeenAsTheyEnded(_ events: [SessionEvent]) -> Set<SessionID> {
        let completedIDs = events.compactMap { event -> SessionID? in
            if case .turnCompleted = event.kind { event.sessionID } else { nil }
        }
        guard
            !completedIDs.isEmpty,
            isClaudeFrontmost(),
            let shown = shownSessions(among: focusCandidateIDs, readingLatestMetadata: true)
        else {
            return []
        }
        var seenIDs: Set<SessionID> = []
        for id in completedIDs where shown.ids.contains(id) {
            if let turn = store.recentTurns.first(where: { $0.sessionID == id }) {
                viewedTurnEnds[id] = turn.endedAt
                seenIDs.insert(id)
            }
        }
        return seenIDs
    }

    /// Marks the main session read after the dwell, because Claude does not change `lastFocusedAt` when the user returns to it.
    private func markFocusedTurnSeenAfterDwell(mainID: SessionID?) {
        guard isClaudeFrontmost(), let mainID else {
            focusStreak = nil
            return
        }
        let now = now()
        guard
            let streak = focusStreak,
            streak.id == mainID,
            (0...Self.maxFocusRefreshGap).contains(now.timeIntervalSince(streak.lastRefreshAt))
        else {
            focusStreak = FocusStreak(id: mainID, since: now, lastRefreshAt: now)
            return
        }
        focusStreak?.lastRefreshAt = now
        guard
            now.timeIntervalSince(streak.since) >= focusDwellInterval,
            let turn = store.recentTurns.first(where: { $0.sessionID == mainID }),
            isUnread(turn),
            shownSessions(among: focusCandidateIDs, readingLatestMetadata: true)?.main == mainID
        else {
            return
        }
        viewedTurnEnds[mainID] = turn.endedAt
    }

    /// Keeps the live sessions and the main session that Claude shows.
    /// - Returns: The sessions that Claude shows.
    private func updateFocusCandidates() -> ShownSessions? {
        if needsFocusScan {
            needsFocusScan = false
            focusCandidateIDs = Set([metadataReader.newestFocusedSessionID()].compactMap { $0 })
        }
        let liveIDs = Set(store.sessions.keys)
        let shown = shownSessions(among: liveIDs.union(focusCandidateIDs))
        focusCandidateIDs = liveIDs.union([shown?.main].compactMap { $0 })
        return shown
    }

    /// The session with the newest focus, with side chats counted as their parents, and its side chat focused after it.
    private func shownSessions(among candidateIDs: Set<SessionID>, readingLatestMetadata: Bool = false) -> ShownSessions? {
        let read: (SessionID) -> DesktopSessionMetadata? = readingLatestMetadata
            ? metadataReader.latestMetadata(for:)
            : metadataReader.metadata(for:)
        var mainFocuses: [SessionID: Date] = [:]
        var sideChats: [(id: SessionID, parentID: SessionID, focusedAt: Date)] = []
        for id in candidateIDs {
            guard let metadata = read(id), let focusedAt = metadata.lastFocusedAt else { continue }
            if let parentID = sideChatParentID(of: metadata) {
                sideChats.append((id, parentID, focusedAt))
            } else {
                mainFocuses[id] = focusedAt
            }
        }
        // Claude can write the focus of a side chat after the user selects a different session.
        for sideChat in sideChats where mainFocuses[sideChat.parentID] == nil {
            mainFocuses[sideChat.parentID] = read(sideChat.parentID)?.lastFocusedAt
        }
        guard let main = mainFocuses.max(by: { $0.value < $1.value }) else { return nil }
        let sideChatID = sideChats
            .filter { $0.parentID == main.key && $0.focusedAt >= main.value }
            .max { $0.focusedAt < $1.focusedAt }?
            .id
        return ShownSessions(main: main.key, sideChat: sideChatID)
    }

    private func publishPanelState() {
        let nextState = makePanelState()
        if nextState != panelState {
            panelState = nextState
        }
    }

    private func makePanelState() -> PanelState {
        let running = store.sessions.values.compactMap(runningRow).sorted(by: Self.runningOrder)
        let runningIDs = Set(running.map(\.id))
        let backgroundSessions = backgroundSessionRows()
        let hiddenIDs = runningIDs.union(backgroundSessions.map(\.id))
        let finishedTurns = store.recentTurns.filter { !hiddenIDs.contains($0.sessionID) }.prefix(recentlyFinishedLimit)
        let finished = finishedTurns.map { turn in
            FinishedTurnRow(
                id: turn.sessionID.rawValue,
                sessionID: turn.sessionID,
                title: rowTitle(for: turn.record),
                folderName: turn.record.folderName,
                endedAt: turn.endedAt,
                duration: turn.duration,
                isUnread: isUnread(turn),
                openTarget: openTarget(for: turn.sessionID),
                sideChat: sideChatInfo(for: turn.sessionID)
            )
        }

        let icon: StatusIconState
        let formatWarning: String?
        switch formatSupport {
        case .unsupported(let version):
            icon = StatusIconState(activity: .unsupported, unreadCount: 0)
            formatWarning = "Unsupported Claude Code session format (version \(version ?? "unknown"))"
        case .supported:
            formatWarning = nil
            let activity: StatusActivity
            if running.contains(where: \.isWaiting) {
                activity = .waiting(runningCount: running.count)
            } else if !running.isEmpty {
                activity = .running(count: running.count)
            } else {
                activity = .noSessions
            }
            icon = StatusIconState(activity: activity, unreadCount: finished.count(where: \.isUnread) + backgroundSessions.count(where: \.isUnread))
        }
        return PanelState(
            running: running,
            background: BackgroundSection(sessions: backgroundSessions, terminals: backgroundScan.terminals),
            recentlyFinished: finished,
            formatWarning: formatWarning,
            icon: icon
        )
    }

    private func backgroundSessionRows() -> [BackgroundSessionRow] {
        store.sessions.values.compactMap { session -> BackgroundSessionRow? in
            guard let commands = backgroundScan.commandsBySessionPID[session.record.pid], !commands.isEmpty else { return nil }
            let id = session.record.id
            let turn = store.recentTurns.first { $0.sessionID == id }
            return BackgroundSessionRow(
                id: id,
                title: rowTitle(for: session.record),
                folderName: session.record.folderName,
                sideChat: sideChatInfo(for: id),
                isUnread: turn.map(isUnread) ?? false,
                commands: commands,
                openTarget: openTarget(for: id)
            )
        }
        .sorted { ($0.commands[0].startedAt, $0.id.rawValue) < ($1.commands[0].startedAt, $1.id.rawValue) }
    }

    private func runningRow(_ session: TrackedSession) -> RunningSessionRow? {
        let activity: RunningActivity
        switch session.record.status {
        case .idle: return nil
        case .busy: activity = .working
        case .waiting(let reason): activity = .waiting(reason)
        case .unknown(let raw): activity = .unrecognized(raw)
        }
        return RunningSessionRow(
            id: session.record.id,
            title: rowTitle(for: session.record),
            folderName: session.record.folderName,
            activity: activity,
            turnStartedAt: session.turnStartedAt,
            openTarget: openTarget(for: session.record.id),
            sideChat: sideChatInfo(for: session.record.id)
        )
    }

    private func isUnread(_ turn: CompletedTurn) -> Bool {
        let viewedAt = [metadataReader.metadata(for: turn.sessionID)?.lastFocusedAt, viewedTurnEnds[turn.sessionID]]
            .compactMap { $0 }
            .max()
        guard let viewedAt else { return true }
        return viewedAt < turn.endedAt
    }

    /// The desktop title, else the session name, else the folder name.
    private func title(for record: SessionRecord) -> String {
        let candidates = [metadataReader.metadata(for: record.id)?.title, record.name, record.folderName]
        return candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            ?? "Untitled session"
    }

    /// The title of a panel row. A side chat row has a "Side chat" tag, so its title has no "btw:" prefix.
    private func rowTitle(for record: SessionRecord) -> String {
        let title = title(for: record)
        guard
            metadataReader.metadata(for: record.id)?.sideChatParentID != nil,
            title.hasPrefix(Self.sideChatTitlePrefix)
        else {
            return title
        }
        let rest = title.dropFirst(Self.sideChatTitlePrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? title : rest
    }

    private static let sideChatTitlePrefix = "btw:"

    private static func runningOrder(_ lhs: RunningSessionRow, _ rhs: RunningSessionRow) -> Bool {
        if lhs.isWaiting != rhs.isWaiting {
            return lhs.isWaiting
        }
        let lhsStart = lhs.turnStartedAt ?? .distantPast
        let rhsStart = rhs.turnStartedAt ?? .distantPast
        if lhsStart != rhsStart {
            return lhsStart > rhsStart
        }
        return lhs.id.rawValue < rhs.id.rawValue
    }
}

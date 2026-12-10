import Foundation

/// What a running session does now.
public enum RunningActivity: Equatable, Sendable {
    case working
    case waiting(WaitingReason)
    /// A `status` value that this version of the app does not know.
    case unrecognized(String)
}

/// Marks a row of a side chat.
public struct SideChatInfo: Equatable, Sendable {
    /// The title of the parent session. `nil` when the parent is not known or is archived, or its title is empty.
    public var parentTitle: String?
}

public struct RunningSessionRow: Identifiable, Equatable, Sendable {
    public var id: SessionID
    public var title: String
    public var folderName: String
    public var activity: RunningActivity
    public var turnStartedAt: Date?
    public var openTarget: SessionOpenTarget
    public var sideChat: SideChatInfo?

    /// The waiting reason, or the raw status value when the app does not know it.
    public var activityText: String? {
        switch activity {
        case .working: nil
        case .waiting(let reason): reason.displayText
        case .unrecognized(let raw): raw
        }
    }

    public var isWaiting: Bool {
        if case .waiting = activity { true } else { false }
    }
}

public struct FinishedTurnRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var sessionID: SessionID
    public var title: String
    public var folderName: String
    public var endedAt: Date
    /// `nil` when the whole turn happened between two reads.
    public var duration: TimeInterval?
    /// True when the user did not open the session after this turn ended, in Claude or from this app.
    public var isUnread: Bool
    public var openTarget: SessionOpenTarget
    public var sideChat: SideChatInfo?
}

/// An idle session that has background commands.
public struct BackgroundSessionRow: Identifiable, Equatable, Sendable {
    public var id: SessionID
    public var title: String
    public var folderName: String
    public var sideChat: SideChatInfo?
    /// True when the latest finished turn of the session is unread. False when the monitor has no finished turn for it.
    public var isUnread: Bool
    /// Oldest first. Never empty.
    public var commands: [BackgroundCommand]
    public var openTarget: SessionOpenTarget
}

/// The sessions with background commands and the commands of Terminal tabs.
public struct BackgroundSection: Equatable, Sendable {
    /// Longest running first.
    public var sessions: [BackgroundSessionRow]
    /// Longest running first.
    public var terminals: [TerminalCommand]

    public var rowCount: Int { sessions.count + terminals.count }
    public var isEmpty: Bool { rowCount == 0 }

    public static let empty = BackgroundSection(sessions: [], terminals: [])
}

/// What the running sessions show in the menu bar.
public enum StatusActivity: Equatable, Sendable {
    /// No session runs.
    case noSessions
    case running(count: Int)
    case waiting(runningCount: Int)
    case unsupported
}

/// Everything that the menu bar icon shows.
public struct StatusIconState: Equatable, Sendable {
    public var activity: StatusActivity
    /// The number of unread rows in "Recently finished" and unread session rows in "Background".
    public var unreadCount: Int

    public init(activity: StatusActivity, unreadCount: Int) {
        self.activity = activity
        self.unreadCount = unreadCount
    }
}

/// Everything that the menu bar icon and the panel show.
public struct PanelState: Equatable, Sendable {
    /// Sessions that are `busy`, `waiting`, or in an unknown status. Waiting sessions come first.
    public var running: [RunningSessionRow]
    /// Idle sessions with background commands, and Terminal commands of the Claude app.
    public var background: BackgroundSection
    /// The latest completed turn of each session that is not in `running` or `background`, newest first.
    public var recentlyFinished: [FinishedTurnRow]
    /// Set when no session file has a known format.
    public var formatWarning: String?
    public var icon: StatusIconState

    public static let empty = PanelState(
        running: [],
        background: .empty,
        recentlyFinished: [],
        formatWarning: nil,
        icon: StatusIconState(activity: .noSessions, unreadCount: 0)
    )
}

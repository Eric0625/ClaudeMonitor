import Foundation

/// A background shell that Claude Code started for a session.
public struct BackgroundCommand: Equatable, Sendable {
    public var shell: ProcessIdentity
    public var text: String
    public var startedAt: Date { shell.startedAt }
}

/// The foreground process group of a Terminal tab shell, named by the shell and the group leader.
public struct TerminalForegroundGroup: Hashable, Sendable {
    public var shell: ProcessIdentity
    public var processGroupID: Int32
    public var leader: ProcessIdentity
}

/// A command that runs in the foreground of a Terminal tab of the Claude app.
public struct TerminalCommand: Identifiable, Equatable, Sendable {
    public var group: TerminalForegroundGroup
    public var text: String
    public var folderName: String
    public var id: TerminalForegroundGroup { group }
    public var startedAt: Date { group.leader.startedAt }
}

/// The result of an interrupt of a Terminal command. `failed(errno:)` holds the `errno` value that `sendSignal` returned.
public enum TerminalInterruptResult: Equatable, Sendable {
    case sent
    case commandChanged
    case failed(errno: Int32)
}

/// The process of a session. `sessionId` is the ID that Claude Code uses in the file paths of the session.
struct SessionProcess: Equatable {
    var pid: Int32
    var sessionId: String?
}

struct BackgroundScan: Equatable {
    /// Oldest command first. Sessions with no command have no key.
    var commandsBySessionPID: [Int32: [BackgroundCommand]]
    /// Longest running first.
    var terminals: [TerminalCommand]
}

/// Finds the background shells of sessions and the foreground commands of Terminal tabs.
final class BackgroundCommandScanner {
    private static let launchdPID: Int32 = 1

    private let processTable: ProcessTable
    /// The command of each child process or detached process whose arguments were read. `nil` text means the process is not a Claude Code shell.
    private var shellTexts: [ProcessIdentity: String?] = [:]

    init(processTable: ProcessTable) {
        self.processTable = processTable
    }

    func scan(idleSessions: [SessionProcess], claudeAppPIDs: [Int32]) -> BackgroundScan {
        var seenShells: Set<ProcessIdentity> = []

        let sessionIds = Set(idleSessions.compactMap(\.sessionId))
        let detachedCommands = detachedCommands(ofSessions: sessionIds, seen: &seenShells)
        var commandsBySessionPID: [Int32: [BackgroundCommand]] = [:]
        for session in idleSessions {
            let childCommands = processTable.childPIDs(of: session.pid).compactMap { childPID in
                processTable.entry(pid: childPID).flatMap { claudeShell($0.identity, seen: &seenShells) }
            }
            let commands = childCommands + (session.sessionId.flatMap { detachedCommands[$0] } ?? [])
            if !commands.isEmpty {
                commandsBySessionPID[session.pid] = commands.sorted {
                    ($0.startedAt, $0.shell.pid) < ($1.startedAt, $1.shell.pid)
                }
            }
        }

        var terminals: [TerminalCommand] = []
        for appPID in claudeAppPIDs {
            for childPID in processTable.childPIDs(of: appPID) {
                let candidatePIDs = [childPID] + processTable.childPIDs(of: childPID)
                terminals += candidatePIDs.compactMap { terminalCommand(ofShell: $0) }
            }
        }
        terminals.sort {
            ($0.startedAt, $0.group.leader.pid) < ($1.startedAt, $1.group.leader.pid)
        }

        shellTexts = shellTexts.filter { seenShells.contains($0.key) }
        return BackgroundScan(commandsBySessionPID: commandsBySessionPID, terminals: terminals)
    }

    /// Calls `sendSignal` with the process group ID only when the same group with the same leader is still in the foreground and runs the same command text. `sendSignal` returns 0 or an `errno` value.
    func interrupt(_ command: TerminalCommand, sendSignal: (Int32) -> Int32) -> TerminalInterruptResult {
        let group = command.group
        guard let shell = processTable.entry(pid: group.shell.pid),
              shell.identity == group.shell,
              shell.terminalForegroundGroupID == group.processGroupID,
              let leader = processTable.entry(pid: group.processGroupID),
              leader.identity == group.leader,
              leader.processGroupID == group.processGroupID,
              group.processGroupID > 1,
              terminalText(ofGroup: group.processGroupID, shell: group.shell.pid) == command.text
        else { return .commandChanged }
        let result = sendSignal(group.processGroupID)
        return result == 0 ? .sent : .failed(errno: result)
    }

    /// The commands of the sessions whose shell outlived the process that started it, by session ID. Such a shell is a child of `launchd`.
    private func detachedCommands(
        ofSessions sessionIds: Set<String>,
        seen: inout Set<ProcessIdentity>
    ) -> [String: [BackgroundCommand]] {
        guard !sessionIds.isEmpty else { return [:] }
        var commands: [String: [BackgroundCommand]] = [:]
        for childPID in processTable.childPIDs(of: Self.launchdPID) {
            // A subshell that outlives its Claude Code shell stays in the process group of that shell.
            guard let entry = processTable.entry(pid: childPID),
                  entry.processGroupID == childPID,
                  let outputPath = processTable.standardOutputPath(pid: childPID),
                  let sessionId = Self.sessionId(ofTaskOutput: outputPath),
                  sessionIds.contains(sessionId),
                  let command = claudeShell(entry.identity, seen: &seen)
            else { continue }
            commands[sessionId, default: []].append(command)
        }
        return commands
    }

    /// The session ID in `<folder>/<sessionId>/tasks/<taskId>.output`. `nil` when the path has a different form.
    private static func sessionId(ofTaskOutput path: String) -> String? {
        let components = path.split(separator: "/").suffix(3).map(String.init)
        guard components.count == 3, components[1] == "tasks", components[2].hasSuffix(".output") else { return nil }
        return components[0]
    }

    /// The command of the process, or `nil` when the process is not a Claude Code shell.
    private func claudeShell(_ identity: ProcessIdentity, seen: inout Set<ProcessIdentity>) -> BackgroundCommand? {
        seen.insert(identity)
        let text: String?
        if let cached = shellTexts[identity] {
            text = cached
        } else if let arguments = processTable.arguments(pid: identity.pid) {
            text = CommandText.claudeShellCommand(arguments: arguments)
            shellTexts[identity] = .some(text)
        } else {
            text = nil
        }
        return text.map { BackgroundCommand(shell: identity, text: $0) }
    }

    private func terminalCommand(ofShell shellPID: Int32) -> TerminalCommand? {
        guard let shell = processTable.entry(pid: shellPID),
              shell.isSessionLeader,
              let foregroundGroupID = shell.terminalForegroundGroupID,
              foregroundGroupID != shell.processGroupID,
              foregroundGroupID > 1,
              let leader = processTable.entry(pid: foregroundGroupID),
              leader.processGroupID == foregroundGroupID
        else { return nil }
        let folder = processTable.currentDirectory(pid: foregroundGroupID) ?? processTable.currentDirectory(pid: shellPID)
        return TerminalCommand(
            group: TerminalForegroundGroup(shell: shell.identity, processGroupID: foregroundGroupID, leader: leader.identity),
            text: terminalText(ofGroup: foregroundGroupID, shell: shellPID),
            folderName: folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        )
    }

    /// The text of the group leader. A leader with the arguments of the shell is a subshell, for example for `(cd app && npm start; echo done)`. It gets the text of its oldest direct child in the group.
    private func terminalText(ofGroup groupID: Int32, shell shellPID: Int32) -> String {
        let arguments = processTable.arguments(pid: groupID)
        guard let arguments, arguments == processTable.arguments(pid: shellPID) else {
            return CommandText.terminalCommand(arguments: arguments)
        }
        let job = processTable.childPIDs(of: groupID)
            .compactMap { processTable.entry(pid: $0) }
            .filter { $0.processGroupID == groupID }
            .min { ($0.identity.startedAt, $0.identity.pid) < ($1.identity.startedAt, $1.identity.pid) }
        guard let job else { return CommandText.terminalFallback }
        return CommandText.terminalCommand(arguments: processTable.arguments(pid: job.identity.pid))
    }
}

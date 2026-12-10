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

struct BackgroundScan: Equatable {
    /// Oldest command first. Sessions with no command have no key.
    var commandsBySessionPID: [Int32: [BackgroundCommand]]
    /// Longest running first.
    var terminals: [TerminalCommand]
}

/// Finds the background shells of sessions and the foreground commands of Terminal tabs.
final class BackgroundCommandScanner {
    private let processTable: ProcessTable
    /// The command of each child process whose arguments were read. `nil` text means the child is not a Claude Code shell.
    private var shellTexts: [ProcessIdentity: String?] = [:]

    init(processTable: ProcessTable) {
        self.processTable = processTable
    }

    func scan(idleSessionPIDs: [Int32], claudeAppPIDs: [Int32]) -> BackgroundScan {
        var seenShells: Set<ProcessIdentity> = []

        var commandsBySessionPID: [Int32: [BackgroundCommand]] = [:]
        for sessionPID in idleSessionPIDs {
            let commands = backgroundCommands(ofSession: sessionPID, seen: &seenShells)
            if !commands.isEmpty {
                commandsBySessionPID[sessionPID] = commands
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

    private func backgroundCommands(ofSession sessionPID: Int32, seen: inout Set<ProcessIdentity>) -> [BackgroundCommand] {
        var commands: [BackgroundCommand] = []
        for childPID in processTable.childPIDs(of: sessionPID) {
            guard let identity = processTable.entry(pid: childPID)?.identity else { continue }
            seen.insert(identity)
            let text: String?
            if let cached = shellTexts[identity] {
                text = cached
            } else if let arguments = processTable.arguments(pid: childPID) {
                text = CommandText.claudeShellCommand(arguments: arguments)
                shellTexts[identity] = .some(text)
            } else {
                text = nil
            }
            if let text {
                commands.append(BackgroundCommand(shell: identity, text: text))
            }
        }
        return commands.sorted { ($0.startedAt, $0.shell.pid) < ($1.startedAt, $1.shell.pid) }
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

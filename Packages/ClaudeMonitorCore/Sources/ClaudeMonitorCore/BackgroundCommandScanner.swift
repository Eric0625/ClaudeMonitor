import Darwin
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
    /// The command of each child process that was read. `nil` text means the child is not a Claude Code shell.
    private var shellTexts: [ProcessIdentity: String?] = [:]
    private var terminalTexts: [ProcessIdentity: String] = [:]

    init(processTable: ProcessTable) {
        self.processTable = processTable
    }

    func scan(idleSessionPIDs: [Int32], claudeAppPIDs: [Int32]) -> BackgroundScan {
        var seenShells: Set<ProcessIdentity> = []
        var seenLeaders: Set<ProcessIdentity> = []

        var commandsBySessionPID: [Int32: [BackgroundCommand]] = [:]
        for sessionPID in idleSessionPIDs {
            let commands = backgroundCommands(ofSession: sessionPID, seen: &seenShells)
            if !commands.isEmpty {
                commandsBySessionPID[sessionPID] = commands
            }
        }

        var terminals: [TerminalCommand] = []
        for appPID in claudeAppPIDs {
            for helperPID in processTable.childPIDs(of: appPID) {
                for shellPID in processTable.childPIDs(of: helperPID) {
                    if let terminal = terminalCommand(ofShell: shellPID, seen: &seenLeaders) {
                        terminals.append(terminal)
                    }
                }
            }
        }
        terminals.sort {
            ($0.startedAt, $0.group.leader.pid) < ($1.startedAt, $1.group.leader.pid)
        }

        shellTexts = shellTexts.filter { seenShells.contains($0.key) }
        terminalTexts = terminalTexts.filter { seenLeaders.contains($0.key) }
        return BackgroundScan(commandsBySessionPID: commandsBySessionPID, terminals: terminals)
    }

    /// Calls `sendSignal` with the process group ID only when the same group with the same leader is still in the foreground. `sendSignal` returns 0 or an `errno` value.
    func interrupt(_ group: TerminalForegroundGroup, sendSignal: (Int32) -> Int32) -> TerminalInterruptResult {
        guard let shell = processTable.entry(pid: group.shell.pid),
              shell.identity == group.shell,
              shell.terminalForegroundGroupID == group.processGroupID,
              let leader = processTable.entry(pid: group.processGroupID),
              leader.identity == group.leader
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
            } else {
                text = processTable.arguments(pid: childPID).flatMap { CommandText.claudeShellCommand(arguments: $0) }
                shellTexts[identity] = .some(text)
            }
            if let text {
                commands.append(BackgroundCommand(shell: identity, text: text))
            }
        }
        return commands.sorted { ($0.startedAt, $0.shell.pid) < ($1.startedAt, $1.shell.pid) }
    }

    private func terminalCommand(ofShell shellPID: Int32, seen: inout Set<ProcessIdentity>) -> TerminalCommand? {
        guard let shell = processTable.entry(pid: shellPID),
              shell.isSessionLeader,
              let foregroundGroupID = shell.terminalForegroundGroupID,
              foregroundGroupID != shell.processGroupID,
              let leader = processTable.entry(pid: foregroundGroupID)
        else { return nil }
        seen.insert(leader.identity)
        let text: String
        if let cached = terminalTexts[leader.identity] {
            text = cached
        } else {
            text = CommandText.terminalCommand(arguments: processTable.arguments(pid: foregroundGroupID))
            terminalTexts[leader.identity] = text
        }
        let folder = processTable.currentDirectory(pid: foregroundGroupID) ?? processTable.currentDirectory(pid: shellPID)
        return TerminalCommand(
            group: TerminalForegroundGroup(shell: shell.identity, processGroupID: foregroundGroupID, leader: leader.identity),
            text: text,
            folderName: folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        )
    }
}

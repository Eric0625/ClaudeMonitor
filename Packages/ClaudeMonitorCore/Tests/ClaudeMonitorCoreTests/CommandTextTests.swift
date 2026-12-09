import Testing
@testable import ClaudeMonitorCore

struct CommandTextTests {
    @Test func extractsCommandOfClaudeShell() {
        #expect(CommandText.claudeShellCommand(arguments: Fixture.claudeShellArguments(command: "sleep 600")) == "sleep 600")
    }

    @Test func restoresEscapedSingleQuotes() {
        let command = #"echo 'a b' && grep -q "x" 'it'\''s.txt'"#
        #expect(CommandText.claudeShellCommand(arguments: Fixture.claudeShellArguments(command: command)) == command)
    }

    @Test func joinsLinesAndSpaces() {
        let arguments = Fixture.claudeShellArguments(command: "cd app &&\n  npm   run start")
        #expect(CommandText.claudeShellCommand(arguments: arguments) == "cd app && npm run start")
    }

    @Test func shellWithoutSnapshotIsNotClaudeShell() {
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", "echo hi"]) == nil)
    }

    @Test func otherProgramIsNotClaudeShell() {
        #expect(CommandText.claudeShellCommand(arguments: ["/Applications/Xcode.app/Contents/Developer/usr/bin/mcpbridge"]) == nil)
    }

    @Test func unterminatedEvalUsesFallback() {
        let script = "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'sleep"
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", script]) == "Background command")
    }

    @Test func terminalCommandUsesProgramName() {
        #expect(CommandText.terminalCommand(arguments: ["/opt/homebrew/bin/npm", "run", "start"]) == "npm run start")
    }

    @Test func terminalCommandWithoutArgumentsUsesFallback() {
        #expect(CommandText.terminalCommand(arguments: nil) == "Terminal command")
        #expect(CommandText.terminalCommand(arguments: []) == "Terminal command")
    }

    @Test func emptyEvalUsesFallback() {
        let script = "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh && eval '' < /dev/null"
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", script]) == "Background command")
    }

    @Test func blankTerminalCommandUsesFallback() {
        #expect(CommandText.terminalCommand(arguments: ["  "]) == "Terminal command")
    }
}

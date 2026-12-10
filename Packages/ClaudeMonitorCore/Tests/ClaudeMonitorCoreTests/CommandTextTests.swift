import Testing
@testable import ClaudeMonitorCore

struct CommandTextTests {
    /// The `-c` script of a Claude Code 2.1.337 shell, read with `ps`, with the home folder changed to `/Users/me`.
    private static let realScript = #"source /Users/me/.claude/shell-snapshots/snapshot-zsh-1796847230294-rlzhku.sh 2>/dev/null || true && \builtin setopt NO_EXTENDED_GLOB NO_BARE_GLOB_QUAL NO_BRACE_CCL NO_MAGIC_EQUAL_SUBST NO_RC_QUOTES NO_EQUALS 2>/dev/null || true && { \builtin unalias -- 'which'; \builtin unset -f -- 'which'; } >/dev/null 2>&1 || true && { \builtin unalias -- 'unsetenv'; \builtin unset -f -- 'unsetenv'; } >/dev/null 2>&1 || true && eval 'sleep 40; echo '"'"'quote check done'"'"'' < /dev/null && pwd -P >| /tmp/claude-dfdb-cwd"#

    private func text(of command: String, quoteEscape: String = Fixture.claudeQuoteEscape) -> String? {
        CommandText.claudeShellCommand(arguments: Fixture.claudeShellArguments(command: command, quoteEscape: quoteEscape))
    }

    @Test func extractsCommandOfClaudeShell() {
        #expect(CommandText.claudeShellCommand(arguments: Fixture.claudeShellArguments(command: "sleep 600")) == "sleep 600")
    }

    @Test func restoresEscapedSingleQuotes() {
        let command = #"echo 'a b' && grep -q "x" 'it'\''s.txt'"#
        #expect(CommandText.claudeShellCommand(arguments: Fixture.claudeShellArguments(command: command)) == command)
    }

    @Test func readsCommandOfRealClaudeShell() {
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", Self.realScript]) == "sleep 40; echo 'quote check done'")
    }

    @Test func keepsSingleQuotedArgument() {
        #expect(text(of: "adb logcat -s 'MyTag'") == "adb logcat -s 'MyTag'")
    }

    @Test func keepsSingleQuotedProgramAtStart() {
        #expect(text(of: "'./run server.sh' --port 8080") == "'./run server.sh' --port 8080")
    }

    @Test func restoresOlderSingleQuoteEscape() {
        #expect(text(of: "echo 'a'", quoteEscape: #"'\''"#) == "echo 'a'")
    }

    @Test func keepsQuoteBeforeCombiningMark() {
        let script = "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh 2>/dev/null || true && eval 'echo '\"'\"'\u{301}x'\"'\"'' < /dev/null"
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", script]) == "echo '\u{301}x'")
    }

    @Test func keepsDoubleQuotes() {
        #expect(text(of: #"echo "a b""#) == #"echo "a b""#)
    }

    @Test func joinsLinesOfHeredoc() {
        #expect(text(of: "cat > f <<'EOF'\nhello\nEOF") == "cat > f <<'EOF' hello EOF")
    }

    @Test func readsDoubleQuotesAndBackslashesOfEvalWord() {
        let script = #"source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'echo '"\"hi\" \$HOME \d"\ x < /dev/null"#
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", script]) == #"echo "hi" $HOME \d x"#)
    }

    @Test func unclosedDoubleQuoteUsesFallback() {
        let script = #"source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'echo '"hi < /dev/null"#
        #expect(CommandText.claudeShellCommand(arguments: ["/bin/zsh", "-c", script]) == "Background command")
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
        let script = "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1.sh && eval 'abc"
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

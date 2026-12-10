import Foundation

/// The one-line command text of a process row in the panel.
enum CommandText {
    static let backgroundFallback = "Background command"
    static let terminalFallback = "Terminal command"

    private static let shellNames: Set<String> = ["zsh", "bash", "sh"]
    private static let snapshotMarker = "/shell-snapshots/snapshot-"
    private static let evalMarker = "eval '"
    private static let wordSeparators: Set<Character> = [" ", "\t", "\n"]
    private static let doubleQuoteEscapes: Set<Character> = ["\"", "\\", "$", "`"]

    /// The command of a Claude Code shell. `nil` when the arguments are not a Claude Code shell.
    static func claudeShellCommand(arguments: [String]) -> String? {
        guard arguments.count >= 3,
              shellNames.contains(programName(arguments[0])),
              arguments[1] == "-c",
              arguments[2].contains(snapshotMarker),
              let evalRange = arguments[2].range(of: evalMarker)
        else { return nil }

        let script = arguments[2]
        guard let command = shellWord(at: script[script.index(before: evalRange.upperBound)...]) else {
            return backgroundFallback
        }
        let line = oneLine(command)
        return line.isEmpty ? backgroundFallback : line
    }

    /// The arguments as one line, with the last path component of the program.
    static func terminalCommand(arguments: [String]?) -> String {
        guard let arguments, let program = arguments.first else { return terminalFallback }
        let line = oneLine(([programName(program)] + arguments.dropFirst()).joined(separator: " "))
        return line.isEmpty ? terminalFallback : line
    }

    private static func programName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// The value of the POSIX shell word at the start of `text`, up to the first unquoted space, tab, or line break. `nil` when a quote is not closed.
    private static func shellWord(at text: Substring) -> String? {
        var word = ""
        var rest = text
        while let character = rest.popFirst() {
            if wordSeparators.contains(character) { break }
            switch character {
            case "'":
                guard let close = rest.firstIndex(of: "'") else { return nil }
                word += rest[..<close]
                rest = rest[rest.index(after: close)...]
            case "\"":
                guard let quoted = doubleQuotedText(&rest) else { return nil }
                word += quoted
            case "\\":
                word.append(rest.popFirst() ?? character)
            default:
                word.append(character)
            }
        }
        return word
    }

    /// Reads a double-quoted part from `rest` up to its closing quote and returns its text. `nil` when the quote is not closed.
    private static func doubleQuotedText(_ rest: inout Substring) -> String? {
        var text = ""
        while let character = rest.popFirst() {
            switch character {
            case "\"":
                return text
            case "\\":
                guard let escaped = rest.popFirst() else { return nil }
                if !doubleQuoteEscapes.contains(escaped) { text.append(character) }
                text.append(escaped)
            default:
                text.append(character)
            }
        }
        return nil
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

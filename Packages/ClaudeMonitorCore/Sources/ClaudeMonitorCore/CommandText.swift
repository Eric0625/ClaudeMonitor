import Foundation

/// The one-line command text of a process row in the panel.
public enum CommandText {
    public static let backgroundFallback = "Background command"
    public static let terminalFallback = "Terminal command"

    private static let shellNames: Set<String> = ["zsh", "bash", "sh"]
    private static let snapshotMarker = "/shell-snapshots/snapshot-"
    private static let evalMarker = "eval '"
    private static let escapedQuote = #"'\''"#

    /// The command of a Claude Code shell. `nil` when the arguments are not a Claude Code shell.
    public static func claudeShellCommand(arguments: [String]) -> String? {
        guard arguments.count >= 3,
              shellNames.contains(programName(arguments[0])),
              arguments[1] == "-c",
              arguments[2].contains(snapshotMarker),
              let evalRange = arguments[2].range(of: evalMarker)
        else { return nil }

        var command = ""
        var rest = arguments[2][evalRange.upperBound...]
        while let quote = rest.firstIndex(of: "'") {
            command += rest[..<quote]
            if rest[quote...].hasPrefix(escapedQuote) {
                command += "'"
                rest = rest[quote...].dropFirst(escapedQuote.count)
            } else {
                let line = oneLine(command)
                return line.isEmpty ? backgroundFallback : line
            }
        }
        return backgroundFallback
    }

    /// The arguments as one line, with the last path component of the program.
    public static func terminalCommand(arguments: [String]?) -> String {
        guard let arguments, let program = arguments.first else { return terminalFallback }
        let line = oneLine(([programName(program)] + arguments.dropFirst()).joined(separator: " "))
        return line.isEmpty ? terminalFallback : line
    }

    private static func programName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

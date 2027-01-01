import Foundation

enum Fixture {
    /// `procStart` of every session fixture: "Thu Nov  5 23:12:54 2026" in UTC.
    static let processStart = Date(timeIntervalSince1970: 1_793_920_374)

    static let idleSessionID = "local_4e4528cf-0000-4111-a026-d33f3d7bd507"
    static let busySessionID = "local_c0337ec5-0000-4ebc-9aec-589c6c9f2db4"
    /// `sessionId` of the same session as `busySessionID`.
    static let busyCodeSessionID = "912bd0fb-0000-4fa5-863a-a6bb7c9707f7"
    static let waitingSessionID = "local_a8d8f3ea-0000-4049-a019-7a9eceea89e4"
    static let unknownStatusSessionID = "local_c78eb17c-0000-481f-9572-238fb1c3830e"

    /// `spawnedFrom` of a side chat, from Claude desktop 6.28899.6.
    static func sideChatSpawnedFrom(parent: String) -> [String: Any] {
        [
            "sessionId": parent,
            "taskId": "task_ece1b4fb",
            "sideSession": true,
            "userFork": true,
            "btw": true,
            "sharedFolder": true,
            "name": "card-stop-position-fork",
        ]
    }

    /// `spawnedFrom` of a session that another session started, which is not a side chat.
    static func sideSessionSpawnedFrom(parent: String) -> [String: Any] {
        [
            "sessionId": parent,
            "taskId": "task_223cc86d",
            "title": "Stop retried flakes failing the test job",
            "sideSession": true,
            "name": "stop-retried-flakes-fail",
        ]
    }

    static func url(_ name: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw FixtureError.missing(name)
        }
        return url
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: url(name))
    }

    static func object(_ name: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data(name)) as? [String: Any] else {
            throw FixtureError.notAnObject(name)
        }
        return object
    }

    /// Epoch milliseconds for a test time offset in seconds.
    static func epochMilliseconds(_ seconds: TimeInterval) -> Int64 {
        Int64((baseTime.timeIntervalSince1970 + seconds) * 1000)
    }

    static func date(_ seconds: TimeInterval) -> Date {
        baseTime.addingTimeInterval(seconds)
    }

    /// The text that Claude Code 2.1.337 writes for each `'` of a command.
    static let claudeQuoteEscape = #"'"'"'"#

    /// Arguments of the shell that Claude Code starts for a Bash tool command, with `quoteEscape` for each `'` of the command.
    static func claudeShellArguments(command: String, quoteEscape: String = claudeQuoteEscape) -> [String] {
        let escaped = command.replacingOccurrences(of: "'", with: quoteEscape)
        return [
            "/bin/zsh",
            "-c",
            "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1796847230294-rlzhku.sh 2>/dev/null || true && eval '\(escaped)' < /dev/null && pwd -P >| /tmp/claude-bd5f-cwd",
        ]
    }

    /// The file that gets the output of a Bash tool command, from Claude Code 2.1.358.
    static func taskOutputPath(sessionId: String, taskId: String = "bq89l9xnm") -> String {
        "/private/tmp/claude-501/-Users-me-code-web/\(sessionId)/tasks/\(taskId).output"
    }

    static let baseTime = Date(timeIntervalSince1970: 1_793_924_000)
}

enum FixtureError: Error {
    case missing(String)
    case notAnObject(String)
}

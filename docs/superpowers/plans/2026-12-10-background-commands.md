# Background Commands in the Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show sessions with background commands and the Terminal commands of the Claude app in a new "Background" panel section, open the session where it is known, stop the command with confirmation where it is not, and mark side chat rows in all sections.

**Architecture:** A `ProcessTable` protocol reads process data with `libproc` and `sysctl`. A `BackgroundCommandScanner` in Core turns that data into background commands, Terminal commands, and a checked interrupt. `SessionMonitor` adds the results and side chat data to `PanelState`. The app target draws the rows and owns the confirmation alert and the `killpg` call.

**Tech Stack:** Swift 6, SwiftUI and AppKit (app target), Swift Testing (`import Testing`) in `Packages/ClaudeMonitorCore`, XcodeGen for the app project.

**Spec:** `docs/superpowers/specs/2026-12-10-background-commands-design.md`

## Global Constraints

- macOS 14 or later. Swift 6.0 language mode. `SWIFT_STRICT_CONCURRENCY: complete` in the app target.
- No new package dependencies. No network access.
- `ClaudeMonitorCore` does not import AppKit or SwiftUI.
- Core logic gets unit tests with fakes. Run them with `swift test` in `Packages/ClaudeMonitorCore`. Baseline: 131 tests pass.
- The app builds with `xcodebuild -project ClaudeMonitor.xcodeproj -scheme ClaudeMonitor -configuration Debug -derivedDataPath build/DerivedData build`.
- A new file in `App/` needs `xcodegen generate` (XcodeGen 2.49) and a commit of `ClaudeMonitor.xcodeproj/project.pbxproj`.
- Comments and docs: US English, ASD-STE100 Simplified Technical English, no em dashes, no semicolons. A comment says what the code is or does. A reason only when it is not obvious, in one short clause.
- Commit messages: one imperative subject line in sentence case, no body, no prefix. Example from the history: "Show the app version in the menu bar icon menu".
- Process shapes come from the spec, verified with Claude Code 2.1.335 and 2.1.337. A shape change may hide rows. It must never send a signal to a process that the user did not confirm.
- UI copy is exact: section header "Background", Terminal row line 2 "Terminal tab · <folder>", tag "Side chat", side chat line 2 "in <parent title>", button "Stop…", fallback texts "Background command" and "Terminal command".

## Review Focus

- A session whose turn ended before Claude Monitor started, which is the common "forgotten emulator" case: it must show in Background as a read row. Test: Task 5 `sessionIdleSinceLaunchShowsAsRead`.
- A command with single quotes, line breaks, or repeated spaces: it must show as one correct line. Tests: Task 2 `restoresEscapedSingleQuotes`, `joinsLinesAndSpaces`.
- A PID that a new process takes between two refreshes: the row must show the text of the new process. Test: Task 3 `rereadsTextWhenPIDIsReused`.
- The Claude app is not running: no Terminal rows and no error. Test: Task 3 `noClaudeAppMeansNoTerminalCommands`.
- A foreground process group whose leader already stopped, for example the first part of a pipeline: no row and no Stop. Test: Task 3 `foregroundGroupWithoutLeaderIsIgnored`.

---

### Task 1: Process table

**Files:**
- Create: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/ProcessTable.swift`
- Test: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/SystemProcessTableTests.swift`

**Interfaces:**
- Consumes: nothing new.
- Produces:
  ```swift
  public struct ProcessIdentity: Hashable, Sendable {
      public var pid: Int32
      public var startedAt: Date
      public init(pid: Int32, startedAt: Date)
  }
  public struct ProcessEntry: Equatable, Sendable {
      public var identity: ProcessIdentity
      public var processGroupID: Int32
      public var isSessionLeader: Bool
      /// The foreground process group of the controlling terminal. `nil` when the process has no controlling terminal.
      public var terminalForegroundGroupID: Int32?
      public init(identity: ProcessIdentity, processGroupID: Int32, isSessionLeader: Bool, terminalForegroundGroupID: Int32?)
  }
  public protocol ProcessTable {
      func childPIDs(of pid: Int32) -> [Int32]
      func entry(pid: Int32) -> ProcessEntry?
      func arguments(pid: Int32) -> [String]?
      func currentDirectory(pid: Int32) -> String?
  }
  public struct SystemProcessTable: ProcessTable { public init() }
  ```

- [ ] **Step 1: Write the failing tests**

```swift
struct SystemProcessTableTests {
    @Test func childOfThisProcessIsListedWithItsArgumentsAndFolder() throws {
        // Spawn /bin/sleep 30 with Process, currentDirectoryURL = a new temporary folder. Terminate it at the end.
        #expect(table.childPIDs(of: getpid()).contains(child))
        #expect(table.arguments(pid: child) == ["/bin/sleep", "30"])
        #expect(table.currentDirectory(pid: child) == folder.resolvingSymlinksInPath().path)
        let entry = try #require(table.entry(pid: child))
        #expect(entry.identity.pid == child)
        #expect(entry.isSessionLeader == false)
        #expect(entry.terminalForegroundGroupID == nil)
    }

    @Test func processOnPseudoTerminalIsSessionLeaderInForeground() throws {
        // Spawn /usr/bin/script -q /dev/null /bin/sleep 30 with standard input from /dev/null.
        // Find the sleep process with childPIDs(of: script PID), wait up to 2 seconds.
        let entry = try #require(table.entry(pid: sleep))
        #expect(entry.isSessionLeader)
        #expect(entry.terminalForegroundGroupID == entry.processGroupID)
    }

    @Test func missingProcessHasNoData() {
        #expect(table.entry(pid: Int32.max) == nil)
        #expect(table.arguments(pid: Int32.max) == nil)
        #expect(table.childPIDs(of: Int32.max).isEmpty)
    }
}
```

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter SystemProcessTableTests` in `Packages/ClaudeMonitorCore`
Expected: build failure, `cannot find 'SystemProcessTable' in scope`.

- [ ] **Step 3: Implement `ProcessTable.swift`**

- `childPIDs(of:)`: `proc_listchildpids` returns the number of PIDs (verified). Grow the buffer when it is full.
- `entry(pid:)`: `proc_pidinfo` with `PROC_PIDTBSDINFO`. `startedAt` = `pbi_start_tvsec` + `pbi_start_tvusec` / 1 000 000. `isSessionLeader` = `pbi_flags & PROC_FLAG_SLEADER != 0`. `terminalForegroundGroupID` = `Int32(e_tpgid)` only when `pbi_flags & PROC_FLAG_CONTROLT != 0` and `e_tdev != UInt32.max` (no terminal gives `e_tdev == 4294967295`, verified).
- `arguments(pid:)`: `sysctl` with `[CTL_KERN, KERN_PROCARGS2, pid]`. Layout: `argc` (Int32), the executable path, `\0` padding, then `argc` strings that end with `\0`.
- `currentDirectory(pid:)`: `proc_pidinfo` with `PROC_PIDVNODEPATHINFO`, field `pvi_cdir.vip_path`.

- [ ] **Step 4: Run the tests and make sure they pass**

Run: `swift test` in `Packages/ClaudeMonitorCore`
Expected: all tests pass, 134 tests.

- [ ] **Step 5: Commit**

```bash
git add Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/ProcessTable.swift Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/SystemProcessTableTests.swift
git commit -m "Read child processes, arguments, folders, and terminal state of a process"
```

---

### Task 2: Command text

**Files:**
- Create: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/CommandText.swift`
- Modify: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/Support/Fixture.swift` (add `claudeShellArguments(command:)`)
- Test: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/CommandTextTests.swift`

**Interfaces:**
- Produces:
  ```swift
  enum CommandText {
      static let backgroundFallback = "Background command"
      static let terminalFallback = "Terminal command"
      /// The command of a Claude Code shell. `nil` when the arguments are not a Claude Code shell.
      static func claudeShellCommand(arguments: [String]) -> String?
      /// The arguments as one line, with the last path component of the program.
      static func terminalCommand(arguments: [String]?) -> String
  }
  // Test support, in Fixture:
  static func claudeShellArguments(command: String) -> [String]
  ```
- A Claude Code shell: at least 3 arguments, the last path component of `arguments[0]` is `zsh`, `bash`, or `sh`, `arguments[1] == "-c"`, and `arguments[2]` contains `/shell-snapshots/snapshot-` and `eval '`.
- `claudeShellArguments(command:)` returns `["/bin/zsh", "-c", "source /Users/me/.claude/shell-snapshots/snapshot-zsh-1796847230294-rlzhku.sh 2>/dev/null || true && eval '\(escaped)' < /dev/null && pwd -P >| /tmp/claude-bd5f-cwd"]`, where `escaped` changes each `'` to `'\''`.

- [ ] **Step 1: Write the failing tests**

```swift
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
}
```

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter CommandTextTests`
Expected: build failure, `cannot find 'CommandText' in scope`.

- [ ] **Step 3: Implement `CommandText.swift`**

Extraction: start after the first `eval '`. Read to the next `'`. When the text at that `'` is `'\''`, add `'` and continue after it. Otherwise stop. No closing `'` or an empty result gives `backgroundFallback`. Then change each run of whitespace, line breaks included, to one space and trim the ends.

- [ ] **Step 4: Run the tests and make sure they pass**

Run: `swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/CommandText.swift Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/CommandTextTests.swift Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/Support/Fixture.swift
git commit -m "Get the command text of Claude Code shells and terminal processes"
```

---

### Task 3: Background command scanner

**Files:**
- Create: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/BackgroundCommandScanner.swift`
- Modify: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/Support/Fakes.swift` (add `FakeProcessTable`)
- Test: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/BackgroundCommandScannerTests.swift`

**Interfaces:**
- Consumes: `ProcessTable`, `ProcessEntry`, `ProcessIdentity` (Task 1). `CommandText` (Task 2).
- Produces:
  ```swift
  public struct BackgroundCommand: Equatable, Sendable {
      public var shell: ProcessIdentity
      public var text: String
      public var startedAt: Date { shell.startedAt }
  }
  public struct TerminalForegroundGroup: Hashable, Sendable {
      public var shell: ProcessIdentity
      public var processGroupID: Int32
      public var leader: ProcessIdentity
  }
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
  final class BackgroundCommandScanner {
      init(processTable: ProcessTable)
      func scan(idleSessionPIDs: [Int32], claudeAppPIDs: [Int32]) -> BackgroundScan
      /// Calls `sendSignal` with the process group ID only when the same group with the same leader is still in the foreground. `sendSignal` returns 0 or an `errno` value.
      func interrupt(_ group: TerminalForegroundGroup, sendSignal: (Int32) -> Int32) -> TerminalInterruptResult
  }
  // Test support:
  final class FakeProcessTable: ProcessTable {
      private(set) var argumentReads: [Int32]
      func addProcess(pid: Int32, parent: Int32, startedAt: Date, arguments: [String]?, processGroupID: Int32? = nil, isSessionLeader: Bool = false, terminalForegroundGroupID: Int32? = nil, directory: String? = nil)
      func removeProcess(pid: Int32)
      func setForegroundGroup(_ groupID: Int32, ofShell pid: Int32)
  }
  ```
- Terminal shells are the children of each Claude app PID and the children of those children. A shell counts only when `isSessionLeader` is true and `terminalForegroundGroupID` is set and differs from its own `processGroupID`. The leader is `entry(pid: terminalForegroundGroupID)`. No leader entry gives no row. The folder name is the last path component of the leader folder, else of the shell folder, else `""`.
- Cache the command text by `ProcessIdentity`. After each `scan`, keep only the identities that this scan saw.
- `interrupt` reads the shell and leader entries again. It returns `.commandChanged` when the shell is gone, the shell identity differs, the foreground group ID differs, or the leader identity differs.

- [ ] **Step 1: Write the failing tests**

Use a `FakeProcessTable` with fixed `Date` values. The Claude app is PID 1, its helper PID 2, a session process PID 10.

```swift
@Test func keepsOnlyClaudeShellChildren()          // children of 10: mcpbridge, git, plain "zsh -c echo", one Claude shell
    #expect(scan.commandsBySessionPID[10]?.map(\.text) == ["sleep 600"])
@Test func ordersSessionCommandsOldestFirst()      // shells started at t+20 and t+5
    #expect(scan.commandsBySessionPID[10]?.map(\.text) == ["tail -f log", "sleep 600"])
@Test func sessionWithoutClaudeShellHasNoKey()
    #expect(scan.commandsBySessionPID[10] == nil)
@Test func reusesCachedTextForSameProcess()        // two scans
    #expect(table.argumentReads.filter { $0 == 11 }.count == 1)
@Test func rereadsTextWhenPIDIsReused()            // remove 11, add 11 again with a later start time and new arguments
    #expect(scan.commandsBySessionPID[10]?.map(\.text) == ["sleep 900"])
@Test func findsTerminalCommandOfClaudeApp()       // shell 3 under helper 2: leader, group 3, foreground group 40. Leader 40: ["/opt/homebrew/bin/npm", "run", "start"], folder "/Users/me/code/action-cards-web-sdk"
    #expect(scan.terminals == [TerminalCommand(group: TerminalForegroundGroup(shell: shell3, processGroupID: 40, leader: leader40), text: "npm run start", folderName: "action-cards-web-sdk")])
@Test func idleTerminalShellHasNoCommand()         // foreground group 3 == group of shell 3
    #expect(scan.terminals.isEmpty)
@Test func shellOutsideClaudeAppIsIgnored()        // the same shell under PID 99, which is not a Claude app PID
    #expect(scan.terminals.isEmpty)
@Test func noClaudeAppMeansNoTerminalCommands()    // claudeAppPIDs: []
    #expect(scan.terminals.isEmpty)
@Test func foregroundGroupWithoutLeaderIsIgnored() // foreground group 40, no entry for 40
    #expect(scan.terminals.isEmpty)
@Test func folderFallsBackToShellFolder()          // leader folder nil, shell folder "/Users/me/code/web"
    #expect(scan.terminals.first?.folderName == "web")
@Test func terminalCommandsLongestRunningFirst()
@Test func interruptSignalsUnchangedGroupOnce()
    #expect(result == .sent)
    #expect(signals == [40])
@Test(arguments: [GroupChange.foregroundGroup, .leaderRestarted, .shellGone, .shellRestarted])   // GroupChange: an enum in the test file
func interruptSkipsChangedGroup(_ change: GroupChange)
    #expect(result == .commandChanged)
    #expect(signals.isEmpty)
@Test func interruptReportsSignalFailure()         // sendSignal returns EPERM
    #expect(result == .failed(errno: EPERM))
```

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter BackgroundCommandScannerTests`
Expected: build failure, `cannot find 'BackgroundCommandScanner' in scope`.

- [ ] **Step 3: Implement `BackgroundCommandScanner.swift` with the signatures above**

- [ ] **Step 4: Run the tests and make sure they pass**

Run: `swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/BackgroundCommandScanner.swift Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/BackgroundCommandScannerTests.swift Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/Support/Fakes.swift
git commit -m "Find background commands of sessions and Terminal commands of the Claude app"
```

---

### Task 4: Side chat data on panel rows

**Files:**
- Modify: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/PanelState.swift`
- Modify: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/SessionMonitor.swift` (`runningRow(_:)`, `makePanelState()`)
- Test: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/SideChatRowTests.swift`

**Interfaces:**
- Produces:
  ```swift
  /// Marks a row of a side chat.
  public struct SideChatInfo: Equatable, Sendable {
      /// The title of the parent session. `nil` when the parent is not known or is archived.
      public var parentTitle: String?
  }
  // New stored property on RunningSessionRow and FinishedTurnRow:
  public var sideChat: SideChatInfo?
  // In SessionMonitor, used again by Task 5:
  private func sideChatInfo(for id: SessionID) -> SideChatInfo?
  ```
- `sideChatInfo(for:)` is `nil` when the metadata has no `sideChatParentID`. Otherwise `parentTitle` is the trimmed, not empty title of the parent metadata when the parent exists and is not archived, else `nil`.

- [ ] **Step 1: Write the failing tests**

Use `Fixture.sideChatSpawnedFrom(parent:)` and `writeDesktopMetadata`, as in `SessionMonitorTests.sideChatOpensItsParentSession`. The fixture title of the parent is "Card stop position fix".

```swift
@Test func runningSideChatRowHasParentTitle()
    #expect(harness.monitor.panelState.running.first?.sideChat == SideChatInfo(parentTitle: "Card stop position fix"))
@Test func finishedSideChatRowHasParentTitle()
    #expect(harness.monitor.panelState.recentlyFinished.first?.sideChat == SideChatInfo(parentTitle: "Card stop position fix"))
@Test func sideChatWithArchivedParentHasNoParentTitle()
    #expect(harness.monitor.panelState.running.first?.sideChat == SideChatInfo(parentTitle: nil))
@Test func mainSessionRowHasNoSideChatData()
    #expect(harness.monitor.panelState.running.first?.sideChat == nil)
@Test func sessionStartedFromAnotherSessionHasNoSideChatData()   // Fixture.sideSessionSpawnedFrom
    #expect(harness.monitor.panelState.running.first?.sideChat == nil)
```

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter SideChatRowTests`
Expected: build failure, `value of type 'RunningSessionRow' has no member 'sideChat'`.

- [ ] **Step 3: Add `SideChatInfo` and `sideChat`, and fill them in `SessionMonitor`**

- [ ] **Step 4: Run the tests and make sure they pass**

Run: `swift test`
Expected: all tests pass.

- [ ] **Step 5: Commit**

```bash
git add Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/PanelState.swift Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/SessionMonitor.swift Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/SideChatRowTests.swift
git commit -m "Give panel rows of side chats the title of their parent session"
```

---

### Task 5: Background rows in the panel state

**Files:**
- Modify: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/PanelState.swift`
- Modify: `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/SessionMonitor.swift`
- Modify: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/Support/Fakes.swift` (`MonitorHarness`)
- Modify: `App/AppDelegate.swift` (new initializer arguments, so that the app still builds)
- Test: `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/BackgroundRowTests.swift`

**Interfaces:**
- Consumes: `BackgroundCommandScanner`, `BackgroundCommand`, `TerminalCommand`, `TerminalForegroundGroup`, `TerminalInterruptResult` (Task 3). `SideChatInfo`, `sideChatInfo(for:)` (Task 4).
- Produces:
  ```swift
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
  public struct BackgroundSection: Equatable, Sendable {
      /// Longest running first.
      public var sessions: [BackgroundSessionRow]
      /// Longest running first.
      public var terminals: [TerminalCommand]
      public var rowCount: Int { sessions.count + terminals.count }
      public var isEmpty: Bool { rowCount == 0 }
      public static let empty: BackgroundSection
  }
  // New stored property on PanelState, between running and recentlyFinished:
  public var background: BackgroundSection
  // SessionMonitor:
  public convenience init(configuration: Configuration, processInspector: ProcessInspector, processTable: ProcessTable, notificationPoster: NotificationPosting, now: @escaping @MainActor () -> Date, isClaudeFrontmost: @escaping @MainActor () -> Bool, claudeAppProcessIDs: @escaping @MainActor () -> [Int32])
  public func interruptTerminalCommand(_ group: TerminalForegroundGroup, sendSignal: (Int32) -> Int32) -> TerminalInterruptResult
  // MonitorHarness:
  let processTable: FakeProcessTable
  var claudeAppPIDs: [Int32]
  func addClaudeShell(sessionPID: Int32, shellPID: Int32, command: String, startedAt seconds: TimeInterval)
  ```
- `refresh()` scans after `store.apply`. Idle session PIDs are the tracked sessions with `status == .idle`.
- `makePanelState()`: Recently finished leaves out the IDs of Running and of Background, then takes `recentlyFinishedLimit`. `icon.unreadCount` = unread rows in Recently finished + unread session rows in Background. A Background session row uses `title(for:)`, `openTarget(for:)`, `sideChatInfo(for:)`, and `isUnread(_:)` of its turn in `store.recentTurns`. Sort the session rows by `commands[0].startedAt`, oldest first, then by session ID.
- `AppDelegate` passes `SystemProcessTable()` and `{ NSRunningApplication.runningApplications(withBundleIdentifier: SessionOpenTarget.claudeBundleIdentifier).map(\.processIdentifier) }`.

- [ ] **Step 1: Write the failing tests**

The scenario numbers come from the spec. Session PID 100 uses the fixture `session-busy` with ID `Fixture.busySessionID`.

```swift
@Test func idleSessionWithBackgroundShellMovesToBackground()   // scenario 1: completeTurn, then addClaudeShell(sessionPID: 100, shellPID: 200, command: "sleep 600", startedAt: 50)
    #expect(state.background.sessions.map(\.id) == [busyID])
    #expect(state.background.sessions.first?.commands.map(\.text) == ["sleep 600"])
    #expect(state.background.sessions.first?.commands.first?.startedAt == Fixture.date(50))
    #expect(state.recentlyFinished.isEmpty)
@Test func sideChatBackgroundRowOpensParent()                   // scenario 2
    #expect(row.sideChat == SideChatInfo(parentTitle: "Card stop position fix"))
    #expect(row.openTarget == SessionOpenTarget(sessionID: SessionID(Fixture.idleSessionID), isArchived: false))
@Test(arguments: ["busy", "waiting"])
func sessionInTurnHasNoBackgroundRow(status: String)            // scenario 3
    #expect(state.background.isEmpty)
@Test func twoShellsMakeOneRowWithBothCommands()                // scenario 5
    #expect(state.background.sessions.count == 1)
    #expect(state.background.sessions.first?.commands.map(\.text) == ["sleep 600", "tail -f log"])
@Test func endedShellReturnsSessionToRecentlyFinished()         // scenario 6: remove the shell, refresh
    #expect(state.background.isEmpty)
    #expect(state.recentlyFinished.map(\.sessionID) == [busyID])
    #expect(state.recentlyFinished.first?.isUnread == true)
@Test func terminalCommandShowsInBackground()                    // scenario 7: claudeAppPIDs = [1]
    #expect(state.background.terminals.map(\.text) == ["npm run start"])
@Test func sentInterruptKeepsTerminalRowUntilProcessTableChanges() // scenario 12: interruptTerminalCommand returns .sent, the fake process stays, then goes
    #expect(state.background.terminals == [command])
@Test func backgroundRowKeepsUnreadTurn()                       // scenario 14
    #expect(state.background.sessions.first?.isUnread == true)
@Test func openingBackgroundRowMarksTurnRead()                  // scenario 15: monitor.markViewed(busyID)
    #expect(state.background.sessions.first?.isUnread == false)
@Test func unreadBadgeCountsBackgroundRows()                    // scenario 16
    #expect(state.icon.unreadCount == 2)
@Test func recentlyFinishedSkipsBackgroundSessions()            // scenario 17: 11 finished sessions, one with a shell
    #expect(state.recentlyFinished.count == 10)
    #expect(!state.recentlyFinished.map(\.sessionID).contains(backgroundID))
@Test func sessionIdleSinceLaunchShowsAsRead()                  // review focus: idle at the baseline, no turn seen
    #expect(state.background.sessions.first?.isUnread == false)
```

- [ ] **Step 2: Run the tests and make sure they fail**

Run: `swift test --filter BackgroundRowTests`
Expected: build failure, `value of type 'PanelState' has no member 'background'`.

- [ ] **Step 3: Add `BackgroundSessionRow`, `BackgroundSection`, and `PanelState.background`. Change the `SessionMonitor` initializers, `refresh()`, and `makePanelState()`. Update `MonitorHarness` and `AppDelegate`.**

- [ ] **Step 4: Run the tests and build the app**

Run: `swift test` in `Packages/ClaudeMonitorCore`
Expected: all tests pass, the 131 earlier tests included.
Run: the `xcodebuild` build command from Global Constraints
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add Packages/ClaudeMonitorCore App/AppDelegate.swift
git commit -m "Move sessions with background commands to a Background section of the panel state"
```

---

### Task 6: Background section and row styles

**Files:**
- Modify: `App/SessionPanelView.swift`
- Modify: `App/SessionPanelController.swift` (pass `activateClaude`)

**Interfaces:**
- Consumes: `PanelState.background`, `BackgroundSessionRow`, `TerminalCommand`, `SideChatInfo` (Tasks 4 and 5).
- Produces:
  ```swift
  // PanelMetrics:
  static func listHeight(runningRows: Int, backgroundRows: Int, finishedRows: Int) -> CGFloat
  // PanelActions, new member:
  var activateClaude: () -> Void
  ```
- `listHeight` adds `headerHeight + CGFloat(backgroundRows) * rowHeight + dividerHeight` only when `backgroundRows > 0`.
- `SessionPanelController` passes `activateClaude: { SessionOpener.open(.activateClaude) }`.

- [ ] **Step 1: Add the Background section between Running and Recently finished**

The section and its divider show only when `!state.background.isEmpty`. The header is `SectionHeader(title: "Background", count: state.background.rowCount)`. Session rows come first, then Terminal rows.

- [ ] **Step 2: Add the session row**

A `SessionRowButton` that calls `actions.openSession(row.id, row.openTarget)`. Leading symbol `gearshape.2`, accent color when `isUnread`, else secondary. Line 1: the title, bold when unread. Line 2: the folder name, then `·` and `commands[0].text` in `.caption.monospaced()`, then ` +N` when `commands.count > 1`. Trailing: `TimeText.duration(now.timeIntervalSince(commands[0].startedAt))`. Tooltip: one line for each command, `"<run time> · <text>"`.

- [ ] **Step 3: Add the Terminal row**

Leading symbol `apple.terminal`. Line 1: `text` in `.body.monospaced()`. Line 2: `"Terminal tab · \(folderName)"`, or `"Terminal tab"` when the folder name is empty. Trailing: the run time. A light tint behind the row, for example `Color.secondary.opacity(0.08)` in a rounded rectangle. A click calls `actions.activateClaude()`. Tooltip: `text`.

- [ ] **Step 4: Add the side chat style to all session rows**

A `SideChatTag` view: the text "Side chat" in `.caption2.weight(.semibold)`, in a capsule with its own tint, for example teal. It comes before the title in Running, Background session, and Recently finished rows when `sideChat != nil`. Line 2 shows `"in \(parentTitle)"` in place of the folder name when `parentTitle` is set.

- [ ] **Step 5: Build and check by hand**

Run: the `xcodebuild` build command, then `open build/DerivedData/Build/Products/Debug/ClaudeMonitor.app`
Expected: `** BUILD SUCCEEDED **`. Then check these in "Claude Monitor Dev":
- In a Claude session, ask Claude to run `sleep 600` in the background and end the turn. The session moves from Recently finished to Background with its unread look. A click opens the session and makes the row read.
- Open a side chat that runs `sleep 600` in the background. Its row shows the "Side chat" tag and "in <parent title>". A click opens the parent.
- Run `sleep 600` in a Terminal tab of the Claude app. A Terminal row shows `sleep 600` and "Terminal tab · <folder>".
- Stop all of them. The Background section and its divider go away, and the panel height goes back to its earlier value (scenario 6).

- [ ] **Step 6: Commit**

```bash
git add App/SessionPanelView.swift App/SessionPanelController.swift
git commit -m "Show the Background section and mark side chat rows in the panel"
```

---

### Task 7: Stop with confirmation, README, and changelog

**Files:**
- Create: `App/TerminalStopAlert.swift`
- Modify: `App/SessionPanelView.swift` (Stop button, `PanelActions.stopTerminalCommand`)
- Modify: `App/SessionPanelController.swift`, `App/StatusItemController.swift` (stop flow)
- Modify: `ClaudeMonitor.xcodeproj/project.pbxproj` (from `xcodegen generate`)
- Modify: `README.md`, `CHANGELOG.md`

**Interfaces:**
- Consumes: `SessionMonitor.interruptTerminalCommand(_:sendSignal:)`, `TerminalInterruptResult` (Task 5). `HoverPresenter.suspend()` and `resume()`.
- Produces:
  ```swift
  @MainActor enum TerminalStopAlert {
      /// Shows the confirmation. True when the user selects "Stop".
      static func confirm(_ command: TerminalCommand) -> Bool
  }
  // PanelActions, new member:
  var stopTerminalCommand: (TerminalCommand) -> Void
  ```

- [ ] **Step 1: Add `TerminalStopAlert.swift` with the exact copy from the spec**

- `messageText`: `Stop "\(command.text)"?`
- `informativeText`: `Claude Monitor sends Ctrl+C to this command in a Terminal tab of the Claude app, in the folder \(command.folderName). The command can lose work that it did not save.` When the folder name is empty, leave out `, in the folder …`.
- Buttons in this order: "Cancel" (the first button, thus the default for Return, and Esc selects it), then "Stop" with `hasDestructiveAction = true`.
- Call `NSApp.activate()` before `runModal()`, because the app has no Dock icon.

- [ ] **Step 2: Add the Stop button to the Terminal row**

A small bordered button with the title "Stop…" and a red tint, after the run time. It calls `actions.stopTerminalCommand(command)`. A click on it does not call `activateClaude`. Accessibility label: "Stop command".

- [ ] **Step 3: Wire the stop flow in `StatusItemController`**

`SessionPanelController.init` takes a `stopTerminalCommand: @escaping (TerminalCommand) -> Void` closure and puts it in `PanelActions`, the same way as `openSession`. `StatusItemController` gives this closure. In this order: `presenter.suspend()`, then `TerminalStopAlert.confirm(command)`. On true, call `monitor.interruptTerminalCommand(command.group) { killpg($0, SIGINT) == 0 ? 0 : errno }`. Log `.sent` at info level, `.commandChanged` at notice level, and `.failed` at error level with `NSSound.beep()`. Use `Logger(category: "Background")`. Then `presenter.resume()`.

- [ ] **Step 4: Regenerate the project and build**

Run: `xcodegen generate`, then the `xcodebuild` build command
Expected: `** BUILD SUCCEEDED **`. `git diff --stat ClaudeMonitor.xcodeproj` shows only the new file added.

- [ ] **Step 5: Check by hand (scenario 9)**

Run `sleep 600` in a Terminal tab of the Claude app. In Claude Monitor Dev:
- Click Stop. The panel closes and the alert shows the exact copy. Press Return. Nothing stops and the row stays.
- Click Stop again and select "Stop". The tab shows the shell prompt again, and the row goes away at the next refresh.
- Run `trap '' INT; sleep 600` in a tab, then confirm Stop. The row stays and Stop works again (scenario 12).

- [ ] **Step 6: Update `README.md` and `CHANGELOG.md`**

README:
- In the feature list, describe the Background section, its session rows and Terminal rows, and Stop with its confirmation.
- Tell that a session with background commands moves from "Recently finished" to "Background". Keep "Thus each session shows only one time".
- Change the icon table row for the bell to count the unread rows in "Recently finished" and "Background".
- Describe the "Side chat" tag and the "in <parent title>" line.
- Change "The app only reads local files. It does not send data over the network." to say that the app also sends Ctrl+C to a Terminal command after you confirm.

CHANGELOG, under `## [Unreleased]`:

```markdown
### Added

- A "Background" section in the panel. It shows the sessions whose turn ended while a background command still runs, and the commands that run in a Terminal tab of the Claude app.
- A Stop button for a command in a Terminal tab of the Claude app. It asks for confirmation and then sends Ctrl+C to the command.
- A "Side chat" tag on the rows of side chats, with the title of the parent session.

### Changed

- A session with background commands shows in "Background" instead of "Recently finished".
- The unread badge of the menu bar icon also counts the unread rows in "Background".
```

- [ ] **Step 7: Commit**

```bash
git add App ClaudeMonitor.xcodeproj/project.pbxproj README.md CHANGELOG.md
git commit -m "Stop a Terminal command after confirmation and document the Background section"
```

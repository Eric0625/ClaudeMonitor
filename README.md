# Claude Monitor

Claude Monitor is a macOS menu bar app. It shows the state of the Claude Code sessions that run in the Claude desktop app (Code tab).

- The app shows an icon in the menu bar. It has no Dock icon.
- The menu bar icon shows these states:

  | Icon | Meaning |
  | --- | --- |
  | Dimmed sparkle | No session runs and no session is unread. |
  | Sparkle and a number | The number of running sessions. |
  | Raised hand and a number | One or more sessions wait for you. The number is the count of all running sessions. |
  | Bell and a red badge with a number | The number of unread rows in "Recently finished" and "Background". It shows next to the sparkle or the raised hand, or alone when no session runs. |
  | Warning triangle | At least one session file has an unknown format and no session file has a known format. The icon then shows no number, no bell, and no badge. |
- When the pointer stays on the icon, or when you click the icon, a panel shows the running sessions, the sessions with background commands, and the recently finished sessions.
- Right-click or Control-click the icon to show a menu with the app version, **Launch at Login**, and **Quit Claude Monitor**.
- "Recently finished" shows the latest completed turn of each session, for the 10 most recent sessions. A session that starts a new turn moves to "Running". Thus each session shows only one time.
- "Background" shows two kinds of rows:
  - A session row. It shows a session whose turn ended while a background command still runs. The row shows the session title, the oldest command, and its run time. When the session has more commands, the row shows "+" and the number of the other commands. A session with background commands moves from "Recently finished" to "Background". It goes back to "Recently finished" when its last background command stops. A click on the row opens the session.
  - A Terminal row. It shows a command that runs in the foreground of a Terminal tab of the Claude app, with its folder and run time. A click on the row brings the Claude app to the front.
- A Terminal row has a **Stop…** button. The button opens an alert. When you select **Stop** in the alert, the app sends Ctrl+C (`SIGINT`) to the command. If the command ended or changed before you selected **Stop**, for example when the next command of the same job started, the app sends no signal and plays the alert sound. When you select **Cancel**, the app sends nothing. After the alert closes, the app that was in front before the alert gets the focus back. A command can ignore Ctrl+C. Then its row stays, and you can use **Stop…** again.
- The alert, the tooltips, and the VoiceOver labels of the rows in "Background" show at most 200 characters of a command, with "…" at the end of a longer command.
- When the title of a session row does not fit in the panel, it ends with "…". Rest the pointer on the row to see the full title in a tooltip. In "Background", the tooltip shows the commands after the title.
- A side chat shows the tag "Side chat" in its row. Its second line shows "in" and the title of its parent session. When the parent session is unknown or archived, or its title is empty, the second line shows the folder name.
- A session row in "Background" shows an accent color symbol and a bold title until you open the session after its turn ended.
- A row in "Recently finished" shows an unread dot in the accent color and a bold title until you open the session after its turn ended. You can open it in the Claude app, or click its row or its notification in Claude Monitor. The turn also becomes read when the Claude app stays in front with that session in its main pane for about 7 seconds.
- When a session completes a turn, the app shows a macOS notification. See [Notifications](#notifications).
- The app reads local files. It also reads the command lines of the processes that Claude Code sessions start, and the command lines and folders of the commands in Terminal tabs of the Claude app. To find the commands that outlive their session process, it reads the path of the output file of each of your processes that has `launchd` as its parent. It does not send data over the network. The app also sends Ctrl+C to a Terminal command, but only after you confirm.

## Install

### With Homebrew

```bash
brew install --cask eric0625/tap/claude-monitor
```

Homebrew adds the tap and moves `ClaudeMonitor.app` to the `/Applications` folder.

Use the full name `eric0625/tap/claude-monitor`. Homebrew does not load a cask from a tap that is not official, unless you give its full name to `brew install` or trust it with `brew trust`. `brew install` with the full name trusts the cask. Thus `brew upgrade` and `brew uninstall` also work with the short name `claude-monitor`. `brew uninstall` removes the trust. To install the app again, use the full name again.

To update the app:

```bash
brew upgrade --cask claude-monitor
```

To remove the app:

```bash
brew uninstall --cask claude-monitor
```

To also remove the settings of the app, add `--zap`.

### From GitHub

1. Download `ClaudeMonitor-<version>.zip` from [Releases](https://github.com/Eric0625/ClaudeMonitor/releases).
2. Double-click the zip file to expand it.
3. Move `ClaudeMonitor.app` to the `/Applications` folder.

### First launch

1. Open Claude Monitor from the `/Applications` folder.
2. The app shows a welcome window and asks for permission to show notifications.
3. To start the app at login, right-click the menu bar icon and select **Launch at Login**.

## Requirements

- macOS 14 or later.
- Xcode 27.2 with Swift 6.4. The project was not tested with other versions.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49, only if you change `project.yml`. The project was not tested with other versions.

## Build and run

The Xcode project is generated from `project.yml`. The generated `ClaudeMonitor.xcodeproj` is in the repository.

1. If you changed `project.yml`, generate the project again:

   ```bash
   xcodegen generate
   ```

2. Open `ClaudeMonitor.xcodeproj` in Xcode, select the `ClaudeMonitor` scheme, and select **Product > Run**.

To build from the command line:

```bash
xcodebuild -project ClaudeMonitor.xcodeproj -scheme ClaudeMonitor -configuration Debug -derivedDataPath build/DerivedData build
```

```bash
open build/DerivedData/Build/Products/Debug/ClaudeMonitor.app
```

### Debug build beside the installed app

The Debug configuration makes a separate app, "Claude Monitor Dev", with the bundle ID `com.ericyuan.ClaudeMonitor.debug`. The Release configuration makes the published app, "Claude Monitor", with the bundle ID `com.ericyuan.ClaudeMonitor`. The menu of the menu bar icon shows "(Debug)" after the version of a Debug build.

Thus you can run a Debug build while the app that you installed with Homebrew runs. Each app has its own:

- Notification permission, and its own item in **System Settings > Notifications**.
- **Launch at Login** setting.
- Settings file in `~/Library/Preferences`.
- Log subsystem.

The first time that you start a Debug build, it shows the welcome window and asks for permission to show notifications.

When the two apps run, the menu bar shows two icons that look the same, and each completed turn shows two notifications. To stop the notifications of the Debug build, turn off Claude Monitor Dev in **System Settings > Notifications**. Or quit the installed app while you debug:

```bash
osascript -e 'tell application id "com.ericyuan.ClaudeMonitor" to quit'
```

To see the log of the Debug build:

```bash
log stream --predicate 'subsystem == "com.ericyuan.ClaudeMonitor.debug"' --level debug
```

To see the log of the installed app, use the subsystem `com.ericyuan.ClaudeMonitor`. The installed app uses the hardened runtime without the debugger entitlement, thus you cannot attach a debugger to it. Its crash reports are in `~/Library/Logs/DiagnosticReports`.

### Signing

`project.yml` sets the development team `WS7X3S9H5W`, automatic signing, and the bundle IDs `com.ericyuan.ClaudeMonitor` (Release) and `com.ericyuan.ClaudeMonitor.debug` (Debug). A bundle ID belongs to one team only. To use a different team:

1. Change `DEVELOPMENT_TEAM` in `project.yml` and `teamID` in `scripts/ExportOptions.plist`.
2. Change `bundleIdPrefix` and the two `PRODUCT_BUNDLE_IDENTIFIER` values in `project.yml` to bundle IDs that your team owns. Change the Release bundle ID also in `bundle_id` in `scripts/release.sh` and in `scripts/claude-monitor.rb.template`.
3. Generate the project again.

## Run the tests

All logic and all tests are in the Swift package `Packages/ClaudeMonitorCore`. The tests use Swift Testing.

```bash
swift test --package-path Packages/ClaudeMonitorCore
```

In Xcode, select **Product > Test** (the `ClaudeMonitor` scheme includes the package tests). From the command line:

```bash
xcodebuild -project ClaudeMonitor.xcodeproj -scheme ClaudeMonitor -derivedDataPath build/DerivedData test
```

The tests read fixture folders, not your real `~/.claude`. Most tests replace the process table, the clock, and the notification center with fakes. The tests in `SystemProcessTableTests.swift` and `PseudoTerminalCommandTests.swift` start real child processes. `PseudoTerminalCommandTests.swift` sends Ctrl+C (`SIGINT`) to a process group that it starts, and stops all its processes at the end. It sends no signal to other processes. The behavior scenarios have one test each:

- `BehaviorScenarioTests.swift`: turns, waits, process liveness, partial files, and titles.
- `UnreadTurnTests.swift`: unread rows and the unread count on the icon.
- `BackgroundRowTests.swift`: session rows and Terminal rows in "Background", and the moves between "Background" and the other sections.
- `SideChatRowTests.swift`: the side chat data of the rows in all sections.
- `BackgroundCommandScannerTests.swift`: the scan for background commands and Terminal commands, and the checks before Stop sends a signal, with a fake process table.
- `CommandTextTests.swift`: the command text of a Claude Code shell and of a Terminal command.
- `SystemProcessTableTests.swift`: the child processes, arguments, folders, output files, and terminals that the kernel gives for real processes.
- `PseudoTerminalCommandTests.swift`: Terminal commands of real shells on pseudo terminals, Stop on a real process group, and a command that ignores Ctrl+C.

## Notifications

The app shows "Turn completed" with the session title and the turn duration. A click on the notification opens the session.

The app does not show a notification:

- For the state that exists when the app starts.
- For a turn that is read as it ends, because Claude is the frontmost app and shows that session (see [Unread turns](#unread-turns)).

The Claude app has its own notification setting. To prevent duplicate notifications, turn off one of the two: the notifications in the Claude app settings, or Claude Monitor in **System Settings > Notifications**.

## The data source

> [!WARNING]
> Anthropic does not document these files. The facts below come from Claude desktop 4.23118.0 and Claude Code 2.1.317 on macOS. A later version can change them. If no session file has a known format, the icon shows a warning and the panel shows "Unsupported Claude Code session format (version x.y.z)".

### Session files

Each running Claude Code process writes `~/.claude/sessions/<pid>.json`. If `CLAUDE_CONFIG_DIR` is set in the environment of Claude Monitor, the folder is `$CLAUDE_CONFIG_DIR/sessions`. An app that you start from the Finder or at login does not get the environment of your shell.

The app uses these fields:

| Field | Use |
|---|---|
| `pid`, `procStart` | The liveness check. The file is valid only while a process with this PID runs and started at `procStart` (UTC, the format of `ps -o lstart`). |
| `status`, `waitingFor` | `busy`, `idle`, or `waiting` with a reason. Other values show as their raw text. |
| `statusUpdatedAt` | Turn start and end times, in milliseconds since 1970. An `idle` record with a newer value is a turn that started and ended between two reads. |
| `hostSessionId` | The session identity. The app falls back to `sessionId`, then to the PID. |
| `name`, `cwd` | The title when the desktop title is not available, and the folder name. |
| `entrypoint` | The surface. Version 1 shows only desktop sessions (`claude-desktop`, `claude-desktop-3p`, `local-agent`). |
| `spare` | `true` for a pre-started process that has no session. The app ignores these records. |
| `version` | The Claude Code version. The format warning shows the newest version of the files that have an unknown format. |

The known `waitingFor` values are `permission prompt`, `input needed`, `dialog open`, `sandbox request`, and `goal proposal`. The panel shows other values as their raw text.

Rules:

- The app reads all files every second. It also reads at once when the folder changes. The timer is the source of truth because a process can stop without a file change.
- If a file contains partial JSON, the app keeps the last good state of that file. The app also keeps the last good state when a file is valid JSON but has no required field, for example while a spare process changes into a session.
- If two live files have the same `hostSessionId`, the app uses the file with the newest `statusUpdatedAt`.
- When a process stops, the session is "unloaded". The Claude app stops idle sessions that are not in focus after 30 minutes. Thus a stopped process does not mean that the user closed the session.
- When a different process takes over a session between two reads, the app does not count a completed turn.

### Desktop session metadata

The Claude app keeps one file for each session at `~/Library/Application Support/Claude/claude-code-sessions/<uuid>/<uuid>/<hostSessionId>.json`. The app reads these fields:

| Field | Use |
|---|---|
| `title` | The sidebar title. |
| `isArchived` | An archived session does not open with the deep link. |
| `lastActivityAt` | The last activity in the session. The parser reads it, but version 1 does not use it. |
| `lastFocusedAt` | The last time that you opened the session in the Claude app. |
| `spawnedFrom` | When `spawnedFrom.btw` is `true`, the session is a side chat. `spawnedFrom.sessionId` is its parent session. Claude desktop 6.28899.6 writes this field. |

These files can be large. The app finds a file by name and caches its path. It reads the file again only when its modification time changes, at most every 5 seconds. Before the app marks a turn read because Claude is in front (see [Unread turns](#unread-turns)), it reads the changed files again at once.

When the app starts, it reads the files that changed last to find the session that Claude shows. It reads 50 files at most.

### Processes

The "Background" section reads the process table. Anthropic does not document these process shapes. They were verified on 2026-12-10 with Claude Code 2.1.335 and 2.1.337 and the Claude desktop app of that date. A change in a later version can hide rows. Before Stop sends a signal, the app checks the shell, the process group, its leader, and the command text again.

A background command of a session has this shape:

- The session has the status `idle`. During a turn, a foreground command and a background command have the same shape. Thus the app ignores sessions with a running turn.
- The command runs in a shell that is a direct child of the session process, unless it is detached (see below). The shell has a `-c` script that sources a file in `~/.claude/shell-snapshots/` and contains `eval '`:

  ```
  /bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-<id>.sh 2>/dev/null || true && ... && eval '<command>' < /dev/null && pwd -P >| /tmp/claude-<id>-cwd
  ```

- The row shows the argument of `eval` on one line. Claude Code 2.1.337 writes each `'` in the command as `'"'"'`. The app also reads the older form `'\''`.
- The run time starts when the shell starts.

A background command can outlive its session process. For example, when the Claude app installs an update while it is idle, it stops the session processes, keeps their background commands, and starts new session processes. Such a detached command has this shape, verified on 2027-01-01 with Claude Code 2.1.358 and Claude desktop 20.12914.0:

- The parent of its shell is `launchd` (PID 1). The shell has the same `-c` script.
- The standard output of the shell is the file `<folder>/<sessionId>/tasks/<taskId>.output`. The app shows the command in the session with this `sessionId`.
- The shell leads its own process group. A command such as `(npm start; echo done) &` can leave a subshell with the same script and the same output file. Without job control, that subshell stays in the process group of its ended shell. Claude Code does not count it as a background command, and the app ignores it.

A Terminal command has this shape:

- The shell of a Terminal tab is `/bin/zsh -l` on a `ttys` device, and it leads its own process session. Its parent is a `Claude Helper` process (utility type `NodeService`). The parent of that helper is the main process of the Claude app (`com.anthropic.claudefordesktop`). Thus the app looks at the child processes of the Claude app and at their child processes.
- The foreground process group of the terminal is the command. When it is the process group of the shell, the tab is idle.
- The leader of the foreground process group gives the text, the folder, and the start time. When the leader has the same arguments as the shell, it is a subshell, for example for `(cd app && npm start; echo done)`. Then the text comes from the oldest direct child of the leader in the same process group.
- A session process has the parent `Claude.app/Contents/Helpers/disclaimer` and no controlling terminal. Thus the shells of sessions never show as Terminal commands.

### Unread turns

A finished turn is unread when it ended after both of these times:

- The `lastFocusedAt` of its session.
- The last click on its row or on its notification in Claude Monitor.

The Claude app does not change `lastFocusedAt` while you look at a session. It also does not change it when you go back to the Claude app and Claude already shows that session. Thus Claude Monitor finds the session that Claude shows:

- The candidates are the live sessions and the session that Claude showed at the last read. The shown session can have no live process.
- When the app starts, the candidates are the live sessions and the session with the newest `lastFocusedAt` in the files that changed last.
- A side chat counts as its parent session, with the `lastFocusedAt` of the parent. This is true only when the parent has a metadata file and is not archived. Claude can write the focus of a side chat after you select a different session.
- The candidate with the newest `lastFocusedAt` is in the main pane. The side chat of this session with the newest `lastFocusedAt` is in the side pane when its `lastFocusedAt` is not older than the `lastFocusedAt` of the session.

A turn is also read in these conditions:

- The turn ends while Claude is the frontmost app, and its session is in the main pane or in the side pane. Claude Monitor then shows no notification.
- Claude stays the frontmost app for 7 seconds with the same session in the main pane. Then the latest turn of that session is read. When the time between two reads is more than 3 seconds, the 7 seconds start again.

### Deep links

A click on a row or on a notification opens `claude://code/continue?session=<hostSessionId>` in the Claude app (`com.anthropic.claudefordesktop`). For an archived session or an ID that is not a desktop ID, the app only activates Claude, because the deep link does not find these sessions. Claude can turn off its deep links. Then the click only activates Claude.

A side chat opens with the deep link of its parent session. The Claude app shows a side chat in the side pane of its parent, and it keeps the side pane of each session. Thus the parent shows the side chat again on the side. The deep link of the side chat itself shows the side chat as a normal session. If the parent is archived or has no metadata file, the side chat opens with its own deep link.

## Add support for a new file format version

`SessionFileParser` is the only code that knows the JSON format of the session files. The rest of the app uses `SessionRecord`.

1. Copy a real session file of the new version. Remove personal paths, titles, and IDs. Add it to `Packages/ClaudeMonitorCore/Tests/ClaudeMonitorCoreTests/Fixtures/`. Put the Claude Code version in the file name, for example `session-busy-2.2.0.json`.
2. Add a test to `SessionFileParserTests.swift` that parses the new fixture and checks each field of `SessionRecord`. Run the tests and make sure that the new test fails.
3. Change `SessionFileParser.parse(_:)` so that it reads both the old and the new layout. Keep the old fixtures and tests. Users can run old and new Claude Code processes at the same time.
4. If the new version adds a `status` or `waitingFor` value, add it to `SessionStatus` or `WaitingReason`, and to the `switch` statements in the parser and in the UI.
5. Run all tests. Then update the verified versions in this README.

If the desktop metadata format changes, change `DesktopMetadataReader` and its tests in the same way.

## Why the app has no App Sandbox

The app must read two folders that belong to other apps:

- `~/.claude/sessions`, which Claude Code writes.
- `~/Library/Application Support/Claude/claude-code-sessions`, which the Claude app writes.

A sandboxed app cannot read these folders without a file dialog each time. The app also reads the arguments and the folders of other processes with `sysctl` and `libproc`. After you confirm **Stop**, it sends `SIGINT` to a Terminal command with `killpg`. A sandboxed app cannot do these things. Thus the app has no sandbox, and it cannot go to the Mac App Store. Distribute it with Developer ID and notarization. The app uses the hardened runtime. It does not write to these folders.

## Publish a release

A release has two parts:

- A zip file of the notarized app on [GitHub Releases](https://github.com/Eric0625/ClaudeMonitor/releases).
- The cask `Casks/claude-monitor.rb` in the tap repository [Eric0625/homebrew-tap](https://github.com/Eric0625/homebrew-tap).

Before each release, make sure that:

- The keychain has the Developer ID Application certificate of the team in `scripts/ExportOptions.plist`, and the certificate is not expired. To see the expiry date, run the command below. Releases that you signed before that date stay valid, because the signature has a secure timestamp.

  ```bash
  security find-certificate -c "Developer ID Application" -p | openssl x509 -noout -enddate
  ```

- The keychain has a notary profile with the name `notary-profile`. Make it with `xcrun notarytool store-credentials notary-profile`. To use a different name, set `NOTARY_PROFILE`.
- The agreements of the Apple Developer Program are in effect. If they are not, `notarytool` fails with HTTP status 403.
- The repository `Eric0625/ClaudeMonitor` is public. If it is private, the download URL in the cask gives HTTP status 404.
- The public tap repository `Eric0625/homebrew-tap` exists and has a `Casks` folder.
- `gh` is signed in to an account that can write to `Eric0625/ClaudeMonitor`. Check it with `gh auth status`.

To publish version 1.1.0, for example:

1. In `project.yml`, set `MARKETING_VERSION` to `1.1.0` and increase `CURRENT_PROJECT_VERSION` by 1. Then generate the project again:

   ```bash
   xcodegen generate
   ```

2. In `CHANGELOG.md`, move the entries under `## [Unreleased]` to a new section `## [1.1.0] - <date>`. Write the release date in the format `YYYY-MM-DD`. At the end of the file, add a link for `[1.1.0]`, and change the link for `[Unreleased]` to compare from `v1.1.0`. The script uses this section as the text of the GitHub release.
3. Run the tests:

   ```bash
   swift test --package-path Packages/ClaudeMonitorCore
   ```

4. Commit `project.yml`, `CHANGELOG.md`, and the generated `ClaudeMonitor.xcodeproj` on the `main` branch:

   ```bash
   git commit -am "Set the version to 1.1.0"
   ```

5. Build the release:

   ```bash
   scripts/release.sh
   ```

   The script archives the app and exports it with the Developer ID certificate. It checks the signature and the hardened runtime. Then it sends the app to the notary service and staples the ticket. It makes the zip file, expands it with `unzip`, and makes sure that Gatekeeper accepts the expanded app. It sets the minimum macOS version of the cask from the `LSMinimumSystemVersion` of the app. At the end, it shows the commit that it built and the commands for steps 6 and 7.

   The script stops before it builds in these conditions:

   - The working tree has changes.
   - HEAD is not on the `main` branch.
   - The tag `v1.1.0` exists in the local repository or on `origin`.
   - `CHANGELOG.md` has no section for `1.1.0`, or the section is empty.

   The script also stops when a check fails, for example in these conditions:

   - The version of the built app is not the version in `project.yml`. This occurs when you did not generate the project again.
   - The bundle ID of the built app is not `com.ericyuan.ClaudeMonitor`, the bundle ID in the cask.
   - The script has no Homebrew symbol for the `LSMinimumSystemVersion` of the app. Add the symbol to `scripts/release.sh`.
   - The notary service rejects the app, or the signature, the stapled ticket, or Gatekeeper fails a check.

   To build a test release from a working tree with changes, set `ALLOW_DIRTY=1`. Do not publish a test release. The script shows a warning at the end of a test release.

   The script writes these files:

   | File | Contents |
   |---|---|
   | `build/release/ClaudeMonitor-1.1.0.zip` | The notarized app, after the script stapled the ticket. |
   | `build/release/claude-monitor.rb` | The cask, with the version and the SHA-256 of the zip file. |
   | `build/release/release-notes.md` | The section of this version from `CHANGELOG.md`, for the GitHub release. |
   | `build/release/notary-log.json` | The log of the notary service. The script writes it only when the notary service rejects the app. |
   | `build/archives/ClaudeMonitor-1.1.0.xcarchive` | The archive with the debug symbols. Keep it to symbolicate crash reports of this version. |

6. Push `main`, then make and push the tag on the commit that the script built. Then make the GitHub release:

   ```bash
   git push origin main
   ```

   ```bash
   git tag v1.1.0 <commit>
   ```

   ```bash
   git push origin v1.1.0
   ```

   ```bash
   gh release create v1.1.0 build/release/ClaudeMonitor-1.1.0.zip --repo Eric0625/ClaudeMonitor --title 1.1.0 --notes-file build/release/release-notes.md --verify-tag
   ```

7. Copy `build/release/claude-monitor.rb` to `Casks/claude-monitor.rb` in the tap repository. Commit and push it.
8. Make sure that the cask works:

   ```bash
   brew update
   ```

   For the first release, install the app. If you put a copy in the `/Applications` folder by hand, remove it first.

   ```bash
   brew install --cask eric0625/tap/claude-monitor
   ```

   For later releases, update the app:

   ```bash
   brew upgrade --cask claude-monitor
   ```

   You can also audit the cask. Do this after the installation, because Homebrew audits only a cask that it trusts.

   ```bash
   brew audit --cask --online eric0625/tap/claude-monitor
   ```

   For a tap that is not official, this audit does not do the Gatekeeper check of Homebrew. To do that check, use `--new` in place of `--online`. Then ignore the problem "GitHub repository not notable enough". That rule applies only to the official Homebrew repository.

   `brew audit` is a developer command. It turns on the developer mode of Homebrew. In developer mode, `brew update` gets the latest Homebrew commits instead of the stable releases. To turn developer mode off, run `brew developer off`.

The `url` in `scripts/claude-monitor.rb.template` uses the tag `v<version>` and the file name `ClaudeMonitor-<version>.zip`. Keep the tag and the zip file name in this format.

## App icon

The source of the app icon is `design/AppIcon.svg` (1024 × 1024 px, with the icon body at 824 × 824 px). The script `scripts/make-app-icon.swift` renders it with the SVG support of macOS into `App/Assets.xcassets/AppIcon.appiconset` (16 px to 1024 px). Xcode compiles this set into `Assets.car` and `AppIcon.icns`.

After you change the SVG, render the icon again:

```bash
swift scripts/make-app-icon.swift
```

The SVG renderer of macOS ignores SVG filters. Thus the SVG draws its shadows with stacked translucent shapes. Do not use `filter`, `feGaussianBlur`, or `feDropShadow` in the SVG.

## Project layout

| Path | Contents |
|---|---|
| `App/` | The AppKit and SwiftUI app. See the table below. |
| `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/` | All logic. See the table below. |
| `Packages/ClaudeMonitorCore/Tests/` | Behavior scenarios, unit tests, and fixtures made from real files. |
| `project.yml` | The XcodeGen project definition. |
| `CHANGELOG.md` | The changes of each release. |
| `scripts/ExportOptions.plist` | Export options for Developer ID. |
| `scripts/release.sh` | Builds, notarizes, and packages a release. |
| `scripts/claude-monitor.rb.template` | The Homebrew cask. `scripts/release.sh` adds the version, the SHA-256, and the minimum macOS version. |
| `scripts/make-app-icon.swift` | Renders the app icon into the asset catalog. |
| `design/AppIcon.svg` | The source of the app icon. |

Files in `App/`:

| File | Contents |
|---|---|
| `main.swift` | The entry point. Starts the app without a Dock icon. |
| `AppDelegate.swift` | Starts the monitor, the refresh driver, the notifications, and the welcome window. |
| `StatusItemController.swift` | The menu bar icon, its hover tracking, and its menu. |
| `UnreadBadge.swift` | The bell and the red unread badge in the menu bar. |
| `SessionPanelController.swift` | The non-activating `NSPanel` below the icon. |
| `SessionPanelView.swift` | The SwiftUI content of the panel. |
| `TerminalStopAlert.swift` | The confirmation alert of **Stop…**. |
| `UserNotificationPoster.swift` | Posts notifications and handles clicks on them. |
| `SessionOpener.swift` | Opens a session in the Claude app. |
| `LaunchAtLogin.swift` | The **Launch at Login** setting. |
| `OnboardingWindow.swift` | The welcome window. |
| `Logger+App.swift` | A `Logger` with the bundle ID as its subsystem. |

Files in `Packages/ClaudeMonitorCore/Sources/ClaudeMonitorCore/`:

| File | Contents |
|---|---|
| `ClaudePaths.swift` | The paths of the session folder and the desktop metadata folder. |
| `SessionDirectoryReader.swift` | Reads all session files, keeps the last good state of each file, and finds an unsupported format. |
| `SessionFileParser.swift` | The only code that knows the JSON format of the session files. |
| `SessionRecord.swift` | `SessionRecord`, `SessionID`, and `SessionSurface`. |
| `SessionStatus.swift` | `SessionStatus` and `WaitingReason`. |
| `ProcessInspector.swift` | The liveness check of a session process. |
| `ProcessTable.swift` | The kernel data of each process, and the identity of a process from its PID and start time. |
| `CommandText.swift` | The one-line command text of a Claude Code shell or a Terminal command. |
| `BackgroundCommandScanner.swift` | Finds the background commands of sessions and the Terminal commands, and sends the interrupt after a check. |
| `LiveSessionFilter.swift` | Keeps the records of live processes on visible surfaces, one record for each session. |
| `SessionStore.swift` | The only owner of state transitions. Finds completed turns. |
| `DesktopMetadataReader.swift` | Reads the desktop session metadata. |
| `NotificationService.swift` | Makes notifications from completed turns. |
| `SessionMonitor.swift` | Reads the files, finds unread turns, and publishes `PanelState`. |
| `PanelState.swift` | Everything that the menu bar icon and the panel show. |
| `SessionOpenTarget.swift` | The deep link of a session, or only the activation of Claude. |
| `HoverPresenter.swift` | The open and close timing of the panel. |
| `SessionRefreshDriver.swift` | The timer and the folder watcher. |
| `TimeText.swift` | The text of durations and relative times. |
| `VersionText.swift` | The version text of the menu bar icon menu. |

## Known limits of version 1

- The app shows only sessions of the Claude desktop app. VS Code and terminal sessions are filtered out.
- When a whole turn starts and ends between two reads, the app does not know its duration. The notification then shows only the title.
- The "Recently finished" list starts empty each time the app starts.
- The app cannot see which session you look at. When Claude is the frontmost app, it finds the shown session from the `lastFocusedAt` values (see [Unread turns](#unread-turns)). This causes these errors:
  - When the Claude app shows more than one session, for example in split view, a turn that ends in a session that you did not open last stays unread.
  - When Claude is the frontmost app but shows a different screen, for example its settings, or shows no window, for example after you closed or minimized it, a turn that ends in the session that you opened last is read. An unread turn of that session also becomes read after 7 seconds.
  - When you open a side chat as a normal session in the main pane of the Claude app, the app counts it as its parent session. Thus the app thinks that Claude still shows the session that you opened before the side chat. A turn that ends in that session is read with no notification, and an unread turn of that session becomes read after 7 seconds. A turn that ends in the side chat is read only when you opened its parent just before the side chat.
- A detached background command shows no row while its session has no running process.
- A detached background command shows no row when its session got a new `sessionId` after the command started, for example after `/clear` or a rewind. The path of its output file still has the old `sessionId`.
- When a command turns on job control in `bash`, for example `set -m; (npm start; echo done) &`, the subshell that it leaves leads its own process group. The app then shows the subshell as a background command.
- A Terminal command shows no row when the first process of its foreground pipeline has ended, for example `cat x | server` after `cat` ends.
- When a Terminal command is a subshell in a subshell, for example `((npm start; echo a); echo b)`, its row shows the command line of the shell.
- When a turn ends and the next turn starts between two reads, the app sees one long turn. The files look the same as a short wait for the user (`busy` to `waiting` to `busy`), which does not end a turn.
- When the first read of a turn shows `waiting`, the app uses the start of the wait as the turn start. The time since the turn started and the duration are then too short.
- A change from an unknown status to `idle` is not a completed turn, unless the app saw `busy` or `waiting` before it. This prevents false notifications for states that are not turns.
- A click on a side chat opens its parent session. The parent shows the side chat that was last open in its side pane. If you closed the side pane, or opened a different side chat there after this one, the parent does not show this side chat.

## License

Claude Monitor is available under the [MIT License](LICENSE).

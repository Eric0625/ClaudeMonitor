# Background commands in the panel: design

Status: approved. Date: 2026-12-10. Branch: `show-background-tasks`.

## Intent

When you quit the Claude app, it can show a prompt that a session still runs a task. The sidebar of the Claude app then shows all sessions as idle. Thus you cannot find the session or the command that blocks the quit.

This change adds a "Background" section to the panel of Claude Monitor. The section shows each command that still runs after its turn ended. You can then go to the session of the command, or stop the command when the app cannot find its session.

Two types of command cause the prompt. Both were seen in real use:

- A command that Claude started in the background in a session, for example an Android emulator. Its turn ended days before.
- A command that runs in a Terminal tab of the Claude app, for example `npm run start`.

## Terms

- **Background command**: a command that Claude Code runs in the background for a session. Its shell is a child process of the session process.
- **Terminal command**: a command that runs in the foreground of a Terminal tab of the Claude app. Its shell is a child process of the Claude app, not of a session process.
- **Session row** and **Terminal row**: the two types of row in the Background section.
- **Side chat**: a session that the Claude app shows in the side pane of its parent session. The desktop metadata field `spawnedFrom` gives the parent.

## Goals

- Show each desktop session whose turn ended and that has one or more background commands.
- Show each Terminal command of the Claude app.
- A session with background commands shows only in Background, not in Recently finished. Its row keeps the unread state of its latest turn.
- A click on a session row opens its session in the Claude app. A side chat opens its parent session, as other rows do now.
- A Terminal row has a Stop button. Stop asks for confirmation. After you confirm, the app sends Ctrl+C to the command.
- Session rows and Terminal rows look clearly different.
- A row of a side chat looks clearly different from a row of a main session. This applies to all sections: Running, Background, and Recently finished.

## Non-goals

- A Stop button on session rows. You stop a background command in its session.
- Background commands of a session whose turn runs now. That session already shows in Running.
- Background subagents. They run inside the session process and have no child process. While one works, the session status stays `busy`, so the session shows in Running.
- Sessions of VS Code or of a terminal app. The panel shows only desktop sessions now.
- Commands in terminal apps other than the Claude app, for example Terminal.app or iTerm.
- A new mark on the menu bar icon. Only the count of the unread badge changes, as "Panel state" tells.
- A notification when a background command starts or ends.

## Anti-goals

- The app sends a signal to a process that you did not confirm. This includes a process that took the place of the confirmed one.
- The app stops a command with no confirmation.
- A session row opens a session that does not own the command.
- The panel becomes taller when no background command and no Terminal command runs.
- The app sends data over the network.

## Constraints

- The process shapes below are not documented by Anthropic. They were verified on 2026-12-10 with Claude Code 2.1.335 and 2.1.337, and the Claude desktop app of that date. A change in a later version can hide rows. It must never cause a signal to a wrong process.
- The app has no sandbox (`ENABLE_APP_SANDBOX: NO`). It can read process data of the same user with `libproc` and `sysctl`.
- macOS cannot show the environment variables of another process to the app. The Claude app writes no file that maps a Terminal tab to a session. Thus a Terminal command cannot be mapped to a session.
- The refresh driver calls `SessionMonitor.refresh()` one time each second. The new scan must not add noticeable CPU use.
- The panel uses fixed row and header heights (`PanelMetrics`). The panel height must still depend only on the panel state.
- Core logic stays in `ClaudeMonitorCore` and gets unit tests with fakes. AppKit code stays in the app target.

## Approaches

1. **Show and open only.** Each row opens its session. The app stays read-only. Terminal commands cannot be stopped from the app, and you must find their tab yourself.
2. **Stop button on all rows.** One click stops any command. When the app stops a background command from outside, its session gets a "task ended" notice and starts a new turn by itself. Claude can then act on it, for example start the command again.
3. **Open where the session is known, stop where it is not.** Session rows open the session and have no Stop button. Terminal rows have a Stop button with a confirmation. This approach was chosen.

Approach 3 lets you stop background commands in their session, with Claude in control. It adds a Stop action only where no session can do it.

## Decisions by the user

- Approach 3.
- Stop shows a confirmation. Ctrl+C is sent only after you confirm.
- Session rows and Terminal rows have clearly different styles.
- Side chat rows have a clearly different style in all sections.
- A side chat row opens its parent session.
- A session with background commands moves from Recently finished to Background, with the unread state of its latest turn.

## Design

### Find background commands

For each tracked desktop session, do these steps:

1. Use only sessions with the status `idle`. During a turn, a foreground command and a background command have the same process shape. Thus the app cannot tell them apart.
2. List the direct child processes of the session process.
3. Keep a child only if it is a shell with a `-c` script that sources a file in `~/.claude/shell-snapshots/` and contains `eval '`. Ignore other children, such as `mcpbridge` and `git`.
4. Get the command text from the argument of `eval`. Read the text after `eval ` as one POSIX shell word, up to the first space, tab, or line break that is not in quotes:
   - In single quotes, all text up to the next `'` is literal.
   - In double quotes, a backslash before `"`, `\`, `$`, or a backtick gives that character. Other backslashes stay.
   - Out of quotes, a backslash gives the next character. All other characters are literal.

   Thus both escape forms of a `'` in the command give `'`: `'"'"'`, which Claude Code 2.1.337 writes, and the older form `'\''`. Change line breaks and repeated spaces to one space. If a quote is not closed or the text is empty, use the text "Background command".
5. Use the start time of the shell as the start of the command.

Verified shape, for reference:

```
/bin/zsh -c source ~/.claude/shell-snapshots/snapshot-zsh-<id>.sh 2>/dev/null || true && ... && eval '<command>' < /dev/null && pwd -P >| /tmp/claude-<id>-cwd
```

In `<command>`, Claude Code 2.1.337 writes each `'` as `'"'"'`. For example, `echo 'done'` shows as `eval 'echo '"'"'done'"'"''`.

The output of a background command goes to `/private/tmp/claude-<uid>/<project>/<sessionId>/tasks/<taskId>.output`. A foreground command also writes to such a file, and its standard input can also be `/dev/null`. Thus the output file and the standard input do not identify a background command.

When an idle session has a child shell, the shell is a background command. This is also true for a command that was moved to the background during a turn.

Measured on 2026-12-10 with Claude Code 2.1.337:

- While a background subagent works after the turn ended, the session status stays `busy`. Thus the foreground shells of the subagent never show as background commands.
- When only a background command runs after the turn ended, the session status becomes `idle` within one second.

### Find Terminal commands

1. Find the running processes of the Claude app from its bundle ID `com.anthropic.claudefordesktop`. The app target gives these PIDs to Core.
2. List the child processes of the Claude app process. Then list the child processes of each of these helpers.
3. Keep a process only if it has a controlling terminal and is the leader of its process session. This is the shell of a Terminal tab.
4. Read the foreground process group of the terminal. If it is the process group of the shell, the tab is idle. Ignore it.
5. Otherwise, a command runs. Use the leader of the foreground process group for the command text (its arguments), its folder (its current folder), and its start time. If the folder cannot be read, use the folder of the shell.
6. If the arguments of the leader are the same as the arguments of the shell, the leader is a subshell of the shell. This occurs for a compound job, for example `(cd app && npm start; echo done)`. Then use the arguments of the oldest direct child of the leader in the same process group for the command text (start time, then PID). If the leader has no such child, use the text "Terminal command". The identity of the group, the folder, and the start time still come from the leader.

Verified shape: the shell is `/bin/zsh -l` on a `ttys` device. Its parent is `Claude Helper` (utility type `NodeService`). The parent of that helper is the main Claude app process. A session process has the parent `Claude.app/Contents/Helpers/disclaimer` and no controlling terminal. Thus session shells are never Terminal commands.

### Identity of a process

The app identifies each process by its PID and its start time, as `ProcessInspector` does now. A PID with a different start time is a different process.

Cache the command text of each child of a session process by PID and start time. Thus the app does not read the arguments of such a child again while its session stays idle. If the read fails, the app reads them again at the next refresh.

Do not cache Terminal commands. A process keeps its PID and its start time after `exec`. Thus the leader of a foreground process group can change its command with no change of its identity. The app reads the arguments and the folder of a Terminal command at each refresh. To find a subshell leader (step 6 of "Find Terminal commands"), it also reads the arguments of the shell. For a subshell leader, it also reads the arguments of the oldest child in the group.

### Panel state

Add a list of background rows to `PanelState`. Each row is one of two types:

- A session row: session ID, title, folder name, open target, side chat data, unread state, the commands of the session, and the start of its oldest command.
- A Terminal row: identity of the foreground process group (process group ID, leader PID, leader start time), command text, folder name, and start time.

Add side chat data to `RunningSessionRow`, `FinishedTurnRow`, and session rows. Use a precise type, not a flag. It holds the title of the parent session when the parent is known and not archived.

Order in the Background section: session rows first, then Terminal rows. In each group, the command that runs longest comes first.

A session shows in one section only:

- A session with a running turn shows in Running, as now.
- An idle session with background commands shows in Background.
- Recently finished leaves out the sessions of Running and of Background. Then it takes the 10 most recent turns, as now.

The unread state of a session row uses the same rule as a row in Recently finished. A session row has no unread state when the monitor has no finished turn for the session, for example when the turn ended before Claude Monitor started.

The unread badge of the menu bar icon counts the unread rows in Recently finished and the unread session rows in Background. Thus the badge still equals the number of unread rows in the panel.

### Panel layout

The Background section is between Running and Recently finished. When it has no rows, the app does not show the section or its divider. The header shows "Background" and the number of rows.

`PanelMetrics.listHeight` adds the Background section only when it has rows. All rows use the current row height.

Sketch:

```
RUNNING                                          1
  ●  Fix analytics stream            web-sdk   3m
─────────────────────────────────────────────────
BACKGROUND                                       2
  ⚙  SDK-3437                                 21h
     atomic-sdk-flutter · emulator -avd Med… +1
  ▣  npm run start                    2d  [Stop…]
     Terminal tab · action-cards-web-sdk
─────────────────────────────────────────────────
RECENTLY FINISHED
  ✓  [Side chat] Why does this fail     12m ago
     in SDK-3464 Render the resolved theme
```

### Session row style

- The row is a button, the same as other session rows. It opens the session in the Claude app, marks the latest turn of the session read, and closes the panel. This is the same as a click on a row in Recently finished.
- The leading symbol shows background work, for example `gearshape.2`.
- Line 1 is the session title.
- An unread row shows the leading symbol in the accent color and a bold title. This matches the unread dot and the bold title in Recently finished. A read row shows the symbol in the secondary color and a regular title.
- Line 2 is the folder name and the command text in a monospaced font. When the session has more commands, line 2 ends with "+N".
- The trailing text is the run time of the oldest command.
- The tooltip shows each command on its own line with its run time. A command text longer than 200 characters is cut to 200 characters with "…" at the end. The VoiceOver label of the command uses the same cut text.

### Terminal row style

- The leading symbol shows a terminal, for example `apple.terminal`.
- Line 1 is the command text in a monospaced font.
- Line 2 is "Terminal tab" and the folder name.
- The trailing items are the run time and a small "Stop…" button with a destructive tint.
- The row has a light background tint. Thus it is clearly different from session rows.
- A click on the row, but not on Stop, brings the Claude app to the front. A click on Stop does not do this.
- The tooltip shows the command text. A text longer than 200 characters is cut to 200 characters with "…" at the end. The VoiceOver labels of the row and of Stop use the same cut text.

### Side chat style

This style applies to rows in Running, Background, and Recently finished.

- A small capsule tag "Side chat" comes before the title. It has its own tint, different from the status colors.
- Line 2 shows "in" and the parent title in place of the folder name. When the parent is not known or is archived, line 2 shows the folder name.
- A click opens the parent session, as now. When the parent is archived, a click opens the side chat with its own link, as now.
- Rows of main sessions do not change.

### Stop with confirmation

1. A click on Stop closes the panel. Hover is suspended with `HoverPresenter.suspend()` while the confirmation shows.
2. The app shows a standard macOS alert:
   - Message: Stop "`<command>`"?
   - `<command>` is the command text. A text longer than 200 characters is cut to 200 characters with "…" at the end.
   - Informative text: Claude Monitor sends Ctrl+C to this command in a Terminal tab of the Claude app, in the folder `<folder>`. The command can lose work that it did not save.
   - Buttons: "Stop" with a destructive style, and "Cancel". "Cancel" is the default button. Esc also cancels.
3. When the alert closes, the app gives the focus back to the app that was in front before the alert.
4. On "Cancel", the app does nothing else.
5. On "Stop", the app reads the terminal again. It sends `SIGINT` to the foreground process group only if these are all true:
   - The foreground process group of the terminal has the same ID.
   - The leader of the group has the same PID and the same start time.
   - The command text of the group is the same as the text in the alert.
6. If one of these is false, the app sends no signal, writes a log entry, and plays the alert sound. The row changes at the next refresh.
7. If `killpg` fails, the app writes a log entry and plays the alert sound.
8. The app then resumes hover.

`SIGINT` to the foreground process group is what the terminal driver does when you press Ctrl+C. If the command ignores it, the row stays. You can use Stop again.

The identity check in step 5 is Core logic with unit tests. The alert and the signal call are in the app target.

### README and changelog

- README: describe the Background section, the two row types, the side chat style, and Stop. Tell that a session with background commands moves from Recently finished to Background. Thus "each session shows only one time" stays true. Change the description of the unread badge to count the unread rows in Background too. Change "The app only reads local files" to say that the app also reads the command lines of the processes that Claude Code sessions start, and the command lines and folders of Terminal commands, and sends Ctrl+C to a Terminal command after you confirm.
- CHANGELOG: add entries under "Unreleased" in the sections "Added" and "Changed".

## Behavior scenarios

These scenarios become tests before the production code changes. Scenarios 1 to 8 and 10 to 17 are Core tests with a fake process table. Scenario 12 also has a Core test with a real shell on a pseudo terminal. Scenario 9 and the alert text are checked by hand in a Debug build.

1. Given a desktop session with the status `idle` and a child shell that runs `eval 'sleep 600'`, when the monitor refreshes, then Background shows one session row with the session title, the command `sleep 600`, the run time from the shell start, and no Stop button. Recently finished does not show the session.
2. Given that session is a side chat and its parent is not archived, when the monitor refreshes, then the row has the side chat data with the parent title, and its open target is the parent session.
3. Given a session with the status `busy` or `waiting` and a child shell, when the monitor refreshes, then Background has no row for it.
4. Given an idle session whose only children are `mcpbridge` and `git`, when the monitor refreshes, then Background has no row for it.
5. Given an idle session with two background shells, when the monitor refreshes, then Background shows one row with the older command and "+1", and the row holds both commands.
6. Given a session row, when its last background shell stops, then the next refresh removes the row. The session goes back to Recently finished with the same unread state. When Background has no other rows, the section and its divider are not shown, and the list height goes back to its earlier value.
7. Given a Terminal tab shell of the Claude app whose terminal runs `npm run start` in the foreground, when the monitor refreshes, then Background shows one Terminal row with that command, its folder, and its run time.
8. Given a Terminal tab shell with no foreground job, or a shell that is not a child of the Claude app, when the monitor refreshes, then Background has no row for it.
9. Given a Terminal row, when you click Stop, then an alert asks for confirmation. When you click "Cancel", no signal is sent.
10. Given you confirm Stop and the same process group with the same leader and the same command text is still in the foreground, then the app sends `SIGINT` to that process group one time.
11. Given you confirm Stop and the foreground process group, its leader, or its command text changed, then the app sends no signal and plays the alert sound.
12. Given a command that ignores `SIGINT`, when the next refresh runs, then its Terminal row stays.
13. Given a side chat in Running or in Recently finished, when the monitor refreshes, then its row has the side chat data with the parent title. Rows of main sessions have no side chat data.
14. Given a session whose turn ended unread and that has a background shell, when the monitor refreshes, then its session row is unread.
15. Given an unread session row, when you click it, then its turn becomes read and the session opens.
16. Given one unread row in Recently finished and one unread session row in Background, when the monitor refreshes, then the unread badge of the menu bar icon is 2.
17. Given 11 sessions with finished turns, and one of them has a background shell, when the monitor refreshes, then Recently finished shows the other 10 sessions.

## Later additions

- Background commands of a session whose turn runs now. This needs a reliable way to tell them apart from foreground commands.
- A force stop when a command ignores Ctrl+C.
- A mark on the menu bar icon when background commands run.
- A map from Terminal tabs to sessions, if the Claude app records it in a file.

## Left to the builder

- The exact SF Symbols, tint colors, and spacing, inside the styles above.
- The names of the new types and protocols.
- How to read process data: `proc_listchildpids`, `proc_pidinfo`, `proc_pidpath`, and `sysctl` with `KERN_PROCARGS2`.
- How often the Terminal scan runs, if one scan each second costs too much.

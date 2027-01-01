# Changelog

This file lists the notable changes of each Claude Monitor release. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). The version numbers follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- A session stays in "Background" when its background command outlives the session process, for example after the Claude app installs an update while it is idle. Before, the session moved out of "Background" while the command still ran.

## [1.2.2] - 2026-12-13

### Added

- When the title of a session row does not fit in the panel, the tooltip of the row shows the full title. In "Background", the commands follow the title.

### Fixed

- The tooltips of the panel now show. Before, they did not show because Claude Monitor is never the active app.

## [1.2.1] - 2026-12-12

### Changed

- The row of a side chat shows its title without the "btw:" prefix, because the "Side chat" tag identifies it. Notifications keep the prefix.

## [1.2.0] - 2026-12-12

### Added

- A "Background" section in the panel. It shows the sessions whose turn ended while a background command still runs, and the commands that run in a Terminal tab of the Claude app.
- A Stop button for a command in a Terminal tab of the Claude app. It asks for confirmation and then sends Ctrl+C to the command.
- A "Side chat" tag on the rows of side chats, with the title of the parent session.

### Changed

- A session with background commands shows in "Background" instead of "Recently finished".
- The unread badge of the menu bar icon also counts the unread rows in "Background".

## [1.1.0] - 2026-12-07

### Added

- The menu of the menu bar icon shows the version of the app.

### Fixed

- A finished turn now becomes read when the Claude app stays in front with its session in the main pane for about 7 seconds.
- A turn that finishes in the parent session of a focused side chat while the Claude app is in front is now read and shows no notification.
- A turn that finishes in a session that the Claude app does not show no longer becomes read with no notification when the shown session has stopped or when you changed sessions a few seconds before.

## [1.0.0] - 2026-11-28

The first release. Claude Monitor needs macOS 14 or later.

### Added

- A menu bar icon that shows the number of Claude Code sessions that run in the Claude desktop app. The icon shows a raised hand when a session waits for you.
- A panel with the running sessions and the recently finished sessions. Point to the icon or click it to show the panel.
- Unread marks for finished turns. The panel shows a dot and a bold title. The menu bar icon shows a bell and a red badge with the number of unread turns.
- A notification when a session completes a turn.
- Click a notification or a row to open its session in the Claude app. A side chat opens beside its parent session.
- A warning icon when the session files of Claude Code have a format that the app does not know.
- **Launch at Login** in the menu of the icon. Right-click the icon to show the menu.

[Unreleased]: https://github.com/Eric0625/ClaudeMonitor/compare/v1.2.2...HEAD
[1.2.2]: https://github.com/Eric0625/ClaudeMonitor/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/Eric0625/ClaudeMonitor/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/Eric0625/ClaudeMonitor/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/Eric0625/ClaudeMonitor/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/Eric0625/ClaudeMonitor/releases/tag/v1.0.0

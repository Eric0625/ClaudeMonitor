# Changelog

This file lists the notable changes of each Claude Monitor release. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). The version numbers follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- The menu of the menu bar icon shows the version of the app.

### Fixed

- A finished turn stayed unread when you returned to the Claude app and the app already showed that session. Now the turn is read when the Claude app stays in front with that session in its main pane for about seven seconds.
- A turn that finished in a session while its side chat had the focus and the Claude app was in front showed a notification and stayed unread. Now the turn is read, as for the session that the Claude app shows.
- A turn that finished in a session that the Claude app did not show could become read with no notification. This occurred when the process of the shown session had stopped, or when you had selected a different session a few seconds before. Now the turn stays unread and shows a notification.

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

[Unreleased]: https://github.com/Eric0625/ClaudeMonitor/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/Eric0625/ClaudeMonitor/releases/tag/v1.0.0

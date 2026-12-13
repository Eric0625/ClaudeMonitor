import ClaudeMonitorCore
import Observation
import SwiftUI

@MainActor
@Observable
final class PanelLayout {
    var maxListHeight: CGFloat = 600
    var isVisible = false
}

/// Fixed heights, so that the panel size depends only on the panel state.
enum PanelMetrics {
    static let rowHeight: CGFloat = 46
    static let headerHeight: CGFloat = 28
    static let emptyHeight: CGFloat = 30
    static let dividerHeight: CGFloat = 9
    static let listPadding: CGFloat = 6

    static func listHeight(runningRows: Int, backgroundRows: Int, finishedRows: Int) -> CGFloat {
        func section(_ rows: Int) -> CGFloat {
            headerHeight + (rows == 0 ? emptyHeight : CGFloat(rows) * rowHeight)
        }
        let background = backgroundRows > 0 ? headerHeight + CGFloat(backgroundRows) * rowHeight + dividerHeight : 0
        return listPadding * 2 + section(runningRows) + dividerHeight + background + section(finishedRows)
    }
}

/// The limit of the command text in the Stop alert, the tooltips, and the VoiceOver labels.
enum CommandTextLimit {
    static let maxLength = 200

    /// The text, cut to `maxLength` characters with "…" at the end.
    static func shortened(_ text: String) -> String {
        text.count > maxLength ? String(text.prefix(maxLength)) + "…" : text
    }
}

struct PanelActions {
    var openSession: (SessionID, SessionOpenTarget) -> Void
    var activateClaude: () -> Void
    var stopTerminalCommand: (TerminalCommand) -> Void
    var quit: () -> Void
    var sizeChanged: (CGSize) -> Void
}

struct SessionPanelView: View {
    static let width: CGFloat = 340

    let monitor: SessionMonitor
    let launchAtLogin: LaunchAtLogin
    let layout: PanelLayout
    let actions: PanelActions

    var body: some View {
        let state = monitor.panelState
        VStack(alignment: .leading, spacing: 0) {
            if let warning = state.formatWarning {
                FormatWarningView(text: warning)
                Divider()
            }
            ScrollView {
                TimelineView(.animation(minimumInterval: 1, paused: !layout.isVisible)) { context in
                    VStack(alignment: .leading, spacing: 0) {
                        RunningSection(rows: state.running, now: context.date, open: actions.openSession)
                        Divider()
                            .frame(height: PanelMetrics.dividerHeight)
                        if !state.background.isEmpty {
                            BackgroundSectionView(
                                section: state.background,
                                now: context.date,
                                open: actions.openSession,
                                activateClaude: actions.activateClaude,
                                stop: actions.stopTerminalCommand
                            )
                            Divider()
                                .frame(height: PanelMetrics.dividerHeight)
                        }
                        FinishedSection(rows: state.recentlyFinished, now: context.date, open: actions.openSession)
                    }
                    .padding(.vertical, PanelMetrics.listPadding)
                }
            }
            .scrollIndicators(.automatic)
            .frame(height: min(listHeight(for: state), layout.maxListHeight))
            Divider()
            PanelFooter(launchAtLogin: launchAtLogin, quit: actions.quit)
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: PanelSizeKey.self, value: proxy.size)
            }
        }
        .onPreferenceChange(PanelSizeKey.self) { size in
            actions.sizeChanged(size)
        }
    }

    private func listHeight(for state: PanelState) -> CGFloat {
        PanelMetrics.listHeight(
            runningRows: state.running.count,
            backgroundRows: state.background.rowCount,
            finishedRows: state.recentlyFinished.count
        )
    }
}

private struct PanelSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

private struct FormatWarningView: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SectionHeader: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if let count, count > 0 {
                Text("\(count)").monospacedDigit()
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .textCase(.uppercase)
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .frame(height: PanelMetrics.headerHeight, alignment: .bottom)
    }
}

private struct EmptySectionText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .frame(height: PanelMetrics.emptyHeight, alignment: .leading)
    }
}

private struct RunningSection: View {
    let rows: [RunningSessionRow]
    let now: Date
    let open: (SessionID, SessionOpenTarget) -> Void

    var body: some View {
        SectionHeader(title: "Running", count: rows.count)
        if rows.isEmpty {
            EmptySectionText(text: "No running sessions")
        } else {
            ForEach(rows) { row in
                SessionRowButton(action: { open(row.id, row.openTarget) }) {
                    RunningRowContent(row: row, now: now)
                }
            }
        }
    }
}

private struct FinishedSection: View {
    let rows: [FinishedTurnRow]
    let now: Date
    let open: (SessionID, SessionOpenTarget) -> Void

    var body: some View {
        SectionHeader(title: "Recently finished")
        if rows.isEmpty {
            EmptySectionText(text: "No finished turns yet")
        } else {
            ForEach(rows) { row in
                SessionRowButton(action: { open(row.sessionID, row.openTarget) }) {
                    FinishedRowContent(row: row, now: now)
                }
            }
        }
    }
}

/// Line 2 text of a session row: the parent title of a side chat, else the folder name.
private func sideChatOrigin(_ sideChat: SideChatInfo?, folderName: String) -> String {
    if let parentTitle = sideChat?.parentTitle {
        return "in \(parentTitle)"
    }
    return folderName
}

private struct SideChatTag: View {
    var body: some View {
        Text("Side chat")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.teal)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.teal.opacity(0.18)))
            .fixedSize()
    }
}

/// The full title of a row whose title does not fit, else nil.
private struct TruncatedTitleKey: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) {
        value = value ?? nextValue()
    }
}

/// Line 1 of a session row, with the side chat tag before the title.
/// A title that does not fit sets `TruncatedTitleKey`.
private struct RowTitle: View {
    let title: String
    let sideChat: SideChatInfo?
    let weight: Font.Weight

    var body: some View {
        HStack(spacing: 6) {
            if sideChat != nil {
                SideChatTag()
            }
            ViewThatFits(in: .horizontal) {
                titleText
                titleText
                    .preference(key: TruncatedTitleKey.self, value: title)
            }
        }
    }

    private var titleText: some View {
        Text(title)
            .font(.body.weight(weight))
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

private struct BackgroundSectionView: View {
    let section: BackgroundSection
    let now: Date
    let open: (SessionID, SessionOpenTarget) -> Void
    let activateClaude: () -> Void
    let stop: (TerminalCommand) -> Void

    var body: some View {
        SectionHeader(title: "Background", count: section.rowCount)
        ForEach(section.sessions) { row in
            SessionRowButton(action: { open(row.id, row.openTarget) }, detail: tooltip(for: row)) {
                BackgroundSessionRowContent(row: row, now: now)
            }
        }
        ForEach(section.terminals) { command in
            TerminalRow(command: command, now: now, activateClaude: activateClaude, stop: stop)
        }
    }

    private func tooltip(for row: BackgroundSessionRow) -> String {
        row.commands
            .map { command in
                "\(TimeText.duration(now.timeIntervalSince(command.startedAt))) · \(CommandTextLimit.shortened(command.text))"
            }
            .joined(separator: "\n")
    }
}

private struct BackgroundSessionRowContent: View {
    let row: BackgroundSessionRow
    let now: Date

    var body: some View {
        let first = row.commands[0]
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "gearshape.2")
                .foregroundStyle(row.isUnread ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                RowTitle(title: row.title, sideChat: row.sideChat, weight: row.isUnread ? .bold : .regular)
                HStack(spacing: 4) {
                    let origin = sideChatOrigin(row.sideChat, folderName: row.folderName)
                    if !origin.isEmpty {
                        Text(origin)
                        Text("·")
                    }
                    Text(first.text)
                        .font(.caption.monospaced())
                        .truncationMode(.tail)
                        .accessibilityLabel(CommandTextLimit.shortened(first.text))
                    if row.commands.count > 1 {
                        Text("+\(row.commands.count - 1)")
                            .fixedSize()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(TimeText.duration(now.timeIntervalSince(first.startedAt)))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(row.isUnread ? "Unread" : "")
    }
}

private struct TerminalRow: View {
    let command: TerminalCommand
    let now: Date
    let activateClaude: () -> Void
    let stop: (TerminalCommand) -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "apple.terminal")
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(command.text)
                        .font(.body.monospaced())
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityLabel(CommandTextLimit.shortened(command.text))
                    Text(command.folderName.isEmpty ? "Terminal tab" : "Terminal tab · \(command.folderName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(TimeText.duration(now.timeIntervalSince(command.startedAt)))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .help(CommandTextLimit.shortened(command.text))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Brings the Claude app to the front")
            .accessibilityAction { activateClaude() }
            Button("Stop…") { stop(command) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(.red)
                .foregroundStyle(.red)
                .fixedSize()
                .help("Sends Ctrl+C to this command after you confirm")
                .accessibilityLabel("Stop \(CommandTextLimit.shortened(command.text))")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: PanelMetrics.rowHeight - 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(isHovered ? 0.16 : 0.08))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: activateClaude)
        .padding(.horizontal, 6)
        .frame(height: PanelMetrics.rowHeight)
        .onHover { isHovered = $0 }
    }
}

private struct RunningRowContent: View {
    let row: RunningSessionRow
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            indicator
            VStack(alignment: .leading, spacing: 2) {
                RowTitle(title: row.title, sideChat: row.sideChat, weight: .medium)
                subtitle
            }
            Spacer(minLength: 8)
            if let start = row.turnStartedAt {
                Text(TimeText.duration(now.timeIntervalSince(start)))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var indicator: some View {
        switch row.activity {
        case .working:
            Image(systemName: "circle.fill")
                .font(.system(size: 7))
                .foregroundStyle(.green)
                .frame(width: 14)
        case .waiting:
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(.orange)
                .frame(width: 14)
        case .unrecognized:
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
                .frame(width: 14)
        }
    }

    private var origin: String { sideChatOrigin(row.sideChat, folderName: row.folderName) }

    private var subtitle: some View {
        HStack(spacing: 4) {
            if !origin.isEmpty {
                Text(origin)
            }
            if let activity = row.activityText {
                if !origin.isEmpty {
                    Text("·")
                }
                Text(activity)
                    .foregroundStyle(row.isWaiting ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct FinishedRowContent: View {
    let row: FinishedTurnRow
    let now: Date

    private var origin: String { sideChatOrigin(row.sideChat, folderName: row.folderName) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if row.isUnread {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.accentColor)
                } else {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                RowTitle(title: row.title, sideChat: row.sideChat, weight: row.isUnread ? .bold : .regular)
                HStack(spacing: 4) {
                    if !origin.isEmpty {
                        Text(origin)
                    }
                    if let duration = row.duration {
                        if !origin.isEmpty {
                            Text("·")
                        }
                        Text("took \(TimeText.duration(duration))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(TimeText.relative(from: row.endedAt, now: now))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(row.isUnread ? "Unread" : "")
    }
}

/// A clickable session row. Its tooltip shows the full title of a title that does not fit, then `detail`.
/// With neither, it shows "Open in Claude".
private struct SessionRowButton<Label: View>: View {
    let action: () -> Void
    var detail: String?
    @ViewBuilder let label: () -> Label
    @State private var isHovered = false
    @State private var truncatedTitle: String?

    private var help: String {
        let lines = [truncatedTitle, detail].compactMap { $0 }
        return lines.isEmpty ? "Open in Claude" : lines.joined(separator: "\n")
    }

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: PanelMetrics.rowHeight - 4)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isHovered ? Color.primary.opacity(0.08) : .clear)
                )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .frame(height: PanelMetrics.rowHeight)
        .onHover { isHovered = $0 }
        .onPreferenceChange(TruncatedTitleKey.self) { truncatedTitle = $0 }
        .help(help)
        .accessibilityHint("Opens the session in Claude")
    }
}

private struct PanelFooter: View {
    let launchAtLogin: LaunchAtLogin
    let quit: () -> Void

    var body: some View {
        HStack {
            Toggle("Launch at Login", isOn: Binding(
                get: { launchAtLogin.isEnabled },
                set: { launchAtLogin.setEnabled($0) }
            ))
            .toggleStyle(.checkbox)
            Spacer()
            Button("Quit", action: quit)
        }
        .controlSize(.small)
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

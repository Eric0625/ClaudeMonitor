import AppKit
import Carbon.HIToolbox
import ClaudeMonitorCore

/// The confirmation alert before Claude Monitor sends Ctrl+C to a Terminal command.
@MainActor
enum TerminalStopAlert {
    /// Shows the confirmation. True when the user selects "Stop".
    static func confirm(_ command: TerminalCommand) -> Bool {
        let folder = command.folderName.isEmpty ? "" : ", in the folder \(command.folderName)"
        let alert = NSAlert()
        alert.messageText = "Stop \"\(shortened(command.text))\"?"
        alert.informativeText = "Claude Monitor sends Ctrl+C to this command in a Terminal tab of the Claude app\(folder). The command can lose work that it did not save."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Stop").hasDestructiveAction = true
        NSApp.activate()
        // A key monitor selects Cancel on Esc, because Cancel holds the Return key equivalent.
        let escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
            return nil
        }
        defer { escapeMonitor.map(NSEvent.removeMonitor) }
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static let maxCommandLength = 200

    private static func shortened(_ text: String) -> String {
        text.count > maxCommandLength ? String(text.prefix(maxCommandLength)) + "…" : text
    }
}

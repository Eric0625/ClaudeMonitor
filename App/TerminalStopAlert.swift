import AppKit
import ClaudeMonitorCore

/// The confirmation alert before Claude Monitor sends Ctrl+C to a Terminal command.
@MainActor
enum TerminalStopAlert {
    /// Shows the confirmation. True when the user selects "Stop".
    static func confirm(_ command: TerminalCommand) -> Bool {
        let folder = command.folderName.isEmpty ? "" : ", in the folder \(command.folderName)"
        let alert = NSAlert()
        alert.messageText = "Stop \"\(command.text)\"?"
        alert.informativeText = "Claude Monitor sends Ctrl+C to this command in a Terminal tab of the Claude app\(folder). The command can lose work that it did not save."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Stop").hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}

import AppKit
import Carbon.HIToolbox
import ClaudeMonitorCore

/// The confirmation alert before Claude Monitor sends Ctrl+C to a Terminal command.
@MainActor
enum TerminalStopAlert {
    /// Shows the confirmation, then gives activation back to the app that was in front before it. True when the user selects "Stop".
    static func confirm(_ command: TerminalCommand) -> Bool {
        let folder = command.folderName.isEmpty ? "" : ", in the folder \(command.folderName)"
        let alert = NSAlert()
        alert.messageText = "Stop \"\(CommandTextLimit.shortened(command.text))\"?"
        alert.informativeText = "Claude Monitor sends Ctrl+C to this command in a Terminal tab of the Claude app\(folder). The command can lose work that it did not save."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Stop").hasDestructiveAction = true
        let previousApp = NSWorkspace.shared.frontmostApplication.flatMap {
            $0.processIdentifier == NSRunningApplication.current.processIdentifier ? nil : $0
        }
        NSApp.activate()
        defer { previousApp.map(returnActivation) }
        // A key monitor selects Cancel on Esc, because Cancel holds the Return key equivalent.
        let escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == UInt16(kVK_Escape) else { return event }
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
            return nil
        }
        defer { escapeMonitor.map(NSEvent.removeMonitor) }
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Gives activation back to the app that was in front before the alert.
    private static func returnActivation(to application: NSRunningApplication) {
        NSApp.yieldActivation(to: application)
        application.activate(from: .current, options: [])
    }
}

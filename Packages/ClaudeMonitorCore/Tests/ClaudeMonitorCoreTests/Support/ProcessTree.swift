import Darwin
import Foundation
@testable import ClaudeMonitorCore

/// Ends the real child processes that a test starts.
enum ProcessTree {
    /// Kills the process and all its descendants, then waits for its exit. Stops each parent first so that no child PID is reused before its kill.
    static func end(_ process: Process) {
        if process.isRunning {
            let pid = process.processIdentifier
            kill(pid, SIGSTOP)
            killDescendants(of: pid)
            kill(pid, SIGKILL)
        }
        process.waitUntilExit()
    }

    private static func killDescendants(of pid: Int32) {
        for child in SystemProcessTable().childPIDs(of: pid) {
            kill(child, SIGSTOP)
            killDescendants(of: child)
            kill(child, SIGKILL)
        }
    }
}

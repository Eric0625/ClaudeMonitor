import Foundation
import os

extension Logger {
    /// Logger with the bundle ID as its subsystem, so that Debug and Release logs stay apart.
    init(category: String) {
        self.init(subsystem: Bundle.main.bundleIdentifier ?? "com.ericyuan.ClaudeMonitor", category: category)
    }
}

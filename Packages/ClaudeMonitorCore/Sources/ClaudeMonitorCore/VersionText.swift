import Foundation

/// The version text of the menu bar icon menu.
public enum VersionText {
    /// For example `Version 1.0.0`, or `Version 1.0.0 (Debug)` for a Debug build.
    public static func menuTitle(version: String?, isDebugBuild: Bool) -> String {
        let number = version.flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
        return isDebugBuild ? "Version \(number) (Debug)" : "Version \(number)"
    }
}

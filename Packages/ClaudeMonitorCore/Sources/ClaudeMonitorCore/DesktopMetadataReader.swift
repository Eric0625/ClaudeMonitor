import Foundation

/// Fields from the Claude app's own file for a session.
public struct DesktopSessionMetadata: Equatable, Sendable {
    /// The title that the sidebar shows. The user can rename it.
    public var title: String?
    public var isArchived: Bool
    public var lastActivityAt: Date?
    /// The last time that the user opened the session in the Claude app.
    public var lastFocusedAt: Date?
    /// The session that shows this side chat in its side pane. `nil` when the session is not a side chat.
    public var sideChatParentID: SessionID?

    public init(
        title: String?,
        isArchived: Bool,
        lastActivityAt: Date?,
        lastFocusedAt: Date?,
        sideChatParentID: SessionID? = nil
    ) {
        self.title = title
        self.isArchived = isArchived
        self.lastActivityAt = lastActivityAt
        self.lastFocusedAt = lastFocusedAt
        self.sideChatParentID = sideChatParentID
    }
}

/// Reads `<root>/<uuid>/<uuid>/<hostSessionId>.json`.
///
/// These files can be large. The reader caches the path and reads a file again only when its modification time changes.
public final class DesktopMetadataReader {
    private struct CachedFile {
        var url: URL
        var modificationDate: Date?
        var readAt: Date
        var metadata: DesktopSessionMetadata?
    }

    private let rootDirectory: URL
    private let reloadInterval: TimeInterval
    private let now: () -> Date
    private let fileManager: FileManager
    private var files: [SessionID: CachedFile] = [:]
    private var lastMissAt: [SessionID: Date] = [:]
    /// The maximum number of files that `newestFocusedSessionID()` reads.
    static let maxScannedFiles = 50

    /// - Parameter reloadInterval: The minimum time between two reads of the same file by `metadata(for:)`.
    public init(
        rootDirectory: URL,
        reloadInterval: TimeInterval,
        now: @escaping () -> Date,
        fileManager: FileManager = .default
    ) {
        self.rootDirectory = rootDirectory
        self.reloadInterval = reloadInterval
        self.now = now
        self.fileManager = fileManager
    }

    public func metadata(for id: SessionID) -> DesktopSessionMetadata? {
        metadata(for: id, reloadInterval: reloadInterval)
    }

    /// Reads a changed or new file at once and ignores the reload interval, also after a miss.
    func latestMetadata(for id: SessionID) -> DesktopSessionMetadata? {
        metadata(for: id, reloadInterval: 0)
    }

    private func metadata(for id: SessionID, reloadInterval: TimeInterval) -> DesktopSessionMetadata? {
        guard id.isDesktopSessionID else { return nil }

        if var cached = files[id] {
            guard let modificationDate = modificationDate(of: cached.url) else {
                files[id] = nil
                return locateAndRead(id, reloadInterval: reloadInterval)
            }
            if modificationDate != cached.modificationDate, isStale(cached.readAt, reloadInterval: reloadInterval) {
                cached.readAt = now()
                if let metadata = Self.read(cached.url) {
                    cached.metadata = metadata
                    cached.modificationDate = modificationDate
                }
                files[id] = cached
            }
            return cached.metadata
        }
        return locateAndRead(id, reloadInterval: reloadInterval)
    }

    /// The session with the newest `lastFocusedAt` in the files that changed last.
    func newestFocusedSessionID() -> SessionID? {
        let files = subdirectories(of: rootDirectory)
            .flatMap(subdirectories(of:))
            .flatMap(jsonFiles(in:))
            .compactMap { url in modificationDate(of: url).map { (url: url, modificationDate: $0) } }
            .sorted { $0.modificationDate > $1.modificationDate }
            .prefix(Self.maxScannedFiles)
        var newest: (id: SessionID, focusedAt: Date)?
        for file in files {
            // A file that changed before this focus cannot have a newer focus.
            if let newest, file.modificationDate < newest.focusedAt {
                break
            }
            let id = SessionID(file.url.deletingPathExtension().lastPathComponent)
            guard
                id.isDesktopSessionID,
                let metadata = Self.read(file.url)
            else {
                continue
            }
            self.files[id] = CachedFile(url: file.url, modificationDate: file.modificationDate, readAt: now(), metadata: metadata)
            if let focusedAt = metadata.lastFocusedAt, focusedAt > newest?.focusedAt ?? .distantPast {
                newest = (id, focusedAt)
            }
        }
        return newest?.id
    }

    private func jsonFiles(in url: URL) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return contents.filter { $0.pathExtension == "json" }
    }

    private func locateAndRead(_ id: SessionID, reloadInterval: TimeInterval) -> DesktopSessionMetadata? {
        if let missAt = lastMissAt[id], !isStale(missAt, reloadInterval: reloadInterval) {
            return nil
        }
        guard let url = locate(id) else {
            lastMissAt[id] = now()
            return nil
        }
        lastMissAt[id] = nil
        let metadata = Self.read(url)
        files[id] = CachedFile(url: url, modificationDate: modificationDate(of: url), readAt: now(), metadata: metadata)
        return metadata
    }

    /// A date after now is stale, because the clock moved back.
    private func isStale(_ date: Date, reloadInterval: TimeInterval) -> Bool {
        let age = now().timeIntervalSince(date)
        return age >= reloadInterval || age < 0
    }

    private func locate(_ id: SessionID) -> URL? {
        let fileName = "\(id.rawValue).json"
        for first in subdirectories(of: rootDirectory) {
            for second in subdirectories(of: first) {
                let candidate = second.appendingPathComponent(fileName)
                if fileManager.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    private func subdirectories(of url: URL) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func read(_ url: URL) -> DesktopSessionMetadata? {
        guard
            let data = try? Data(contentsOf: url),
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return nil
        }
        return DesktopSessionMetadata(
            title: object["title"] as? String,
            isArchived: object["isArchived"] as? Bool ?? false,
            lastActivityAt: epochMillisecondsDate(object["lastActivityAt"]),
            lastFocusedAt: epochMillisecondsDate(object["lastFocusedAt"]),
            sideChatParentID: sideChatParentID(object["spawnedFrom"])
        )
    }

    private static func sideChatParentID(_ value: Any?) -> SessionID? {
        guard
            let spawnedFrom = value as? [String: Any],
            spawnedFrom["btw"] as? Bool == true,
            let parentID = spawnedFrom["sessionId"] as? String
        else {
            return nil
        }
        return SessionID(parentID)
    }

    private static func epochMillisecondsDate(_ value: Any?) -> Date? {
        (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }
}

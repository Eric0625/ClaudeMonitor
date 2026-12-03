import Foundation
import Testing
@testable import ClaudeMonitorCore

struct DesktopMetadataReaderTests {
    @Test func findsNestedFileByHostSessionId() throws {
        let folder = try FixtureFolder()
        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID)
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)

        let metadata = reader.metadata(for: SessionID(Fixture.idleSessionID))

        #expect(metadata == DesktopSessionMetadata(
            title: "Card stop position fix",
            isArchived: false,
            lastActivityAt: Date(timeIntervalSince1970: 1_793_924_252.282),
            lastFocusedAt: Date(timeIntervalSince1970: 1_793_924_587.971),
            sideChatParentID: nil
        ))
    }

    @Test func readsParentOfSideChat() throws {
        let folder = try FixtureFolder()
        try folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["spawnedFrom": Fixture.sideChatSpawnedFrom(parent: Fixture.idleSessionID)]
        )
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)

        #expect(reader.metadata(for: SessionID(Fixture.busySessionID))?.sideChatParentID == SessionID(Fixture.idleSessionID))
    }

    @Test func sessionStartedFromAnotherSessionIsNotSideChat() throws {
        let folder = try FixtureFolder()
        try folder.writeDesktopMetadata(
            hostSessionId: Fixture.busySessionID,
            overrides: ["spawnedFrom": Fixture.sideSessionSpawnedFrom(parent: Fixture.idleSessionID)]
        )
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)

        let metadata = try #require(reader.metadata(for: SessionID(Fixture.busySessionID)))
        #expect(metadata.sideChatParentID == nil)
    }

    @Test func readsFileAgainWhenModificationTimeChanges() throws {
        let folder = try FixtureFolder()
        let file = try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "First"])
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)
        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID))?.title == "First")

        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "Second"])
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(10)],
            ofItemAtPath: file.path
        )

        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID))?.title == "Second")
    }

    @Test func latestMetadataIgnoresReloadInterval() throws {
        let folder = try FixtureFolder()
        let file = try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "First"])
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: Date.init)
        let id = SessionID(Fixture.idleSessionID)
        #expect(reader.metadata(for: id)?.title == "First")

        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "Second"])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: file.path)
        #expect(reader.metadata(for: id)?.title == "First")

        #expect(reader.latestMetadata(for: id)?.title == "Second")
        #expect(reader.metadata(for: id)?.title == "Second")
    }

    @Test func latestMetadataFindsFileCreatedAfterMissWithinReloadInterval() throws {
        let folder = try FixtureFolder()
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: Date.init)
        let id = SessionID(Fixture.idleSessionID)
        #expect(reader.metadata(for: id) == nil)

        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "New"])
        #expect(reader.metadata(for: id) == nil)

        #expect(reader.latestMetadata(for: id)?.title == "New")
    }

    @Test func latestMetadataReadsChangedFileAfterClockMovesBack() throws {
        let folder = try FixtureFolder()
        let file = try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "First"])
        var clock = Date()
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: { clock })
        let id = SessionID(Fixture.idleSessionID)
        #expect(reader.metadata(for: id)?.title == "First")

        clock = clock.addingTimeInterval(-3600)
        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "Second"])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: file.path)

        #expect(reader.latestMetadata(for: id)?.title == "Second")
    }

    @Test func latestMetadataFindsFileCreatedAfterMissAndClockStepBack() throws {
        let folder = try FixtureFolder()
        var clock = Date()
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: { clock })
        let id = SessionID(Fixture.idleSessionID)
        #expect(reader.metadata(for: id) == nil)

        clock = clock.addingTimeInterval(-3600)
        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "New"])

        #expect(reader.latestMetadata(for: id)?.title == "New")
    }

    @Test func findsSessionWithNewestFocusAmongAllFiles() throws {
        let folder = try FixtureFolder()
        for (id, focus, modified) in [("local_a", 100.0, 200.0), ("local_b", 150.0, 160.0), ("local_c", 50.0, 300.0)] {
            let file = try folder.writeDesktopMetadata(hostSessionId: id, overrides: ["lastFocusedAt": Fixture.epochMilliseconds(focus)])
            try FileManager.default.setAttributes([.modificationDate: Fixture.date(modified)], ofItemAtPath: file.path)
        }
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: Date.init)

        #expect(reader.newestFocusedSessionID() == SessionID("local_b"))
    }

    @Test func newestFocusScanStopsAfterMaximumNumberOfFiles() throws {
        let folder = try FixtureFolder()
        for index in 0...DesktopMetadataReader.maxScannedFiles {
            let id = index == 0 ? "local_focused" : "local_unfocused\(index)"
            let overrides: [String: Any] = ["lastFocusedAt": index == 0 ? Fixture.epochMilliseconds(100) : NSNull()]
            let file = try folder.writeDesktopMetadata(hostSessionId: id, overrides: overrides)
            try FileManager.default.setAttributes([.modificationDate: Fixture.date(200 + Double(index))], ofItemAtPath: file.path)
        }
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: Date.init)

        #expect(reader.newestFocusedSessionID() == nil)
    }

    @Test func findsNoNewestFocusWithoutFiles() throws {
        let folder = try FixtureFolder()
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 60, now: Date.init)

        #expect(reader.newestFocusedSessionID() == nil)
    }

    @Test func readsAgainAfterFailedReadWithSameModificationTime() throws {
        let folder = try FixtureFolder()
        let file = try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "First"])
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)
        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID))?.title == "First")
        let modificationDate = Date().addingTimeInterval(10)

        try Data(#"{"title":"Sec"#.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: file.path)
        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID))?.title == "First")

        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["title": "Second"])
        try FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: file.path)
        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID))?.title == "Second")
    }

    @Test func returnsNilForMissingOrUnsafeIdentifier() throws {
        let folder = try FixtureFolder()
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)

        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID)) == nil)
        #expect(reader.metadata(for: SessionID("local_../../etc")) == nil)
        #expect(reader.metadata(for: SessionID("pid-26719")) == nil)
    }

    @Test func findsFileCreatedAfterFirstMiss() throws {
        let folder = try FixtureFolder()
        let reader = DesktopMetadataReader(rootDirectory: folder.desktopSessionsDirectory, reloadInterval: 0, now: Date.init)
        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID)) == nil)

        try folder.writeDesktopMetadata(hostSessionId: Fixture.idleSessionID, overrides: ["isArchived": true])

        #expect(reader.metadata(for: SessionID(Fixture.idleSessionID))?.isArchived == true)
    }
}

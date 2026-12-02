import XCTest
@testable import Recorder

/// Library and Recently Deleted file operations, in a temporary directory.
final class RecordingStoreTests: XCTestCase {
    private var root: URL!
    private var libraryDir: URL!
    private var library: LibraryFiles!
    private var trash: RecentlyDeletedFiles!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "RecordingStoreTests-\(UUID().uuidString)")
        libraryDir = root.appending(path: "Documents")
        try FileManager.default.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        library = LibraryFiles(directory: libraryDir)
        trash = RecentlyDeletedFiles(directory: root.appending(path: "Recently Deleted"))
    }

    override func tearDownWithError() throws {
        if let root {
            try FileManager.default.removeItem(at: root)
        }
    }

    @discardableResult
    private func write(_ name: String, contents: String? = nil, in directory: URL? = nil) throws -> URL {
        let url = (directory ?? libraryDir).appending(path: name)
        try Data((contents ?? name).utf8).write(to: url)
        return url
    }

    private func contents(of url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func libraryNames() throws -> [String] {
        try library.names().sorted()
    }

    private func file(_ name: String) throws -> LibraryFile {
        try XCTUnwrap(try library.enumerate().first { $0.filename == name })
    }

    // MARK: - Enumeration

    func testEnumerationListsOnlyRegularAudioFiles() throws {
        try write("2026-12-01 09-26-00.m4a")
        try write("Voice 001.WAV")
        try write("take.mp3")
        try write("loop.aif")
        try write("loop2.aiff")
        try write("raw.caf")
        try write("notes.txt")
        try write(".hidden.m4a")
        try write("2026-12-01 09-30-00.recording.m4a")
        try FileManager.default.createDirectory(at: libraryDir.appending(path: "Folder.m4a"), withIntermediateDirectories: true)

        let names = try library.enumerate().map(\.filename).sorted()
        XCTAssertEqual(names, ["2026-12-01 09-26-00.m4a", "Voice 001.WAV", "loop.aif", "loop2.aiff", "raw.caf", "take.mp3"])
    }

    func testUnreadableAudioIsStillListed() throws {
        try write("2026-12-01 09-26-00.m4a", contents: "not audio")
        XCTAssertEqual(try library.enumerate().count, 1)
    }

    // MARK: - Rename

    func testRenameMovesTheFileAndKeepsItsContents() throws {
        try write("2026-12-01 09-26-00.m4a", contents: "audio")
        let url = try library.rename(try file("2026-12-01 09-26-00.m4a"), title: "Honeycombs")
        XCTAssertEqual(url.lastPathComponent, "2026-12-01 09-26-00 - Honeycombs.m4a")
        XCTAssertEqual(try libraryNames(), ["2026-12-01 09-26-00 - Honeycombs.m4a"])
        XCTAssertEqual(try contents(of: url), "audio")
    }

    func testRenameNeverOverwritesAnExistingFile() throws {
        try write("2026-12-01 09-26-00.m4a", contents: "first")
        try write("2026-12-01 09-26-00 - Idea.m4a", contents: "second")
        let url = try library.rename(try file("2026-12-01 09-26-00 - Idea.m4a"), title: "")
        XCTAssertEqual(url.lastPathComponent, "2026-12-01 09-26-00 (2).m4a")
        XCTAssertEqual(try contents(of: libraryDir.appending(path: "2026-12-01 09-26-00.m4a")), "first")
        XCTAssertEqual(try contents(of: url), "second")
        XCTAssertEqual(try libraryNames(), ["2026-12-01 09-26-00 (2).m4a", "2026-12-01 09-26-00.m4a"])
    }

    func testRenameToTheSameTitleIsANoOp() throws {
        try write("2026-12-01 09-26-00 - Idea.m4a")
        let url = try library.rename(try file("2026-12-01 09-26-00 - Idea.m4a"), title: "Idea")
        XCTAssertEqual(url.lastPathComponent, "2026-12-01 09-26-00 - Idea.m4a")
        XCTAssertEqual(try libraryNames(), ["2026-12-01 09-26-00 - Idea.m4a"])
    }

    func testCaseOnlyRename() throws {
        try write("2026-12-01 09-26-00 - idea.m4a", contents: "audio")
        let url = try library.rename(try file("2026-12-01 09-26-00 - idea.m4a"), title: "Idea")
        XCTAssertEqual(url.lastPathComponent, "2026-12-01 09-26-00 - Idea.m4a")
        XCTAssertEqual(try libraryNames(), ["2026-12-01 09-26-00 - Idea.m4a"])
        XCTAssertEqual(try contents(of: url), "audio")
    }

    func testRenameNonCanonicalFileUsesItsFallbackDateAndExtension() throws {
        try write("Voice 001.wav", contents: "audio")
        var original = try file("Voice 001.wav")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        original.creationDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 6, day: 20,
                                                                                 hour: 17, minute: 14, second: 5)))
        let url = try library.rename(original, title: "Riff")
        XCTAssertEqual(url.lastPathComponent, "2025-06-20 17-14-05 - Riff.wav")
        XCTAssertEqual(try contents(of: url), "audio")
    }

    // MARK: - Recently Deleted

    func testDeleteMovesIntoRecentlyDeletedAndKeepsTheName() throws {
        let url = try write("2026-12-01 09-26-00 - Idea.m4a", contents: "audio")
        let moved = try trash.add(url)
        XCTAssertEqual(try libraryNames(), [])
        XCTAssertEqual(moved.lastPathComponent, "2026-12-01 09-26-00 - Idea.m4a")
        let items = try trash.list()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.file.filename, "2026-12-01 09-26-00 - Idea.m4a")
        XCTAssertEqual(try contents(of: moved), "audio")
    }

    func testTwoDeletedFilesWithTheSameNameBothSurvive() throws {
        let first = try write("Voice 001.m4a", contents: "one")
        try trash.add(first)
        let second = try write("Voice 001.m4a", contents: "two")
        try trash.add(second)
        let items = try trash.list()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(try items.map { try contents(of: $0.file.url) }), ["one", "two"])
    }

    func testRestoreUsesTheOriginalNameWhenFree() throws {
        let url = try write("2026-12-01 09-26-00 (2) - Idea.m4a", contents: "audio")
        try trash.add(url)
        let item = try XCTUnwrap(try trash.list().first)
        let restored = try trash.restore(item, to: library)
        XCTAssertEqual(restored.lastPathComponent, "2026-12-01 09-26-00 (2) - Idea.m4a")
        XCTAssertEqual(try trash.list().count, 0)
        XCTAssertEqual(try contents(of: restored), "audio")
        // The item folder is tidied away once empty.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: trash.directory.path(percentEncoded: false))
        XCTAssertEqual(leftovers, [])
    }

    func testRestoreNeverOverwritesALibraryFile() throws {
        let url = try write("2026-12-01 09-26-00.m4a", contents: "deleted")
        try trash.add(url)
        try write("2026-12-01 09-26-00.m4a", contents: "new")
        let item = try XCTUnwrap(try trash.list().first)
        let restored = try trash.restore(item, to: library)
        XCTAssertEqual(restored.lastPathComponent, "2026-12-01 09-26-00 (2).m4a")
        XCTAssertEqual(try contents(of: libraryDir.appending(path: "2026-12-01 09-26-00.m4a")), "new")
        XCTAssertEqual(try contents(of: restored), "deleted")
    }

    func testDeletePermanentlyRemovesOnlyTheSelectedItem() throws {
        try trash.add(try write("a.m4a"))
        try trash.add(try write("b.m4a"))
        try write("keep.m4a")
        let items = try trash.list()
        let target = try XCTUnwrap(items.first { $0.file.filename == "a.m4a" })
        try trash.deletePermanently(target)
        XCTAssertEqual(try trash.list().map(\.file.filename), ["b.m4a"])
        XCTAssertEqual(try libraryNames(), ["keep.m4a"])
    }

    func testDeletePermanentlyRefusesFilesOutsideRecentlyDeleted() throws {
        let url = try write("keep.m4a")
        let outside = DeletedRecording(id: "x", file: try file("keep.m4a"), folderURL: libraryDir, deletedDate: nil)
        XCTAssertThrowsError(try trash.deletePermanently(outside))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    // MARK: - Store snapshot

    @MainActor
    func testRefreshKeepsIdentityAndRenameFollowsTheFile() async throws {
        try write("2026-12-01 09-26-00.m4a")
        let store = RecordingStore(files: library, trash: trash)
        await store.refresh()
        let before = try XCTUnwrap(store.recordings.first)

        var renamedID: UUID?
        store.didRenameRecording = { renamedID = $0.id }
        let renamed = try await store.rename(before, to: "Idea")
        XCTAssertEqual(renamed.id, before.id)
        XCTAssertEqual(renamedID, before.id)
        XCTAssertEqual(renamed.filename, "2026-12-01 09-26-00 - Idea.m4a")

        await store.refresh()
        XCTAssertEqual(store.recordings.map(\.id), [before.id])
    }

    @MainActor
    func testTagsFollowRenameDeleteRestoreAndRelaunch() async throws {
        let suite = "RecordingTagsTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        try write("2026-12-01 09-26-00.m4a")
        let store = RecordingStore(files: library, trash: trash, tagDefaults: defaults)
        await store.refresh()
        let before = try XCTUnwrap(store.recordings.first)
        XCTAssertEqual(store.tag(for: before).name, "Demo")
        try store.nameTag(1, "Band")
        store.assignTag(1, to: before)
        let renamed = try await store.rename(before, to: "Rehearsal")
        XCTAssertEqual(store.tag(for: renamed).name, "Band")

        try await store.moveToRecentlyDeleted(renamed)
        let deleted = try XCTUnwrap(store.deleted.first)
        // Take the original filename: restore must move the tag to its new collision-safe name.
        try write(renamed.filename)
        let restoreFailure = await store.restore([deleted.id])
        XCTAssertNil(restoreFailure)

        let reopened = RecordingStore(files: library, trash: trash, tagDefaults: defaults)
        await reopened.refresh()
        XCTAssertEqual(reopened.recordings.count, 2)
        XCTAssertEqual(Set(reopened.recordings.map { reopened.tag(for: $0).name }), ["Demo", "Band"])
        let originalName = try XCTUnwrap(reopened.recordings.first { $0.filename == renamed.filename })
        XCTAssertEqual(reopened.tag(for: originalName).name, "Demo")
    }

    @MainActor
    func testMoveToRecentlyDeletedReleasesThePlayerFirst() async throws {
        try write("2026-12-01 09-26-00.m4a")
        let store = RecordingStore(files: library, trash: trash)
        await store.refresh()
        let recording = try XCTUnwrap(store.recordings.first)
        var released: UUID?
        store.willRemoveRecording = { id in
            // The file must still be in the library when the player is told to let go of it.
            XCTAssertTrue(FileManager.default.fileExists(atPath: recording.url.path(percentEncoded: false)))
            released = id
        }
        try await store.moveToRecentlyDeleted(recording)
        XCTAssertEqual(released, recording.id)
        XCTAssertTrue(store.recordings.isEmpty)
        XCTAssertEqual(store.deleted.count, 1)
    }
}

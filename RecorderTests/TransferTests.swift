import XCTest
@testable import Recorder

/// Coordinated file operations and the transfer to an external folder (SPEC §5, §6 step 4), in a
/// temporary directory standing in for the picked folder.
final class TransferTests: XCTestCase {
    private var root: URL!
    private var documents: URL!
    private var external: URL!
    private var store: RecoveryStore!
    private let name = "2026-12-01 09-26-00.m4a"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "TransferTests-\(UUID().uuidString)")
        documents = root.appending(path: "Documents")
        external = root.appending(path: "External")
        store = RecoveryStore(libraryDirectory: documents, recoveryDirectory: root.appending(path: "Recovery"))
        try store.prepareDirectories()
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try FileManager.default.removeItem(at: root)
        }
    }

    private func startDate() throws -> Date {
        try XCTUnwrap(RecordingFilename.parse(name)?.date)
    }

    @discardableResult
    private func write(_ contents: String, to url: URL) throws -> URL {
        try Data(contents.utf8).write(to: url)
        return url
    }

    private func read(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    /// A take already moved into Documents and waiting to transfer.
    private func pendingTake(contents: String = "take audio") throws -> URL {
        let local = try write(contents, to: documents.appending(path: name))
        try store.register(PendingRecording(workingFileName: "2026-12-01 09-26-00.recording.m4a",
                                            startDate: try startDate(), destination: .external,
                                            libraryFileName: name))
        return local
    }

    /// Every entry in the external folder, hidden ones included.
    private func externalNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: external.path(percentEncoded: false)).sorted()
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: - Coordinated operations

    func testCoordinatedMoveAndCopyNeverOverwrite() throws {
        let a = try write("a", to: root.appending(path: "a.m4a"))
        let b = try write("b", to: root.appending(path: "b.m4a"))
        XCTAssertThrowsError(try FileCoordination.move(a, to: b))
        XCTAssertThrowsError(try FileCoordination.copy(a, to: b))
        XCTAssertEqual(try read(a), "a")
        XCTAssertEqual(try read(b), "b")

        let c = root.appending(path: "c.m4a")
        try FileCoordination.copy(a, to: c)
        XCTAssertEqual(try read(c), "a")
        let d = root.appending(path: "d.m4a")
        try FileCoordination.move(c, to: d)
        XCTAssertFalse(exists(c))
        XCTAssertEqual(try read(d), "a")
    }

    func testSameContentsComparesBytes() throws {
        let a = try write("same", to: root.appending(path: "a"))
        let b = try write("same", to: root.appending(path: "b"))
        let c = try write("diff", to: root.appending(path: "c"))
        XCTAssertTrue(try FileCoordination.sameContents(a, b))
        XCTAssertFalse(try FileCoordination.sameContents(a, c))
    }

    // MARK: - Transfer

    func testTransferMovesAVerifiedCopyThenRemovesTheLocalOne() throws {
        let local = try pendingTake()

        let report = store.transferPending(to: external)

        XCTAssertEqual(report.moved.map(\.destination.lastPathComponent), [name])
        XCTAssertTrue(report.failures.isEmpty)
        XCTAssertEqual(try externalNames(), [name])
        XCTAssertEqual(try read(external.appending(path: name)), "take audio")
        XCTAssertFalse(exists(local))
        XCTAssertEqual(try store.pendingItems(), [])
    }

    func testTransferNeverOverwritesADifferentFileWithTheSameName() throws {
        try write("someone else's", to: external.appending(path: name))
        try pendingTake()

        let report = store.transferPending(to: external)

        XCTAssertEqual(report.moved.map(\.destination.lastPathComponent), ["2026-12-01 09-26-00 (2).m4a"])
        XCTAssertEqual(try read(external.appending(path: name)), "someone else's")
        XCTAssertEqual(try read(external.appending(path: "2026-12-01 09-26-00 (2).m4a")), "take audio")
    }

    /// The copy and rename finished, but the app died before deleting the local copy.
    func testRetryAfterAnAmbiguousTransferDoesNotDuplicate() throws {
        try write("take audio", to: external.appending(path: name))
        let local = try pendingTake()

        let report = store.transferPending(to: external)

        XCTAssertEqual(report.moved.map(\.destination.lastPathComponent), [name])
        XCTAssertEqual(try externalNames(), [name])
        XCTAssertFalse(exists(local))
        XCTAssertEqual(try store.pendingItems(), [])
    }

    /// As above, but the earlier attempt had to take a ` (2)` name.
    func testRetryFindsAnEarlierCopyUnderASuffix() throws {
        try write("someone else's", to: external.appending(path: name))
        try write("take audio", to: external.appending(path: "2026-12-01 09-26-00 (2).m4a"))
        try pendingTake()

        let report = store.transferPending(to: external)

        XCTAssertEqual(report.moved.map(\.destination.lastPathComponent), ["2026-12-01 09-26-00 (2).m4a"])
        XCTAssertEqual(try externalNames(), [name, "2026-12-01 09-26-00 (2).m4a"])
    }

    /// The app died mid-copy, leaving a partial staging file.
    func testRetryReplacesAStaleStagingFile() throws {
        try write("take au", to: external.appending(path: ".\(name).transfer"))
        try pendingTake()

        let report = store.transferPending(to: external)

        XCTAssertEqual(report.moved.count, 1)
        XCTAssertEqual(try externalNames(), [name])
        XCTAssertEqual(try read(external.appending(path: name)), "take audio")
    }

    func testRepeatedRetriesAfterSuccessDoNothing() throws {
        try pendingTake()
        _ = store.transferPending(to: external)
        let second = store.transferPending(to: external)
        XCTAssertTrue(second.moved.isEmpty)
        XCTAssertEqual(try externalNames(), [name])
    }

    func testFailedTransferKeepsTheLocalCopyAndTheEntry() throws {
        let local = try pendingTake()
        // A regular file where the folder should be: listing and copying both fail.
        let notAFolder = try write("x", to: root.appending(path: "NotAFolder"))

        let report = store.transferPending(to: notAFolder)

        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(try read(local), "take audio")
        XCTAssertEqual(try store.pendingTransferNames(), [name])
    }

    func testEntryWhoseLocalFileWasDeletedIsDropped() throws {
        let local = try pendingTake()
        try FileManager.default.removeItem(at: local)

        let report = store.transferPending(to: external)

        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(try externalNames(), [])
        XCTAssertEqual(try store.pendingItems(), [])
    }

    /// Picking the app's own Documents folder must never delete "the local copy", which is the only one.
    func testTransferIntoTheLibraryItselfKeepsTheFile() throws {
        let local = try pendingTake()

        let report = store.transferPending(to: documents)

        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(try read(local), "take audio")
        XCTAssertEqual(try store.pendingTransferNames(), [])
    }

    // MARK: - Library listing and identity

    @MainActor
    func testStoreListsWaitingTakesAndKeepsIdentityAcrossTheTransfer() async throws {
        let local = try pendingTake()
        let library = RecordingStore(files: LibraryFiles(directory: documents),
                                     trash: RecentlyDeletedFiles(directory: root.appending(path: "Trash")),
                                     recovery: store)

        // Folder unavailable: the take is listed from Documents/ itself, marked in place.
        library.setLocation(externalFolder: nil, tracksTransfers: true)
        await library.refresh()
        XCTAssertEqual(library.recordings.map(\.availability), [.pendingTransfer])

        // Folder available: the folder's files, plus the waiting take from Documents/.
        try write("other", to: external.appending(path: "2026-11-30 08-00-00.m4a"))
        library.setLocation(externalFolder: external, tracksTransfers: true)
        await library.refresh()
        XCTAssertEqual(library.recordings.count, 2)
        let waiting = try XCTUnwrap(library.recordings.first { $0.availability == .pendingTransfer })
        XCTAssertEqual(waiting.url.lastPathComponent, local.lastPathComponent)

        var followed: Recording?
        library.didRenameRecording = { followed = $0 }
        await library.retryTransfers()

        XCTAssertEqual(followed?.id, waiting.id)
        XCTAssertTrue(RecoveryStore.isSamePath(try XCTUnwrap(followed?.url), external.appending(path: name)))
        XCTAssertEqual(library.recordings.count, 2)
        XCTAssertTrue(library.recordings.allSatisfy { $0.availability == .local })
        XCTAssertTrue(library.recordings.contains { $0.id == waiting.id })
    }

    func testPlaceholderNamesCountAsTaken() throws {
        try write("stub", to: external.appending(path: ".\(name).icloud"))
        let files = LibraryFiles(directory: external)
        XCTAssertTrue(try files.names().contains(name))
        let listed = try files.enumerate()
        XCTAssertEqual(listed.map(\.filename), [name])
        XCTAssertEqual(listed.first?.availability, .inCloud)

        // A transfer must not pick the name of a file that's only in the cloud.
        try pendingTake()
        let report = store.transferPending(to: external)
        XCTAssertEqual(report.moved.map(\.destination.lastPathComponent), ["2026-12-01 09-26-00 (2).m4a"])
    }
}

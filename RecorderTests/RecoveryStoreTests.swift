import AVFoundation
import XCTest
@testable import Recorder

final class RecoveryStoreTests: XCTestCase {
    private var root: URL!
    private var library: URL!
    private var recoveryDir: URL!
    private var store: RecoveryStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "RecoveryStoreTests-\(UUID().uuidString)")
        library = root.appending(path: "Documents")
        recoveryDir = root.appending(path: "Recovery")
        store = RecoveryStore(libraryDirectory: library, recoveryDirectory: recoveryDir)
        try store.prepareDirectories()
    }

    override func tearDownWithError() throws {
        if let root {
            try FileManager.default.removeItem(at: root)
        }
    }

    private func startDate() throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.autoupdatingCurrent
        return try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9, minute: 26, second: 0)))
    }

    private func libraryNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: library.path(percentEncoded: false)).sorted()
    }

    /// Writes one second of a quiet tone as a real AAC file.
    private func writeAudio(to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 1,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(buffer.frameLength) {
            channels[0][i] = Float(sin(Double(i) * 2 * .pi * 440 / 44_100) * 0.1)
        }
        try file.write(from: buffer)
        // `file` is released at the end of this scope, which closes and finalises it.
    }

    func testMoveToLibraryNeverOverwrites() throws {
        let date = try startDate()
        let existing = library.appending(path: "2026-12-01 09-26-00.m4a")
        try Data("existing".utf8).write(to: existing)
        let working = recoveryDir.appending(path: "2026-12-01 09-26-00.recording.m4a")
        try Data("new".utf8).write(to: working)

        let destination = try store.moveToLibrary(workingURL: working, startDate: date)

        XCTAssertEqual(destination.lastPathComponent, "2026-12-01 09-26-00 (2).m4a")
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: destination), Data("new".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: working.path(percentEncoded: false)))
    }

    func testManifestRoundTrip() throws {
        let date = try startDate()
        let a = PendingRecording(workingFileName: "a.recording.m4a", startDate: date, destination: .local)
        let b = PendingRecording(workingFileName: "b.recording.m4a", startDate: date.addingTimeInterval(5), destination: .local)
        try store.register(a)
        try store.register(b)
        try store.unregister(workingFileName: "a.recording.m4a")
        XCTAssertEqual(try store.pendingItems(), [b])
    }

    func testBeginWorkingFileRegistersAndAvoidsCollisions() throws {
        let date = try startDate()
        let first = try store.beginWorkingFile(startDate: date)
        let second = try store.beginWorkingFile(startDate: date)
        XCTAssertEqual(first.lastPathComponent, "2026-12-01 09-26-00.recording.m4a")
        XCTAssertEqual(second.lastPathComponent, "2026-12-01 09-26-00 (2).recording.m4a")
        XCTAssertEqual(try store.pendingItems().map(\.workingFileName),
                       [first.lastPathComponent, second.lastPathComponent])
    }

    func testUnreadableWorkingFileIsKept() throws {
        let date = try startDate()
        let working = try store.beginWorkingFile(startDate: date)
        try Data(repeating: 0xAB, count: 4096).write(to: working)

        let report = store.recoverOnLaunch()

        XCTAssertEqual(report.kept, [working.lastPathComponent])
        XCTAssertTrue(report.recovered.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: working.path(percentEncoded: false)))
        XCTAssertEqual(try libraryNames(), [])
        XCTAssertEqual(try store.pendingItems().count, 1)
    }

    func testReadableWorkingFileIsRecoveredUnderItsStartDate() throws {
        let date = try startDate()
        let working = try store.beginWorkingFile(startDate: date)
        try writeAudio(to: working)
        XCTAssertTrue(RecoveryStore.isPlayableAudio(at: working))

        let report = store.recoverOnLaunch()

        XCTAssertEqual(report.recovered, ["2026-12-01 09-26-00.m4a"])
        XCTAssertEqual(try libraryNames(), ["2026-12-01 09-26-00.m4a"])
        XCTAssertEqual(try store.pendingItems(), [])
    }

    func testLaunchRecoveryDropsEntriesWithoutFiles() throws {
        let date = try startDate()
        try store.register(PendingRecording(workingFileName: "gone.recording.m4a", startDate: date, destination: .local))
        _ = store.recoverOnLaunch()
        XCTAssertEqual(try store.pendingItems(), [])
    }

    // MARK: - External destination (SPEC §6)

    func testExternalTakeBecomesAPendingTransferOnLaunch() throws {
        let date = try startDate()
        let working = try store.beginWorkingFile(startDate: date, destination: .external)
        try writeAudio(to: working)

        let report = store.recoverOnLaunch()

        XCTAssertEqual(report.recovered, ["2026-12-01 09-26-00.m4a"])
        XCTAssertEqual(try libraryNames(), ["2026-12-01 09-26-00.m4a"])
        XCTAssertEqual(try store.pendingTransferNames(), ["2026-12-01 09-26-00.m4a"])
    }

    func testLaunchKeepsAPendingTransferOnlyWhileItsLocalFileExists() throws {
        let date = try startDate()
        let local = library.appending(path: "2026-12-01 09-26-00.m4a")
        try Data("audio".utf8).write(to: local)
        try store.register(PendingRecording(workingFileName: "2026-12-01 09-26-00.recording.m4a", startDate: date,
                                            destination: .external, libraryFileName: local.lastPathComponent))

        _ = store.recoverOnLaunch()
        XCTAssertEqual(try store.pendingTransferNames(), [local.lastPathComponent])

        try FileManager.default.removeItem(at: local)
        _ = store.recoverOnLaunch()
        XCTAssertEqual(try store.pendingItems(), [])
    }

    func testClearPendingTransfersKeepsFilesAndUnfinishedTakes() throws {
        let date = try startDate()
        let local = library.appending(path: "2026-12-01 09-26-00.m4a")
        try Data("audio".utf8).write(to: local)
        try store.register(PendingRecording(workingFileName: "a.recording.m4a", startDate: date,
                                            destination: .external, libraryFileName: local.lastPathComponent))
        let unfinished = PendingRecording(workingFileName: "b.recording.m4a", startDate: date, destination: .external)
        try store.register(unfinished)

        try store.clearPendingTransfers()

        XCTAssertEqual(try store.pendingItems(), [unfinished])
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path(percentEncoded: false)))
    }

    func testManifestFromAnEarlierVersionStillDecodes() throws {
        let json = #"[{"workingFileName":"a.recording.m4a","startDate":0,"destination":"local"}]"#
        try Data(json.utf8).write(to: recoveryDir.appending(path: "pending.json"))
        XCTAssertEqual(try store.pendingItems(),
                       [PendingRecording(workingFileName: "a.recording.m4a",
                                         startDate: Date(timeIntervalSinceReferenceDate: 0), destination: .local)])
    }

    func testDiscardFailedStartRemovesFileAndEntry() throws {
        let date = try startDate()
        let working = try store.beginWorkingFile(startDate: date)
        try Data().write(to: working)
        store.discardFailedStart(workingURL: working)
        XCTAssertFalse(FileManager.default.fileExists(atPath: working.path(percentEncoded: false)))
        XCTAssertEqual(try store.pendingItems(), [])
    }
}

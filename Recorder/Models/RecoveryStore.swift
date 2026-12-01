import AVFoundation
import os

/// One in-progress or unfinished recording. Operational state only, not a library index.
struct PendingRecording: Codable, Equatable, Sendable {
    enum Destination: String, Codable, Sendable {
        case local
    }

    var workingFileName: String
    var startDate: Date
    var destination: Destination
}

enum FinishOutcome: Equatable, Sendable {
    /// The file is in the library under this URL and opened as audio.
    case saved(URL)
    /// The working file isn't readable audio (for example, killed mid-capture). Its bytes are kept.
    case keptForRecovery
    /// The move into the library failed. The working file is kept.
    case moveFailed(String)
}

struct LaunchRecoveryReport: Sendable {
    var recovered: [String] = []
    var kept: [String] = []
    var errors: [String] = []
}

enum RecoveryError: LocalizedError {
    case lowStorage(available: Int64)
    case noFreeName

    var errorDescription: String? {
        switch self {
        case .lowStorage(let available):
            let formatted = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
            return "Not enough free space to record (\(formatted) available). Free up some storage and try again."
        case .noFreeName:
            return "Couldn't find a free filename in the library."
        }
    }
}

/// Owns the Recovery directory and the move of finished recordings into the library (SPEC §6).
///
/// Recordings are always captured into `Recovery/` first and listed in `pending.json`, so a crash or
/// kill leaves a working file plus its start date that the next launch can recover. Nothing here
/// overwrites or deletes audio, except `discardFailedStart`, which only removes a file whose
/// `record()` never succeeded.
///
/// Thread-safety: the directory URLs are immutable and every manifest read-modify-write is serialised by
/// `lock`, so methods may be called from any thread. Call them off the main thread.
final class RecoveryStore: @unchecked Sendable {
    let libraryDirectory: URL
    let recoveryDirectory: URL

    private let lock = NSLock()
    private let fileManager = FileManager.default
    private static let log = Logger(subsystem: "com.lukehaney.recorder", category: "recovery")

    private var manifestURL: URL {
        recoveryDirectory.appending(path: "pending.json", directoryHint: .notDirectory)
    }

    init(libraryDirectory: URL, recoveryDirectory: URL) {
        self.libraryDirectory = libraryDirectory
        self.recoveryDirectory = recoveryDirectory
    }

    static func standard() -> RecoveryStore {
        RecoveryStore(libraryDirectory: StorageLocation.libraryDirectory,
                      recoveryDirectory: StorageLocation.recoveryDirectory)
    }

    func prepareDirectories() throws {
        try fileManager.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
    }

    func checkFreeSpace(minimumBytes: Int64) throws {
        try prepareDirectories()
        let values = try libraryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let available = values.volumeAvailableCapacityForImportantUsage, available < minimumBytes {
            throw RecoveryError.lowStorage(available: available)
        }
    }

    // MARK: - Starting a take

    /// Picks a unique working file name for `startDate` and records it in the manifest before any audio
    /// is written, so recovery knows the start date even if the app dies immediately.
    func beginWorkingFile(startDate: Date) throws -> URL {
        try prepareDirectories()
        return try lock.withLock {
            var items = try loadManifestLocked()
            let onDisk = try fileManager.contentsOfDirectory(atPath: recoveryDirectory.path(percentEncoded: false))
            let name = RecordingFilename.uniqueName(date: startDate,
                                                    fileExtension: RecordingFilename.workingExtension,
                                                    existingNames: onDisk + items.map(\.workingFileName))
            items.append(PendingRecording(workingFileName: name, startDate: startDate, destination: .local))
            try saveManifestLocked(items)
            return recoveryDirectory.appending(path: name, directoryHint: .notDirectory)
        }
    }

    /// Removes the working file of a take whose `record()` never succeeded, so no audio was captured.
    func discardFailedStart(workingURL: URL) {
        let path = workingURL.path(percentEncoded: false)
        if fileManager.fileExists(atPath: path) {
            do {
                try fileManager.removeItem(at: workingURL)
            } catch {
                Self.log.error("Couldn't remove failed-start file \(workingURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        do {
            try unregister(workingFileName: workingURL.lastPathComponent)
        } catch {
            Self.log.error("Couldn't update manifest after failed start: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Manifest

    func pendingItems() throws -> [PendingRecording] {
        try lock.withLock { try loadManifestLocked() }
    }

    func register(_ item: PendingRecording) throws {
        try prepareDirectories()
        try lock.withLock {
            var items = try loadManifestLocked()
            items.removeAll { $0.workingFileName == item.workingFileName }
            items.append(item)
            try saveManifestLocked(items)
        }
    }

    func unregister(workingFileName: String) throws {
        try lock.withLock {
            var items = try loadManifestLocked()
            let before = items.count
            items.removeAll { $0.workingFileName == workingFileName }
            if items.count != before {
                try saveManifestLocked(items)
            }
        }
    }

    private func loadManifestLocked() throws -> [PendingRecording] {
        let path = manifestURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: path) else { return [] }
        let data = try Data(contentsOf: manifestURL)
        do {
            return try JSONDecoder().decode([PendingRecording].self, from: data)
        } catch {
            // Don't overwrite an unreadable manifest: set it aside and start fresh. Working files still
            // carry their start date in their names, so recovery keeps working.
            let aside = recoveryDirectory.appending(
                path: "pending-unreadable-\(Int(Date().timeIntervalSince1970)).json",
                directoryHint: .notDirectory)
            try fileManager.moveItem(at: manifestURL, to: aside)
            Self.log.error("Manifest unreadable, moved aside to \(aside.lastPathComponent, privacy: .public)")
            return []
        }
    }

    private func saveManifestLocked(_ items: [PendingRecording]) throws {
        let data = try JSONEncoder().encode(items)
        try data.write(to: manifestURL, options: .atomic)
    }

    // MARK: - Moving into the library

    /// Moves a working file into the library under its canonical date name, choosing ` (2)`, ` (3)`… on
    /// collision. `moveItem` refuses to replace an existing item, so this never overwrites.
    func moveToLibrary(workingURL: URL, startDate: Date) throws -> URL {
        try prepareDirectories()
        var taken = try fileManager.contentsOfDirectory(atPath: libraryDirectory.path(percentEncoded: false))
        for _ in 0..<1000 {
            let name = RecordingFilename.uniqueName(date: startDate, existingNames: taken)
            let destination = libraryDirectory.appending(path: name, directoryHint: .notDirectory)
            do {
                try fileManager.moveItem(at: workingURL, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // Another file appeared with this name since we listed the directory; try the next suffix.
                taken.append(name)
            }
        }
        throw RecoveryError.noFreeName
    }

    /// Finishes a take: if the working file opens as audio, moves it into the library and clears its
    /// manifest entry. Otherwise the file stays in Recovery.
    func finishTake(workingURL: URL, startDate: Date) -> FinishOutcome {
        guard Self.isPlayableAudio(at: workingURL) else {
            return .keptForRecovery
        }
        let destination: URL
        do {
            destination = try moveToLibrary(workingURL: workingURL, startDate: startDate)
        } catch {
            Self.log.error("Move into library failed: \(error.localizedDescription, privacy: .public)")
            return .moveFailed(error.localizedDescription)
        }
        do {
            try unregister(workingFileName: workingURL.lastPathComponent)
        } catch {
            // Harmless: the next launch drops manifest entries whose working file is gone.
            Self.log.error("Couldn't clear manifest entry: \(error.localizedDescription, privacy: .public)")
        }
        return .saved(destination)
    }

    static func isPlayableAudio(at url: URL) -> Bool {
        do {
            let file = try AVAudioFile(forReading: url)
            return file.length > 0
        } catch {
            log.info("Not readable as audio: \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: - Launch recovery

    /// Moves readable working files left by an earlier run into the library under their original date
    /// prefix. Unreadable ones are kept untouched. Call once at launch, before any new take starts.
    func recoverOnLaunch() -> LaunchRecoveryReport {
        var report = LaunchRecoveryReport()
        let manifest: [PendingRecording]
        let files: [URL]
        do {
            try prepareDirectories()
            manifest = try pendingItems()
            files = try fileManager.contentsOfDirectory(at: recoveryDirectory,
                                                        includingPropertiesForKeys: [.creationDateKey])
                .filter { RecordingFilename.isWorkingName($0.lastPathComponent) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            report.errors.append(error.localizedDescription)
            return report
        }

        let datesByName = Dictionary(manifest.map { ($0.workingFileName, $0.startDate) },
                                     uniquingKeysWith: { first, _ in first })

        for url in files {
            let name = url.lastPathComponent
            let startDate = datesByName[name]
                ?? RecordingFilename.parseWorkingName(name)?.date
                ?? creationDate(of: url)
                ?? Date()
            switch finishTake(workingURL: url, startDate: startDate) {
            case .saved(let destination):
                report.recovered.append(destination.lastPathComponent)
            case .keptForRecovery:
                report.kept.append(name)
            case .moveFailed(let reason):
                report.kept.append(name)
                report.errors.append(reason)
            }
        }

        // Drop entries whose working file is gone (moved before a crash cleared the entry).
        do {
            try lock.withLock {
                let items = try loadManifestLocked()
                let remaining = items.filter {
                    fileManager.fileExists(atPath: recoveryDirectory
                        .appending(path: $0.workingFileName, directoryHint: .notDirectory)
                        .path(percentEncoded: false))
                }
                if remaining.count != items.count {
                    try saveManifestLocked(remaining)
                }
            }
        } catch {
            report.errors.append(error.localizedDescription)
        }
        return report
    }

    private func creationDate(of url: URL) -> Date? {
        do {
            return try url.resourceValues(forKeys: [.creationDateKey]).creationDate
        } catch {
            Self.log.error("No creation date for \(url.lastPathComponent, privacy: .public)")
            return nil
        }
    }
}

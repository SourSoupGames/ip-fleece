import AVFoundation
import os

/// One in-progress or unfinished recording. Operational state only, not a library index.
///
/// Lifecycle: a working file in `Recovery/` (`libraryFileName == nil`) → moved into `Documents/`. A
/// local take's entry is then removed; an external take's entry stays, with `libraryFileName` set, until
/// the coordinated transfer to the external folder succeeds (SPEC §6 step 4).
struct PendingRecording: Codable, Equatable, Sendable {
    enum Destination: String, Codable, Sendable {
        case local
        case external
    }

    var workingFileName: String
    var startDate: Date
    var destination: Destination
    /// The file's name in `Documents/` once it's there and waiting to transfer. Optional, so manifests
    /// written by earlier versions still decode.
    var libraryFileName: String?
}

struct TransferReport: Sendable {
    struct Moved: Sendable {
        var localName: String
        var destination: URL
    }

    var moved: [Moved] = []
    var failures: [String] = []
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
    case transferNotVerified

    var errorDescription: String? {
        switch self {
        case .lowStorage(let available):
            let formatted = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
            return "Not enough free space to record (\(formatted) available). Free up some storage and try again."
        case .noFreeName:
            return "Couldn't find a free filename in the library."
        case .transferNotVerified:
            return "The copy in the folder didn't match the recording."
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
/// `lock`, so methods may be called from any thread. Call them off the main thread. There must be one
/// instance per process, shared by the recorder and the library.
final class RecoveryStore: @unchecked Sendable {
    let libraryDirectory: URL
    let recoveryDirectory: URL

    private let lock = NSLock()
    /// Held for a whole transfer pass, so two retries never copy the same file at once. Only `lock` is
    /// taken inside it, never the other way round.
    private let transferLock = NSLock()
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
    func beginWorkingFile(startDate: Date, destination: PendingRecording.Destination = .local) throws -> URL {
        try prepareDirectories()
        return try lock.withLock {
            var items = try loadManifestLocked()
            let onDisk = try fileManager.contentsOfDirectory(atPath: recoveryDirectory.path(percentEncoded: false))
            let name = RecordingFilename.uniqueName(date: startDate,
                                                    fileExtension: RecordingFilename.workingExtension,
                                                    existingNames: onDisk + items.map(\.workingFileName))
            items.append(PendingRecording(workingFileName: name, startDate: startDate, destination: destination))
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

    /// Names in `Documents/` of takes waiting to transfer to the external folder.
    func pendingTransferNames() throws -> [String] {
        try pendingItems().compactMap(\.libraryFileName)
    }

    /// Clears every waiting transfer, after the user returns to local storage. The files are already in
    /// `Documents/`, the local library, so nothing moves and no audio is touched.
    func clearPendingTransfers() throws {
        try lock.withLock {
            let items = try loadManifestLocked()
            let remaining = items.filter { $0.libraryFileName == nil }
            if remaining.count != items.count {
                try saveManifestLocked(remaining)
            }
        }
    }

    /// After the move into `Documents/`: a local take is done; an external take now waits to transfer.
    private func markMovedToLibrary(workingFileName: String, libraryFileName: String) throws {
        try lock.withLock {
            var items = try loadManifestLocked()
            guard let index = items.firstIndex(where: { $0.workingFileName == workingFileName }) else { return }
            if items[index].destination == .external {
                items[index].libraryFileName = libraryFileName
            } else {
                items.remove(at: index)
            }
            try saveManifestLocked(items)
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
            try markMovedToLibrary(workingFileName: workingURL.lastPathComponent,
                                   libraryFileName: destination.lastPathComponent)
        } catch {
            // shortcut: an external take whose entry can't be updated stays local and isn't retried; it's
            // still in Documents/ and Files. Upgrade if manifest writes are seen failing in practice.
            Self.log.error("Couldn't update manifest entry: \(error.localizedDescription, privacy: .public)")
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

        // Drop entries with nothing left on disk: the working file was moved before a crash cleared the
        // entry, or a waiting transfer's local file was deleted by the user.
        do {
            try lock.withLock {
                let items = try loadManifestLocked()
                let remaining = items.filter { item in
                    if let libraryFileName = item.libraryFileName {
                        return fileManager.fileExists(atPath: libraryDirectory
                            .appending(path: libraryFileName, directoryHint: .notDirectory)
                            .path(percentEncoded: false))
                    }
                    return fileManager.fileExists(atPath: recoveryDirectory
                        .appending(path: item.workingFileName, directoryHint: .notDirectory)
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

    // MARK: - Transfer to the external folder (SPEC §6 step 4)

    /// Moves every waiting take from `Documents/` to `folder`. The local copy is deleted only after the
    /// copy in the folder has been read back byte for byte; anything that fails stays local and waiting.
    /// Safe to repeat after any crash or partial attempt: it never duplicates or overwrites.
    func transferPending(to folder: URL) -> TransferReport {
        transferLock.withLock {
            var report = TransferReport()
            // The app's own Documents/ picked as the folder: the files are already there. Copying and
            // then deleting "the local copy" would delete the only copy.
            guard !Self.isSamePath(folder, libraryDirectory) else {
                do {
                    try clearPendingTransfers()
                } catch {
                    report.failures.append(error.localizedDescription)
                }
                return report
            }
            let items: [PendingRecording]
            do {
                items = try pendingItems().filter { $0.libraryFileName != nil }
            } catch {
                report.failures.append(error.localizedDescription)
                return report
            }
            for item in items {
                guard let name = item.libraryFileName else { continue }
                let local = libraryDirectory.appending(path: name, directoryHint: .notDirectory)
                guard fileManager.fileExists(atPath: local.path(percentEncoded: false)) else {
                    // The user deleted it from the library since; nothing is left to transfer.
                    unregisterLogging(item.workingFileName)
                    continue
                }
                do {
                    let destination = try transfer(local, to: folder)
                    // The user may have returned to local storage during the copy: then the local file
                    // stays, and the copy in the folder is a harmless extra.
                    guard try pendingItems().contains(item) else { continue }
                    try FileCoordination.remove(local)
                    unregisterLogging(item.workingFileName)
                    report.moved.append(.init(localName: name, destination: destination))
                    Self.log.info("Transferred \(name, privacy: .public) → \(destination.lastPathComponent, privacy: .public)")
                } catch {
                    Self.log.error("Transfer of \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                    report.failures.append("\(name): \(error.localizedDescription)")
                }
            }
            return report
        }
    }

    /// One file. Returns the verified copy in `folder`.
    func transfer(_ local: URL, to folder: URL) throws -> URL {
        let destinationFiles = LibraryFiles(directory: folder)
        let names = try destinationFiles.names()

        // An earlier attempt may have finished the copy (under any suffix or title) but not the tidy-up.
        // The prefix comes from the name, not `startDate`, which would format in today's time zone.
        let prefix = String(local.lastPathComponent.prefix(RecordingFilename.datePrefixLength))
        for name in names where name.hasPrefix(prefix) && LibraryFiles.isLibraryAudio(name) {
            let candidate = folder.appending(path: name, directoryHint: .notDirectory)
            if !Self.isSamePath(candidate, local), isVerifiedCopy(of: local, at: candidate) {
                return candidate
            }
        }

        // Copy to a hidden staging name the library never lists, then rename it to a free name. The
        // staging name is only ever ours, so a leftover one is a partial copy whose original is still local.
        let staging = folder.appending(path: ".\(local.lastPathComponent).transfer", directoryHint: .notDirectory)
        if fileManager.fileExists(atPath: staging.path(percentEncoded: false)) {
            try FileCoordination.remove(staging)
        }
        try FileCoordination.copy(local, to: staging)

        var taken = names
        for _ in 0..<1000 {
            let finalName = RecordingFilename.availableName(for: local.lastPathComponent, existingNames: taken)
            let destination = folder.appending(path: finalName, directoryHint: .notDirectory)
            do {
                try FileCoordination.move(staging, to: destination)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                taken.append(finalName)
                continue
            }
            guard isVerifiedCopy(of: local, at: destination) else { throw RecoveryError.transferNotVerified }
            return destination
        }
        throw RecoveryError.noFreeName
    }

    /// Same size first (metadata only, so nothing downloads), then the full bytes. Any error counts as
    /// "not a copy": the worst outcome is a second copy, never a lost one.
    private func isVerifiedCopy(of local: URL, at candidate: URL) -> Bool {
        do {
            let localSize = try local.resourceValues(forKeys: [.fileSizeKey]).fileSize
            let candidateSize = try FileCoordination.read(candidate, options: .immediatelyAvailableMetadataOnly) {
                try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize
            }
            guard localSize != nil, localSize == candidateSize else { return false }
            return try FileCoordination.read(candidate) { try FileCoordination.sameContents(local, $0) }
        } catch {
            Self.log.info("Not comparable: \(candidate.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Same file system location, ignoring symlinks (`/private/var`) and trailing slashes.
    static func isSamePath(_ a: URL, _ b: URL) -> Bool {
        func key(_ url: URL) -> String {
            var path = url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
            while path.count > 1, path.hasSuffix("/") { path.removeLast() }
            return path
        }
        return key(a) == key(b)
    }

    private func unregisterLogging(_ workingFileName: String) {
        do {
            try unregister(workingFileName: workingFileName)
        } catch {
            Self.log.error("Couldn't clear manifest entry: \(error.localizedDescription, privacy: .public)")
        }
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

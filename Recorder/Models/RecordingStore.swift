import AVFoundation
import Observation
import os

/// A regular audio file found in a directory listing.
struct LibraryFile: Equatable, Sendable {
    var url: URL
    var filename: String
    var size: Int64
    var creationDate: Date?
    var modificationDate: Date?

    /// The date for a non-canonical file (SPEC §4): creation, then modification.
    var fallbackDate: Date {
        creationDate ?? modificationDate ?? .distantPast
    }
}

enum LibraryError: LocalizedError {
    case noFreeName
    case outsideRecentlyDeleted

    var errorDescription: String? {
        switch self {
        case .noFreeName: return "Couldn't find a free filename."
        case .outsideRecentlyDeleted: return "That file isn't in Recently Deleted."
        }
    }
}

/// File operations on the library directory. No state, so it's safe on any thread; call it off the
/// main thread. Nothing here overwrites: every move uses `moveItem`, which refuses an existing
/// destination.
struct LibraryFiles: Sendable {
    let directory: URL

    static let audioExtensions: Set<String> = ["m4a", "wav", "mp3", "aif", "aiff", "caf"]
    private static let log = Logger(subsystem: "com.lukehaney.recorder", category: "library")
    private static let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey,
                                                         .contentModificationDateKey]

    static func isLibraryAudio(_ filename: String) -> Bool {
        guard !filename.hasPrefix("."), !RecordingFilename.isWorkingName(filename) else { return false }
        return audioExtensions.contains(RecordingFilename.fileExtension(of: filename).lowercased())
    }

    /// Regular audio files only: directories, hidden files and working files are skipped. A file whose
    /// attributes can't be read is still listed, so it shows as a row error instead of vanishing.
    func enumerate() throws -> [LibraryFile] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let urls = try FileManager.default.contentsOfDirectory(at: directory,
                                                               includingPropertiesForKeys: Self.resourceKeys,
                                                               options: [.skipsHiddenFiles])
        return urls.compactMap { url in
            let name = url.lastPathComponent
            guard Self.isLibraryAudio(name) else { return nil }
            return Self.describe(url)
        }
    }

    /// Attributes for one file, or nil if it's not a regular file.
    static func describe(_ url: URL) -> LibraryFile? {
        let name = url.lastPathComponent
        do {
            let values = try url.resourceValues(forKeys: Set(resourceKeys))
            guard values.isRegularFile == true else { return nil }
            return LibraryFile(url: url, filename: name, size: Int64(values.fileSize ?? 0),
                               creationDate: values.creationDate,
                               modificationDate: values.contentModificationDate)
        } catch {
            log.error("Attributes unreadable for \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return LibraryFile(url: url, filename: name, size: 0, creationDate: nil, modificationDate: nil)
        }
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
    }

    /// Renames to `title` (SPEC §4) and returns the new URL, which is the old one if nothing changed.
    func rename(_ file: LibraryFile, title: String) throws -> URL {
        var taken = try names()
        for _ in 0..<1000 {
            let newName = RecordingFilename.renamedName(for: file.filename, newTitle: title,
                                                        fallbackDate: file.fallbackDate, existingNames: taken)
            if newName == file.filename { return file.url }
            let destination = directory.appending(path: newName, directoryHint: .notDirectory)
            do {
                if RecordingFilename.comparisonKey(newName) == RecordingFilename.comparisonKey(file.filename) {
                    try renameChangingOnlyCase(from: file.url, to: destination)
                } else {
                    try FileManager.default.moveItem(at: file.url, to: destination)
                }
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // Another file took this name since the listing; try the next suffix.
                taken.append(newName)
            }
        }
        throw LibraryError.noFreeName
    }

    /// A rename where old and new names differ only by case or Unicode normalisation. A case-insensitive
    /// volume may treat the destination as already existing, so go through a unique temporary name that
    /// keeps the audio extension (so the file stays visible in the library if the second step fails).
    private func renameChangingOnlyCase(from source: URL, to destination: URL) throws {
        let base = RecordingFilename.baseName(of: source.lastPathComponent)
        let fileExtension = RecordingFilename.fileExtension(of: source.lastPathComponent)
        let temporary = directory.appending(path: "\(base) renaming \(UUID().uuidString.prefix(8)).\(fileExtension)",
                                            directoryHint: .notDirectory)
        try FileManager.default.moveItem(at: source, to: temporary)
        do {
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            do {
                try FileManager.default.moveItem(at: temporary, to: source)
            } catch let restoreError {
                Self.log.error("Rename left \(temporary.lastPathComponent, privacy: .public): \(restoreError.localizedDescription, privacy: .public)")
            }
            throw error
        }
    }
}

/// A recording in Recently Deleted.
struct DeletedRecording: Identifiable, Equatable, Sendable {
    /// The name of its UUID folder.
    let id: String
    var file: LibraryFile
    var folderURL: URL
    var deletedDate: Date?

    func displayInfo() -> RecordingFilename.DisplayInfo {
        RecordingFilename.displayInfo(filename: file.filename, fallbackDate: file.fallbackDate)
    }

    func displayTitle(_ formatter: DisplayDateFormatter = .current) -> String {
        let info = displayInfo()
        if let title = info.title { return title }
        let dateText = formatter.dateAndTime(info.date)
        if let suffix = info.suffix { return "\(dateText) (\(suffix))" }
        return dateText
    }
}

/// File operations on Recently Deleted. Each item is moved into its own UUID folder, so the original
/// filename (and with it the date and title) is kept exactly and two deleted files never collide. The
/// app never empties it by itself; only `deletePermanently`, after the user confirms, removes audio.
struct RecentlyDeletedFiles: Sendable {
    let directory: URL
    private static let log = Logger(subsystem: "com.lukehaney.recorder", category: "recently-deleted")

    /// Moves a library file in and returns its new URL. On failure the file stays where it was.
    @discardableResult
    func add(_ fileURL: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        let destination = folder.appending(path: fileURL.lastPathComponent, directoryHint: .notDirectory)
        do {
            try fileManager.moveItem(at: fileURL, to: destination)
        } catch {
            removeFolderIfEmpty(folder)
            throw error
        }
        return destination
    }

    func list() throws -> [DeletedRecording] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path(percentEncoded: false)) else { return [] }
        let folders = try fileManager.contentsOfDirectory(at: directory,
                                                          includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
                                                          options: [.skipsHiddenFiles])
        var items: [DeletedRecording] = []
        for folder in folders {
            let values: URLResourceValues
            do {
                values = try folder.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey])
            } catch {
                Self.log.error("Unreadable item \(folder.lastPathComponent, privacy: .public)")
                continue
            }
            guard values.isDirectory == true else { continue }
            let contents: [URL]
            do {
                contents = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                               options: [.skipsHiddenFiles])
            } catch {
                Self.log.error("Unreadable folder \(folder.lastPathComponent, privacy: .public)")
                continue
            }
            for url in contents {
                guard let file = LibraryFiles.describe(url) else { continue }
                // One file per folder in practice; the id stays unique if there were ever more.
                let id = contents.count == 1 ? folder.lastPathComponent
                    : "\(folder.lastPathComponent)/\(url.lastPathComponent)"
                items.append(DeletedRecording(id: id, file: file, folderURL: folder, deletedDate: values.creationDate))
            }
        }
        return items
    }

    /// Moves an item back into `library`, under its original name if that's free, otherwise the
    /// nearest free variant. Never overwrites.
    @discardableResult
    func restore(_ item: DeletedRecording, to library: LibraryFiles) throws -> URL {
        try FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
        var taken = try library.names()
        for _ in 0..<1000 {
            let name = RecordingFilename.availableName(for: item.file.filename, existingNames: taken)
            let destination = library.directory.appending(path: name, directoryHint: .notDirectory)
            do {
                try FileManager.default.moveItem(at: item.file.url, to: destination)
                removeFolderIfEmpty(item.folderURL)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                taken.append(name)
            }
        }
        throw LibraryError.noFreeName
    }

    /// Permanently removes one item. Refuses anything outside Recently Deleted.
    func deletePermanently(_ item: DeletedRecording) throws {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let target = item.file.url.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let rootWithSlash = root.hasSuffix("/") ? root : root + "/"
        guard target.hasPrefix(rootWithSlash) else { throw LibraryError.outsideRecentlyDeleted }
        try FileManager.default.removeItem(at: item.file.url)
        removeFolderIfEmpty(item.folderURL)
    }

    /// Removes an item folder only once nothing is left in it.
    private func removeFolderIfEmpty(_ folder: URL) {
        do {
            let remaining = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            if remaining.isEmpty {
                try FileManager.default.removeItem(at: folder)
            }
        } catch {
            Self.log.error("Couldn't tidy folder \(folder.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case newest, oldest, name, duration, size

    var id: String { rawValue }

    var label: String {
        switch self {
        case .newest: return "Newest first"
        case .oldest: return "Oldest first"
        case .name: return "Name"
        case .duration: return "Duration"
        case .size: return "Size"
        }
    }

    var isByDate: Bool { self == .newest || self == .oldest }
}

/// The library as last listed, plus Recently Deleted (SPEC §1, §5). The filesystem is the source of
/// truth; this holds a snapshot and a duration cache. Created once at the app root.
@Observable @MainActor
final class RecordingStore {
    private(set) var recordings: [Recording] = []
    private(set) var deleted: [DeletedRecording] = []
    private(set) var hasLoaded = false
    private(set) var loadError: String?

    /// Called before a file leaves the library, so the player can release it first (SPEC §9).
    @ObservationIgnored var willRemoveRecording: ((UUID) -> Void)?
    /// Called after a rename, so the player's reference follows the file.
    @ObservationIgnored var didRenameRecording: ((Recording) -> Void)?

    @ObservationIgnored let files: LibraryFiles
    @ObservationIgnored let trash: RecentlyDeletedFiles
    /// Comparison key → session identity. Never pruned, so a rename racing a refresh keeps its id.
    @ObservationIgnored private var ids: [String: UUID] = [:]
    @ObservationIgnored private var metadataCache: [MetadataKey: Recording.Metadata] = [:]
    @ObservationIgnored private var metadataTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private let log = Logger(subsystem: "com.lukehaney.recorder", category: "store")

    init(files: LibraryFiles, trash: RecentlyDeletedFiles) {
        self.files = files
        self.trash = trash
    }

    static func standard() -> RecordingStore {
        RecordingStore(files: LibraryFiles(directory: StorageLocation.libraryDirectory),
                       trash: RecentlyDeletedFiles(directory: StorageLocation.recentlyDeletedDirectory))
    }

    // MARK: - Refresh

    /// Re-lists the library off the main thread. Overlapping calls are coalesced into one more pass.
    func refresh() async {
        if isRefreshing {
            refreshRequested = true
            return
        }
        isRefreshing = true
        repeat {
            refreshRequested = false
            let files = self.files
            do {
                let listed = try await Task.detached(priority: .userInitiated) { try files.enumerate() }.value
                apply(listed)
                loadError = nil
            } catch {
                log.error("Library listing failed: \(error.localizedDescription, privacy: .public)")
                loadError = "Couldn't read the library. \(error.localizedDescription)"
            }
        } while refreshRequested
        isRefreshing = false
        hasLoaded = true
        loadMissingMetadata()
    }

    private func apply(_ listed: [LibraryFile]) {
        recordings = listed.map { file in
            let key = RecordingFilename.comparisonKey(file.filename)
            let id = ids[key] ?? UUID()
            ids[key] = id
            var recording = Recording(id: id, file: file, metadata: .loading)
            recording.metadata = metadataCache[recording.metadataKey] ?? .loading
            return recording
        }
    }

    func sorted(_ order: LibrarySortOrder) -> [Recording] {
        let collator: (Recording, Recording) -> Bool = { lhs, rhs in
            let left = lhs.displayTitle(), right = rhs.displayTitle()
            let result = left.localizedStandardCompare(right)
            if result == .orderedSame { return lhs.date > rhs.date }
            return result == .orderedAscending
        }
        switch order {
        case .newest:
            return recordings.sorted { $0.date != $1.date ? $0.date > $1.date : ($0.suffix ?? 1) > ($1.suffix ?? 1) }
        case .oldest:
            return recordings.sorted { $0.date != $1.date ? $0.date < $1.date : ($0.suffix ?? 1) < ($1.suffix ?? 1) }
        case .name:
            return recordings.sorted(by: collator)
        case .duration:
            return recordings.sorted {
                let left = $0.metadata.duration ?? -1, right = $1.metadata.duration ?? -1
                return left != right ? left > right : $0.date > $1.date
            }
        case .size:
            return recordings.sorted { $0.fileSize != $1.fileSize ? $0.fileSize > $1.fileSize : $0.date > $1.date }
        }
    }

    // MARK: - Metadata

    /// Loads durations for rows without a cached value, one at a time, off the main thread.
    private func loadMissingMetadata() {
        let pending = recordings
            .filter { metadataCache[$0.metadataKey] == nil }
            .map { ($0.metadataKey, $0.url) }
        guard !pending.isEmpty else { return }
        metadataTask?.cancel()
        metadataTask = Task { [weak self] in
            for (key, url) in pending {
                if Task.isCancelled { return }
                let result = await RecordingStore.loadMetadata(url)
                guard let self else { return }
                self.metadataCache[key] = result
                for index in self.recordings.indices where self.recordings[index].metadataKey == key {
                    self.recordings[index].metadata = result
                }
            }
        }
    }

    nonisolated static func loadMetadata(_ url: URL) async -> Recording.Metadata {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            let seconds = duration.seconds
            guard duration.isNumeric, seconds.isFinite, seconds > 0 else {
                return .failed("No readable audio")
            }
            return .loaded(duration: seconds)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Rename

    /// Renames on disk and updates the row in place, keeping its identity. Returns the updated row.
    @discardableResult
    func rename(_ recording: Recording, to title: String) async throws -> Recording {
        let files = self.files
        // The fallback date is the one the row already shows, so a non-canonical file becomes canonical
        // with that date.
        let file = LibraryFile(url: recording.url, filename: recording.filename, size: recording.fileSize,
                               creationDate: recording.date, modificationDate: recording.modificationDate)
        let newURL = try await Task.detached(priority: .userInitiated) {
            try files.rename(file, title: title)
        }.value

        let newName = newURL.lastPathComponent
        ids[RecordingFilename.comparisonKey(newName)] = recording.id
        var renamedFile = file
        renamedFile.url = newURL
        renamedFile.filename = newName
        let updated = Recording(id: recording.id, file: renamedFile, metadata: recording.metadata)
        metadataCache[updated.metadataKey] = recording.metadata
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[index] = updated
        }
        didRenameRecording?(updated)
        await refresh()
        return recordings.first(where: { $0.id == recording.id }) ?? updated
    }

    // MARK: - Recently Deleted

    /// Moves a recording into Recently Deleted. The player releases it first. On failure the row stays.
    func moveToRecentlyDeleted(_ recording: Recording) async throws {
        willRemoveRecording?(recording.id)
        let trash = self.trash
        let url = recording.url
        _ = try await Task.detached(priority: .userInitiated) { try trash.add(url) }.value
        recordings.removeAll { $0.id == recording.id }
        await refresh()
        await refreshDeleted()
    }

    func refreshDeleted() async {
        let trash = self.trash
        do {
            let items = try await Task.detached(priority: .userInitiated) { try trash.list() }.value
            deleted = items.sorted { ($0.deletedDate ?? .distantPast) > ($1.deletedDate ?? .distantPast) }
        } catch {
            log.error("Recently Deleted listing failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Restores the given items into the library. Returns a message for any that failed.
    func restore(_ selection: Set<DeletedRecording.ID>) async -> String? {
        let items = deleted.filter { selection.contains($0.id) }
        let trash = self.trash, files = self.files
        let failures = await Task.detached(priority: .userInitiated) { () -> [String] in
            var failures: [String] = []
            for item in items {
                do {
                    try trash.restore(item, to: files)
                } catch {
                    failures.append("\(item.file.filename): \(error.localizedDescription)")
                }
            }
            return failures
        }.value
        await refreshDeleted()
        await refresh()
        return failures.isEmpty ? nil : "Couldn't restore " + failures.joined(separator: "; ")
    }

    /// Permanently deletes the given items. Only called after the user confirms. Returns a message for
    /// any that failed; those stay in the list.
    func deletePermanently(_ selection: Set<DeletedRecording.ID>) async -> String? {
        let items = deleted.filter { selection.contains($0.id) }
        let trash = self.trash
        let failures = await Task.detached(priority: .userInitiated) { () -> [String] in
            var failures: [String] = []
            for item in items {
                do {
                    try trash.deletePermanently(item)
                } catch {
                    failures.append("\(item.file.filename): \(error.localizedDescription)")
                }
            }
            return failures
        }.value
        await refreshDeleted()
        return failures.isEmpty ? nil : "Couldn't delete " + failures.joined(separator: "; ")
    }
}

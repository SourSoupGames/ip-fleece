import AVFoundation
import Foundation
import Observation
import os

/// Whether a listed file can be played right now (SPEC §5, §6).
enum FileAvailability: Equatable, Sendable {
    case local
    /// A local copy in `Documents/` waiting to move to the external folder.
    case pendingTransfer
    /// An iCloud placeholder: the bytes aren't on the device.
    case inCloud
    case downloading

    var isOnDevice: Bool { self == .local || self == .pendingTransfer }
}

/// A regular audio file found in a directory listing.
struct LibraryFile: Equatable, Sendable {
    var url: URL
    var filename: String
    var size: Int64
    var creationDate: Date?
    var modificationDate: Date?
    var availability: FileAvailability = .local

    /// The date for a non-canonical file (SPEC §4): creation, then modification.
    var fallbackDate: Date {
        creationDate ?? modificationDate ?? .distantPast
    }
}

enum LibraryError: LocalizedError {
    case noFreeName
    case outsideRecentlyDeleted
    case notRenamable(FileAvailability)
    case notOnDevice

    var errorDescription: String? {
        switch self {
        case .noFreeName: return "Couldn't find a free filename."
        case .outsideRecentlyDeleted: return "That file isn't in Recently Deleted."
        case .notRenamable(.pendingTransfer): return "It's waiting to transfer. Rename it once it's in the folder."
        case .notRenamable: return Self.notOnDevice.errorDescription
        case .notOnDevice: return "It's only in iCloud. Play it once to download it, then try again."
        }
    }
}

/// File operations on the library directory, which is `Documents/` or the external folder. No state, so
/// it's safe on any thread; call it off the main thread. Every operation is coordinated, and nothing here
/// overwrites: moves use `moveItem`, which refuses an existing destination.
struct LibraryFiles: Sendable {
    let directory: URL

    static let audioExtensions: Set<String> = ["m4a", "wav", "mp3", "aif", "aiff", "caf"]
    private static let log = Logger(subsystem: "com.lukehaney.recorder", category: "library")
    private static let resourceKeys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey,
                                                         .contentModificationDateKey,
                                                         .ubiquitousItemDownloadingStatusKey,
                                                         .ubiquitousItemIsDownloadingKey]

    static func isLibraryAudio(_ filename: String) -> Bool {
        guard !filename.hasPrefix("."), !RecordingFilename.isWorkingName(filename) else { return false }
        return audioExtensions.contains(RecordingFilename.fileExtension(of: filename).lowercased())
    }

    /// The real name behind an old-style iCloud placeholder, `.Name.m4a.icloud` → `Name.m4a`.
    static func placeholderTarget(_ filename: String) -> String? {
        guard filename.hasPrefix("."), filename.hasSuffix(".icloud"), filename.count > 8 else { return nil }
        return String(filename.dropFirst().dropLast(".icloud".count))
    }

    /// Regular audio files only: directories, hidden files and working files are skipped. iCloud
    /// placeholders are listed under their real name as `.inCloud`. A file whose attributes can't be
    /// read is still listed, so it shows as a row error instead of vanishing.
    func enumerate() throws -> [LibraryFile] {
        let urls = try listing()
        var files: [LibraryFile] = []
        var placeholders: [LibraryFile] = []
        for url in urls {
            let name = url.lastPathComponent
            if let target = Self.placeholderTarget(name), Self.isLibraryAudio(target) {
                placeholders.append(LibraryFile(url: directory.appending(path: target, directoryHint: .notDirectory),
                                                filename: target, size: 0, availability: .inCloud))
            } else if Self.isLibraryAudio(name), let file = Self.describe(url) {
                files.append(file)
            }
        }
        let listed = Set(files.map { RecordingFilename.comparisonKey($0.filename) })
        return files + placeholders.filter { !listed.contains(RecordingFilename.comparisonKey($0.filename)) }
    }

    /// Never creates the directory: a deleted external folder must show as unavailable, not come back
    /// empty. `Documents/` is created by launch recovery.
    private func listing() throws -> [URL] {
        try FileCoordination.contents(of: directory, keys: Self.resourceKeys)
    }

    /// Attributes for one file, or nil if it's not a regular file.
    static func describe(_ url: URL) -> LibraryFile? {
        let name = url.lastPathComponent
        do {
            let values = try url.resourceValues(forKeys: Set(resourceKeys))
            guard values.isRegularFile == true else { return nil }
            return LibraryFile(url: url, filename: name, size: Int64(values.fileSize ?? 0),
                               creationDate: values.creationDate,
                               modificationDate: values.contentModificationDate,
                               availability: availability(values))
        } catch {
            log.error("Attributes unreadable for \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return LibraryFile(url: url, filename: name, size: 0, creationDate: nil, modificationDate: nil)
        }
    }

    /// Nil status means not an iCloud item: other providers aren't assumed to behave like iCloud.
    private static func availability(_ values: URLResourceValues) -> FileAvailability {
        guard values.ubiquitousItemDownloadingStatus == .notDownloaded else { return .local }
        return values.ubiquitousItemIsDownloading == true ? .downloading : .inCloud
    }

    /// Reads the download state again, bypassing the URL's cached resource values.
    static func currentAvailability(_ url: URL) -> FileAvailability {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        do {
            let values = try fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey,
                                                            .ubiquitousItemIsDownloadingKey])
            return availability(values)
        } catch {
            // No real file yet: still downloading if its placeholder is there, otherwise let the caller
            // fail on the missing file as it would for any other.
            let placeholder = url.deletingLastPathComponent()
                .appending(path: ".\(url.lastPathComponent).icloud", directoryHint: .notDirectory)
            return FileManager.default.fileExists(atPath: placeholder.path(percentEncoded: false)) ? .downloading : .local
        }
    }

    /// Every name in the directory, including the real names of iCloud placeholders, so a new name
    /// never collides with a file that's only in the cloud.
    func names() throws -> [String] {
        try listing().flatMap { url -> [String] in
            let name = url.lastPathComponent
            return Self.placeholderTarget(name).map { [name, $0] } ?? [name]
        }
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
                    try FileCoordination.move(file.url, to: destination)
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
        try FileCoordination.move(source, to: temporary)
        do {
            try FileCoordination.move(temporary, to: destination)
        } catch {
            do {
                try FileCoordination.move(temporary, to: source)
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
            try FileCoordination.move(fileURL, to: destination)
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
                try FileCoordination.move(item.file.url, to: destination)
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
    private(set) var tags: RecordingTags
    @ObservationIgnored private let tagDefaults: UserDefaults?
    private static let tagsKey = "recordingTags-v1"
    private(set) var deleted: [DeletedRecording] = []
    private(set) var hasLoaded = false
    private(set) var loadError: String?
    /// The last transfer attempt's failures, shown with Retry.
    private(set) var transferFailure: String?

    /// Called before a file leaves the library, so the player can release it first (SPEC §9).
    @ObservationIgnored var willRemoveRecording: ((UUID) -> Void)?
    /// Called after a rename or a transfer, so the player's reference follows the file.
    @ObservationIgnored var didRenameRecording: ((Recording) -> Void)?
    /// Called when listing the external folder fails, so storage can fall back to local.
    @ObservationIgnored var externalFolderFailed: ((String) -> Void)?

    /// The active folder: `Documents/`, or the external folder when it's available.
    @ObservationIgnored private(set) var files: LibraryFiles
    @ObservationIgnored let trash: RecentlyDeletedFiles
    /// Shared with the recorder; nil in tests that don't involve transfers.
    @ObservationIgnored private let recovery: RecoveryStore?
    @ObservationIgnored private(set) var externalFolder: URL?
    /// True while an external folder is the preference, available or not: local takes then wait to
    /// transfer and are listed as such.
    @ObservationIgnored private var tracksTransfers = false
    /// Comparison key → session identity. Never pruned, so a rename racing a refresh keeps its id.
    @ObservationIgnored private var ids: [String: UUID] = [:]
    @ObservationIgnored private var metadataCache: [MetadataKey: Recording.Metadata] = [:]
    @ObservationIgnored private var metadataTask: Task<Void, Never>?
    /// Rows waiting for their duration. Served newest-request first, so the rows on screen after a fast
    /// scroll load before the ones scrolled past.
    @ObservationIgnored private var metadataQueue: [(key: MetadataKey, url: URL)] = []
    @ObservationIgnored private var queuedKeys: Set<MetadataKey> = []
    /// Sorting by duration needs every duration, not just the visible rows'.
    @ObservationIgnored var loadsAllMetadata = false {
        didSet { if loadsAllMetadata { requestAllMetadata() } }
    }
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var isTransferring = false
    @ObservationIgnored private var transferRequested = false
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private let log = Logger(subsystem: "com.lukehaney.recorder", category: "store")

    init(files: LibraryFiles, trash: RecentlyDeletedFiles, recovery: RecoveryStore? = nil,
         tagDefaults: UserDefaults? = nil) {
        self.files = files
        self.trash = trash
        self.recovery = recovery
        self.tagDefaults = tagDefaults
        self.tags = tagDefaults?.data(forKey: Self.tagsKey)
            .flatMap { try? JSONDecoder().decode(RecordingTags.self, from: $0) } ?? RecordingTags()
    }

    static func standard(recovery: RecoveryStore) -> RecordingStore {
        RecordingStore(files: LibraryFiles(directory: StorageLocation.libraryDirectory),
                       trash: RecentlyDeletedFiles(directory: StorageLocation.recentlyDeletedDirectory),
                       recovery: recovery, tagDefaults: .standard)
    }

    /// Follows the storage setting (SPEC §5). The caller refreshes afterwards.
    func setLocation(externalFolder: URL?, tracksTransfers: Bool) {
        let directory = externalFolder ?? recovery?.libraryDirectory ?? StorageLocation.libraryDirectory
        if !RecoveryStore.isSamePath(directory, files.directory) {
            files = LibraryFiles(directory: directory)
            recordings = []
            hasLoaded = false
        }
        self.externalFolder = externalFolder
        self.tracksTransfers = tracksTransfers
        if !tracksTransfers {
            transferFailure = nil
        }
    }

    var pendingTransferCount: Int {
        recordings.filter { $0.availability == .pendingTransfer }.count
    }

    // MARK: - Recording tags

    func tag(for recording: Recording) -> RecordingTag { tags.tag(for: tagKey(recording.url)) }

    func nameTag(_ id: Int, _ name: String) throws {
        try tags.rename(id, to: name)
        saveTags()
    }

    func assignTag(_ id: Int, to recording: Recording) {
        guard let current = recordings.first(where: { $0.id == recording.id }) else { return }
        tags.assign(id, to: tagKey(current.url))
        saveTags()
    }

    func setTagShown(_ id: Int, _ shown: Bool) {
        tags.setShown(id, shown)
        saveTags()
    }

    func showAllTags() {
        tags.showAll()
        saveTags()
    }

    private func saveTags() {
        if let data = try? JSONEncoder().encode(tags) {
            tagDefaults?.set(data, forKey: Self.tagsKey)
        }
    }

    private func tagKey(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        if let local = relativeTagPath(path, under: recovery?.libraryDirectory ?? StorageLocation.libraryDirectory) {
            return "local:" + local
        }
        if let deleted = relativeTagPath(path, under: trash.directory) {
            return "trash:" + deleted
        }
        return "external:" + path
    }

    private func relativeTagPath(_ path: String, under folder: URL) -> String? {
        let folderPath = folder.standardizedFileURL.path(percentEncoded: false)
        let root = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : nil
    }

    private func moveTag(from old: URL, to new: URL) {
        if tags.move(from: tagKey(old), to: tagKey(new)) { saveTags() }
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
            let files = self.files, recovery = self.recovery, tracksTransfers = self.tracksTransfers
            do {
                let listed = try await Task.detached(priority: .userInitiated) {
                    try RecordingStore.list(files, pendingFrom: tracksTransfers ? recovery : nil)
                }.value
                apply(listed)
                loadError = nil
            } catch {
                log.error("Library listing failed: \(error.localizedDescription, privacy: .public)")
                loadError = "Couldn't read the library. \(error.localizedDescription)"
                if externalFolder != nil {
                    externalFolderFailed?(error.localizedDescription)
                }
            }
        } while refreshRequested
        isRefreshing = false
        hasLoaded = true
        if loadsAllMetadata {
            requestAllMetadata()
        }
    }

    /// The active folder plus local takes waiting to transfer (SPEC §1). When the active folder is
    /// `Documents/` itself (the external folder is unavailable), those takes are marked in place.
    nonisolated private static func list(_ files: LibraryFiles, pendingFrom recovery: RecoveryStore?) throws -> [LibraryFile] {
        var listed = try files.enumerate()
        guard let recovery else { return listed }
        let pendingNames: [String]
        do {
            pendingNames = try recovery.pendingTransferNames()
        } catch {
            Logger(subsystem: "com.lukehaney.recorder", category: "store")
                .error("Pending transfers unreadable: \(error.localizedDescription, privacy: .public)")
            return listed
        }
        let pending = Set(pendingNames.map(RecordingFilename.comparisonKey))
        if RecoveryStore.isSamePath(files.directory, recovery.libraryDirectory) {
            for index in listed.indices where pending.contains(RecordingFilename.comparisonKey(listed[index].filename)) {
                listed[index].availability = .pendingTransfer
            }
        } else {
            for name in pendingNames {
                let url = recovery.libraryDirectory.appending(path: name, directoryHint: .notDirectory)
                // Deleted since; the next transfer pass drops its entry.
                guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)),
                      var file = LibraryFiles.describe(url) else { continue }
                file.availability = .pendingTransfer
                listed.append(file)
            }
        }
        return listed
    }

    /// Identity key. Local copies waiting to transfer get their own namespace, so they never share an
    /// identity with a same-named file in the external folder.
    private static func identityKey(_ file: LibraryFile) -> String {
        let key = RecordingFilename.comparisonKey(file.filename)
        return file.availability == .pendingTransfer ? "local/" + key : key
    }

    private func apply(_ listed: [LibraryFile]) {
        recordings = listed.map { file in
            let key = Self.identityKey(file)
            let id = ids[key] ?? UUID()
            ids[key] = id
            var recording = Recording(id: id, file: file, metadata: .loading)
            recording.metadata = metadataCache[recording.metadataKey] ?? .loading
            return recording
        }
    }

    func sorted(_ order: LibrarySortOrder) -> [Recording] {
        switch order {
        case .newest:
            return recordings.sorted { $0.date != $1.date ? $0.date > $1.date : ($0.suffix ?? 1) > ($1.suffix ?? 1) }
        case .oldest:
            return recordings.sorted { $0.date != $1.date ? $0.date < $1.date : ($0.suffix ?? 1) < ($1.suffix ?? 1) }
        case .name:
            // Titles are formatted once each, not once per comparison.
            return recordings.map { ($0, $0.displayTitle()) }
                .sorted { lhs, rhs in
                    let result = lhs.1.localizedStandardCompare(rhs.1)
                    return result == .orderedSame ? lhs.0.date > rhs.0.date : result == .orderedAscending
                }
                .map(\.0)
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

    /// Asks for one row's duration, from the row's `.task` when it appears. Loaded lazily, one at a
    /// time, off the main thread, and cached by path, modification date and size.
    func requestMetadata(_ recording: Recording) {
        let key = recording.metadataKey
        guard recording.availability.isOnDevice, metadataCache[key] == nil, !queuedKeys.contains(key) else { return }
        queuedKeys.insert(key)
        metadataQueue.append((key, recording.url))
        guard metadataTask == nil else { return }
        metadataTask = Task { [weak self] in
            while let next = self?.metadataQueue.popLast() {
                let result = await RecordingStore.loadMetadata(next.url)
                guard let self else { return }
                self.metadataCache[next.key] = result
                self.queuedKeys.remove(next.key)
                for index in self.recordings.indices where self.recordings[index].metadataKey == next.key {
                    self.recordings[index].metadata = result
                }
            }
            self?.metadataTask = nil
        }
    }

    private func requestAllMetadata() {
        for recording in recordings {
            requestMetadata(recording)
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
        // A waiting transfer is tracked by its name, and a placeholder has no local file to rename.
        guard recording.availability == .local else { throw LibraryError.notRenamable(recording.availability) }
        let files = self.files
        // The fallback date is the one the row already shows, so a non-canonical file becomes canonical
        // with that date.
        let file = LibraryFile(url: recording.url, filename: recording.filename, size: recording.fileSize,
                               creationDate: recording.date, modificationDate: recording.modificationDate)
        let newURL = try await Task.detached(priority: .userInitiated) {
            try files.rename(file, title: title)
        }.value

        moveTag(from: recording.url, to: newURL)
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

    // MARK: - Transfers and downloads (SPEC §5, §6)

    /// Moves waiting takes to the external folder, then follows each moved file with the player.
    /// Overlapping calls are coalesced into one more pass, so no extra task sits blocked on the
    /// transfer lock during a long copy.
    func retryTransfers() async {
        if isTransferring {
            transferRequested = true
            return
        }
        isTransferring = true
        repeat {
            transferRequested = false
            await transferOnce()
        } while transferRequested
        isTransferring = false
    }

    private func transferOnce() async {
        guard let folder = externalFolder, let recovery else { return }
        let report = await Task.detached(priority: .utility) { recovery.transferPending(to: folder) }.value
        for moved in report.moved {
            moveTag(from: recovery.libraryDirectory.appending(path: moved.localName, directoryHint: .notDirectory),
                    to: moved.destination)
            let oldKey = "local/" + RecordingFilename.comparisonKey(moved.localName)
            guard let id = ids[oldKey],
                  let index = recordings.firstIndex(where: { $0.id == id }) else { continue }
            let name = moved.destination.lastPathComponent
            ids[RecordingFilename.comparisonKey(name)] = id
            let old = recordings[index]
            let file = LibraryFile(url: moved.destination, filename: name, size: old.fileSize,
                                   creationDate: old.date, modificationDate: old.modificationDate)
            let updated = Recording(id: id, file: file, metadata: old.metadata)
            recordings[index] = updated
            didRenameRecording?(updated)
        }
        transferFailure = report.failures.isEmpty ? nil : "Couldn't move to the folder: " + report.failures.joined(separator: "; ")
        if !report.moved.isEmpty {
            await refresh()
        }
    }

    /// Return to local storage: waiting takes become ordinary local recordings. No file is touched.
    func clearPendingTransfers() async {
        guard let recovery else { return }
        do {
            try await Task.detached(priority: .userInitiated) { try recovery.clearPendingTransfers() }.value
        } catch {
            log.error("Couldn't clear pending transfers: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Starts downloading an iCloud placeholder and waits, without blocking the UI, until it's on the
    /// device. Returns false if it can't be downloaded or doesn't arrive in time.
    func download(_ recording: Recording) async -> Bool {
        let url = recording.url
        setAvailability(.downloading, for: recording.id)
        do {
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
            }.value
        } catch {
            log.error("Download didn't start: \(error.localizedDescription, privacy: .public)")
            setAvailability(.inCloud, for: recording.id)
            return false
        }
        // shortcut: polls every 0.5 s for up to 2 minutes; switch to NSMetadataQuery if long recordings
        // over slow connections time out in practice.
        for _ in 0..<240 {
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch {
                break
            }
            let now = await Task.detached(priority: .utility) { LibraryFiles.currentAvailability(url) }.value
            if now.isOnDevice {
                await refresh()
                return true
            }
        }
        setAvailability(.inCloud, for: recording.id)
        return false
    }

    private func setAvailability(_ availability: FileAvailability, for id: UUID) {
        if let index = recordings.firstIndex(where: { $0.id == id }) {
            recordings[index].availability = availability
        }
    }

    // MARK: - Recently Deleted

    /// Moves a recording into Recently Deleted. The player releases it first. On failure the row stays.
    func moveToRecentlyDeleted(_ recording: Recording) async throws {
        guard recording.availability.isOnDevice else { throw LibraryError.notOnDevice }
        willRemoveRecording?(recording.id)
        let trash = self.trash
        let url = recording.url
        let destination = try await Task.detached(priority: .userInitiated) { try trash.add(url) }.value
        moveTag(from: url, to: destination)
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
        let report = await Task.detached(priority: .userInitiated) { () -> ([(URL, URL)], [String]) in
            var moved: [(URL, URL)] = []
            var failures: [String] = []
            for item in items {
                do {
                    moved.append((item.file.url, try trash.restore(item, to: files)))
                } catch {
                    failures.append("\(item.file.filename): \(error.localizedDescription)")
                }
            }
            return (moved, failures)
        }.value
        for (old, new) in report.0 { moveTag(from: old, to: new) }
        let failures = report.1
        await refreshDeleted()
        await refresh()
        return failures.isEmpty ? nil : "Couldn't restore " + failures.joined(separator: "; ")
    }

    /// Permanently deletes the given items. Only called after the user confirms. Returns a message for
    /// any that failed; those stay in the list.
    func deletePermanently(_ selection: Set<DeletedRecording.ID>) async -> String? {
        let items = deleted.filter { selection.contains($0.id) }
        let trash = self.trash
        let report = await Task.detached(priority: .userInitiated) { () -> ([URL], [String]) in
            var removed: [URL] = []
            var failures: [String] = []
            for item in items {
                do {
                    try trash.deletePermanently(item)
                    removed.append(item.file.url)
                } catch {
                    failures.append("\(item.file.filename): \(error.localizedDescription)")
                }
            }
            return (removed, failures)
        }.value
        var changed = false
        for url in report.0 {
            if tags.forget(tagKey(url)) { changed = true }
        }
        if changed { saveTags() }
        let failures = report.1
        await refreshDeleted()
        return failures.isEmpty ? nil : "Couldn't delete " + failures.joined(separator: "; ")
    }
}

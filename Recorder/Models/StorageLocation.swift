import Foundation
import Observation
import os

/// Local storage locations (SPEC §5, §6).
enum StorageLocation {
    /// The library: `Documents/`, visible in Files as On My iPhone → Fleece (the display name).
    static var libraryDirectory: URL {
        URL.documentsDirectory
    }

    /// Working files and the pending manifest. Not a temp or cache directory, so iOS never purges it,
    /// and not visible in Files.
    static var recoveryDirectory: URL {
        URL.applicationSupportDirectory
            .appending(path: "Recorder", directoryHint: .isDirectory)
            .appending(path: "Recovery", directoryHint: .isDirectory)
    }

    /// Recordings deleted from the library, kept until the user deletes them permanently. Each lives in
    /// its own UUID-named folder so its original filename is kept exactly and names never collide.
    /// Not visible in Files.
    static var recentlyDeletedDirectory: URL {
        URL.applicationSupportDirectory
            .appending(path: "Recorder", directoryHint: .isDirectory)
            .appending(path: "Recently Deleted", directoryHint: .isDirectory)
    }
}

enum StorageError: LocalizedError {
    case notAFolder

    var errorDescription: String? { "The saved location isn't a folder any more." }
}

/// The external folder the user picked (SPEC §5): its bookmark, and the security-scoped access that is
/// held open for as long as it's the active folder. Created once at the app root.
///
/// Access lifecycle: `resolve()` starts access once; it's stopped only in `endAccess()`, which first
/// tells the player to let go of the folder's files. `startAccessingSecurityScopedResource()` returns
/// false for a URL that needs no scope, and only a `true` start is balanced with a stop.
@Observable @MainActor
final class StorageSettings {
    enum State: Equatable {
        case local
        case resolving
        case external(URL)
        /// The preference is kept; the library falls back to local storage.
        case unavailable(String)
    }

    private(set) var state: State
    private(set) var hasExternalPreference: Bool
    /// Saved with the bookmark, so the UI can name the folder even when it can't be reached.
    private(set) var folderName: String?

    /// Called before access to the active folder ends, so the player releases its files first.
    @ObservationIgnored var willChangeFolder: (() -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var accessedURL: URL?
    @ObservationIgnored private var isResolving = false
    @ObservationIgnored private let log = Logger(subsystem: "com.lukehaney.recorder", category: "storage")

    static let bookmarkKey = "externalFolderBookmark"
    static let nameKey = "externalFolderName"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let hasBookmark = defaults.data(forKey: Self.bookmarkKey) != nil
        hasExternalPreference = hasBookmark
        folderName = defaults.string(forKey: Self.nameKey)
        state = hasBookmark ? .resolving : .local
    }

    var activeFolder: URL? {
        if case .external(let url) = state { return url }
        return nil
    }

    /// Resolves the saved bookmark, at launch and from Retry. On failure the bookmark is kept.
    func resolve() async {
        guard !isResolving else { return }
        guard let data = defaults.data(forKey: Self.bookmarkKey) else {
            endAccess()
            state = .local
            return
        }
        isResolving = true
        defer { isResolving = false }
        endAccess()
        state = .resolving
        let result = await Task.detached(priority: .userInitiated) { Self.resolveBookmark(data) }.value
        switch result {
        case .success(let folder):
            if let refreshed = folder.refreshedBookmark {
                defaults.set(refreshed, forKey: Self.bookmarkKey)
            }
            accessedURL = folder.accessStarted ? folder.url : nil
            state = .external(folder.url)
            log.info("External folder active: \(folder.url.lastPathComponent, privacy: .public)")
        case .failure(let error):
            log.error("External folder unavailable: \(error.localizedDescription, privacy: .public)")
            state = .unavailable(error.localizedDescription)
        }
        // A folder chosen while this was resolving: resolve that one instead.
        if defaults.data(forKey: Self.bookmarkKey) != data {
            isResolving = false
            await resolve()
        }
    }

    /// Saves a folder from the document picker and makes it active. Returns a message on failure, when
    /// the previous setting is left as it was.
    func choose(_ url: URL) async -> String? {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        if RecoveryStore.isSamePath(url, StorageLocation.libraryDirectory) {
            useLocal()
            return nil
        }
        do {
            let data = try Self.makeBookmark(url)
            defaults.set(data, forKey: Self.bookmarkKey)
            defaults.set(url.lastPathComponent, forKey: Self.nameKey)
        } catch {
            log.error("Bookmark creation failed: \(error.localizedDescription, privacy: .public)")
            return "Couldn't remember that folder. \(error.localizedDescription)"
        }
        hasExternalPreference = true
        folderName = url.lastPathComponent
        await resolve()
        return nil
    }

    /// Back to On My iPhone. Nothing is moved or deleted.
    func useLocal() {
        endAccess()
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.removeObject(forKey: Self.nameKey)
        hasExternalPreference = false
        folderName = nil
        state = .local
    }

    /// The folder stopped answering (for example, a listing failed). Keeps the preference.
    func markUnavailable(_ reason: String) {
        guard activeFolder != nil else { return }
        endAccess()
        state = .unavailable(reason)
    }

    private func endAccess() {
        if activeFolder != nil {
            willChangeFolder?()
        }
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
    }

    // MARK: - Bookmarks

    struct ResolvedFolder: Sendable {
        var url: URL
        var accessStarted: Bool
        /// A new bookmark, when the old one was stale.
        var refreshedBookmark: Data?
    }

    /// `.minimalBookmark`: `.withSecurityScope` is macOS-only (SPEC §5).
    nonisolated static func makeBookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Resolves a bookmark, starts access and checks the folder is reachable. On failure no access is
    /// left open.
    nonisolated static func resolveBookmark(_ data: Data) -> Result<ResolvedFolder, Error> {
        do {
            var isStale = false
            let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale)
            let started = url.startAccessingSecurityScopedResource()
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                guard values.isDirectory == true else { throw StorageError.notAFolder }
                var refreshed: Data?
                if isStale {
                    do {
                        refreshed = try makeBookmark(url)
                    } catch {
                        // The stale bookmark still resolved; try again next launch.
                        Logger(subsystem: "com.lukehaney.recorder", category: "storage")
                            .error("Stale bookmark not refreshed: \(error.localizedDescription, privacy: .public)")
                    }
                }
                return .success(ResolvedFolder(url: url, accessStarted: started, refreshedBookmark: refreshed))
            } catch {
                if started { url.stopAccessingSecurityScopedResource() }
                throw error
            }
        } catch {
            return .failure(error)
        }
    }
}

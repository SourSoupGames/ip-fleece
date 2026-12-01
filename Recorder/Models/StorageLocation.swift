import Foundation

/// Local storage locations (SPEC §5, §6). The external folder arrives in phase 5.
enum StorageLocation {
    /// The library: `Documents/`, visible in Files as On My iPhone → Recorder.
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

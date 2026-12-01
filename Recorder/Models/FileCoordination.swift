import Foundation

/// Coordinated file operations (SPEC §5). Every library read and write goes through here, so an
/// external folder (iCloud Drive or another file provider) sees each change. Each operation is a single
/// coordinated call, never nested inside another one. Call these off the main thread.
enum FileCoordination {
    enum CoordinationError: LocalizedError {
        case accessorNotRun

        var errorDescription: String? { "The file system didn't grant access to the file." }
    }

    static func read<T>(_ url: URL, options: NSFileCoordinator.ReadingOptions = [],
                        _ accessor: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try accessor(url) }
        }
        return try unwrap(result, coordinationError)
    }

    static func write<T>(_ url: URL, options: NSFileCoordinator.WritingOptions = [],
                         _ accessor: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try accessor(url) }
        }
        return try unwrap(result, coordinationError)
    }

    /// Lists a directory without asking the provider to download anything.
    static func contents(of directory: URL, keys: [URLResourceKey]) throws -> [URL] {
        try read(directory, options: .immediatelyAvailableMetadataOnly) { directory in
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)
        }
    }

    /// Moves without overwriting: `moveItem` throws `fileWriteFileExists` for an existing destination.
    static func move(_ source: URL, to destination: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: source, options: .forMoving,
                               writingItemAt: destination, options: .forReplacing,
                               error: &coordinationError) { from, to in
            result = Result {
                coordinator.item(at: from, willMoveTo: to)
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            }
        }
        try unwrap(result, coordinationError)
    }

    /// Copies without overwriting: `copyItem` throws `fileWriteFileExists` for an existing destination.
    static func copy(_ source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [],
                                       writingItemAt: destination, options: .forReplacing,
                                       error: &coordinationError) { from, to in
            result = Result { try FileManager.default.copyItem(at: from, to: to) }
        }
        try unwrap(result, coordinationError)
    }

    static func remove(_ url: URL) throws {
        try write(url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }

    /// Byte-for-byte comparison. Not coordinated itself: call it inside a coordinated read.
    static func sameContents(_ a: URL, _ b: URL) throws -> Bool {
        let sizeA = try a.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let sizeB = try b.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard sizeA != nil, sizeA == sizeB else { return false }
        let handleA = try FileHandle(forReadingFrom: a)
        defer { closeQuietly(handleA) }
        let handleB = try FileHandle(forReadingFrom: b)
        defer { closeQuietly(handleB) }
        while true {
            let chunkA = try handleA.read(upToCount: 1 << 20) ?? Data()
            let chunkB = try handleB.read(upToCount: 1 << 20) ?? Data()
            if chunkA != chunkB { return false }
            if chunkA.isEmpty { return true }
        }
    }

    private static func closeQuietly(_ handle: FileHandle) {
        do {
            try handle.close()
        } catch {
            // A read-only handle has nothing to flush; a failed close loses nothing.
        }
    }

    private static func unwrap<T>(_ result: Result<T, Error>?, _ coordinationError: NSError?) throws -> T {
        if let coordinationError { throw coordinationError }
        guard let result else { throw CoordinationError.accessorNotRun }
        return try result.get()
    }
}

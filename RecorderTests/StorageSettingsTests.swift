import XCTest
@testable import Recorder

/// Bookmark resolution and the fallback to local storage (SPEC §5). A temp folder stands in for the
/// picked folder; it needs no security scope, so `startAccessing…` returns false, which is allowed.
@MainActor
final class StorageSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUpWithError() throws {
        suiteName = "StorageSettingsTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        folder = FileManager.default.temporaryDirectory.appending(path: "StorageSettingsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func isUnavailable(_ state: StorageSettings.State) -> Bool {
        if case .unavailable = state { return true }
        return false
    }

    func testNoBookmarkIsLocal() async {
        let settings = StorageSettings(defaults: defaults)
        await settings.resolve()
        XCTAssertEqual(settings.state, .local)
        XCTAssertFalse(settings.hasExternalPreference)
    }

    func testValidBookmarkResolvesToTheFolder() async throws {
        defaults.set(try StorageSettings.makeBookmark(folder), forKey: StorageSettings.bookmarkKey)
        let settings = StorageSettings(defaults: defaults)
        await settings.resolve()
        let active = try XCTUnwrap(settings.activeFolder)
        XCTAssertTrue(RecoveryStore.isSamePath(active, folder))
    }

    func testUnreadableBookmarkFallsBackAndKeepsThePreference() async {
        let garbage = Data("not a bookmark".utf8)
        defaults.set(garbage, forKey: StorageSettings.bookmarkKey)
        let settings = StorageSettings(defaults: defaults)
        await settings.resolve()
        XCTAssertTrue(isUnavailable(settings.state))
        XCTAssertNil(settings.activeFolder)
        XCTAssertTrue(settings.hasExternalPreference)
        XCTAssertEqual(defaults.data(forKey: StorageSettings.bookmarkKey), garbage)
    }

    func testBookmarkToAMissingFolderFallsBackAndKeepsThePreference() async throws {
        let bookmark = try StorageSettings.makeBookmark(folder)
        defaults.set(bookmark, forKey: StorageSettings.bookmarkKey)
        try FileManager.default.removeItem(at: folder)
        let settings = StorageSettings(defaults: defaults)
        await settings.resolve()
        XCTAssertNil(settings.activeFolder)
        XCTAssertTrue(settings.hasExternalPreference)
        XCTAssertNotNil(defaults.data(forKey: StorageSettings.bookmarkKey))
    }

    func testChooseThenUseLocal() async {
        let settings = StorageSettings(defaults: defaults)
        let failure = await settings.choose(folder)
        XCTAssertNil(failure)
        XCTAssertNotNil(settings.activeFolder)
        XCTAssertEqual(settings.folderName, folder.lastPathComponent)

        var released = false
        settings.willChangeFolder = { released = true }
        settings.useLocal()
        XCTAssertTrue(released)
        XCTAssertEqual(settings.state, .local)
        XCTAssertNil(defaults.data(forKey: StorageSettings.bookmarkKey))
    }

    func testChoosingTheAppsOwnFolderStaysLocal() async {
        let settings = StorageSettings(defaults: defaults)
        _ = await settings.choose(StorageLocation.libraryDirectory)
        XCTAssertEqual(settings.state, .local)
        XCTAssertNil(defaults.data(forKey: StorageSettings.bookmarkKey))
    }
}

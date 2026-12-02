import XCTest
@testable import Recorder

final class RecordingTagsTests: XCTestCase {
    func testTwelveDistinctColoursAndStableDefault() throws {
        var tags = RecordingTags()
        XCTAssertEqual(tags.tag(for: "new").name, "Demo")
        XCTAssertEqual(Set(RecordingTags.palette).count, 12)
        for id in RecordingTags.palette.indices.dropFirst() {
            XCTAssertEqual(tags.nextFreeID, id)
            try tags.rename(id, to: "Tag \(id)")
        }
        XCTAssertNil(tags.nextFreeID)
        XCTAssertEqual(tags.active.count, 12)
        try tags.rename(0, to: "Ideas")
        XCTAssertEqual(tags.tag(for: "new").name, "Ideas")
        XCTAssertThrowsError(try tags.rename(2, to: " TAG 1 "))
        XCTAssertThrowsError(try tags.rename(2, to: "   "))
        XCTAssertThrowsError(try tags.rename(12, to: "No slot"))
    }

    func testAssignmentRenameAndFiltersRoundTrip() throws {
        var tags = RecordingTags()
        try tags.rename(1, to: " Band ")
        tags.assign(1, to: "old")
        XCTAssertTrue(tags.move(from: "old", to: "new"))
        XCTAssertEqual(tags.tag(for: "old").name, "Demo")
        try tags.rename(1, to: "Rehearsal")
        tags.setShown(1, false)

        let data = try JSONEncoder().encode(tags)
        var restored = try JSONDecoder().decode(RecordingTags.self, from: data)
        XCTAssertEqual(restored.tag(for: "new").name, "Rehearsal")
        XCTAssertFalse(restored.isShown(1))
        XCTAssertTrue(restored.isShown(0))
        XCTAssertTrue(restored.hasFilter)
        restored.showAll()
        XCTAssertFalse(restored.hasFilter)
        restored.assign(0, to: "new")
        XCTAssertEqual(restored.tag(for: "new").name, "Demo")
    }
}

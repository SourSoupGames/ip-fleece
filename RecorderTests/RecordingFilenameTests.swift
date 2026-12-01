import XCTest
@testable import Recorder

final class RecordingFilenameTests: XCTestCase {
    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.autoupdatingCurrent
        let components = DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)
        return try XCTUnwrap(calendar.date(from: components))
    }

    func testFormatsSpecExamples() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        XCTAssertEqual(RecordingFilename.name(date: start), "2026-12-01 09-26-00.m4a")
        XCTAssertEqual(RecordingFilename.name(date: start, title: "Honeycombs"), "2026-12-01 09-26-00 - Honeycombs.m4a")
        XCTAssertEqual(RecordingFilename.name(date: start, suffix: 2), "2026-12-01 09-26-00 (2).m4a")
        XCTAssertEqual(RecordingFilename.name(date: start, suffix: 2, title: "Acoustic guitar idea"),
                       "2026-12-01 09-26-00 (2) - Acoustic guitar idea.m4a")
        XCTAssertEqual(RecordingFilename.name(date: start, suffix: 1), "2026-12-01 09-26-00.m4a")
        XCTAssertEqual(RecordingFilename.name(date: start, title: ""), "2026-12-01 09-26-00.m4a")
    }

    func testParseRoundTrip() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        XCTAssertEqual(RecordingFilename.parse("2026-12-01 09-26-00.m4a"),
                       .init(date: start, suffix: nil, title: nil))
        XCTAssertEqual(RecordingFilename.parse("2026-12-01 09-26-00 - Honeycombs.m4a"),
                       .init(date: start, suffix: nil, title: "Honeycombs"))
        XCTAssertEqual(RecordingFilename.parse("2026-12-01 09-26-00 (2).m4a"),
                       .init(date: start, suffix: 2, title: nil))
        XCTAssertEqual(RecordingFilename.parse("2026-12-01 09-26-00 (2) - Acoustic guitar idea.m4a"),
                       .init(date: start, suffix: 2, title: "Acoustic guitar idea"))
    }

    func testParseDoesNotSplitOnHyphens() throws {
        let parsed = try XCTUnwrap(RecordingFilename.parse("2026-12-01 09-26-00 - A - B-side.v2.m4a"))
        XCTAssertEqual(parsed.title, "A - B-side.v2")
        XCTAssertNil(parsed.suffix)
    }

    func testParseRejectsNonCanonicalNames() {
        for name in ["Voice 001.m4a",
                     "2026-13-01 09-26-00.m4a",
                     "2026-12-01 09-26-00 (1).m4a",
                     "2026-12-01 09-26-00 (x).m4a",
                     "2026-12-01 09-26-00x.m4a",
                     "2026-12-01 09-26-00 - .m4a",
                     "2026-12-01 9-26-00.m4a",
                     "noextension"] {
            XCTAssertNil(RecordingFilename.parse(name), name)
        }
    }

    func testUniqueNameIsCaseInsensitiveAndPlacesSuffixBeforeTitle() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        XCTAssertEqual(RecordingFilename.uniqueName(date: start, existingNames: []), "2026-12-01 09-26-00.m4a")
        XCTAssertEqual(RecordingFilename.uniqueName(date: start, existingNames: ["2026-12-01 09-26-00.M4A"]),
                       "2026-12-01 09-26-00 (2).m4a")
        XCTAssertEqual(RecordingFilename.uniqueName(date: start,
                                                    existingNames: ["2026-12-01 09-26-00.m4a", "2026-12-01 09-26-00 (2).m4a"]),
                       "2026-12-01 09-26-00 (3).m4a")
        XCTAssertEqual(RecordingFilename.uniqueName(date: start, title: "Idea",
                                                    existingNames: ["2026-12-01 09-26-00 - idea.m4a"]),
                       "2026-12-01 09-26-00 (2) - Idea.m4a")
    }

    func testWorkingNames() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        let name = RecordingFilename.uniqueName(date: start, fileExtension: RecordingFilename.workingExtension,
                                                existingNames: ["2026-12-01 09-26-00.recording.m4a"])
        XCTAssertEqual(name, "2026-12-01 09-26-00 (2).recording.m4a")
        XCTAssertTrue(RecordingFilename.isWorkingName(name))
        XCTAssertFalse(RecordingFilename.isWorkingName("2026-12-01 09-26-00.m4a"))
        XCTAssertEqual(RecordingFilename.parseWorkingName(name), .init(date: start, suffix: 2, title: nil))
        XCTAssertNil(RecordingFilename.parseWorkingName("2026-12-01 09-26-00.m4a"))
    }
}

final class RecorderLogicTests: XCTestCase {
    func testMeterMapping() {
        XCTAssertEqual(MeterMath.normalized(0), 1)
        XCTAssertEqual(MeterMath.normalized(-60), 0)
        XCTAssertEqual(MeterMath.normalized(-30), 0.5, accuracy: 0.0001)
        XCTAssertEqual(MeterMath.normalized(-160), 0)
        XCTAssertEqual(MeterMath.normalized(3), 1)
        XCTAssertEqual(MeterMath.normalized(-.infinity), 0)
        XCTAssertEqual(MeterMath.normalized(.nan), 0)
    }

    func testElapsedFormat() {
        XCTAssertEqual(ElapsedTimeFormat.string(0), "00:00.0")
        XCTAssertEqual(ElapsedTimeFormat.string(4.29), "00:04.2")
        XCTAssertEqual(ElapsedTimeFormat.string(754.5), "12:34.5")
        XCTAssertEqual(ElapsedTimeFormat.string(3723.4), "1:02:03.4")
        XCTAssertEqual(ElapsedTimeFormat.string(-1), "00:00.0")
        XCTAssertEqual(ElapsedTimeFormat.string(.nan), "00:00.0")
    }

    func testDimmedPrefix() {
        XCTAssertEqual(ElapsedTimeFormat.dimmedPrefixLength("00:04.2"), 4)
        XCTAssertEqual(ElapsedTimeFormat.dimmedPrefixLength("00:00.0"), 4)
        XCTAssertEqual(ElapsedTimeFormat.dimmedPrefixLength("00:10.6"), 3)
        XCTAssertEqual(ElapsedTimeFormat.dimmedPrefixLength("12:34.5"), 0)
        XCTAssertEqual(ElapsedTimeFormat.dimmedPrefixLength("1:02:03.4"), 0)
    }
}

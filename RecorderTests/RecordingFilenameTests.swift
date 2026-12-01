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

    // MARK: - Parsing other formats and non-canonical names

    func testParsesOtherAudioExtensions() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        XCTAssertEqual(RecordingFilename.parse("2026-12-01 09-26-00 - Take.wav"), .init(date: start, suffix: nil, title: "Take"))
        XCTAssertEqual(RecordingFilename.parse("2026-12-01 09-26-00 (3).MP3"), .init(date: start, suffix: 3, title: nil))
    }

    func testNonCanonicalDisplayInfoUsesBaseFilenameAndFallbackDate() throws {
        let fallback = try date(2025, 6, 20, 17, 14, 0)
        let info = RecordingFilename.displayInfo(filename: "Voice 251208_121138.m4a", fallbackDate: fallback)
        XCTAssertEqual(info, .init(date: fallback, title: "Voice 251208_121138", suffix: nil, isCanonical: false))

        let dotted = RecordingFilename.displayInfo(filename: "band.practice.v2.wav", fallbackDate: fallback)
        XCTAssertEqual(dotted.title, "band.practice.v2")
    }

    func testCanonicalDisplayInfo() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        let info = RecordingFilename.displayInfo(filename: "2026-12-01 09-26-00 (2).m4a", fallbackDate: .distantPast)
        XCTAssertEqual(info, .init(date: start, title: nil, suffix: 2, isCanonical: true))
    }

    func testBaseNameAndExtension() {
        XCTAssertEqual(RecordingFilename.baseName(of: "a.b.m4a"), "a.b")
        XCTAssertEqual(RecordingFilename.fileExtension(of: "a.b.WAV"), "WAV")
        XCTAssertEqual(RecordingFilename.baseName(of: "noext"), "noext")
        XCTAssertEqual(RecordingFilename.fileExtension(of: "noext"), "")
        XCTAssertEqual(RecordingFilename.baseName(of: ".hidden"), ".hidden")
    }

    // MARK: - Sanitising

    func testSanitisingStripsReservedCharacters() {
        XCTAssertEqual(RecordingFilename.sanitizedTitle(#"a/b\c:d*e?f"g<h>i|j"#), "abcdefghij")
    }

    func testSanitisingStripsControlCharactersAndLineBreaks() {
        XCTAssertEqual(RecordingFilename.sanitizedTitle("Verse\nChorus\tBridge\u{0}\u{7F}\u{2028}"), "VerseChorusBridge")
    }

    func testSanitisingTrimsLeadingWhitespaceAndTrailingSpacesAndDots() {
        XCTAssertEqual(RecordingFilename.sanitizedTitle("   Honeycombs . . ..  "), "Honeycombs")
        XCTAssertEqual(RecordingFilename.sanitizedTitle("v1.2 mix"), "v1.2 mix")
    }

    func testSanitisingEmptyResultsAreNil() {
        for input in ["", "   ", "...", " . . ", "///", "\n\t", "?*"] {
            XCTAssertNil(RecordingFilename.sanitizedTitle(input), input.debugDescription)
        }
    }

    func testSanitisingBlocksPathTraversal() {
        XCTAssertNil(RecordingFilename.sanitizedTitle("../"))
        XCTAssertNil(RecordingFilename.sanitizedTitle("../.."))
        let title = RecordingFilename.sanitizedTitle("../../Library/Preferences/x")
        XCTAssertEqual(title, "....LibraryPreferencesx")
        XCTAssertFalse(title?.contains("/") ?? true)
    }

    func testSanitisingKeepsUnicode() {
        XCTAssertEqual(RecordingFilename.sanitizedTitle("Café – idée 🎸"), "Café – idée 🎸")
        XCTAssertEqual(RecordingFilename.sanitizedTitle("日本語のデモ"), "日本語のデモ")
        // Zero-width joiner sequences stay whole.
        XCTAssertEqual(RecordingFilename.sanitizedTitle("👨‍👩‍👧 jam"), "👨‍👩‍👧 jam")
    }

    func testSanitisingCapsLengthWithoutSplittingCharacters() throws {
        let long = String(repeating: "a", count: 200)
        XCTAssertEqual(RecordingFilename.sanitizedTitle(long)?.count, RecordingFilename.maxTitleLength)

        // Decomposed accents are 3 bytes each, so the byte cap applies first; no accent is orphaned.
        let accents = String(repeating: "e\u{301}", count: 150)
        let cappedAccents = try XCTUnwrap(RecordingFilename.sanitizedTitle(accents))
        XCTAssertLessThanOrEqual(cappedAccents.count, RecordingFilename.maxTitleLength)
        XCTAssertLessThanOrEqual(cappedAccents.utf8.count, RecordingFilename.maxTitleUTF8Bytes)
        XCTAssertEqual(cappedAccents.unicodeScalars.last, "\u{301}")
        XCTAssertTrue(cappedAccents.allSatisfy { $0 == "e\u{301}" })

        let emoji = String(repeating: "👨‍👩‍👧", count: 150)
        let cappedEmoji = try XCTUnwrap(RecordingFilename.sanitizedTitle(emoji))
        XCTAssertLessThanOrEqual(cappedEmoji.utf8.count, RecordingFilename.maxTitleUTF8Bytes)
        XCTAssertTrue(cappedEmoji.allSatisfy { $0 == "👨‍👩‍👧" })

        // Truncation can expose a trailing space, which is trimmed again.
        let spaced = String(repeating: "a", count: 119) + " b"
        XCTAssertEqual(RecordingFilename.sanitizedTitle(spaced), String(repeating: "a", count: 119))
    }

    // MARK: - Renaming

    func testRenameKeepsDateSuffixAndExtension() throws {
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00.m4a", newTitle: "Honeycombs",
                                                     fallbackDate: .distantPast, existingNames: ["2026-12-01 09-26-00.m4a"]),
                       "2026-12-01 09-26-00 - Honeycombs.m4a")
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 (2) - Old.m4a", newTitle: "New",
                                                     fallbackDate: .distantPast, existingNames: []),
                       "2026-12-01 09-26-00 (2) - New.m4a")
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 - Old.wav", newTitle: "New",
                                                     fallbackDate: .distantPast, existingNames: []),
                       "2026-12-01 09-26-00 - New.wav")
    }

    func testRenameWithEmptyTitleRevertsToDateOnly() {
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 - Honeycombs.m4a", newTitle: "  ",
                                                     fallbackDate: .distantPast, existingNames: []),
                       "2026-12-01 09-26-00.m4a")
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 (2) - Honeycombs.m4a", newTitle: "",
                                                     fallbackDate: .distantPast, existingNames: []),
                       "2026-12-01 09-26-00 (2).m4a")
    }

    func testRenameResolvesCollisionsWithoutOverwriting() {
        let existing = ["2026-12-01 09-26-00.m4a", "2026-12-01 09-26-00 (2).m4a", "2026-12-01 09-26-00 (2) - idea.m4a"]
        // Reverting to the date-only name collides with the other date-only file.
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 - Idea.m4a", newTitle: "",
                                                     fallbackDate: .distantPast,
                                                     existingNames: existing + ["2026-12-01 09-26-00 - Idea.m4a"]),
                       "2026-12-01 09-26-00 (3).m4a")
        // Same title as another file with the same date and suffix, compared case-insensitively.
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 (2).m4a", newTitle: "Idea",
                                                     fallbackDate: .distantPast, existingNames: existing),
                       "2026-12-01 09-26-00 - Idea.m4a")
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00 (2).m4a", newTitle: "Idea",
                                                     fallbackDate: .distantPast,
                                                     existingNames: existing + ["2026-12-01 09-26-00 - IDEA.m4a"]),
                       "2026-12-01 09-26-00 (3) - Idea.m4a")
    }

    func testRenameIgnoresTheFileItselfAndAllowsCaseOnlyChanges() {
        let name = "2026-12-01 09-26-00 - idea.m4a"
        XCTAssertEqual(RecordingFilename.renamedName(for: name, newTitle: "idea", fallbackDate: .distantPast,
                                                     existingNames: [name]), name)
        XCTAssertEqual(RecordingFilename.renamedName(for: name, newTitle: "Idea", fallbackDate: .distantPast,
                                                     existingNames: [name]),
                       "2026-12-01 09-26-00 - Idea.m4a")
    }

    func testRenameConvertsNonCanonicalNameUsingFallbackDate() throws {
        let fallback = try date(2025, 6, 20, 17, 14, 5)
        XCTAssertEqual(RecordingFilename.renamedName(for: "Voice 001.m4a", newTitle: "Riff", fallbackDate: fallback,
                                                     existingNames: ["Voice 001.m4a"]),
                       "2025-06-20 17-14-05 - Riff.m4a")
        XCTAssertEqual(RecordingFilename.renamedName(for: "Voice 001.WAV", newTitle: "", fallbackDate: fallback,
                                                     existingNames: ["2025-06-20 17-14-05.wav"]),
                       "2025-06-20 17-14-05 (2).WAV")
    }

    func testRenameSanitisesTheTitle() {
        XCTAssertEqual(RecordingFilename.renamedName(for: "2026-12-01 09-26-00.m4a", newTitle: "../a/b: c?",
                                                     fallbackDate: .distantPast, existingNames: []),
                       "2026-12-01 09-26-00 - ..ab c.m4a")
    }

    func testRenamedNamesRoundTripThroughTheParser() throws {
        let renamed = RecordingFilename.renamedName(for: "2026-12-01 09-26-00 (2).m4a", newTitle: "A - B (3)",
                                                    fallbackDate: .distantPast, existingNames: [])
        let parsed = try XCTUnwrap(RecordingFilename.parse(renamed))
        XCTAssertEqual(parsed.suffix, 2)
        XCTAssertEqual(parsed.title, "A - B (3)")
    }

    // MARK: - Collisions and normalisation

    func testComparisonTreatsNFCAndNFDAsTheSameName() throws {
        let start = try date(2026, 12, 1, 9, 26, 0)
        let nfd = "2026-12-01 09-26-00 - Cafe\u{301}.m4a"
        XCTAssertEqual(RecordingFilename.uniqueName(date: start, title: "Caf\u{E9}", existingNames: [nfd]),
                       "2026-12-01 09-26-00 (2) - Caf\u{E9}.m4a")
    }

    func testAvailableNameKeepsAFreeNameAndOtherwiseBumps() {
        XCTAssertEqual(RecordingFilename.availableName(for: "2026-12-01 09-26-00 (2).m4a", existingNames: []),
                       "2026-12-01 09-26-00 (2).m4a")
        XCTAssertEqual(RecordingFilename.availableName(for: "2026-12-01 09-26-00 - Idea.m4a",
                                                       existingNames: ["2026-12-01 09-26-00 - IDEA.m4a"]),
                       "2026-12-01 09-26-00 (2) - Idea.m4a")
        XCTAssertEqual(RecordingFilename.availableName(for: "Voice 001.m4a",
                                                       existingNames: ["voice 001.m4a", "Voice 001 (2).m4a"]),
                       "Voice 001 (3).m4a")
    }

    // MARK: - Display

    func testDisplayDateUses24HourClockToTheMinute() throws {
        let formatter = DisplayDateFormatter(locale: Locale(identifier: "en_GB"), timeZone: .autoupdatingCurrent)
        XCTAssertEqual(formatter.dateAndTime(try date(2026, 12, 1, 9, 26, 59)), "1 December 2026 · 09:26")
        XCTAssertEqual(formatter.dateAndTime(try date(2026, 12, 1, 21, 5, 0)), "1 December 2026 · 21:05")
        XCTAssertEqual(formatter.month(try date(2026, 12, 1, 9, 26, 0)), "December 2026")

        let us = DisplayDateFormatter(locale: Locale(identifier: "en_US"), timeZone: .autoupdatingCurrent)
        XCTAssertTrue(us.dateAndTime(try date(2026, 12, 1, 21, 5, 0)).hasSuffix("· 21:05"))
    }

    func testDurationFormat() {
        XCTAssertEqual(DurationFormat.string(14.9), "00:14")
        XCTAssertEqual(DurationFormat.string(2443), "40:43")
        XCTAssertEqual(DurationFormat.string(4393), "01:13:13")
        XCTAssertEqual(DurationFormat.string(.nan), "00:00")
        XCTAssertEqual(DurationFormat.string(-3), "00:00")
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

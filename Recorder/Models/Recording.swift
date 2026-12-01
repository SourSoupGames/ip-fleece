import Foundation

/// One audio file in the library, as listed by the last refresh (SPEC §1, §4, §5).
struct Recording: Identifiable, Equatable, Sendable {
    enum Metadata: Equatable, Sendable {
        case loading
        case loaded(duration: TimeInterval)
        case failed(String)

        var duration: TimeInterval? {
            if case .loaded(let duration) = self { return duration }
            return nil
        }
    }

    /// Stable for the session, including across renames, so the player can follow a file.
    let id: UUID
    var url: URL
    var filename: String
    /// From the filename, or for a non-canonical file its creation date (falling back to modification).
    var date: Date
    /// The user's title, or the base filename for a non-canonical file. Nil for an unnamed recording.
    var title: String?
    var suffix: Int?
    var isCanonical: Bool
    var fileSize: Int64
    var modificationDate: Date?
    var metadata: Metadata
    var availability: FileAvailability

    init(id: UUID, file: LibraryFile, metadata: Metadata) {
        self.id = id
        url = file.url
        filename = file.filename
        fileSize = file.size
        modificationDate = file.modificationDate
        availability = file.availability
        self.metadata = metadata
        let info = RecordingFilename.displayInfo(filename: file.filename, fallbackDate: file.fallbackDate)
        date = info.date
        title = info.title
        suffix = info.suffix
        isCanonical = info.isCanonical
    }

    var metadataKey: MetadataKey {
        MetadataKey(path: url.path(percentEncoded: false), modificationDate: modificationDate, size: fileSize)
    }

    /// Unnamed recordings always show their date as the title, plus the collision suffix so otherwise
    /// identical dates can be told apart.
    func displayTitle(_ formatter: DisplayDateFormatter = .current) -> String {
        if let title { return title }
        let dateText = formatter.dateAndTime(date)
        if let suffix { return "\(dateText) (\(suffix))" }
        return dateText
    }

    /// The date line, shown when "Show dates" is on. Nil for an unnamed recording, whose title is
    /// already its date.
    func secondaryText(_ formatter: DisplayDateFormatter = .current) -> String? {
        guard title != nil else { return nil }
        return formatter.dateAndTime(date)
    }
}

/// Identifies a file's contents for the duration cache: a changed path, modification date or size
/// means the metadata must be loaded again.
struct MetadataKey: Hashable, Sendable {
    var path: String
    var modificationDate: Date?
    var size: Int64
}

extension RecordingFilename {
    struct DisplayInfo: Equatable {
        var date: Date
        var title: String?
        var suffix: Int?
        var isCanonical: Bool
    }

    /// What a library row shows for `filename` (SPEC §4). Non-canonical files use the base filename as
    /// the title and `fallbackDate` as the date.
    static func displayInfo(filename: String, fallbackDate: Date) -> DisplayInfo {
        if let parsed = parse(filename) {
            return DisplayInfo(date: parsed.date, title: parsed.title, suffix: parsed.suffix, isCanonical: true)
        }
        return DisplayInfo(date: fallbackDate, title: baseName(of: filename), suffix: nil, isCanonical: false)
    }
}

/// User-facing dates: the day in the user's locale, the time always 24-hour to the minute, for example
/// "1 December 2026 · 09:26".
final class DisplayDateFormatter: @unchecked Sendable {
    static let current = DisplayDateFormatter(locale: .autoupdatingCurrent, timeZone: .autoupdatingCurrent)

    // DateFormatter is thread-safe for formatting on iOS 7 and later.
    private let day: DateFormatter
    private let time: DateFormatter
    private let monthFormatter: DateFormatter

    init(locale: Locale, timeZone: TimeZone) {
        day = DateFormatter()
        day.locale = locale
        day.timeZone = timeZone
        day.setLocalizedDateFormatFromTemplate("dMMMMy")

        time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.timeZone = timeZone
        time.dateFormat = "HH:mm"

        monthFormatter = DateFormatter()
        monthFormatter.locale = locale
        monthFormatter.timeZone = timeZone
        monthFormatter.setLocalizedDateFormatFromTemplate("MMMMy")
    }

    func dateAndTime(_ date: Date) -> String {
        "\(day.string(from: date)) · \(time.string(from: date))"
    }

    /// Section headers: "December 2026".
    func month(_ date: Date) -> String {
        monthFormatter.string(from: date)
    }
}

/// Durations as `MM:SS`, or `HH:MM:SS` from one hour (as in the design reference).
enum DurationFormat {
    static func string(_ interval: TimeInterval) -> String {
        let safe = interval.isFinite && interval > 0 ? interval : 0
        let total = Int(safe.rounded(.down))
        let hours = total / 3600
        let minutes = (total / 60) % 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

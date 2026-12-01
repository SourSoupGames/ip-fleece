import Foundation

/// Canonical recording names (SPEC §4):
///   `2026-12-01 09-26-00.m4a`
///   `2026-12-01 09-26-00 (2).m4a`
///   `2026-12-01 09-26-00 - Title.m4a`
///   `2026-12-01 09-26-00 (2) - Title.m4a`
/// The filename is the source of truth for the capture date and title.
enum RecordingFilename {
    static let audioExtension = "m4a"
    /// Working files in the Recovery directory: `<date>[ (n)].recording.m4a`.
    static let workingExtension = "recording.m4a"

    /// Length of `yyyy-MM-dd HH-mm-ss`.
    static let datePrefixLength = 19

    /// The single formatter used for both formatting and parsing. Fixed locale and calendar so
    /// names never depend on the user's region settings; local time zone, tracking changes.
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter
    }()

    struct Parsed: Equatable {
        var date: Date
        var suffix: Int?
        var title: String?
    }

    static func datePrefix(for date: Date) -> String {
        formatter.string(from: date)
    }

    /// Builds a name. `suffix` values below 2 are omitted; an empty title is omitted.
    static func name(date: Date, suffix: Int? = nil, title: String? = nil, fileExtension: String = audioExtension) -> String {
        var base = datePrefix(for: date)
        if let suffix, suffix >= 2 {
            base += " (\(suffix))"
        }
        if let title, !title.isEmpty {
            base += " - \(title)"
        }
        return base + "." + fileExtension
    }

    /// First name for `date` not present in `existingNames`, compared case- and
    /// normalisation-insensitively. Only reserves by checking; callers must still create or move
    /// without overwriting.
    static func uniqueName(date: Date, title: String? = nil, fileExtension: String = audioExtension, existingNames: [String]) -> String {
        let taken = Set(existingNames.map(comparisonKey))
        var suffix = 1
        while true {
            let candidate = name(date: date, suffix: suffix, title: title, fileExtension: fileExtension)
            if !taken.contains(comparisonKey(candidate)) {
                return candidate
            }
            suffix += 1
        }
    }

    static func comparisonKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Parses a canonical library filename (any audio extension). Returns nil for non-canonical names.
    static func parse(_ filename: String) -> Parsed? {
        guard let dot = filename.lastIndex(of: ".") else { return nil }
        return parseBase(filename[..<dot])
    }

    /// Parses a working filename such as `2026-12-01 09-26-00 (2).recording.m4a`.
    static func parseWorkingName(_ filename: String) -> Parsed? {
        let suffix = "." + workingExtension
        guard filename.lowercased().hasSuffix(suffix) else { return nil }
        return parseBase(filename.dropLast(suffix.count))
    }

    static func isWorkingName(_ filename: String) -> Bool {
        filename.lowercased().hasSuffix("." + workingExtension)
    }

    // MARK: - Titles and renaming

    /// Longest title, in characters (grapheme clusters).
    static let maxTitleLength = 120
    /// Keeps the whole filename well inside the 255-byte limit even for multi-byte titles.
    static let maxTitleUTF8Bytes = 200
    private static let forbiddenTitleCharacters: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]

    /// Cleans a user-typed title (SPEC §4). Strips path separators and other reserved characters,
    /// control characters and line breaks, leading whitespace and trailing whitespace or dots, then caps
    /// the length. Returns nil when nothing usable is left, meaning "date-only name".
    static func sanitizedTitle(_ raw: String) -> String? {
        // Remove control and line/paragraph separators at the scalar level. Format characters (Cf) such
        // as the zero-width joiner are kept, so emoji sequences survive.
        let scalars = raw.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
        var title = String(String.UnicodeScalarView(scalars))
        title.removeAll { forbiddenTitleCharacters.contains($0) }
        title = trimmed(title)

        if title.count > maxTitleLength {
            title = trimmed(String(title.prefix(maxTitleLength)))
        }
        while title.utf8.count > maxTitleUTF8Bytes {
            title.removeLast()
            title = trimmed(title)
        }
        return title.isEmpty ? nil : title
    }

    private static func trimmed(_ text: String) -> String {
        var result = Substring(text)
        while let first = result.first, first.isWhitespace {
            result.removeFirst()
        }
        while let last = result.last, last.isWhitespace || last == "." {
            result.removeLast()
        }
        return String(result)
    }

    /// The filename after renaming `filename` to `newTitle` (SPEC §4). Keeps the date, the existing
    /// ` (n)` suffix and the extension; an empty title gives the date-only name. A non-canonical file
    /// becomes canonical using `fallbackDate`. If the result collides with another name in
    /// `existingNames` (the file itself is ignored), the next free suffix is used. Returns `filename`
    /// unchanged when nothing would change.
    static func renamedName(for filename: String, newTitle: String, fallbackDate: Date, existingNames: [String]) -> String {
        let parsed = parse(filename)
        let fileExtension = self.fileExtension(of: filename)
        let date = parsed?.date ?? fallbackDate
        let title = sanitizedTitle(newTitle)
        let selfKey = comparisonKey(filename)
        let others = existingNames.filter { comparisonKey($0) != selfKey }
        let taken = Set(others.map(comparisonKey))

        let preferred = name(date: date, suffix: parsed?.suffix, title: title, fileExtension: fileExtension)
        if preferred == filename || !taken.contains(comparisonKey(preferred)) {
            return preferred
        }
        return uniqueName(date: date, title: title, fileExtension: fileExtension, existingNames: others)
    }

    /// `filename` if it's free in `existingNames`, otherwise the nearest free variant: the next
    /// ` (n)` suffix for a canonical name, or `base (n).ext` for any other name. Used when restoring.
    static func availableName(for filename: String, existingNames: [String]) -> String {
        let taken = Set(existingNames.map(comparisonKey))
        guard taken.contains(comparisonKey(filename)) else { return filename }
        let fileExtension = self.fileExtension(of: filename)
        if let parsed = parse(filename) {
            return uniqueName(date: parsed.date, title: parsed.title, fileExtension: fileExtension, existingNames: existingNames)
        }
        let base = baseName(of: filename)
        var suffix = 2
        while true {
            let candidate = fileExtension.isEmpty ? "\(base) (\(suffix))" : "\(base) (\(suffix)).\(fileExtension)"
            if !taken.contains(comparisonKey(candidate)) {
                return candidate
            }
            suffix += 1
        }
    }

    /// The filename without its last extension.
    static func baseName(of filename: String) -> String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return filename }
        return String(filename[..<dot])
    }

    /// The last extension without the dot, or "" if there is none. Case is preserved.
    static func fileExtension(of filename: String) -> String {
        guard let dot = filename.lastIndex(of: "."), dot != filename.startIndex else { return "" }
        return String(filename[filename.index(after: dot)...])
    }

    /// Fixed-length date prefix, then optional ` (n)` with n >= 2, then optional ` - title`.
    /// Never splits on `-`, so titles may contain hyphens.
    private static func parseBase(_ base: Substring) -> Parsed? {
        guard base.count >= datePrefixLength else { return nil }
        let prefix = String(base.prefix(datePrefixLength))
        // Round-trip check rejects anything the formatter would accept loosely.
        guard let date = formatter.date(from: prefix), formatter.string(from: date) == prefix else {
            return nil
        }
        var rest = base.dropFirst(datePrefixLength)

        var suffix: Int?
        if rest.hasPrefix(" (") {
            let afterParen = rest.dropFirst(2)
            guard let close = afterParen.firstIndex(of: ")") else { return nil }
            let digits = afterParen[..<close]
            guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(digits), value >= 2 else { return nil }
            suffix = value
            rest = afterParen[afterParen.index(after: close)...]
        }

        if rest.isEmpty {
            return Parsed(date: date, suffix: suffix, title: nil)
        }
        guard rest.hasPrefix(" - ") else { return nil }
        let title = String(rest.dropFirst(3))
        guard !title.isEmpty else { return nil }
        return Parsed(date: date, suffix: suffix, title: title)
    }
}

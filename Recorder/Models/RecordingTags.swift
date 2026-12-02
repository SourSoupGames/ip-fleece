import Foundation

/// A fixed palette with stable slot IDs. Names can change without rewriting recordings.
struct RecordingTag: Identifiable, Equatable {
    let id: Int
    let name: String
    let rgb: UInt32
}

/// Private, on-device library metadata. Tags never modify audio files or their filenames.
struct RecordingTags: Codable {
    static let defaultID = 0
    static let palette: [UInt32] = [
        0xADBBA4, 0xE98262, 0xBDA1D8, 0xE9C85B, 0x79B1D7, 0xD993BD,
        0x77C6B3, 0xD3B292, 0xE98292, 0xA4CB72, 0x9EA7E8, 0xB0BABF
    ]

    private var names: [Int: String] = [:]
    private var assignments: [String: Int] = [:]
    private var hidden: Set<Int> = []

    var active: [RecordingTag] { Self.palette.indices.compactMap { tag($0) } }
    var hasFilter: Bool { active.contains { hidden.contains($0.id) } }
    var nextFreeID: Int? { Self.palette.indices.dropFirst().first { names[$0] == nil } }

    func tag(_ id: Int) -> RecordingTag? {
        guard Self.palette.indices.contains(id), let name = names[id] ?? (id == Self.defaultID ? "Demo" : nil)
        else { return nil }
        return RecordingTag(id: id, name: name, rgb: Self.palette[id])
    }

    func tag(for key: String) -> RecordingTag {
        tag(assignments[key] ?? Self.defaultID)
            ?? RecordingTag(id: Self.defaultID, name: "Demo", rgb: Self.palette[0])
    }

    mutating func rename(_ id: Int, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.palette.indices.contains(id), !trimmed.isEmpty, trimmed.count <= 32 else {
            throw TagNameError.invalid
        }
        guard !active.contains(where: { $0.id != id && $0.name.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else {
            throw TagNameError.duplicate
        }
        names[id] = trimmed
    }

    mutating func assign(_ id: Int, to key: String) {
        guard tag(id) != nil else { return }
        assignments[key] = id == Self.defaultID ? nil : id
    }

    @discardableResult
    mutating func move(from old: String, to new: String) -> Bool {
        guard old != new, let tag = assignments.removeValue(forKey: old) else { return false }
        assignments[new] = tag
        return true
    }

    @discardableResult
    mutating func forget(_ key: String) -> Bool { assignments.removeValue(forKey: key) != nil }

    func isShown(_ id: Int) -> Bool { !hidden.contains(id) }

    mutating func setShown(_ id: Int, _ shown: Bool) {
        guard tag(id) != nil else { return }
        if shown { hidden.remove(id) } else { hidden.insert(id) }
    }

    mutating func showAll() { hidden.removeAll() }
}

enum TagNameError: LocalizedError {
    case invalid
    case duplicate

    var errorDescription: String? {
        switch self {
        case .invalid: return "Use a name with 1 to 32 characters."
        case .duplicate: return "A tag already has that name."
        }
    }
}

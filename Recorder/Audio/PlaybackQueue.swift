import Foundation

/// What the player needs to know about a track.
struct PlaybackItem: Equatable, Sendable {
    let id: UUID
    var url: URL
    var title: String
}

enum RepeatMode: String, CaseIterable, Sendable {
    case off, all, one
}

/// Continuous, shuffle and repeat, with the links between them (SPEC §8).
struct PlaybackModes: Equatable, Sendable {
    private(set) var continuous = true
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off

    /// Turning continuous off also turns shuffle off and clears repeat-all; repeat-one stays.
    mutating func setContinuous(_ on: Bool) {
        continuous = on
        if !on {
            shuffle = false
            if repeatMode == .all { repeatMode = .off }
        }
    }

    /// Turning shuffle on also turns continuous on.
    mutating func setShuffle(_ on: Bool) {
        shuffle = on
        if on { continuous = true }
    }

    /// Repeat-all also turns continuous on.
    mutating func setRepeat(_ mode: RepeatMode) {
        repeatMode = mode
        if mode == .all { continuous = true }
    }
}

/// The play order for one listening session (SPEC §8). Pure logic: no AVFoundation, and the randomness
/// is injected so tests are deterministic.
///
/// Invariants: `order` holds each id in `items` exactly once (one cycle), and `index` points at the
/// current track whenever the queue isn't empty. A new queue is built only when the user picks a row,
/// so library refreshes never regenerate it.
struct PlaybackQueue<Generator: RandomNumberGenerator> {
    /// The library snapshot in sort order.
    private(set) var items: [PlaybackItem]
    private(set) var order: [UUID]
    private(set) var index: Int
    private(set) var modes: PlaybackModes
    private var generator: Generator

    static var restartThreshold: TimeInterval { 3 }

    init(items: [PlaybackItem], startingAt start: PlaybackItem, modes: PlaybackModes, generator: Generator) {
        self.items = items.contains { $0.id == start.id } ? items : [start] + items
        self.modes = modes
        self.generator = generator
        order = self.items.map(\.id)
        index = order.firstIndex(of: start.id) ?? 0
        if modes.shuffle { shuffleKeepingCurrentFirst() }
    }

    var current: PlaybackItem? {
        guard order.indices.contains(index) else { return nil }
        let id = order[index]
        return items.first { $0.id == id }
    }

    /// Natural end of a track. Nil means stop.
    mutating func advanceAfterCompletion() -> PlaybackItem? {
        if modes.repeatMode == .one { return current }
        guard modes.continuous else { return nil }
        return step()
    }

    /// The Next button: moves on even with continuous off. Nil at the end of a non-repeating queue.
    mutating func next() -> PlaybackItem? {
        step()
    }

    /// The Previous button: restarts after more than 3 s, otherwise goes back one. Only a repeat-all
    /// queue wraps; otherwise the first track restarts.
    mutating func previous(elapsed: TimeInterval) -> PlaybackItem? {
        guard elapsed <= Self.restartThreshold else { return current }
        if index > 0 {
            index -= 1
        } else if modes.repeatMode == .all, !order.isEmpty {
            index = order.count - 1
        }
        return current
    }

    /// Changes modes without touching the current track. Only a shuffle change reorders, and only the
    /// tracks after the current one.
    mutating func apply(_ newModes: PlaybackModes) {
        let shuffleChanged = newModes.shuffle != modes.shuffle
        modes = newModes
        guard shuffleChanged, order.indices.contains(index) else { return }
        if modes.shuffle {
            shuffleKeepingCurrentFirst()
        } else {
            let id = order[index]
            order = items.map(\.id)
            index = order.firstIndex(of: id) ?? 0
        }
    }

    /// The current track couldn't play: drop it and return the next candidate. Each call removes an
    /// item, so even with repeat on this ends once nothing playable is left.
    mutating func dropCurrent() -> PlaybackItem? {
        guard order.indices.contains(index) else { return nil }
        let id = order.remove(at: index)
        items.removeAll { $0.id == id }
        if index < order.count { return current }
        guard modes.repeatMode == .all, !items.isEmpty else { return nil }
        startNewCycle()
        return current
    }

    /// A file left the library.
    mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
        guard let position = order.firstIndex(of: id) else { return }
        order.remove(at: position)
        if position < index { index -= 1 }
    }

    /// A file was renamed; its place in the queue is unchanged.
    mutating func rename(_ item: PlaybackItem) {
        if let position = items.firstIndex(where: { $0.id == item.id }) {
            items[position] = item
        }
    }

    // MARK: - Private

    private mutating func step() -> PlaybackItem? {
        if index + 1 < order.count {
            index += 1
            return current
        }
        guard modes.repeatMode == .all, !order.isEmpty else { return nil }
        startNewCycle()
        return current
    }

    /// Repeat-all: a fresh cycle. In shuffle, a new permutation whose first track isn't the one that
    /// just finished (when there are 2 or more).
    private mutating func startNewCycle() {
        let last = order.last
        order = items.map(\.id)
        index = 0
        guard modes.shuffle else { return }
        order.shuffle(using: &generator)
        if order.count > 1, order[0] == last {
            order.swapAt(0, Int.random(in: 1..<order.count, using: &generator))
        }
    }

    private mutating func shuffleKeepingCurrentFirst() {
        let id = order[index]
        order = [id] + items.map(\.id).filter { $0 != id }.shuffled(using: &generator)
        index = 0
    }
}

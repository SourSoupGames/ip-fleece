import SwiftUI

/// The persistent player (SPEC §1, DESIGN §6, new-mockups/4.png): a fleece panel whose top edge swells
/// into the waveform. "Now playing" and the title with the continuous/shuffle/repeat toggles beside
/// them, a seek control, then previous, play/pause and next in the middle.
struct PlayerBar: View {
    @Environment(PlaybackEngine.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.dynamicTypeSize) private var typeSize
    /// While dragging, the scrubber shows this instead of the live position.
    @State private var dragPosition: TimeInterval?
    /// The latest output levels, read about 20 times a second while playing on screen.
    @State private var levels: (left: Double, right: Double) = (0, 0)
    @ScaledMetric(relativeTo: .title2) private var skipSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title) private var playSize: CGFloat = 50

    /// Room above the panel content for the lobes.
    static let lobeHeight: CGFloat = 40
    private let palette = PanelPalette.player

    private var isOnScreen: Bool {
        isTabVisible && scenePhase == .active
    }

    private var waveformMode: LiveFleecePanel.Mode {
        guard isOnScreen else { return .frozen }
        return player.isPlaying ? .live : .settling
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("NOW PLAYING")
                        .font(.fleeceLabel(.caption2, weight: .semibold))
                        .tracking(1.6)
                        .accessibilityHidden(true)
                    Text(player.current?.title ?? "")
                        .font(.fleeceLabel(.headline, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel("Now playing: \(player.current?.title ?? "")")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .dreamFloat(10)
                if !typeSize.isAccessibilitySize {
                    continuousButton
                    shuffleButton
                    repeatButton
                }
            }
            // Redrawn every display frame while playing, so progress moves fluidly. Only this subview
            // redraws; advancing and stopping never depend on it.
            TimelineView(.animation(paused: !player.isPlaying || dragPosition != nil || !isOnScreen)) { _ in
                progress(position: player.position)
            }
            // The toggles' row runs closer to the right edge; the scrubber matches the left margin.
            .padding(.trailing, 10)
            .dreamFloat(17)
            transport
        }
        .foregroundStyle(palette.text)
        .padding(.leading, 22)
        .padding(.trailing, 12)
        .padding(.top, Self.lobeHeight - 2)
        .padding(.bottom, 8)
        .background(
            LiveFleecePanel(palette: palette, lobeHeight: Self.lobeHeight, mode: waveformMode, input: levels)
                .dreamFloat(18, solid: false)
        )
        .padding(.horizontal, 12)
        .task(id: player.isPlaying && isOnScreen) {
            await sampleLevels()
        }
    }

    /// About 20 readings a second while playing on screen. The playback clock never depends on this.
    private func sampleLevels() async {
        guard player.isPlaying, isOnScreen else {
            levels = (0, 0)
            return
        }
        while !Task.isCancelled {
            levels = player.meterLevels() ?? (0, 0)
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return
            }
        }
    }

    // MARK: - Modes

    private var continuousButton: some View {
        let isOn = player.modes.continuous
        return modeButton("Continuous", systemImage: "infinity", isOn: isOn, value: isOn ? "On" : "Off", seed: 21) {
            player.setContinuous(!isOn)
        }
        .dreamFloat(14)
    }

    private var shuffleButton: some View {
        let isOn = player.modes.shuffle
        return modeButton("Shuffle", systemImage: "shuffle", isOn: isOn, value: isOn ? "On" : "Off", seed: 22) {
            player.setShuffle(!isOn)
        }
        .dreamFloat(15)
    }

    private var repeatButton: some View {
        let mode = player.modes.repeatMode
        return modeButton("Repeat", systemImage: mode == .one ? "repeat.1" : "repeat", isOn: mode != .off,
                          value: repeatValue(mode), seed: 23) {
            player.setRepeat(nextRepeat(after: mode))
        }
        .dreamFloat(16)
    }

    /// An "on" toggle sits on a filled blob, so its state shows by shape as well as colour.
    private func modeButton(_ label: String, systemImage: String, isOn: Bool, value: String, seed: UInt64,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.fleeceLabel(.subheadline, weight: .semibold))
                .foregroundStyle(isOn ? palette.controlGlyph : palette.text)
                .frame(width: 42, height: 44)
                .background {
                    if isOn {
                        BlobShape(seed: seed)
                            .fill(palette.controlFill)
                            .padding(3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(FleecePressStyle())
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    // MARK: - Progress

    private func progress(position: TimeInterval) -> some View {
        let shown = dragPosition ?? position
        return VStack(spacing: 0) {
            Scrubber(position: position, duration: player.duration, tint: palette.text,
                     dragPosition: $dragPosition) { time in
                player.seek(to: time)
            }
            HStack {
                Text(DurationFormat.string(shown))
                Spacer()
                Text(DurationFormat.string(player.duration))
            }
            .font(.fleeceLabel(.caption).monospacedDigit())
            .padding(.top, -4)
            .foregroundStyle(palette.text)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Transport

    /// Previous, play/pause and next in the middle (the toggles sit beside the title). At accessibility
    /// text sizes the toggles get their own row here instead.
    @ViewBuilder
    private var transport: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                skipAndPlay
                HStack(spacing: 8) {
                    continuousButton
                    shuffleButton
                    repeatButton
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            skipAndPlay
                .frame(maxWidth: .infinity)
        }
    }

    private var skipAndPlay: some View {
        HStack(spacing: 30) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .frame(width: skipSize, height: skipSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Previous")
            .dreamFloat(11)
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title.weight(.bold))
                    .foregroundStyle(palette.controlGlyph)
                    // The glyph swaps instantly: no symbol crossfade.
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
                    .frame(width: playSize, height: playSize)
                    .background(BlobShape(seed: 31).fill(palette.controlFill))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .dreamFloat(12)
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .frame(width: skipSize, height: skipSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Next")
            .dreamFloat(13)
        }
        .buttonStyle(FleecePressStyle())
    }

    private func repeatValue(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: return "Off"
        case .all: return "All"
        case .one: return "One"
        }
    }

    private func nextRepeat(after mode: RepeatMode) -> RepeatMode {
        switch mode {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// The seek control. The thumb follows the finger directly and the player seeks once on release, so
/// dragging is smooth and the final position is exact. VoiceOver adjusts in 5-second steps.
private struct Scrubber: View {
    let position: TimeInterval
    let duration: TimeInterval
    let tint: Color
    @Binding var dragPosition: TimeInterval?
    let onSeek: (TimeInterval) -> Void
    @ScaledMetric(relativeTo: .body) private var thumbSize: CGFloat = 18

    var body: some View {
        let total = max(duration, 0.01)
        let shown = min(max(dragPosition ?? position, 0), total)
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let fraction = CGFloat(shown / total)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tint.opacity(0.3))
                    .frame(height: 5)
                Capsule()
                    .fill(tint)
                    .frame(width: max(5, width * fraction), height: 5)
                // The orange alone is too close to the panel colours, so it gets a ring.
                Circle()
                    .fill(Color.fleecePlaying)
                    .overlay(Circle().strokeBorder(tint, lineWidth: 2))
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: width * fraction - thumbSize / 2)
            }
            .frame(maxHeight: .infinity)
            // Short, but the drag area reaches a few points past it, so it stays easy to grab.
            .contentShape(Rectangle().inset(by: -7))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragPosition = Self.time(at: value.location.x, width: width, total: total)
                    }
                    .onEnded { value in
                        onSeek(Self.time(at: value.location.x, width: width, total: total))
                        dragPosition = nil
                    }
            )
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(DurationFormat.string(shown)) of \(DurationFormat.string(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(min(position + 5, duration))
            case .decrement: onSeek(max(position - 5, 0))
            @unknown default: break
            }
        }
    }

    private static func time(at x: CGFloat, width: CGFloat, total: TimeInterval) -> TimeInterval {
        TimeInterval(min(max(x / width, 0), 1)) * total
    }
}

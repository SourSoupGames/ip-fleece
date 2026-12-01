import SwiftUI

/// The player bar (SPEC §1): title, scrubber, the continuous/shuffle/repeat toggles and the transport.
/// Layout follows design inspo/samsung.jpg: a pill of labelled toggles above a large play button
/// flanked by previous and next.
struct PlayerBar: View {
    @Environment(PlaybackEngine.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isTabVisible) private var isTabVisible
    @State private var scrubPosition: TimeInterval = 0
    @State private var isScrubbing = false
    @ScaledMetric(relativeTo: .title2) private var skipSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title) private var playSize: CGFloat = 60

    var body: some View {
        VStack(spacing: 8) {
            Text(player.current?.title ?? "")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Re-reads the position about four times a second, only while playing. Advancing and
            // stopping never depend on this.
            TimelineView(.animation(minimumInterval: 0.25,
                                    paused: !player.isPlaying || isScrubbing || !isTabVisible || scenePhase != .active)) { _ in
                scrubber(position: isScrubbing ? scrubPosition : player.position)
            }
            modeToggles
            transport
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func scrubber(position: TimeInterval) -> some View {
        let total = max(player.duration, 0.01)
        return VStack(spacing: 2) {
            Slider(value: Binding(get: { min(position, total) }, set: { scrubPosition = $0 }),
                   in: 0...total) { editing in
                if editing {
                    scrubPosition = player.position
                    isScrubbing = true
                } else {
                    player.seek(to: scrubPosition)
                    isScrubbing = false
                }
            }
            .tint(.red)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(DurationFormat.string(position)) of \(DurationFormat.string(player.duration))")
            HStack {
                Text(DurationFormat.string(position))
                Spacer()
                Text(DurationFormat.string(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Toggles and transport

    private var modeToggles: some View {
        let modes = player.modes
        return HStack(spacing: 0) {
            modeButton("Continuous", systemImage: "infinity", isOn: modes.continuous) {
                player.setContinuous(!modes.continuous)
            }
            modeButton("Shuffle", systemImage: "shuffle", isOn: modes.shuffle) {
                player.setShuffle(!modes.shuffle)
            }
            modeButton(repeatLabel(modes.repeatMode), systemImage: modes.repeatMode == .one ? "repeat.1" : "repeat",
                       isOn: modes.repeatMode != .off) {
                player.setRepeat(nextRepeat(after: modes.repeatMode))
            }
        }
        .padding(.vertical, 6)
        .background(.quaternary, in: Capsule())
    }

    private func modeButton(_ title: String, systemImage: String, isOn: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.body)
                Text(title)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .foregroundStyle(isOn ? Color.red : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private var transport: some View {
        HStack(spacing: 36) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .frame(width: skipSize, height: skipSize)
            }
            .accessibilityLabel("Previous")
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title)
                    .frame(width: playSize, height: playSize)
                    .background(.quaternary, in: Circle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .frame(width: skipSize, height: skipSize)
            }
            .accessibilityLabel("Next")
        }
        .buttonStyle(.plain)
    }

    private func repeatLabel(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: return "Repeat"
        case .all: return "Repeat all"
        case .one: return "Repeat one"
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

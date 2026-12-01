import SwiftUI

/// The player bar (SPEC §1): title, play/pause, elapsed/total time and a scrubber. Next/previous and the
/// continuous, shuffle and repeat toggles arrive in phase 4.
struct PlayerBar: View {
    @Environment(PlaybackEngine.self) private var player
    @State private var scrubPosition: TimeInterval = 0
    @State private var isScrubbing = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Text(player.current?.title ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                        .background(.quaternary, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
            // Re-reads the position about four times a second, only while playing. Advancing and
            // stopping never depend on this.
            TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying || isScrubbing)) { _ in
                scrubber(position: isScrubbing ? scrubPosition : player.position)
            }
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
}

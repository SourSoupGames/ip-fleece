import SwiftUI

/// The persistent player (SPEC §1, DESIGN §6): a fleece panel whose top edge swells into the
/// waveform, with the title, the continuous/shuffle/repeat toggles, a seek control and the transport.
struct PlayerBar: View {
    @Environment(PlaybackEngine.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.dynamicTypeSize) private var typeSize
    /// While dragging, the scrubber shows this instead of the live position.
    @State private var dragPosition: TimeInterval?
    @State private var waveform = LobeHistory()
    /// Set when playback pauses; the lobes sink back to rest from then.
    @State private var settlingSince: Date?
    @State private var isSettling = false
    @ScaledMetric(relativeTo: .title2) private var skipSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title) private var playSize: CGFloat = 62

    /// Room above the panel content for the lobes.
    static let lobeHeight: CGFloat = 48

    private var isOnScreen: Bool {
        isTabVisible && scenePhase == .active
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            // Redrawn every display frame while playing, so progress moves fluidly. Only this subview
            // redraws; advancing and stopping never depend on it.
            TimelineView(.animation(paused: !player.isPlaying || dragPosition != nil || !isOnScreen)) { _ in
                progress(position: player.position)
            }
            transport
        }
        .foregroundStyle(Color.fleeceOnSurface)
        .padding(.horizontal, 20)
        .padding(.top, Self.lobeHeight + 6)
        .padding(.bottom, 14)
        .background(
            LiveFleecePanel(history: waveform, isLive: (player.isPlaying || isSettling) && isOnScreen,
                            lobeHeight: Self.lobeHeight, settlingSince: settlingSince)
        )
        .padding(.horizontal, 12)
        .task(id: player.isPlaying && isOnScreen) {
            await sampleLevels()
        }
        .onChange(of: player.isPlaying) { _, isPlaying in
            if isPlaying {
                // Fresh energy after a pause; the settled lobes don't jump back up.
                settlingSince = nil
                isSettling = false
                waveform.reset()
            } else {
                settlingSince = Date()
                isSettling = true
            }
        }
        .task(id: isSettling) {
            guard isSettling else { return }
            do {
                try await Task.sleep(for: .seconds(LiveFleecePanel.settleTime * 5))
            } catch {
                return
            }
            isSettling = false
        }
    }

    /// About 20 readings a second while playing on screen. The playback clock never depends on this.
    private func sampleLevels() async {
        guard player.isPlaying, isOnScreen else { return }
        while !Task.isCancelled {
            if let level = player.meterLevel() {
                waveform.add(level, at: Date().timeIntervalSinceReferenceDate)
            }
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return
            }
        }
    }

    // MARK: - Header

    @ViewBuilder
    private var header: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                titleBlock
                modeToggles
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                titleBlock
                Spacer(minLength: 4)
                modeToggles
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("NOW PLAYING")
                .font(.fleeceLabel(.caption2, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Color.fleeceOnSurfaceSecondary)
                .accessibilityHidden(true)
            Text(player.current?.title ?? "")
                .font(.fleeceLabel(.title3, weight: .semibold))
                .lineLimit(1)
                .accessibilityLabel("Now playing: \(player.current?.title ?? "")")
        }
    }

    private var modeToggles: some View {
        let modes = player.modes
        return HStack(spacing: 2) {
            modeButton("Continuous", systemImage: "infinity", isOn: modes.continuous,
                       value: modes.continuous ? "On" : "Off", seed: 21) {
                player.setContinuous(!modes.continuous)
            }
            modeButton("Shuffle", systemImage: "shuffle", isOn: modes.shuffle,
                       value: modes.shuffle ? "On" : "Off", seed: 22) {
                player.setShuffle(!modes.shuffle)
            }
            modeButton("Repeat", systemImage: modes.repeatMode == .one ? "repeat.1" : "repeat",
                       isOn: modes.repeatMode != .off, value: repeatValue(modes.repeatMode), seed: 23) {
                player.setRepeat(nextRepeat(after: modes.repeatMode))
            }
        }
    }

    /// An "on" toggle sits on a filled blob, so its state shows by shape as well as colour.
    private func modeButton(_ label: String, systemImage: String, isOn: Bool, value: String, seed: UInt64,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.fleeceLabel(.body, weight: .semibold))
                .foregroundStyle(isOn ? Color.fleeceOnSurfaceInverse : Color.fleeceOnSurface)
                .frame(width: 44, height: 44)
                .background {
                    if isOn {
                        BlobShape(seed: seed)
                            .fill(Color.fleeceOnSurface)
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
            Scrubber(position: position, duration: player.duration, dragPosition: $dragPosition) { time in
                player.seek(to: time)
            }
            HStack {
                Text(DurationFormat.string(shown))
                Spacer()
                Text(DurationFormat.string(player.duration))
            }
            .font(.fleeceLabel(.caption).monospacedDigit())
            .foregroundStyle(Color.fleeceOnSurfaceSecondary)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Transport

    private var transport: some View {
        HStack(spacing: 40) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .frame(width: skipSize, height: skipSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Previous")
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title.weight(.bold))
                    .foregroundStyle(Color.fleeceOnSurfaceInverse)
                    .frame(width: playSize, height: playSize)
                    .background(BlobShape(seed: 31).fill(Color.fleeceOnSurface))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .frame(width: skipSize, height: skipSize)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Next")
        }
        .frame(maxWidth: .infinity)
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
                    .fill(Color.fleeceOnSurface.opacity(0.3))
                    .frame(height: 5)
                Capsule()
                    .fill(Color.fleeceOnSurface)
                    .frame(width: max(5, width * fraction), height: 5)
                // The orange alone is too close to the panel colours, so it gets a ring.
                Circle()
                    .fill(Color.fleecePlaying)
                    .overlay(Circle().strokeBorder(Color.fleeceOnSurface, lineWidth: 2))
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: width * fraction - thumbSize / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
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
        .frame(height: 44)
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

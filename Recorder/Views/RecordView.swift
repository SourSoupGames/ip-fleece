import SwiftUI
import UIKit

/// The Record screen (SPEC §1). Layout follows design inspo: a large thin timer with dimmed leading
/// zeros, a level meter in the middle, and a ringed record/stop button at the bottom.
struct RecordView: View {
    @Environment(RecorderEngine.self) private var engine
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.openURL) private var openURL
    @AppStorage("showAudioDebug") private var showDebug = false
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize: CGFloat = 68
    @ScaledMetric(relativeTo: .title2) private var pauseButtonSize: CGFloat = 56

    /// Meters poll only while a take is active, the tab is on screen and the app is in the foreground.
    private var metersShouldRun: Bool {
        scenePhase == .active && isTabVisible && engine.state.isTakeActive
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                StateChip(state: engine.state)
                    .padding(.top, 8)

                timer
                    .padding(.top, 20)

                Spacer(minLength: 24)

                meterSection

                if showDebug {
                    DebugReadout(route: engine.route, recorderChannels: engine.recorderChannelCount)
                        .padding(.top, 20)
                }

                Spacer(minLength: 24)

                messages
                    .padding(.bottom, 16)

                controls
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .background(Color.fleeceBackground)
            .navigationTitle("Record")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showDebug.toggle()
                    } label: {
                        Image(systemName: showDebug ? "info.circle.fill" : "info.circle")
                    }
                    .accessibilityLabel(showDebug ? "Hide audio debug info" : "Show audio debug info")
                }
            }
        }
        .task(id: metersShouldRun) {
            guard metersShouldRun else { return }
            while !Task.isCancelled {
                engine.sampleMeters()
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    break
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Picks up a permission change made in Settings.
            if phase == .active {
                engine.refreshPermission()
            }
        }
    }

    // MARK: - Sections

    private var timer: some View {
        let text = ElapsedTimeFormat.string(engine.elapsed)
        let dimCount = ElapsedTimeFormat.dimmedPrefixLength(text)
        var dim = AttributedString(String(text.prefix(dimCount)))
        dim.foregroundColor = Color(uiColor: .tertiaryLabel)
        let bright = AttributedString(String(text.dropFirst(dimCount)))
        return Text(dim + bright)
            .font(.system(size: timerSize, weight: .thin).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel("Elapsed time \(text)")
    }

    private var meterSection: some View {
        let channels = engine.recorderChannelCount ?? 2
        let levels = engine.levels.count == channels
            ? engine.levels
            : Array(repeating: ChannelLevel(), count: channels)
        return VStack(spacing: 12) {
            LevelMeterView(levels: levels)
                .opacity(engine.state.isTakeActive ? 1 : 0.4)
            if let channelCount = engine.recorderChannelCount {
                Text(channelCount >= 2 ? "Stereo" : "Mono")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var messages: some View {
        VStack(spacing: 10) {
            if engine.permission == .denied {
                VStack(spacing: 8) {
                    Text("Microphone access is off. Recorder needs it to record. Turn it on in Settings.")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
            if case .error(let message) = engine.state {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            } else if let status = engine.statusMessage {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if !engine.needsRecovery.isEmpty {
                let count = engine.needsRecovery.count
                Label("\(count) recording\(count == 1 ? "" : "s") need\(count == 1 ? "s" : "") recovery (listed in the Library)",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack {
            pauseResumeButton
                .frame(maxWidth: .infinity)
            RecordButton(isRecording: isStopMode, isEnabled: mainButtonEnabled) {
                if isStopMode {
                    engine.stop()
                } else {
                    Task { await engine.startRecording() }
                }
            }
            // Mirrors the pause button's width so the record button stays centred.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 1)
                .accessibilityHidden(true)
        }
    }

    private var isStopMode: Bool {
        engine.state.isTakeActive || engine.state == .finalising
    }

    private var mainButtonEnabled: Bool {
        if isStopMode { return engine.state.isTakeActive }
        return engine.isReady && engine.state.canStart && engine.permission != .denied
    }

    @ViewBuilder
    private var pauseResumeButton: some View {
        let state = engine.state
        let canPause = state == .recording
        let canResume: Bool = {
            switch state {
            case .paused, .interrupted: return true
            default: return false
            }
        }()
        Button {
            if canPause { engine.pause() } else if canResume { engine.resume() }
        } label: {
            Image(systemName: canPause ? "pause.fill" : "play.fill")
                .font(.title2)
                .frame(width: pauseButtonSize, height: pauseButtonSize)
                .background(.quaternary, in: Circle())
        }
        .buttonStyle(.plain)
        .opacity(canPause || canResume ? 1 : 0)
        .disabled(!(canPause || canResume))
        .accessibilityLabel(canPause ? "Pause" : "Resume")
    }
}

// MARK: - Components

private struct StateChip: View {
    let state: RecorderState

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.quaternary, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch state {
        case .idle: return "Ready"
        case .preparing: return "Preparing…"
        case .recording: return "Recording"
        case .paused: return "Paused"
        case .interrupted(.system): return "Interrupted"
        case .interrupted(.inputChanged): return "Interrupted: input changed"
        case .finalising: return "Finalising…"
        case .error: return "Error"
        }
    }

    private var color: Color {
        switch state {
        case .recording: return .red
        case .paused, .interrupted: return .orange
        case .error: return .red
        case .preparing, .finalising: return .yellow
        case .idle: return .secondary
        }
    }
}

private struct RecordButton: View {
    let isRecording: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.primary.opacity(0.85), lineWidth: 4)
                    .frame(width: 80, height: 80)
                if isRecording {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.red)
                        .frame(width: 32, height: 32)
                } else {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 66, height: 66)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(isRecording ? "Stop and save" : "Record")
    }
}

private struct LevelMeterView: View {
    let levels: [ChannelLevel]
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 14

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                HStack(spacing: 8) {
                    Text(label(for: index))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth)
                    MeterBar(level: level)
                        .frame(height: 10)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Input level")
        .accessibilityValue(spokenLevels)
    }

    /// "Left 60 percent, right 58 percent, clipping". Read on demand; not announced as it changes.
    private var spokenLevels: String {
        var parts = levels.enumerated().map { index, level in
            let name = levels.count >= 2 ? (index == 0 ? "Left" : index == 1 ? "Right" : "Channel \(index + 1)") : "Mono"
            return "\(name) \(Int((level.average * 100).rounded())) percent"
        }
        if levels.contains(where: { $0.hold >= 0.98 }) {
            parts.append("clipping")
        }
        return parts.joined(separator: ", ")
    }

    private func label(for index: Int) -> String {
        guard levels.count >= 2 else { return "M" }
        return index == 0 ? "L" : index == 1 ? "R" : "\(index + 1)"
    }
}

private struct MeterBar: View {
    let level: ChannelLevel

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.red.opacity(0.35))
                    .frame(width: width * CGFloat(level.peak))
                Capsule()
                    .fill(Color.red)
                    .frame(width: width * CGFloat(level.average))
                Rectangle()
                    .fill(level.hold >= 0.98 ? Color.red : Color.primary)
                    .frame(width: 2)
                    .offset(x: max(0, width * CGFloat(level.hold) - 2))
                    .opacity(level.hold > 0 ? 1 : 0)
            }
        }
    }
}

/// Behind the toggle in the toolbar, so stereo can be verified on the phone.
private struct DebugReadout: View {
    let route: RouteInfo?
    let recorderChannels: Int?
    @ScaledMetric(relativeTo: .caption) private var nameWidth: CGFloat = 104

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Audio route")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let route {
                row("Input", "\(route.inputName) (\(route.inputPortType))")
                row("Channels", "\(route.channelCount) in, \(recorderChannels.map { "\($0)" } ?? "–") to file")
                row("Sample rate", "\(Int(route.sampleRate.rounded())) Hz")
                row("Data source", route.dataSourceName ?? "–")
                row("Polar pattern", route.polarPattern ?? "–")
                row("Stereo", route.capturesStereo ? "yes" : (route.stereoRequested ? "requested, not delivered" : "no"))
                row("Orientation", route.inputOrientation)
            } else {
                Text("Start a recording to read the active audio route.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            row("App", Self.versionText)
        }
        .font(.caption.monospaced())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
    }

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
                .foregroundStyle(.secondary)
                .frame(width: nameWidth, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
        }
    }
}

/// `MM:SS.t`, or `H:MM:SS.t` from one hour.
enum ElapsedTimeFormat {
    static func string(_ interval: TimeInterval) -> String {
        let safe = interval.isFinite && interval > 0 ? interval : 0
        let tenths = Int((safe * 10).rounded(.down))
        let hours = tenths / 36_000
        let minutes = (tenths / 600) % 60
        let seconds = (tenths / 10) % 60
        let fraction = tenths % 10
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%d", hours, minutes, seconds, fraction)
        }
        return String(format: "%02d:%02d.%d", minutes, seconds, fraction)
    }

    /// Leading zeros and colons to dim, always leaving the digit before the decimal point bright
    /// (`00:04.2` dims `00:0`).
    static func dimmedPrefixLength(_ text: String) -> Int {
        guard let dot = text.firstIndex(of: ".") else { return 0 }
        let limit = text.distance(from: text.startIndex, to: dot) - 1
        var count = 0
        for character in text {
            guard count < limit, character == "0" || character == ":" else { break }
            count += 1
        }
        return count
    }
}

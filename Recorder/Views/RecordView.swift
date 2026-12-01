import SwiftUI
import UIKit

/// The Record screen (SPEC §1, DESIGN §5, mockup 01): wordmark, state, a large timer, the gnome, and the
/// fleece recording panel whose top edge is the live waveform. One tap records.
struct RecordView: View {
    let tabBar: FleeceTabBar
    @Environment(RecorderEngine.self) private var engine
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(MotionSource.self) private var motion
    @AppStorage("showAudioDebug") private var showDebug = false
    @State private var showInfo = false
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize: CGFloat = 76

    /// Room above the panel controls for the lobes.
    static let lobeHeight: CGFloat = 92

    /// Meters poll only while a take is active, the tab is on screen and the app is in the foreground.
    private var metersShouldRun: Bool {
        scenePhase == .active && isTabVisible && engine.state.isTakeActive
    }

    private var swayIsActive: Bool {
        scenePhase == .active && isTabVisible && !reduceMotion
    }

    private var waveformMode: LiveFleecePanel.Mode {
        guard scenePhase == .active, isTabVisible else { return .frozen }
        switch engine.state {
        case .recording: return .live
        // DESIGN §7: a paused take freezes its recent shape.
        case .paused, .interrupted: return .frozen
        default: return .settling
        }
    }

    /// The live left/right input levels (mono drives both sides).
    private var inputLevels: (left: Double, right: Double) {
        let left = Double(engine.levels.first?.average ?? 0)
        let right = engine.levels.count > 1 ? Double(engine.levels[1].average) : left
        return (left, right)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 10) {
                StateLabel(state: engine.state)
                    .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6), value: engine.state)
                    .sway(motion.jolt, depth: 10)
                timer
                    .phaseAnimator([1.0, 1.07, 1.0], trigger: engine.state == .recording) { content, scale in
                        content.scaleEffect(reduceMotion ? 1 : scale)
                    } animation: { _ in
                        .spring(response: 0.22, dampingFraction: 0.5)
                    }
                    .sway(motion.jolt, depth: 16)
                messages
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            // Calm space; the gnome shrinks first when text or messages need the room, and never
            // overlaps the timer or the controls.
            GnomeArt(isRecording: engine.state == .recording && metersShouldRun)
                .sway(motion.jolt, depth: 26)
                .frame(maxWidth: .infinity, maxHeight: 300)
                .layoutPriority(-1)
                .padding(.horizontal, 56)
                .padding(.vertical, 8)
            if showDebug {
                DebugReadout(route: engine.route, recorderChannels: engine.recorderChannelCount)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
            Spacer(minLength: 0)
            panel
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.fleeceBackground)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            tabBar
        }
        .motionSway(motion, isActive: swayIsActive)
        // Full screen, so dragging the letters can't swipe the page away.
        .fullScreenCover(isPresented: $showInfo) {
            InfoView()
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

    private var header: some View {
        HStack(alignment: .center) {
            Text("fleece.")
                .font(.fleeceTitle())
                .foregroundStyle(Color.fleeceInk)
                .accessibilityLabel("Fleece")
                .accessibilityAddTraits(.isHeader)
                .sway(motion.jolt, depth: 7)
            Spacer()
            Button {
                showInfo = true
            } label: {
                Image(systemName: "leaf")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(Color.fleeceSecondaryInk)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FleecePressStyle())
            .accessibilityLabel("About Fleece")
            Button {
                showDebug.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(showDebug ? Color.fleeceInk : Color.fleeceSecondaryInk)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FleecePressStyle())
            .accessibilityLabel(showDebug ? "Hide audio debug info" : "Show audio debug info")
        }
        .padding(.leading, 24)
        .padding(.trailing, 12)
        .padding(.top, 8)
    }

    private var timer: some View {
        let text = ElapsedTimeFormat.string(engine.elapsed)
        let dimCount = ElapsedTimeFormat.dimmedPrefixLength(text)
        var dim = AttributedString(String(text.prefix(dimCount)))
        dim.foregroundColor = Color.fleeceSecondaryInk.opacity(0.45)
        var bright = AttributedString(String(text.dropFirst(dimCount)))
        bright.foregroundColor = Color.fleeceInk
        return Text(dim + bright)
            .font(.system(size: timerSize, weight: .light, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel("Elapsed time \(text)")
    }

    @ViewBuilder
    private var messages: some View {
        VStack(spacing: 10) {
            if engine.permission == .denied {
                VStack(spacing: 8) {
                    Text("Microphone access is off. Fleece needs it to record. Turn it on in Settings.")
                        .font(.fleeceLabel(.callout))
                        .foregroundStyle(Color.fleeceInk)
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
                    .font(.fleeceLabel(.callout))
                    .foregroundStyle(Color.fleeceErrorText)
                    .multilineTextAlignment(.center)
            } else if let status = engine.statusMessage {
                Text(status)
                    .font(.fleeceLabel(.callout))
                    .foregroundStyle(Color.fleeceSecondaryInk)
                    .multilineTextAlignment(.center)
            }
            if !engine.needsRecovery.isEmpty {
                let count = engine.needsRecovery.count
                Label("\(count) recording\(count == 1 ? "" : "s") need\(count == 1 ? "s" : "") recovery (listed in the Library)",
                      systemImage: "exclamationmark.triangle")
                    .font(.fleeceLabel(.footnote))
                    .foregroundStyle(Color.fleeceWarning)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var panel: some View {
        VStack(spacing: 18) {
            meterSection
            controls
        }
        .foregroundStyle(PanelPalette.recorder.text)
        .padding(.horizontal, 20)
        .padding(.top, Self.lobeHeight + 12)
        .padding(.bottom, 18)
        .background(
            LiveFleecePanel(palette: .recorder, lobeHeight: Self.lobeHeight, mode: waveformMode, input: inputLevels)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var meterSection: some View {
        let channels = engine.recorderChannelCount ?? 2
        let levels = engine.levels.count == channels
            ? engine.levels
            : Array(repeating: ChannelLevel(), count: channels)
        return HStack(spacing: 12) {
            LevelMeterView(levels: levels, isActive: engine.state.isTakeActive)
            if let channelCount = engine.recorderChannelCount {
                Text(channelCount >= 2 ? "Stereo" : "Mono")
                    .font(.fleeceLabel(.caption, weight: .semibold))
                    .foregroundStyle(PanelPalette.recorder.controlGlyph)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(PanelPalette.recorder.controlFill, in: Capsule())
            }
        }
    }

    private var controls: some View {
        HStack(alignment: .top) {
            pauseResumeButton
                .frame(maxWidth: .infinity)
            RecordButton(isRecording: isStopMode, isEnabled: mainButtonEnabled,
                         level: engine.state == .recording ? max(inputLevels.left, inputLevels.right) : 0) {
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
            ControlBlob(systemImage: canPause ? "pause.fill" : "play.fill", title: canPause ? "Pause" : "Resume",
                        fill: PanelPalette.recorder.controlFill, glyph: PanelPalette.recorder.controlGlyph,
                        seed: 52, size: 60)
        }
        .buttonStyle(FleecePressStyle())
        .opacity(canPause || canResume ? 1 : 0)
        .disabled(!(canPause || canResume))
        .accessibilityLabel(canPause ? "Pause" : "Resume")
    }
}

// MARK: - Components

/// The recording state, always truthful: never "Recording" unless a take is being captured.
private struct StateLabel: View {
    let state: RecorderState

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
            Text(title)
                .font(.fleeceLabel(.headline, weight: .medium))
                .foregroundStyle(Color.fleeceSecondaryInk)
        }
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
        case .recording: return .fleeceRecord
        case .paused, .interrupted: return .fleeceWarning
        case .error: return .fleeceErrorText
        case .preparing, .finalising: return Color(uiColor: Palette.buttercup)
        case .idle: return .fleeceSecondaryInk
        }
    }
}

/// A blob button face with its label underneath, inside the button so the label is tappable too.
private struct ControlBlob: View {
    let systemImage: String
    let title: String
    let fill: Color
    let glyph: Color
    let seed: UInt64
    let size: CGFloat
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                BlobShape(seed: seed)
                    .fill(fill)
                Image(systemName: systemImage)
                    .font(.system(size: size * scale * 0.36, weight: .bold))
                    .foregroundStyle(glyph)
            }
            .frame(width: size * scale, height: size * scale)
            Text(title)
                .font(.fleeceLabel(.subheadline, weight: .semibold))
                .foregroundStyle(PanelPalette.recorder.text)
        }
        .contentShape(Rectangle())
    }
}

/// The red record/stop blob: a white dot to record, a white square to stop. While recording it swells
/// a little with the input level, on a bouncy spring.
private struct RecordButton: View {
    let isRecording: Bool
    let isEnabled: Bool
    let level: Double
    let action: () -> Void
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 92
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pulse: CGFloat {
        reduceMotion ? 1 : 1 + 0.12 * CGFloat(BlobSimulator.height(forMeter: level))
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    BlobShape(seed: 51, wobble: 0.1)
                        .fill(Color.fleeceRecord)
                    if isRecording {
                        RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                            .fill(Color.white)
                            .frame(width: size * 0.32, height: size * 0.32)
                    } else {
                        Circle()
                            .fill(Color.white)
                            .frame(width: size * 0.3, height: size * 0.3)
                    }
                }
                .frame(width: size, height: size)
                .scaleEffect(pulse)
                .animation(.spring(response: 0.25, dampingFraction: 0.45), value: pulse)
                Text(isRecording ? "Stop" : "Record")
                    .font(.fleeceLabel(.headline, weight: .semibold))
                    .foregroundStyle(PanelPalette.recorder.text)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(FleecePressStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(isRecording ? "Stop and save" : "Record")
    }
}

private struct LevelMeterView: View {
    let levels: [ChannelLevel]
    let isActive: Bool
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 14

    var body: some View {
        VStack(spacing: 7) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                HStack(spacing: 8) {
                    Text(label(for: index))
                        .font(.fleeceLabel(.caption, weight: .semibold).monospaced())
                        .foregroundStyle(PanelPalette.recorder.text)
                        .frame(width: labelWidth)
                    MeterBar(level: level)
                        .frame(height: 8)
                        .opacity(isActive ? 1 : 0.55)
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

/// Average fill, a lighter peak, and a peak-hold marker that turns red at clipping.
private struct MeterBar: View {
    let level: ChannelLevel

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(PanelPalette.recorder.text.opacity(0.22))
                Capsule()
                    .fill(PanelPalette.recorder.text.opacity(0.45))
                    .frame(width: width * CGFloat(level.peak))
                Capsule()
                    .fill(PanelPalette.recorder.text)
                    .frame(width: width * CGFloat(level.average))
                Capsule()
                    .fill(level.hold >= 0.98 ? Color.fleeceRecord : PanelPalette.recorder.text)
                    .frame(width: 3)
                    .offset(x: max(0, width * CGFloat(level.hold) - 3))
                    .opacity(level.hold > 0 ? 1 : 0)
            }
        }
    }
}

/// The supplied gnome artwork (DESIGN §4), never redrawn. Nothing shows until `gnome.png` is bundled.
/// Optional `gnome-2.png`, `gnome-3.png` frames give a 5 fps line boil while recording; `gnome-dark.png`
/// is used in dark mode, otherwise the gnome stands on a pale blob so his black ink stays visible.
private struct GnomeArt: View {
    let isRecording: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let frames = ["gnome", "gnome-2", "gnome-3"].compactMap { UIImage(named: $0) }
    private static let darkFrame = UIImage(named: "gnome-dark")

    var body: some View {
        let isDark = colorScheme == .dark
        let boils = isRecording && !reduceMotion && Self.frames.count > 1 && !(isDark && Self.darkFrame != nil)
        Group {
            // The timer only exists while boiling, so an idle screen does no periodic work.
            if boils {
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    let index = Int(context.date.timeIntervalSinceReferenceDate / 0.2) % Self.frames.count
                    artwork(Self.frames[index], isDark: isDark)
                }
            } else if let still = isDark ? (Self.darkFrame ?? Self.frames.first) : Self.frames.first {
                artwork(still, isDark: isDark)
            }
        }
        .accessibilityHidden(true)
    }

    private func artwork(_ image: UIImage, isDark: Bool) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .background {
                if isDark && Self.darkFrame == nil {
                    BlobShape(seed: 41, wobble: 0.12)
                        .fill(Color(uiColor: Palette.paper))
                        .padding(-28)
                }
            }
    }
}

/// Behind the toggle in the header, so stereo can be verified on the phone.
private struct DebugReadout: View {
    let route: RouteInfo?
    let recorderChannels: Int?
    @ScaledMetric(relativeTo: .caption) private var nameWidth: CGFloat = 104

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Audio route")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.fleeceSecondaryInk)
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
                    .foregroundStyle(Color.fleeceSecondaryInk)
            }
            row("App", Self.versionText)
        }
        .font(.caption.monospaced())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .foregroundStyle(Color.fleeceInk)
        .background(Color.fleeceRowHighlight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                .foregroundStyle(Color.fleeceSecondaryInk)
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

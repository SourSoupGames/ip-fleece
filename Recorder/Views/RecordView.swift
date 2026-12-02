import SwiftUI
import UIKit

/// The Record screen (SPEC §1, DESIGN §5, mockup 01), always in Daylight: wordmark, state, a large
/// MM:SS timer with a little line of text, the gnome, and the fleece recording panel whose top edge is
/// the live waveform. One tap records. No fades: text changes swap instantly.
struct RecordView: View {
    let tabBar: FleeceTabBar
    @Environment(RecorderEngine.self) private var engine
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("showAudioDebug") private var showDebug = false
    @State private var showInfo = false
    @State private var phrase = FleecePhrases.idle.randomElement() ?? "Ready when you are."
    /// A new random gnome for each recording and each time the page is shown.
    @State private var gnome = GnomeArt.random(excluding: nil)
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize: CGFloat = 78

    /// Room above the panel controls for the lobes.
    static let lobeHeight: CGFloat = 92

    /// Meters poll only while a take is active, the tab is on screen and the app is in the foreground.
    private var metersShouldRun: Bool {
        scenePhase == .active && isTabVisible && engine.state.isTakeActive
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

    /// How far the take's little garden has grown (DESIGN §5): from active recording time only, so a
    /// pause freezes it. Back to nothing once the take is saved.
    private var growth: Double {
        let showsTake = engine.state.isTakeActive || engine.state == .finalising
        return showsTake ? RecordingGrowth.level(elapsed: engine.elapsed) : 0
    }

    /// Shrinking away at the end of a take is animated; growing follows the timer directly.
    private var growthAnimation: Animation? {
        growth == 0 ? .easeInOut(duration: 1) : nil
    }

    /// The live left/right peak levels (mono drives both sides). Peaks rather than averages, so the
    /// lobes jump with each note or syllable.
    private var inputLevels: (left: Double, right: Double) {
        let left = Double(engine.levels.first?.peak ?? 0)
        let right = engine.levels.count > 1 ? Double(engine.levels[1].peak) : left
        return (left, right)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 4) {
                StateLabel(state: engine.state)
                    .padding(.bottom, 8)
                timer
                Text(phrase)
                    .font(.fleeceLabel(.title3))
                    .foregroundStyle(Color.fleeceSecondaryInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .transaction { $0.animation = nil }
                messages
                    .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            // Calm space; the gnome shrinks first when text or messages need the room, and never
            // overlaps the timer or the controls.
            GnomeArt(number: gnome)
                .frame(maxWidth: .infinity, maxHeight: 300, alignment: .bottom)
                // Tap the gnome for a different one.
                .contentShape(Rectangle())
                .onTapGesture {
                    gnome = GnomeArt.random(excluding: gnome)
                }
                .accessibilityElement()
                .accessibilityLabel("Gnome")
                .accessibilityHint("Shows a different gnome")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    gnome = GnomeArt.random(excluding: gnome)
                }
                .layoutPriority(-1)
                .padding(.horizontal, 56)
                // Full-width clearing anchored at the gnome’s feet.
                .background {
                    GardenView(level: growth,
                               swaying: engine.state == .recording && metersShouldRun && !reduceMotion
                                   && !ProcessInfo.processInfo.isLowPowerModeEnabled)
                        .animation(growthAnimation, value: growth)
                }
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
        .background {
            Color.fleeceBackground
                .overlay(Color(uiColor: Palette.buttercup).opacity(0.1 * RecordingGrowth.warmth(growth)))
                .overlay { RecorderVignette(level: growth) }
                .animation(growthAnimation, value: growth)
                .ignoresSafeArea()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            tabBar
        }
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
        .onChange(of: engine.state == .recording) { _, isRecording in
            rollPhrase(recording: isRecording)
        }
        .onChange(of: engine.state) { old, new in
            if new == .recording, !old.isTakeActive {
                gnome = GnomeArt.random(excluding: gnome)
            }
        }
        .onChange(of: isTabVisible) { _, isVisible in
            guard isVisible else { return }
            gnome = GnomeArt.random(excluding: gnome)
            if engine.state.canStart {
                rollPhrase(recording: false)
            }
        }
    }

    /// A new little line for each take, and when coming back to an idle screen. Never the same twice in
    /// a row.
    private func rollPhrase(recording: Bool) {
        let pool = recording ? FleecePhrases.recording : FleecePhrases.idle
        phrase = pool.filter { $0 != phrase }.randomElement() ?? phrase
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .center) {
            HandTitle(asset: "title-fleece", label: "Fleece", height: 56)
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

    /// MM:SS like the mockup (HH:MM:SS from an hour), from `recorder.currentTime`, back to 00:00 once a
    /// take is saved. A small bounce when recording starts; the digits themselves never fade.
    private var timer: some View {
        let showsTake = engine.state.isTakeActive || engine.state == .finalising
        let text = DurationFormat.string(showsTake ? engine.elapsed : 0)
        return Text(text)
            .font(.system(size: timerSize, weight: .regular).monospacedDigit())
            .foregroundStyle(Color.fleeceInk)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
            .phaseAnimator([1.0, 1.06, 1.0], trigger: engine.state == .recording) { content, scale in
                content.scaleEffect(reduceMotion ? 1 : scale)
            } animation: { _ in
                .spring(response: 0.22, dampingFraction: 0.5)
            }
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
        VStack(spacing: 10) {
            // An empty caption keeps its line, so the controls don't jump.
            Text(panelCaption ?? " ")
                .font(.fleeceLabel(.subheadline, weight: .bold))
                .textCase(.uppercase)
                .tracking(1)
                .foregroundStyle(PanelPalette.recorder.text)
                .multilineTextAlignment(.center)
                .transaction { $0.animation = nil }
                .accessibilityHidden(panelCaption == nil)
            controls
        }
        .foregroundStyle(PanelPalette.recorder.text)
        .padding(.horizontal, 20)
        .padding(.top, Self.lobeHeight + 6)
        .padding(.bottom, 16)
        .background(
            LiveFleecePanel(palette: .recorderWarmed(RecordingGrowth.warmth(growth)), lobeHeight: Self.lobeHeight,
                            mode: waveformMode, input: inputLevels)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    /// The small line in the panel, only for states the label and timer don't already make obvious.
    private var panelCaption: String? {
        switch engine.state {
        case .idle, .error, .recording: return nil
        case .preparing: return "Warming up…"
        case .paused: return "Paused"
        case .interrupted: return "Interrupted: tap Resume"
        case .finalising: return "Tucking it away…"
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
                        seed: 52, size: 56)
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
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 84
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
                // Only the swell animates; the dot/square swap stays instant.
                .animation(.spring(response: 0.25, dampingFraction: 0.45)) { content in
                    content.scaleEffect(pulse)
                }
                Text(isRecording ? "Finish" : "Record")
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

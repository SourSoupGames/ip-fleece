import AVFoundation
import UIKit
import os

/// What the session actually delivered after activation (SPEC §2 step 5). Shown in the debug readout.
struct RouteInfo: Equatable {
    var inputName: String
    var inputPortType: String
    var inputUID: String
    var isBuiltInMic: Bool
    var channelCount: Int
    var sampleRate: Double
    var dataSourceName: String?
    var polarPattern: String?
    var stereoRequested: Bool
    var inputOrientation: String

    /// True only when the hardware delivers two channels and, for the built-in mic, the stereo polar
    /// pattern is really selected. Two channels alone don't prove stereo capture.
    var capturesStereo: Bool {
        guard channelCount >= 2 else { return false }
        if isBuiltInMic {
            return polarPattern == AVAudioSession.PolarPattern.stereo.rawValue
        }
        return true
    }
}

enum AudioSessionError: LocalizedError {
    case noUsableInput
    case noInputChannels
    case recordingInProgress

    var errorDescription: String? {
        switch self {
        case .noUsableInput:
            return "No usable microphone was found. Bluetooth headset microphones aren't used for recording."
        case .noInputChannels:
            return "The audio input reported no channels."
        case .recordingInProgress:
            return "Can't play while recording. Stop the recording first."
        }
    }
}

/// Who currently holds the session. Recording and playback are mutually exclusive (SPEC §7).
enum AudioSessionOwner: Equatable {
    case none
    case recorder
    case playback
}

/// Owns the shared `AVAudioSession` (SPEC §7). Idle means inactive; recording configures and activates
/// it at the moment a take starts, playback when a track starts.
///
/// Exclusivity lives here: starting a recording first tells playback to stop (`willStartRecording`),
/// and playback can't activate while the recorder owns the session, which it does from activation
/// until its `deactivate()`, so including while paused, interrupted and finalising.
@MainActor
final class AudioSessionManager {
    private let session = AVAudioSession.sharedInstance()
    private let log = Logger(subsystem: "com.lukehaney.recorder", category: "session")

    private(set) var owner: AudioSessionOwner = .none
    /// Set by the playback engine at the app root; stops and releases any player.
    var willStartRecording: (() -> Void)?

    /// `.playback`, mode `.default`, no speaker override, so wired, Bluetooth and AirPlay all work.
    func activateForPlayback() throws {
        guard owner != .recorder else { throw AudioSessionError.recordingInProgress }
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
        owner = .playback
    }

    /// Deactivates only if playback still owns the session, so a late playback stop can never
    /// deactivate a recording.
    func deactivatePlayback() {
        guard owner == .playback else { return }
        deactivate()
    }

    /// Input port types we record from, best first. Bluetooth HFP/LE is deliberately absent, and the
    /// category options don't include `.allowBluetooth`, so a headset mic is never offered.
    private static let inputPreference: [AVAudioSession.Port] = [.usbAudio, .lineIn, .headsetMic, .builtInMic]

    /// Configures `.playAndRecord`, picks the input, requests stereo on the built-in mic, activates and
    /// returns the route that was actually delivered.
    func activateForRecording(interfaceOrientation: UIInterfaceOrientation) throws -> RouteInfo {
        // Playback stops (and deactivates, as owner) before the recorder claims the session. On any
        // failure below, RecorderEngine calls deactivate(), which releases ownership.
        willStartRecording?()
        owner = .recorder
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])

        let inputs = session.availableInputs ?? []
        guard let input = Self.preferredInput(from: inputs) else {
            throw AudioSessionError.noUsableInput
        }
        try session.setPreferredInput(input)

        var stereoRequested = false
        var orientationName = "n/a"
        if input.portType == .builtInMic {
            stereoRequested = requestBuiltInStereo(on: input)
            if stereoRequested {
                let orientation = Self.stereoOrientation(for: interfaceOrientation)
                do {
                    try session.setPreferredInputOrientation(orientation)
                    orientationName = Self.name(of: orientation)
                } catch {
                    log.error("setPreferredInputOrientation failed: \(error.localizedDescription, privacy: .public)")
                    orientationName = "failed"
                }
            }
        }

        do {
            try session.setPreferredSampleRate(48_000)
        } catch {
            log.error("setPreferredSampleRate failed: \(error.localizedDescription, privacy: .public)")
        }

        try session.setActive(true)

        // Only ask for two channels when the route can provide them; mono interfaces stay mono.
        if session.maximumInputNumberOfChannels >= 2 {
            do {
                try session.setPreferredInputNumberOfChannels(2)
            } catch {
                log.error("setPreferredInputNumberOfChannels(2) failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        let info = try inspectRoute(stereoRequested: stereoRequested, orientationName: orientationName)
        log.info("Route: \(info.inputName, privacy: .public) [\(info.inputPortType, privacy: .public)] ch=\(info.channelCount) sr=\(info.sampleRate) pattern=\(info.polarPattern ?? "none", privacy: .public) stereo=\(info.capturesStereo)")
        return info
    }

    /// Reads the current route. Used after activation and again after a resume.
    func inspectRoute(stereoRequested: Bool, orientationName: String) throws -> RouteInfo {
        guard let port = session.currentRoute.inputs.first,
              port.portType != .bluetoothHFP, port.portType != .bluetoothLE else {
            throw AudioSessionError.noUsableInput
        }
        let channels = session.inputNumberOfChannels
        guard channels > 0 else { throw AudioSessionError.noInputChannels }
        let source = port.selectedDataSource
        return RouteInfo(inputName: port.portName,
                         inputPortType: port.portType.rawValue,
                         inputUID: port.uid,
                         isBuiltInMic: port.portType == .builtInMic,
                         channelCount: channels,
                         sampleRate: session.sampleRate,
                         dataSourceName: source?.dataSourceName,
                         polarPattern: source?.selectedPolarPattern?.rawValue,
                         stereoRequested: stereoRequested,
                         inputOrientation: orientationName)
    }

    var currentInputUID: String? {
        session.currentRoute.inputs.first?.uid
    }

    /// Re-activates after an interruption, before `record()` is called again.
    func reactivate() throws {
        try session.setActive(true)
    }

    func deactivate() {
        owner = .none
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            log.error("Deactivate failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Helpers

    private static func preferredInput(from inputs: [AVAudioSessionPortDescription]) -> AVAudioSessionPortDescription? {
        for type in inputPreference {
            if let match = inputs.first(where: { $0.portType == type }) {
                return match
            }
        }
        return nil
    }

    /// Selects a built-in mic data source that supports the stereo polar pattern (SPEC §2 steps 1–2).
    /// Returns false, leaving the default mono source, when the device has none or the request fails.
    private func requestBuiltInStereo(on input: AVAudioSessionPortDescription) -> Bool {
        let candidates = (input.dataSources ?? []).filter {
            $0.supportedPolarPatterns?.contains(.stereo) == true
        }
        guard let source = candidates.first(where: { $0.orientation == .front }) ?? candidates.first else {
            log.info("Built-in mic has no stereo-capable data source")
            return false
        }
        do {
            try source.setPreferredPolarPattern(.stereo)
            try input.setPreferredDataSource(source)
            return true
        } catch {
            log.error("Stereo data source setup failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func stereoOrientation(for orientation: UIInterfaceOrientation) -> AVAudioSession.StereoOrientation {
        switch orientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .unknown: return .portrait
        @unknown default: return .portrait
        }
    }

    private static func name(of orientation: AVAudioSession.StereoOrientation) -> String {
        switch orientation {
        case .portrait: return "portrait"
        case .portraitUpsideDown: return "portraitUpsideDown"
        case .landscapeLeft: return "landscapeLeft"
        case .landscapeRight: return "landscapeRight"
        case .none: return "none"
        @unknown default: return "unknown"
        }
    }
}

import SwiftUI
import UIKit

/// A library row (mockup 02): a small blob play button, the title with the date under it, and the
/// duration and size on the right. The active row is marked by its orange blob, its pause/play glyph, a
/// bold title and the row highlight, not by colour alone.
///
/// Taps: the blob, or anywhere but the title, plays, pauses or resumes (`onPlayPause`); the title calls
/// `onTitle`, which renames the active recording. VoiceOver sees one element: activating it plays or
/// pauses, and Rename is a named action.
struct RecordingRow: View {
    let recording: Recording
    let showDates: Bool
    let isCurrent: Bool
    let isPlaying: Bool
    let onPlayPause: () -> Void
    let onTitle: () -> Void
    let onRename: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var blobSize: CGFloat = 36
    @State private var blobTaps = 0

    /// Where the title starts, from the row's leading edge (the blob and the gap after it), for the
    /// divider line under the row. Approximate at large text sizes, which is fine for a decoration.
    static let titleInset: CGFloat = 50

    /// Idle Bloom ids for this row's blob, title and duration, stable per file.
    private var floatID: UInt64 {
        Seeded.seed(recording.filename) &* 4
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            playBlob
                .contentShape(Rectangle())
                .onTapGesture {
                    blobTaps += 1
                    onPlayPause()
                }
                .dreamFloat(floatID &+ 1)
            // At accessibility text sizes the duration goes under the title instead of squeezing it.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(recording.displayTitle())
                        .font(.fleeceLabel(.callout, weight: isCurrent ? .bold : .medium))
                        .foregroundStyle(Color.fleeceInk)
                        .lineLimit(2)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onTitle)
                    if showDates, let secondary = recording.secondaryText() {
                        Text(secondary)
                            .font(.footnote)
                            .foregroundStyle(Color.fleeceSecondaryInk)
                    }
                    availabilityBadge
                    if case .failed = recording.metadata {
                        Label("Can't read file", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.fleeceWarning)
                    }
                }
                .dreamFloat(floatID &+ 2)
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    Text(durationText)
                        .font(.fleeceLabel(.footnote).monospacedDigit())
                        .foregroundStyle(Color.fleeceInk)
                    if recording.fileSize > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
                            .font(.caption2)
                            .foregroundStyle(Color.fleeceSecondaryInk)
                    }
                }
                .accessibilityHidden(true)
                .dreamFloat(floatID &+ 3)
            }
        }
        .dreamWarp()
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlayPause)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(spokenDetails)
        .accessibilityHint(hint)
        .accessibilityAction(.default, onPlayPause)
        .accessibilityAction(named: "Rename", onRename)
    }

    /// Mockup 02's play-button colours, with the glyph colour that reads on each (at least 4.5:1).
    private static let blobColours: [(fill: UIColor, glyph: UIColor)] = [
        (Palette.sage, Palette.ink),
        (Palette.purple, Palette.paper),
        (Palette.buttercup, Palette.ink),
    ]

    /// Seeded by the filename, so each row keeps its own shape and colour. Orange while it's the active
    /// recording. Squashes on tap; the play/pause glyph swaps instantly.
    private var playBlob: some View {
        let seed = Seeded.seed(recording.filename)
        let colours = isCurrent
            ? (fill: Palette.orange, glyph: Palette.ink)
            : Self.blobColours[Int(seed % UInt64(Self.blobColours.count))]
        return ZStack {
            BlobShape(seed: seed)
                .fill(Color(uiColor: colours.fill))
            Image(systemName: isCurrent && isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: blobSize * 0.36, weight: .bold))
                .foregroundStyle(Color(uiColor: colours.glyph))
        }
        .frame(width: blobSize, height: blobSize)
        .transaction { $0.animation = nil }
        // Keyframes run on a fixed timeline every display frame; the old phase steps waited for each
        // spring to settle in turn, which looked stuttery.
        .keyframeAnimator(initialValue: CGFloat(1), trigger: blobTaps) { content, scale in
            content.scaleEffect(reduceMotion ? 1 : scale)
        } keyframes: { _ in
            CubicKeyframe(0.82, duration: 0.06)
            SpringKeyframe(1, duration: 0.32, spring: Spring(response: 0.22, dampingRatio: 0.5))
        }
        .accessibilityHidden(true)
    }

    /// "Playing, 3 minutes, 12 seconds, 4.5 MB" rather than the capsule's "03:12".
    private var spokenDetails: String {
        var parts: [String] = []
        if isCurrent { parts.append(isPlaying ? "Playing" : "Paused") }
        switch recording.metadata {
        case .loaded(let duration):
            parts.append(Duration.seconds(duration.rounded(.down))
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))
        case .loading:
            parts.append("Duration loading")
        case .failed:
            break
        }
        if recording.fileSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var availabilityBadge: some View {
        switch recording.availability {
        case .local:
            EmptyView()
        case .pendingTransfer:
            Label("On this iPhone, waiting to transfer", systemImage: "arrow.up.circle")
                .font(.caption)
                .foregroundStyle(Color.fleeceWarning)
        case .inCloud:
            Label("In iCloud", systemImage: "icloud.and.arrow.down")
                .font(.caption)
                .foregroundStyle(Color.fleeceSecondaryInk)
        case .downloading:
            Label("Downloading…", systemImage: "icloud.and.arrow.down")
                .font(.caption)
                .foregroundStyle(Color.fleeceSecondaryInk)
        }
    }

    private var hint: String {
        if isCurrent { return isPlaying ? "Pauses the recording" : "Resumes the recording" }
        switch recording.availability {
        case .inCloud: return "Downloads the recording from iCloud, then plays it"
        case .downloading: return "Downloading from iCloud"
        case .local, .pendingTransfer: return "Plays the recording"
        }
    }

    private var durationText: String {
        switch recording.metadata {
        case .loading: return "--:--"
        case .loaded(let duration): return DurationFormat.string(duration)
        case .failed: return "--:--"
        }
    }
}

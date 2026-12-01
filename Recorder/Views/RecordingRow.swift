import SwiftUI

/// A library row (mockup 02): a small blob play button, the title with the date under it, and the
/// duration and size on the right. The active row is marked by its orange blob, its pause/play glyph, a
/// bold title and the row highlight, not by colour alone.
struct RecordingRow: View {
    let recording: Recording
    let showDates: Bool
    let isCurrent: Bool
    let isPlaying: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var blobSize: CGFloat = 44

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            playBlob
            // At accessibility text sizes the duration goes under the title instead of squeezing it.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(recording.displayTitle())
                        .font(.fleeceLabel(.body, weight: isCurrent ? .bold : .medium))
                        .foregroundStyle(Color.fleeceInk)
                        .lineLimit(2)
                    if showDates, let secondary = recording.secondaryText() {
                        Text(secondary)
                            .font(.subheadline)
                            .foregroundStyle(Color.fleeceSecondaryInk)
                    }
                    availabilityBadge
                    if case .failed = recording.metadata {
                        Label("Can't read file", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Color.fleeceWarning)
                    }
                }
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    Text(durationText)
                        .font(.fleeceLabel(.subheadline).monospacedDigit())
                        .foregroundStyle(Color.fleeceInk)
                    if recording.fileSize > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(Color.fleeceSecondaryInk)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(spokenDetails)
        .accessibilityHint(hint)
    }

    /// Seeded by the filename, so each row keeps its own slightly different shape.
    private var playBlob: some View {
        ZStack {
            BlobShape(seed: Seeded.seed(recording.filename))
                .fill(isCurrent ? Color.fleecePlaying : Color.fleeceSage)
            Image(systemName: isCurrent && isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: blobSize * 0.36, weight: .bold))
                .foregroundStyle(Color.fleeceInkFixed)
        }
        .frame(width: blobSize, height: blobSize)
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
        if isCurrent { return "Renames the recording" }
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

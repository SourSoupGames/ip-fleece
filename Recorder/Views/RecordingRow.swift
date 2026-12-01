import SwiftUI

/// A library row (design inspo): a small date line above the title when "Show dates" is on, and a
/// play/duration capsule with the size beneath it on the right.
struct RecordingRow: View {
    let recording: Recording
    let showDates: Bool
    let isCurrent: Bool
    let isPlaying: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility text sizes the duration capsule goes under the title instead of squeezing it.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                if showDates, let secondary = recording.secondaryText() {
                    Text(secondary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(recording.displayTitle())
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isCurrent ? Color.red : Color.primary)
                    .lineLimit(2)
                availabilityBadge
                if case .failed = recording.metadata {
                    Label("Can't read file", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption2)
                    Text(durationText)
                        .font(.subheadline.monospacedDigit())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(isCurrent ? Color.red : Color.primary)
                .background(Color.red.opacity(isCurrent ? 0.22 : 0.1), in: Capsule())
                if recording.fileSize > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(spokenDetails)
        .accessibilityHint(hint)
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
                .foregroundStyle(.orange)
        case .inCloud:
            Label("In iCloud", systemImage: "icloud.and.arrow.down")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloading:
            Label("Downloading…", systemImage: "icloud.and.arrow.down")
                .font(.caption)
                .foregroundStyle(.blue)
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

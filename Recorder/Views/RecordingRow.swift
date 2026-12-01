import SwiftUI

/// A library row (design inspo): a small date line above the title when "Show dates" is on, and a
/// play/duration capsule with the size beneath it on the right.
struct RecordingRow: View {
    let recording: Recording
    let showDates: Bool
    let isCurrent: Bool
    let isPlaying: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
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
                if case .failed = recording.metadata {
                    Label("Can't read file", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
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
                Text(ByteCountFormatter.string(fromByteCount: recording.fileSize, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isCurrent ? "Renames the recording" : "Plays the recording")
    }

    private var durationText: String {
        switch recording.metadata {
        case .loading: return "--:--"
        case .loaded(let duration): return DurationFormat.string(duration)
        case .failed: return "--:--"
        }
    }
}

import SwiftUI

/// The Library tab (SPEC §1). Layout follows design inspo: a large "All recordings" title with a count,
/// month sections when sorted by date, and rows with a play/duration capsule.
struct LibraryView: View {
    @Environment(RecordingStore.self) private var store
    @Environment(PlaybackEngine.self) private var player
    @Environment(RecorderEngine.self) private var recorder
    @AppStorage("sortOrder") private var sortOrder: LibrarySortOrder = .newest
    @AppStorage("showDates") private var showDates = true

    @State private var renameTarget: Recording?
    @State private var renameText = ""
    @State private var lastTap: (id: UUID, date: Date)?
    @FocusState private var isRenameFocused: Bool
    @State private var message: String?
    @State private var showRecentlyDeleted = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    Section {
                        ForEach(section.items) { recording in
                            row(for: recording)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 14) {
                            if index == 0 {
                                countHeader
                            }
                            if let title = section.title {
                                Text(title)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("All recordings")
            .refreshable {
                await store.refresh()
            }
            .overlay {
                if store.hasLoaded, store.recordings.isEmpty {
                    ContentUnavailableView {
                        Label("No recordings", systemImage: "waveform")
                    } description: {
                        Text(store.loadError ?? "Recordings you make appear here. Files copied into On My iPhone → Recorder with the Files app appear after a refresh.")
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    viewMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showRecentlyDeleted = true
                    } label: {
                        Label("Recently Deleted", systemImage: "trash")
                    }
                }
            }
            .navigationDestination(isPresented: $showRecentlyDeleted) {
                RecentlyDeletedView()
            }
            .safeAreaInset(edge: .bottom) {
                if player.current != nil {
                    PlayerBar()
                }
            }
            .alert("Recorder", isPresented: isShowingMessage) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .onChange(of: player.errorMessage) { _, newValue in
                if let newValue {
                    message = newValue
                    player.dismissError()
                }
            }
            .onChange(of: isRenameFocused) { _, focused in
                if !focused { finishRename() }
            }
        }
    }

    // MARK: - Sections

    private struct LibrarySection {
        var id: String
        var title: String?
        var items: [Recording]
    }

    /// Month sections when sorted by date (as in the design reference); one untitled section otherwise.
    private var sections: [LibrarySection] {
        let sorted = store.sorted(sortOrder)
        guard sortOrder.isByDate else {
            return sorted.isEmpty ? [] : [LibrarySection(id: "all", title: nil, items: sorted)]
        }
        let calendar = Calendar.current
        var result: [LibrarySection] = []
        for recording in sorted {
            let parts = calendar.dateComponents([.year, .month], from: recording.date)
            let id = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            if result.last?.id == id {
                result[result.count - 1].items.append(recording)
            } else {
                result.append(LibrarySection(id: id, title: DisplayDateFormatter.current.month(recording.date),
                                             items: [recording]))
            }
        }
        return result
    }

    private var countHeader: some View {
        let count = store.recordings.count
        return Text("\(count) recording\(count == 1 ? "" : "s")")
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    private var viewMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortOrder) {
                ForEach(LibrarySortOrder.allCases) { order in
                    Text(order.label).tag(order)
                }
            }
            Toggle("Show dates", isOn: $showDates)
        } label: {
            Label("Sort and view options", systemImage: "line.3.horizontal.decrease.circle")
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func row(for recording: Recording) -> some View {
        if renameTarget?.id == recording.id {
            TextField(recording.displayTitle(), text: $renameText)
                .focused($isRenameFocused)
                .submitLabel(.done)
                .onSubmit { finishRename() }
                .onAppear { isRenameFocused = true }
                .accessibilityLabel("Title")
        } else {
            playRow(for: recording)
        }
    }

    private func playRow(for recording: Recording) -> some View {
        let isCurrent = player.current?.id == recording.id
        return Button {
            tap(recording)
        } label: {
            RecordingRow(recording: recording, showDates: showDates,
                         isCurrent: isCurrent, isPlaying: isCurrent && player.isPlaying)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                moveToRecentlyDeleted(recording)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                beginRename(recording)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button {
                beginRename(recording)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            ShareLink(item: recording.url) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                moveToRecentlyDeleted(recording)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    /// Tapping the active row renames it without touching playback; any other row plays from the start.
    private func tap(_ recording: Recording) {
        // The second half of a double-tap is ignored, so it can't open rename.
        let now = Date()
        if let lastTap, lastTap.id == recording.id, now.timeIntervalSince(lastTap.date) < 0.5 { return }
        lastTap = (recording.id, now)
        finishRename()
        if player.current?.id == recording.id {
            beginRename(recording)
            return
        }
        guard recorder.state.canStart else {
            message = AudioSessionError.recordingInProgress.localizedDescription
            return
        }
        // The queue follows the sort order the user is looking at (SPEC §8).
        let items = store.sorted(sortOrder).map {
            PlaybackItem(id: $0.id, url: $0.url, title: $0.displayTitle())
        }
        player.play(PlaybackItem(id: recording.id, url: recording.url, title: recording.displayTitle()), in: items)
    }

    // MARK: - Actions

    private var isShowingMessage: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private func beginRename(_ recording: Recording) {
        finishRename()
        renameText = recording.title ?? ""
        renameTarget = recording
    }

    /// Commits the inline rename, if one is open. An unchanged title is left alone, so a copied-in file
    /// isn't converted to a canonical name just by opening the field.
    private func finishRename() {
        guard let recording = renameTarget else { return }
        renameTarget = nil
        let title = renameText
        guard title != (recording.title ?? "") else { return }
        Task {
            do {
                try await store.rename(recording, to: title)
            } catch {
                message = "Couldn't rename. \(error.localizedDescription)"
            }
        }
    }

    private func moveToRecentlyDeleted(_ recording: Recording) {
        Task {
            do {
                try await store.moveToRecentlyDeleted(recording)
            } catch {
                message = "Couldn't delete “\(recording.displayTitle())”. It's still in the library. \(error.localizedDescription)"
            }
        }
    }
}

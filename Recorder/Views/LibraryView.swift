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
            .alert("Rename", isPresented: isRenaming, presenting: renameTarget) { recording in
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    commitRename(recording, title: renameText)
                }
            } message: { _ in
                Text("Leave the title empty to use the recording date.")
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

    private func row(for recording: Recording) -> some View {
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

    /// Tapping a row plays it; tapping the playing row toggles. A tap never starts a rename.
    private func tap(_ recording: Recording) {
        guard recorder.state.canStart else {
            message = AudioSessionError.recordingInProgress.localizedDescription
            return
        }
        player.play(PlaybackItem(id: recording.id, url: recording.url, title: recording.displayTitle()))
    }

    // MARK: - Actions

    private var isRenaming: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }

    private var isShowingMessage: Binding<Bool> {
        Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    }

    private func beginRename(_ recording: Recording) {
        renameText = recording.title ?? ""
        renameTarget = recording
    }

    private func commitRename(_ recording: Recording, title: String) {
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

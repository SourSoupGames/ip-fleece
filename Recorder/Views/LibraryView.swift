import SwiftUI

/// The Library tab (SPEC §1). Layout follows design inspo: a large "All recordings" title with a count,
/// month sections when sorted by date, and rows with a play/duration capsule.
struct LibraryView: View {
    @Environment(RecordingStore.self) private var store
    @Environment(PlaybackEngine.self) private var player
    @Environment(RecorderEngine.self) private var recorder
    @Environment(StorageSettings.self) private var storage
    @AppStorage("sortOrder") private var sortOrder: LibrarySortOrder = .newest
    @AppStorage("showDates") private var showDates = true

    @State private var renameTarget: Recording?
    @State private var renameText = ""
    @State private var lastTap: (id: UUID, date: Date)?
    @FocusState private var isRenameFocused: Bool
    @State private var message: String?
    @State private var showRecentlyDeleted = false
    @State private var showFolderPicker = false

    var body: some View {
        NavigationStack {
            List {
                storageBanner
                needsRecoverySection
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
            .scrollContentBackground(.hidden)
            .background(Color.fleeceBackground)
            .navigationTitle("All recordings")
            .refreshable {
                await store.refresh()
            }
            .overlay {
                if store.hasLoaded, store.recordings.isEmpty, !hasBanner, recorder.needsRecovery.isEmpty {
                    ContentUnavailableView {
                        Label("No recordings", systemImage: "waveform")
                    } description: {
                        Text(store.loadError ?? "Recordings you make appear here. Files copied into On My iPhone → Fleece with the Files app appear after a refresh.")
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    viewMenu
                }
                ToolbarItem(placement: .topBarLeading) {
                    storageMenu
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
            .sheet(isPresented: $showFolderPicker) {
                FolderPicker { url in
                    showFolderPicker = false
                    guard let url else { return }
                    Task {
                        if let failure = await storage.choose(url) {
                            message = failure
                        }
                    }
                }
                .ignoresSafeArea()
            }
            .safeAreaInset(edge: .bottom) {
                if player.current != nil {
                    PlayerBar()
                }
            }
            .alert("Fleece", isPresented: isShowingMessage) {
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
            .onChange(of: sortOrder, initial: true) {
                store.loadsAllMetadata = sortOrder == .duration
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

    // MARK: - Storage (SPEC §5, §6)

    private var folderDisplayName: String {
        storage.folderName.map { "“\($0)”" } ?? "the folder"
    }

    private var hasBanner: Bool {
        if case .unavailable = storage.state { return true }
        return storage.activeFolder != nil && (store.pendingTransferCount > 0 || store.transferFailure != nil)
    }

    private var storageMenu: some View {
        Menu {
            Section(locationDescription) {
                Button {
                    showFolderPicker = true
                } label: {
                    Label(storage.hasExternalPreference ? "Choose Another Folder…" : "Choose Folder…",
                          systemImage: "folder.badge.plus")
                }
                if storage.hasExternalPreference {
                    Button {
                        storage.useLocal()
                        Task {
                            await store.clearPendingTransfers()
                            await store.refresh()
                        }
                    } label: {
                        Label("Use On My iPhone", systemImage: "iphone")
                    }
                }
            }
        } label: {
            Label("Storage location", systemImage: "folder")
        }
    }

    private var locationDescription: String {
        switch storage.state {
        case .local: return "Saving to On My iPhone → Fleece"
        case .resolving: return "Opening \(folderDisplayName)…"
        case .external: return "Saving to \(folderDisplayName)"
        case .unavailable: return "\(folderDisplayName) is unavailable. Saving on this iPhone."
        }
    }

    @ViewBuilder
    private var storageBanner: some View {
        if case .unavailable(let reason) = storage.state {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Can't open \(folderDisplayName). New recordings are saved on this iPhone and moved there once it's back.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Retry") {
                            Task { await storage.resolve() }
                        }
                        Button("Choose Again") {
                            showFolderPicker = true
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }
        } else if storage.activeFolder != nil, store.pendingTransferCount > 0 || store.transferFailure != nil {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    let count = store.pendingTransferCount
                    Label("\(count) recording\(count == 1 ? " is" : "s are") on this iPhone, waiting to move to \(folderDisplayName).",
                          systemImage: "arrow.up.circle")
                    if let failure = store.transferFailure {
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("Retry") {
                        Task {
                            await store.retryTransfers()
                            await store.refresh()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// Working files that couldn't be finalised (SPEC §6). Share-only: never deleted from here.
    @ViewBuilder
    private var needsRecoverySection: some View {
        if !recorder.needsRecovery.isEmpty {
            Section {
                ForEach(recorder.needsRecovery, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(url.lastPathComponent)
                                .font(.body.weight(.semibold))
                                .lineLimit(2)
                            Text("May not play. Share it to keep a copy elsewhere.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share \(url.lastPathComponent)")
                    }
                }
            } header: {
                Label("Needs recovery", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .textCase(nil)
            } footer: {
                Text("These recordings were interrupted before they were finished. Their audio is kept in app storage.")
            }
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
        .task(id: recording.metadataKey) {
            store.requestMetadata(recording)
        }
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
            if recording.availability.isOnDevice {
                ShareLink(item: recording.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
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
        if !recording.availability.isOnDevice {
            // Download first, then play, unless something else was started meanwhile (SPEC §5).
            guard recording.availability == .inCloud else { return }
            let before = player.current?.id
            Task {
                if await store.download(recording) {
                    if player.current?.id == before, let ready = store.recordings.first(where: { $0.id == recording.id }) {
                        play(ready)
                    }
                } else {
                    message = "Couldn't download “\(recording.displayTitle())” from iCloud. Check the connection and try again."
                }
            }
            return
        }
        play(recording)
    }

    private func play(_ recording: Recording) {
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
        guard recording.availability == .local else {
            message = LibraryError.notRenamable(recording.availability).localizedDescription
            return
        }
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

import SwiftUI

/// The Library tab (SPEC §1, DESIGN §6, new-mockups/4.png): "your sounds." with a count, title search and
/// one options menu, month groups when sorted by date, compact rows inset from the edges (vines grow in
/// the margins), and the fleece player panel at the bottom.
struct LibraryView: View {
    let tabBar: FleeceTabBar
    @Environment(RecordingStore.self) private var store
    @Environment(PlaybackEngine.self) private var player
    @Environment(RecorderEngine.self) private var recorder
    @Environment(StorageSettings.self) private var storage
    @Environment(\.isTabVisible) private var isTabVisible
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(MotionSource.self) private var motion
    @AppStorage("sortOrder") private var sortOrder: LibrarySortOrder = .newest
    @AppStorage("showDates") private var showDates = true

    @State private var renameTarget: Recording?
    @State private var renameText = ""
    @State private var lastTap: (id: UUID, date: Date)?
    @FocusState private var isRenameFocused: Bool
    @State private var isSearching = false
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var message: String?
    @State private var showRecentlyDeleted = false
    @State private var showFolderPicker = false
    @State private var bloom = IdleBloom()
    @State private var tagPanel: LibraryTagPanel?

    /// Idle Bloom runs only while music plays on this page in the foreground, with nothing open over it
    /// (DESIGN §6). Automatic track changes keep `isPlaying` true, so they don't reset it.
    private var bloomRuns: Bool {
        player.isPlaying && isTabVisible && scenePhase == .active && renameTarget == nil
            && !showRecentlyDeleted && !showFolderPicker && tagPanel == nil && message == nil && !isSearchFocused
    }

    var body: some View {
        NavigationStack {
            List {
                libraryHeader
                storageBanner
                needsRecoverySection
                // A row rather than an overlay, so the header's menus stay usable in an empty library.
                if store.hasLoaded, store.recordings.isEmpty, !hasBanner, recorder.needsRecovery.isEmpty {
                    ContentUnavailableView {
                        Label("No recordings yet", systemImage: "waveform")
                    } description: {
                        Text(store.loadError ?? "Recordings you make appear here. Files copied into On My iPhone → Fleece with the Files app appear after a refresh.")
                    }
                    .foregroundStyle(Color.fleeceSecondaryInk)
                    .plainRow()
                }
                if !store.recordings.isEmpty, (isSearchingTitles || store.tags.hasFilter), visibleRecordings.isEmpty {
                    filterEmptyState
                }
                ForEach(sections, id: \.id) { section in
                    Section {
                        if let title = section.title {
                            monthHeader(title, showsGnome: section.id == sections.first?.id)
                        }
                        ForEach(section.items) { recording in
                            row(for: recording)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // The mask covers the safe area only: rows fade out under the clock (the navigation bar is
            // hidden) and just above the player and tab bar instead of showing through the gaps
            // between the lobes. The bloom's light and vines behind stay whole. The margin lets the
            // last row clear the fade.
            .contentMargins(.bottom, 10, for: .scrollContent)
            .contentMargins(.top, 8, for: .scrollContent)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 8)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 22)
                }
            }
            // Under the player and tab bar too: without this the NavigationStack's own black shows there.
            .background {
                Color.fleeceBackground
                    .overlay { BloomBackdrop() }
                    .background {
                        // The screen, in global coordinates: the floating things' walls.
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { bloom.bounds = proxy.frame(in: .global) }
                                .onChange(of: proxy.frame(in: .global)) { _, frame in bloom.bounds = frame }
                        }
                    }
                    .ignoresSafeArea()
            }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                await store.refresh()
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
            .sheet(item: $tagPanel) { panel in
                RecordingTagsView(panel: panel)
                    .environment(store)
                    .environment(\.colorScheme, .dark)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 2) {
                    if player.current != nil {
                        // The lobe zone overlaps the list a little, as in 4.png, so the resting panel
                        // doesn't leave a band of empty space above it. Rows fade out before the lobes.
                        PlayerBar()
                            .padding(.top, -14)
                    }
                    tabBar
                }
            }
            .overlay {
                BloomForeground()
                    .ignoresSafeArea()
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
            .onChange(of: isTabVisible, initial: true) {
                bloom.setLibraryVisible(isTabVisible)
            }
            .onChange(of: bloomRuns, initial: true) {
                bloom.motion = motion
                bloom.setRunning(bloomRuns)
            }
            .onChange(of: reduceMotion, initial: true) {
                bloom.reduceMotion = reduceMotion
            }
            // Any touch (tap, scroll, scrub, swipe, menu) settles the bloom; the touch itself still works.
            .background(TouchObserver { bloom.touched() })
        }
        .environment(bloom)
    }

    // MARK: - Sections

    private struct LibrarySection {
        var id: String
        var title: String?
        var items: [Recording]
    }

    private var isSearchingTitles: Bool {
        isSearching && !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Search and tag filters combine. New playback queues follow the visible list.
    private var visibleRecordings: [Recording] {
        let sorted = store.sorted(sortOrder)
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filterByTag = store.tags.hasFilter
        let search = isSearchingTitles
        return sorted.filter {
            (!filterByTag || store.tags.isShown(store.tag(for: $0).id))
                && (!search || $0.displayTitle().localizedStandardContains(query)
                    || ($0.secondaryText()?.localizedStandardContains(query) ?? false))
        }
    }

    private var filterEmptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.tags.hasFilter {
                Text(isSearchingTitles ? "No matching recordings in the shown tags." : "No recordings in the shown tags.")
                Button("Show All Tags") { store.showAllTags() }
                    .foregroundStyle(Color.fleeceInk)
            } else {
                Text("No titles match “\(searchText)”.")
            }
        }
        .font(.fleeceLabel(.subheadline))
        .foregroundStyle(Color.fleeceSecondaryInk)
        .plainRow(insets: EdgeInsets(top: 16, leading: 40, bottom: 8, trailing: 36))
    }

    /// Month sections when sorted by date (as in the design reference); one untitled section otherwise.
    private var sections: [LibrarySection] {
        let sorted = visibleRecordings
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

    /// 4.png: the handwritten title with the count tucked under it, search and options at the top right.
    private var libraryHeader: some View {
        let count = store.recordings.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                HandTitle(asset: "title-your-sounds", label: "Your sounds", height: 48)
                    .dreamWarp()
                    .layoutPriority(1)
                    .dreamFloat(1)
                Spacer(minLength: 8)
                // Without month headers the gnome has no line to stand on, so it waits up here.
                if sections.first?.title == nil {
                    bloomGnome
                }
                searchButton
                    .dreamFloat(2)
                tagsMenu
                    .dreamFloat(6)
                optionsMenu
                    .dreamFloat(3)
            }
            Text("\(count) little idea\(count == 1 ? "" : "s")")
                .font(.fleeceLabel(.subheadline))
                .foregroundStyle(Color.fleeceSecondaryInk)
                .padding(.leading, 30)
                .dreamFloat(4)
            if isSearching {
                searchField
                    .padding(.top, 12)
                    .padding(.trailing, 14)
            }
        }
        .plainRow(insets: EdgeInsets(top: 4, leading: 26, bottom: 2, trailing: 12))
    }

    private var bloomGnome: some View {
        BloomGnome()
            .frame(width: 50, height: 54)
            .dreamFloat(5)
            .accessibilityHidden(true)
    }

    /// Spaced capitals over a hand-drawn line; the bloom's gnome stands on the first one (4.png).
    private func monthHeader(_ title: String, showsGnome: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.fleeceLabel(.footnote, weight: .semibold))
                .tracking(1.8)
                .foregroundStyle(Color.fleeceSecondaryInk)
            WobblyLine(seed: Seeded.seed(title))
                .stroke(Color.fleeceDivider, lineWidth: 1.2)
                .frame(height: 2)
                .accessibilityHidden(true)
        }
        .dreamWarp()
        .dreamFloat(Seeded.seed(title))
        .overlay(alignment: .bottomTrailing) {
            if showsGnome {
                bloomGnome
                    .padding(.trailing, 60)
                    .offset(y: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .plainRow(insets: EdgeInsets(top: 14, leading: 40, bottom: 4, trailing: 30))
    }

    private var searchButton: some View {
        Button {
            if isSearching {
                closeSearch()
            } else {
                isSearching = true
            }
        } label: {
            menuLabel(isSearching ? "Close search" : "Search titles", systemImage: "magnifyingglass")
        }
        .buttonStyle(FleecePressStyle())
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.fleeceSecondaryInk)
                .accessibilityHidden(true)
            TextField("Search titles", text: $searchText)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onAppear { isSearchFocused = true }
            Button {
                closeSearch()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Color.fleeceSecondaryInk)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FleecePressStyle())
            .accessibilityLabel("Close search")
        }
        .font(.fleeceLabel(.body))
        .foregroundStyle(Color.fleeceInk)
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(Color.fleeceRowHighlight, in: Capsule())
    }

    private func closeSearch() {
        searchText = ""
        isSearchFocused = false
        isSearching = false
    }

    private func menuLabel(_ title: String, systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.title3.weight(.medium))
            .foregroundStyle(Color.fleeceInk)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    }

    private var tagsMenu: some View {
        Menu {
            Button { tagPanel = .filter } label: {
                Label("Filter by Tag…", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button { tagPanel = .manage } label: {
                Label("Manage Tags…", systemImage: "tag")
            }
            if store.tags.hasFilter {
                Button { store.showAllTags() } label: {
                    Label("Show All Tags", systemImage: "eye")
                }
            }
        } label: {
            menuLabel(store.tags.hasFilter ? "Tags, filter active" : "Tags",
                      systemImage: store.tags.hasFilter ? "tag.fill" : "tag")
        }
    }

    /// Sorting and view options, storage location and Recently Deleted, in one menu (4.png's sliders).
    private var optionsMenu: some View {
        Menu {
            Section {
                Picker("Sort by", selection: $sortOrder) {
                    ForEach(LibrarySortOrder.allCases) { order in
                        Text(order.label).tag(order)
                    }
                }
                Toggle("Show dates", isOn: $showDates)
            }
            storageAndDeletedItems
        } label: {
            menuLabel("Options, storage and Recently Deleted", systemImage: "slider.horizontal.3")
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

    /// Storage location and Recently Deleted.
    @ViewBuilder
    private var storageAndDeletedItems: some View {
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
        Section {
            Button {
                showRecentlyDeleted = true
            } label: {
                Label("Recently Deleted", systemImage: "trash")
            }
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
                        .foregroundStyle(Color.fleeceWarning)
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(Color.fleeceSecondaryInk)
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
                .foregroundStyle(Color.fleeceInk)
                .cardRow()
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
                            .foregroundStyle(Color.fleeceSecondaryInk)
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
                .foregroundStyle(Color.fleeceInk)
                .cardRow()
            }
        }
    }

    /// Working files that couldn't be finalised (SPEC §6). Share-only: never deleted from here.
    @ViewBuilder
    private var needsRecoverySection: some View {
        if !recorder.needsRecovery.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Needs recovery", systemImage: "exclamationmark.triangle")
                        .font(.fleeceLabel(.headline, weight: .semibold))
                        .foregroundStyle(Color.fleeceWarning)
                        .accessibilityAddTraits(.isHeader)
                    Text("These recordings were interrupted before they were finished. Their audio is kept in app storage.")
                        .font(.caption)
                        .foregroundStyle(Color.fleeceSecondaryInk)
                }
                .plainRow(insets: EdgeInsets(top: 14, leading: 20, bottom: 4, trailing: 20))
                ForEach(recorder.needsRecovery, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(url.lastPathComponent)
                                .font(.fleeceLabel(.body, weight: .semibold))
                                .foregroundStyle(Color.fleeceInk)
                                .lineLimit(2)
                            Text("May not play. Share it to keep a copy elsewhere.")
                                .font(.caption)
                                .foregroundStyle(Color.fleeceSecondaryInk)
                        }
                        Spacer(minLength: 8)
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Share \(url.lastPathComponent)")
                    }
                    .cardRow()
                }
            }
        }
    }

    // MARK: - Rows

    private func row(for recording: Recording) -> some View {
        let isCurrent = player.current?.id == recording.id
        return Group {
            if renameTarget?.id == recording.id {
                TextField(recording.displayTitle(), text: $renameText)
                    .font(.fleeceLabel(.body, weight: .medium))
                    .foregroundStyle(Color.fleeceInk)
                    .focused($isRenameFocused)
                    .submitLabel(.done)
                    .onSubmit { finishRename() }
                    .onAppear { isRenameFocused = true }
                    .accessibilityLabel("Title")
                    .padding(.vertical, 10)
            } else {
                playRow(for: recording)
            }
        }
        // A hand-drawn line under the title and numbers, a little askew (4.png), in place of the
        // system separator. It sprouts leaves as the Idle Bloom matures.
        .overlay(alignment: .bottom) {
            VineDivider(seed: Seeded.seed(recording.filename))
                .frame(height: 14)
                .padding(.leading, RecordingRow.titleInset)
                .padding(.trailing, -10)
                .offset(y: 7 + 7)
                .accessibilityHidden(true)
        }
        // The playing row's soft highlight fades away as the bloom matures (4.png marks it by its orange
        // blob, pause glyph and bold title alone).
        .listRowBackground(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isCurrent ? Color.fleeceRowHighlight : Color.clear)
                .opacity(1 - IdleBloom.stage(bloom.grown, from: 0.05, to: 0.35))
                .animation(.easeInOut(duration: 1), value: bloom.grown)
                .padding(.horizontal, 26)
                .padding(.vertical, 2)
        )
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 7, leading: 38, bottom: 7, trailing: 36))
    }

    private func playRow(for recording: Recording) -> some View {
        let isCurrent = player.current?.id == recording.id
        return RecordingRow(recording: recording, tag: store.tag(for: recording), showDates: showDates,
                            isCurrent: isCurrent, isPlaying: isCurrent && player.isPlaying,
                            onPlayPause: { playPause(recording) },
                            onTitle: { titleTapped(recording) },
                            onRename: { beginRename(recording) })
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
            Button {
                tagPanel = .assign(recording)
            } label: {
                Label("Tag", systemImage: "tag")
            }
            .tint(Color(uiColor: Palette.purple))
        }
        .contextMenu {
            Button {
                tagPanel = .assign(recording)
            } label: {
                Label("Tag: \(store.tag(for: recording).name)", systemImage: "tag")
            }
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

    /// The play blob, or anywhere on the row but the title: pauses or resumes the active recording, and
    /// plays any other from the start (SPEC §1).
    private func playPause(_ recording: Recording) {
        finishRename()
        if player.current?.id == recording.id {
            player.toggle()
            return
        }
        lastTap = (recording.id, Date())
        start(recording)
    }

    /// The title: renames the active recording without touching playback; on any other row it plays.
    private func titleTapped(_ recording: Recording) {
        guard player.current?.id == recording.id else {
            playPause(recording)
            return
        }
        // The second half of a double-tap that started playback is ignored, so it can't open rename.
        if let lastTap, lastTap.id == recording.id, Date().timeIntervalSince(lastTap.date) < 0.5 { return }
        beginRename(recording)
    }

    private func start(_ recording: Recording) {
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
        // The queue follows the list the user is looking at: its sort order, search and tag filters (SPEC §8).
        let items = visibleRecordings.map {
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

private extension View {
    /// A list row with no background or separator, for headers and notes.
    func plainRow(insets: EdgeInsets? = nil) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(insets)
    }

    /// A soft rounded card behind a banner row.
    func cardRow() -> some View {
        listRowBackground(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.fleeceRowHighlight)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
        )
        .listRowSeparator(.hidden)
    }
}

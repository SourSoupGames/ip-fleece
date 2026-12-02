import SwiftUI

/// The engines and the store, created once for the life of the process and injected. Views never
/// create audio engines.
@MainActor
final class AppServices {
    let session: AudioSessionManager
    let recorder: RecorderEngine
    let player: PlaybackEngine
    let store: RecordingStore
    let storage: StorageSettings
    let motion = MotionSource()

    init() {
        let session = AudioSessionManager()
        let player = PlaybackEngine(session: session)
        // One instance, shared, so every manifest change goes through the same lock.
        let recovery = RecoveryStore.standard()
        let store = RecordingStore.standard(recovery: recovery)
        let storage = StorageSettings()
        recorder = RecorderEngine(session: session, recovery: recovery, storage: storage)
        self.session = session
        self.player = player
        self.store = store
        self.storage = storage

        // The player lets go of the old folder's files before its access ends (SPEC §5).
        storage.willChangeFolder = { [weak player] in player?.stop() }
        store.externalFolderFailed = { [weak storage] reason in storage?.markUnavailable(reason) }

        // Recording and playback are mutually exclusive (SPEC §7): a starting recording stops playback.
        session.willStartRecording = { [weak player] in player?.stop() }
        // The player releases a file before it leaves the library, and follows renames (SPEC §9).
        store.willRemoveRecording = { [weak player] id in player?.recordingWillBeRemoved(id) }
        store.didRenameRecording = { [weak player] recording in
            player?.updateReference(id: recording.id, url: recording.url, title: recording.displayTitle())
        }
    }
}

@main
struct RecorderApp: App {
    @State private var services = AppServices()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services.recorder)
                .environment(services.player)
                .environment(services.store)
                .environment(services.storage)
                .environment(services.motion)
        }
    }
}

enum AppTab: Hashable {
    case record, library
}

/// Two tabs (SPEC §1). Both screens stay alive in a ZStack, so switching never recreates them or
/// touches the engines; the hidden one gets `isTabVisible == false` and stops its timers.
///
/// Each screen has one fixed look, as in the mockups: Record is Daylight, Library is Nightfall. The
/// window follows the visible tab, so the status bar and menus match it. Switching slides the screens
/// sideways on a quick spring, never a fade (Reduce Motion: instant). Each screen
/// draws the tab bar in its own bottom inset: a NavigationStack doesn't pass an outer inset on to its
/// content, which left the Library's player under the bar.
///
/// `followStorage()` points the library at the active folder: the external one when it's reachable,
/// otherwise `Documents/` (the fallback in SPEC §5).
private struct RootView: View {
    @Environment(RecorderEngine.self) private var recorder
    @Environment(RecordingStore.self) private var store
    @Environment(StorageSettings.self) private var storage
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: AppTab = .record

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
            ZStack {
                screen(.record, offscreen: -width) { RecordView(tabBar: FleeceTabBar(selection: $tab)) }
                    .environment(\.colorScheme, .light)
                screen(.library, offscreen: width) { LibraryView(tabBar: FleeceTabBar(selection: $tab)) }
                    .environment(\.colorScheme, .dark)
            }
        }
        .background(Color.fleeceBackground.ignoresSafeArea())
        .preferredColorScheme(tab == .record ? .light : .dark)
        .tint(Color.fleeceSecondaryInk)
        .task {
            // Recovery runs first so recovered files are in the first listing; waiting transfers are
            // retried once the folder is known.
            await storage.resolve()
            followStorage()
            await recorder.runLaunchRecovery()
            await store.retryTransfers()
            await store.refresh()
        }
        .onChange(of: recorder.lastSavedURL) {
            Task { await store.refresh() }
        }
        .onChange(of: storage.state) {
            guard recorder.isReady else { return }
            followStorage()
            Task {
                await store.retryTransfers()
                await store.refresh()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Picks up files copied in or out with the Files app, and retries waiting transfers.
            if phase == .active, recorder.isReady {
                Task {
                    await store.retryTransfers()
                    await store.refresh()
                }
            }
        }
    }

    private func followStorage() {
        store.setLocation(externalFolder: storage.activeFolder, tracksTransfers: storage.hasExternalPreference)
    }

    /// `offscreen` is where the screen waits while hidden: Record off to the left, Library to the right.
    private func screen<Content: View>(_ which: AppTab, offscreen: CGFloat,
                                       @ViewBuilder content: () -> Content) -> some View {
        let isVisible = tab == which
        return content()
            .environment(\.isTabVisible, isVisible)
            // Only the slide animates; nothing inside the screens picks up this animation.
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.88)) { content in
                content.offset(x: isVisible ? 0 : offscreen)
            }
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
    }
}

/// The pill tab bar (mockups 01 and 02).
struct FleeceTabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 4) {
            item(.record, title: "Record", systemImage: "mic.fill")
            item(.library, title: "Library", systemImage: "music.note.list")
        }
        .padding(4)
        .background(Color.fleeceBar, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    private func item(_ tab: AppTab, title: String, systemImage: String) -> some View {
        let isSelected = selection == tab
        return Button {
            selection = tab
        } label: {
            Label(title, systemImage: systemImage)
                .font(.fleeceLabel(.headline, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.fleeceInk : Color.fleeceSecondaryInk)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.fleeceBarSelected)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(FleecePressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

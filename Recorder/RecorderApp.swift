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
        }
    }
}

/// Two tabs (SPEC §1). Switching tabs never touches the engines.
///
/// `followStorage()` points the library at the active folder: the external one when it's reachable,
/// otherwise `Documents/` (the fallback in SPEC §5).
private struct RootView: View {
    @Environment(RecorderEngine.self) private var recorder
    @Environment(RecordingStore.self) private var store
    @Environment(StorageSettings.self) private var storage
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            RecordView()
                .tabItem { Label("Record", systemImage: "mic.fill") }
            LibraryView()
                .tabItem { Label("Library", systemImage: "list.bullet") }
        }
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
}

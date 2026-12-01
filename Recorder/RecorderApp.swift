import SwiftUI

/// The engines and the store, created once for the life of the process and injected. Views never
/// create audio engines.
@MainActor
final class AppServices {
    let session: AudioSessionManager
    let recorder: RecorderEngine
    let player: PlaybackEngine
    let store: RecordingStore

    init() {
        let session = AudioSessionManager()
        let player = PlaybackEngine(session: session)
        let store = RecordingStore.standard()
        recorder = RecorderEngine(session: session, recovery: RecoveryStore.standard())
        self.session = session
        self.player = player
        self.store = store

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
        }
    }
}

/// Two tabs (SPEC §1). Switching tabs never touches the engines.
private struct RootView: View {
    @Environment(RecorderEngine.self) private var recorder
    @Environment(RecordingStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            RecordView()
                .tabItem { Label("Record", systemImage: "mic.fill") }
            LibraryView()
                .tabItem { Label("Library", systemImage: "list.bullet") }
        }
        .task {
            // Recovery runs first so recovered files are in the first listing.
            await recorder.runLaunchRecovery()
            await store.refresh()
        }
        .onChange(of: recorder.lastSavedURL) {
            Task { await store.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Picks up files copied in or out with the Files app.
            if phase == .active, recorder.isReady {
                Task { await store.refresh() }
            }
        }
    }
}

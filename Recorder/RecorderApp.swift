import SwiftUI

@main
struct RecorderApp: App {
    // Created once for the life of the process and injected; views never create audio engines.
    @State private var recorder = RecorderEngine(session: AudioSessionManager(),
                                                 recovery: RecoveryStore.standard())

    var body: some Scene {
        WindowGroup {
            RecordView()
                .environment(recorder)
                .task {
                    await recorder.runLaunchRecovery()
                }
        }
    }
}

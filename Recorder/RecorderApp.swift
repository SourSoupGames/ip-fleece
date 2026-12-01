import SwiftUI

@main
struct RecorderApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: 8) {
            Text("Recorder")
                .font(.largeTitle.bold())
            Text(versionText)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}

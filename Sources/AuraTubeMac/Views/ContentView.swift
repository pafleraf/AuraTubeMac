import SwiftUI

struct ContentView: View {
    let store: AppStore

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "opticaldisc")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(.tint)

            Text(store.appName)
                .font(.largeTitle.bold())

            Text(store.statusMessage)
                .font(.body)
                .foregroundStyle(.secondary)

            Text("Core v\(store.coreVersion) · macOS 14+ · Apple Silicon (arm64)")
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

#Preview {
    ContentView(store: AppStore())
}

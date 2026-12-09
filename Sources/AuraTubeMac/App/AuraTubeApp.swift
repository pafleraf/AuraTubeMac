import SwiftUI
import AuraTubeCore

@main
struct AuraTubeApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup(AuraTubeInfo.appName) {
            ContentView(store: store)
                .frame(minWidth: 860, minHeight: 580)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.saveImmediately()
                }
        }
        .defaultSize(width: 1140, height: 740)
    }
}

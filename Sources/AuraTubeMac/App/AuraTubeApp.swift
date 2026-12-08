import SwiftUI
import AuraTubeCore

@main
struct AuraTubeApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup(AuraTubeInfo.appName) {
            ContentView(store: store)
                .frame(minWidth: 880, minHeight: 560)
        }
        .defaultSize(width: 1120, height: 720)
    }
}

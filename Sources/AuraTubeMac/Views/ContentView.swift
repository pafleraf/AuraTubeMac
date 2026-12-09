import SwiftUI

struct ContentView: View {
    let store: AppStore

    var body: some View {
        ZStack {
            // Keeps the WKWebView YouTube IFrame bridge mounted in the window hierarchy
            YouTubeBridgeHostView(adapter: store.playback.youtubeAdapter)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)

            VStack(spacing: 16) {
                Image(systemName: "opticaldisc")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(.tint)

                Text(store.appName)
                    .font(.largeTitle.bold())

                Text(store.statusMessage)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if let track = store.currentTrack {
                    HStack(spacing: 12) {
                        Button(action: { store.playback.previousTrack() }) {
                            Image(systemName: "backward.fill")
                        }
                        Button(action: { store.playback.togglePlayPause() }) {
                            Image(systemName: store.playback.isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        Button(action: { store.playback.nextTrack() }) {
                            Image(systemName: "forward.fill")
                        }
                    }
                    Text("\(track.title) — \(track.author)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

#Preview {
    ContentView(store: AppStore())
}

import SwiftUI
import AuraTubeCore

struct ContentView: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .top) {
            // Persistent hidden 1x1 WKWebView keeping YouTube IFrame audio bridge active
            YouTubeBridgeHostView(adapter: store.playback.youtubeAdapter)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)

            // Dual-column resizable macOS Workspace Split
            HSplitView {
                PlayerStageView(store: store)
                    .frame(minWidth: 340, idealWidth: 420, maxWidth: 520, maxHeight: .infinity)

                LibraryWorkspaceView(store: store)
                    .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(14)

            // Non-intrusive top toast banner
            if let toast = store.toast {
                toastBanner(toast)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toast)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(store.preferredColorScheme)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 8) {
                    Image(systemName: "opticaldisc")
                        .foregroundStyle(Color.accentColor)
                    Text(store.appName)
                        .font(.headline)

                    if !store.isOnline {
                        Label("Sin conexión", systemImage: "wifi.slash")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.red.opacity(0.14)))
                    }
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.isAddContentPopoverPresented.toggle()
                } label: {
                    Label("Añadir pista o enlace", systemImage: "plus")
                }
                .popover(isPresented: $store.isAddContentPopoverPresented, arrowEdge: .bottom) {
                    AddContentPopoverView(store: store)
                }
                .help("Añadir enlace de YouTube o archivo .vgm/.vgz")
            }
        }
        .sheet(isPresented: $store.isQueueSheetPresented) {
            QueueSheetView(store: store) {
                store.isQueueSheetPresented = false
            }
        }
        .sheet(item: $store.trackForAddToPlaylistModal) { track in
            AddToPlaylistSheet(store: store, track: track) {
                store.trackForAddToPlaylistModal = nil
            }
        }
    }

    private func toastBanner(_ toast: AppToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? .red : Color.accentColor)
            Text(toast.text)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThickMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(toast.isError ? Color.red.opacity(0.4) : Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }
}

#Preview {
    ContentView(store: AppStore())
        .frame(width: 1120, height: 720)
}

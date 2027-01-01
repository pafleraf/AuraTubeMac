import SwiftUI
import AuraTubeCore

/// Root macOS HIG window shell using `NavigationSplitView`, unified toolbar with `.searchable`,
/// non-modal right `.inspector` for the Queue, and persistent bottom `NowPlayingBarView`.
struct ContentView: View {
    @Bindable var store: AppStore

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isWindowDropTargeted: Bool = false
    @State private var playlistPendingDeletion: Playlist?
    @State private var newPlaylistName: String = ""

    private var activeDestination: SidebarDestination {
        store.selectedDestination ?? .nowPlaying
    }

    private var navigationTitleText: String {
        switch activeDestination {
        case .nowPlaying:
            return "En reproducción"
        case .channels:
            return "Canales"
        case .history:
            return "Historial"
        case .zophar:
            return "Zophar Music"
        case .playlist(let id):
            return store.state.playlists.first(where: { $0.id == id })?.name ?? "Lista"
        }
    }

    private var searchPrompt: String {
        switch activeDestination {
        case .channels:
            return "Buscar episodios o canales"
        case .history:
            return "Buscar en el historial"
        case .zophar:
            return "Filtrar directorio de Zophar"
        case .playlist:
            return "Filtrar pistas de esta lista"
        case .nowPlaying:
            return "Buscar en la cola"
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Physically separate the persistent bottom NowPlayingBarView from the NavigationSplitView
            // so the player bar never overlaps lists, pagination controls, sidebar, or queue inspector.
            VStack(spacing: 0) {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarView
                        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
                } detail: {
                    detailView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
                .inspector(isPresented: $store.isQueueInspectorPresented) {
                    QueueInspectorView(store: store)
                        .inspectorColumnWidth(min: 260, ideal: 300, max: 360)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                NowPlayingBarView(store: store)
            }
            .navigationTitle(navigationTitleText)
            .searchable(
                text: $store.toolbarSearchText,
                placement: .toolbar,
                prompt: searchPrompt
            )
            .toolbar {
                if !store.isOnline {
                    ToolbarItem(placement: .status) {
                        Label("Sin conexión", systemImage: "wifi.slash")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.red.opacity(0.14)))
                    }
                }

                // Contextual view actions in unified toolbar
                if case .channels = activeDestination {
                    ToolbarItemGroup(placement: .automatic) {
                        if store.newCountByChannel.total > 0 {
                            Button {
                                store.markAllEpisodesAsSeen()
                            } label: {
                                Label("Marcar vistos", systemImage: "checkmark.circle")
                            }
                            .help("Marcar todos los episodios como vistos")
                        }

                        Button {
                            Task { await store.refreshAllChannelFeeds() }
                        } label: {
                            if store.isRefreshingFeed {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Actualizar", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(store.isRefreshingFeed || store.state.subscriptions.isEmpty)
                        .help("Actualizar feeds RSS de canales (⇧⌘R)")
                    }
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        store.isAddContentPopoverPresented.toggle()
                    } label: {
                        Label("Añadir enlace o VGM", systemImage: "plus")
                    }
                    .popover(isPresented: $store.isAddContentPopoverPresented, arrowEdge: .bottom) {
                        AddContentPopoverView(store: store)
                    }
                    .help("Añadir enlace de YouTube o archivo .vgm/.vgz (⌘N)")

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            store.isQueueInspectorPresented.toggle()
                        }
                    } label: {
                        Label("Cola de reproducción", systemImage: "sidebar.right")
                    }
                    .help("Mostrar u ocultar cola de reproducción (⌘L)")
                }
            }

            // Non-intrusive top toast pill
            if let toast = store.toast {
                toastBanner(toast)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }

            // Global Drag & Drop overlay for .vgm/.vgz and YouTube URLs
            if isWindowDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [10, 6]))
                    .background(Color.accentColor.opacity(0.08))
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 38))
                                .foregroundStyle(Color.accentColor)
                            Text("Suelta un archivo .vgm / .vgz o un enlace de YouTube")
                                .font(.headline)
                        }
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                    .zIndex(60)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toast)
        .preferredColorScheme(store.preferredColorScheme)
        .task(id: store.currentTrack?.videoId) {
            await store.refreshActiveArtworkPalette()
        }
        .onChange(of: store.selectedDestination) { _, newValue in
            store.toolbarSearchText = ""
            if newValue != .nowPlaying && store.isImmersiveFocusMode {
                store.isImmersiveFocusMode = false
            }
        }
        .onChange(of: store.isImmersiveFocusMode) { _, focused in
            withAnimation(.snappy(duration: 0.24)) {
                if focused {
                    columnVisibility = .detailOnly
                    store.isQueueInspectorPresented = false
                } else {
                    columnVisibility = .all
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.handleIncomingURLs(urls)
            return true
        } isTargeted: { targeted in
            isWindowDropTargeted = targeted
        }
        .sheet(item: $store.trackForAddToPlaylistModal) { track in
            AddToPlaylistSheet(store: store, track: track) {
                store.trackForAddToPlaylistModal = nil
            }
        }
        .sheet(isPresented: $store.isNewPlaylistSheetPresented) {
            newPlaylistSheet
        }
        .confirmationDialog(
            "¿Eliminar lista \"\(playlistPendingDeletion?.name ?? "")\"?",
            isPresented: Binding(
                get: { playlistPendingDeletion != nil },
                set: { if !$0 { playlistPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Eliminar lista", role: .destructive) {
                if let pl = playlistPendingDeletion {
                    store.deletePlaylist(id: pl.id)
                }
                playlistPendingDeletion = nil
            }
            Button("Cancelar", role: .cancel) {
                playlistPendingDeletion = nil
            }
        }
    }

    // MARK: - Translucent Native Sidebar

    private var sidebarView: some View {
        List(selection: $store.selectedDestination) {
            Section(AuraTubeInfo.appName) {
                Label("En reproducción", systemImage: "waveform.circle")
                    .tag(SidebarDestination.nowPlaying)

                Label("Canales", systemImage: "dot.radiowaves.left.and.right")
                    .badge(store.newCountByChannel.total)
                    .tag(SidebarDestination.channels)

                Label("Historial", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarDestination.history)

                Label("Zophar Music", systemImage: "gamecontroller")
                    .tag(SidebarDestination.zophar)
            }

            Section {
                if store.state.playlists.isEmpty {
                    Text("Sin listas todavía")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(store.state.playlists) { playlist in
                        Label(playlist.name, systemImage: "music.note.list")
                            .badge(playlist.tracks.count)
                            .tag(SidebarDestination.playlist(playlist.id))
                            .contextMenu {
                                Button {
                                    store.playEntirePlaylist(playlist, startIndex: 0)
                                } label: {
                                    Label("Reproducir lista", systemImage: "play.fill")
                                }
                                .disabled(playlist.tracks.isEmpty)

                                Divider()

                                Button(role: .destructive) {
                                    playlistPendingDeletion = playlist
                                } label: {
                                    Label("Eliminar lista…", systemImage: "trash")
                                }
                            }
                    }
                }
            } header: {
                HStack {
                    Text("Listas")
                    Spacer()
                    Button {
                        newPlaylistName = ""
                        store.isNewPlaylistSheetPresented = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .help("Crear nueva lista de reproducción")
                }
            }
        }
        .listStyle(.sidebar)
    }

    // MARK: - Detail Canvas

    @ViewBuilder
    private var detailView: some View {
        switch activeDestination {
        case .nowPlaying:
            PlayerStageView(store: store)

        case .channels:
            ChannelsPanelView(store: store, searchQuery: store.toolbarSearchText)

        case .history:
            HistorySectionView(store: store, searchQuery: store.toolbarSearchText)

        case .zophar:
            ZopharBrowserView(store: store, searchQuery: store.toolbarSearchText)

        case .playlist(let id):
            if let playlist = store.state.playlists.first(where: { $0.id == id }) {
                PlaylistsSectionView(
                    store: store,
                    playlist: playlist,
                    searchQuery: store.toolbarSearchText
                )
            } else {
                ContentUnavailableView(
                    "Lista no encontrada",
                    systemImage: "music.note.list",
                    description: Text("Selecciona otra lista en la barra lateral o crea una nueva.")
                )
            }
        }
    }

    // MARK: - Sheets & Toasts

    private var newPlaylistSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Nueva lista de reproducción")
                .font(.headline)

            TextField("Nombre de la lista…", text: $newPlaylistName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submitNewPlaylist)

            HStack {
                Spacer()
                Button("Cancelar") {
                    store.isNewPlaylistSheetPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Button("Crear", action: submitNewPlaylist)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func submitNewPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.createPlaylist(name: trimmed)
        newPlaylistName = ""
        store.isNewPlaylistSheetPresented = false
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
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(toast.isError ? Color.red.opacity(0.4) : Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }
}

#Preview {
    ContentView(store: AppStore())
        .frame(width: 1140, height: 740)
}

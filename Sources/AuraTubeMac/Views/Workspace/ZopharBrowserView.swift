import SwiftUI
import AuraTubeCore

/// Persistent observable state for ZopharBrowserView so navigating to "En reproducción" and back
/// preserves the user's current system, loaded pages, and open game album.
@MainActor
@Observable
final class ZopharBrowserState {
    enum Route: Equatable {
        case systems
        case systemDirectory(ZopharSystem)
        case searchResults(String)
        case gameDetail(summary: ZopharGameSummary, parentSystem: ZopharSystem?, parentSearch: String?)
    }

    var route: Route = .systems
    var vgmOnlyFilter: Bool = true
    var systems: [ZopharSystem] = []
    var loadedGames: [ZopharGameSummary] = []
    var loadedPageCount: Int = 0
    var currentPage: Int = 1
    var totalPages: Int = 1
    var loadedGame: ZopharGamePage?
    var isLoading: Bool = false
    var isLoadingMorePages: Bool = false
    var errorMessage: String?
    var remoteSearchInput: String = ""
}

/// Native macOS HIG directory-tree browser for Zophar's Domain Music (`https://www.zophar.net/music`).
/// Supports Systems -> Multi-page Games (incremental + load-all + page navigation) -> Game Soundtrack Album
/// with real `thumbs_large` cover art, Core Audio DSP streaming playback, and original VGM/VGZ `.zip` import.
struct ZopharBrowserView: View {
    let store: AppStore
    let searchQuery: String

    @State private var selectedGameId: String?
    @State private var selectedTrackId: String?
    @State private var hoveredTrackId: String?

    private var nav: ZopharBrowserState { store.zopharBrowser }

    private var trimmedSearch: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayedSystems: [ZopharSystem] {
        var list = nav.vgmOnlyFilter ? nav.systems.filter(\.isVgmNative) : nav.systems
        if !trimmedSearch.isEmpty {
            let needle = trimmedSearch.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            list = list.filter {
                $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
            }
        }
        return list
    }

    private var displayedDirectoryGames: [ZopharGameSummary] {
        let base = nav.loadedGames
        guard !trimmedSearch.isEmpty else { return base }
        if case .searchResults(let activeQuery) = nav.route,
           activeQuery.caseInsensitiveCompare(trimmedSearch) == .orderedSame {
            return base
        }
        let needle = trimmedSearch.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return base.filter { g in
            g.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle) ||
            (g.alternativeNames?.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle) ?? false)
        }
    }

    private var displayedGameTracks: [ZopharTrackEntry] {
        guard let game = nav.loadedGame else { return [] }
        guard !trimmedSearch.isEmpty else { return game.tracks }
        let needle = trimmedSearch.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return game.tracks.filter {
            $0.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
        }
    }

    private var hasUnloadedPages: Bool {
        nav.loadedPageCount < nav.totalPages
    }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumbAndControlsBar
            Divider()

            if nav.isLoading && isCurrentContentEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Cargando catálogo de Zophar's Domain…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage = nav.errorMessage, isCurrentContentEmpty {
                ContentUnavailableView {
                    Label("Error al conectar con Zophar", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Reintentar") {
                        Task { await reloadCurrentRoute(forceRefresh: true) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                routeContent
            }
        }
        .task {
            if nav.systems.isEmpty {
                await loadSystems(forceRefresh: false)
            }
        }
    }

    private var isCurrentContentEmpty: Bool {
        switch nav.route {
        case .systems: return nav.systems.isEmpty
        case .systemDirectory, .searchResults: return nav.loadedGames.isEmpty
        case .gameDetail: return nav.loadedGame == nil
        }
    }

    // MARK: - Breadcrumb & Filter Bar

    private var breadcrumbAndControlsBar: some View {
        @Bindable var bindableNav = nav

        return VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                if nav.route != .systems {
                    Button {
                        navigateBack()
                    } label: {
                        Label("Volver", systemImage: "chevron.left")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Interactive directory breadcrumb path
                HStack(spacing: 5) {
                    Button("Zophar Music") {
                        nav.route = .systems
                        nav.loadedGame = nil
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(nav.route == .systems ? .semibold : .regular))
                    .foregroundStyle(nav.route == .systems ? .primary : .secondary)
                    .lineLimit(1)

                    switch nav.route {
                    case .systems:
                        EmptyView()

                    case .systemDirectory(let system):
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Text(system.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)

                    case .searchResults(let q):
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Text("Búsqueda: \"\(q)\"")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)

                    case .gameDetail(let summary, let parentSystem, let parentSearch):
                        if let parentSystem {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            Button(parentSystem.name) {
                                nav.route = .systemDirectory(parentSystem)
                                nav.loadedGame = nil
                            }
                            .buttonStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        } else if let parentSearch {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            Button("Búsqueda: \"\(parentSearch)\"") {
                                nav.route = .searchResults(parentSearch)
                                nav.loadedGame = nil
                            }
                            .buttonStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Text(nav.loadedGame?.title ?? summary.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if nav.isLoading || nav.isLoadingMorePages {
                    ProgressView().controlSize(.small)
                }

                if nav.route == .systems {
                    Picker("Filtro de sistemas", selection: $bindableNav.vgmOnlyFilter) {
                        Text("Solo VGM/VGZ").tag(true)
                        Text("Todos").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .fixedSize()
                }

                Button {
                    Task { await reloadCurrentRoute(forceRefresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(nav.isLoading || nav.isLoadingMorePages)
                .help("Recargar directorio desde zophar.net")
            }

            // Global Zophar search bar
            HStack(spacing: 8) {
                TextField("Buscar cualquier juego en zophar.net/music (ej. Sonic, Streets of Rage, OutRun)…", text: $bindableNav.remoteSearchInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        let q = nav.remoteSearchInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !q.isEmpty else { return }
                        Task { await runGlobalSearch(query: q) }
                    }

                Button {
                    let q = nav.remoteSearchInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !q.isEmpty else { return }
                    Task { await runGlobalSearch(query: q) }
                } label: {
                    Label("Buscar en Zophar", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(nav.isLoading || nav.remoteSearchInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if !trimmedSearch.isEmpty && trimmedSearch != nav.remoteSearchInput {
                    Button("Buscar \"\(trimmedSearch)\" en Zophar") {
                        nav.remoteSearchInput = trimmedSearch
                        Task { await runGlobalSearch(query: trimmedSearch) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Route Content Switcher

    @ViewBuilder
    private var routeContent: some View {
        switch nav.route {
        case .systems:
            systemsDirectoryView
        case .systemDirectory(let system):
            gamesListView(parentSystem: system, parentSearch: nil)
        case .searchResults(let query):
            gamesListView(parentSystem: nil, parentSearch: query)
        case .gameDetail(let summary, _, _):
            if let game = nav.loadedGame {
                gameDetailView(game)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Cargando pistas y carátula de \(summary.title)…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Level 1: Systems Directory Tree

    private var systemsDirectoryView: some View {
        let groups = ["Consolas", "Arcade", "Ordenadores"]
        return List {
            ForEach(groups, id: \.self) { groupName in
                let items = displayedSystems.filter { $0.group == groupName }
                if !items.isEmpty {
                    Section(groupName) {
                        ForEach(items) { system in
                            Button {
                                Task { await openSystem(system) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: iconName(for: system))
                                        .font(.title3)
                                        .foregroundStyle(system.isVgmNative ? Color.accentColor : .secondary)
                                        .frame(width: 26)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(system.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("/music/\(system.slug)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.tertiary)
                                    }

                                    Spacer()

                                    if system.isVgmNative {
                                        Text("VGM / VGZ")
                                            .font(.caption2.monospaced().weight(.semibold))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                                            .foregroundStyle(Color.accentColor)
                                    }

                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    // MARK: - Level 2: Multi-Page Games List (Incremental + Load All + Direct Page Selector)

    private func gamesListView(parentSystem: ZopharSystem?, parentSearch: String?) -> some View {
        VStack(spacing: 0) {
            // Always-visible summary & multi-page loader bar right at the top of the directory
            HStack(spacing: 10) {
                Text(
                    nav.totalPages > 1
                        ? "\(nav.loadedGames.count) juegos cargados · Páginas \(nav.loadedPageCount) de \(nav.totalPages)"
                        : "\(nav.loadedGames.count) juegos"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                Spacer()

                if hasUnloadedPages {
                    Button {
                        Task { await loadNextPageAppending() }
                    } label: {
                        HStack(spacing: 5) {
                            if nav.isLoadingMorePages {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "plus.circle")
                            }
                            Text("Cargar pág. \(nav.loadedPageCount + 1)")
                        }
                        .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(nav.isLoading || nav.isLoadingMorePages)

                    Button {
                        Task { await loadAllRemainingPages() }
                    } label: {
                        Label("Cargar todos (\(nav.totalPages) págs.)", systemImage: "square.stack.3d.down.right")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(nav.isLoading || nav.isLoadingMorePages)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.025))

            Divider()

            if displayedDirectoryGames.isEmpty {
                ContentUnavailableView(
                    "Sin juegos encontrados",
                    systemImage: "folder",
                    description: Text(
                        trimmedSearch.isEmpty
                            ? "No se encontraron juegos en este directorio de Zophar."
                            : "Sin coincidencias en las páginas cargadas para \"\(trimmedSearch)\". Pulsa \"Cargar todos\" o \"Buscar en Zophar\" arriba."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedGameId) {
                    ForEach(displayedDirectoryGames) { game in
                        gameSummaryRow(game, parentSystem: parentSystem, parentSearch: parentSearch)
                            .tag(game.id)
                            .onAppear {
                                // Automatically load the next page smoothly when nearing the bottom of the list!
                                if trimmedSearch.isEmpty,
                                   hasUnloadedPages,
                                   !nav.isLoadingMorePages,
                                   !nav.isLoading,
                                   game.id == displayedDirectoryGames.last?.id {
                                    Task { await loadNextPageAppending() }
                                }
                            }
                    }

                    if hasUnloadedPages {
                        HStack {
                            Spacer()
                            if nav.isLoadingMorePages {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Cargando más juegos de Zophar…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Button {
                                    Task { await loadNextPageAppending() }
                                } label: {
                                    Label(
                                        "Cargar página \(nav.loadedPageCount + 1) de \(nav.totalPages)",
                                        systemImage: "arrow.down.circle"
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 10)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onKeyPress(.return) {
                    if let selectedGameId,
                       let match = displayedDirectoryGames.first(where: { $0.id == selectedGameId }) {
                        Task { await openGame(match, parentSystem: parentSystem, parentSearch: parentSearch) }
                        return .handled
                    }
                    return .ignored
                }
            }
        }
    }

    private func gameSummaryRow(
        _ game: ZopharGameSummary,
        parentSystem: ZopharSystem?,
        parentSearch: String?
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                if let thumbURL = game.thumbnailURL {
                    AsyncImage(url: thumbURL) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: "opticaldisc")
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Image(systemName: "cpu")
                        .foregroundStyle(Color.accentColor.opacity(0.75))
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(game.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let sys = game.systemDisplayName {
                        Text(sys)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text(game.systemSlug.replacingOccurrences(of: "-", with: " ").capitalized)
                    }
                    if let alt = game.alternativeNames {
                        Text("·")
                        Text(alt).lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            selectedGameId = game.id
            Task { await openGame(game, parentSystem: parentSystem, parentSearch: parentSearch) }
        }
    }

    // MARK: - Level 3: Game Album & Soundtrack View

    private func gameDetailView(_ game: ZopharGamePage) -> some View {
        let totalDuration = game.tracks.reduce(0) { $0 + max(0, $1.durationSeconds) }

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                    if let coverURL = game.largeCoverURL {
                        AsyncImage(url: coverURL) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            case .empty:
                                ProgressView().controlSize(.small)
                            case .failure:
                                Image(systemName: "gamecontroller.fill")
                                    .font(.largeTitle)
                                    .foregroundStyle(Color.accentColor)
                            @unknown default:
                                EmptyView()
                            }
                        }
                    } else {
                        Image(systemName: "cpu")
                            .font(.largeTitle)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(width: 108, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.22), radius: 12, y: 6)

                VStack(alignment: .leading, spacing: 5) {
                    Text(game.consoleName.uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)

                    Text(game.title)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        if let dev = game.developer {
                            Text(dev)
                            Text("·")
                        }
                        if let date = game.releaseDate {
                            Text(date)
                            Text("·")
                        }
                        Text("\(game.tracks.count) pistas")
                            .monospacedDigit()
                        if totalDuration > 0 {
                            Text("·")
                            Text(TimeFormatting.formatDuration(totalDuration))
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                    HStack(spacing: 8) {
                        Button {
                            store.playZopharAlbum(game, startIndex: 0)
                        } label: {
                            Label("Reproducir álbum", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .disabled(game.tracks.isEmpty)

                        Button {
                            store.saveZopharAlbumAsPlaylist(game)
                        } label: {
                            Label("Guardar lista", systemImage: "text.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(game.tracks.isEmpty)

                        if game.originalArchiveURL != nil {
                            Button {
                                Task { await store.importOriginalZopharVGM(game) }
                            } label: {
                                HStack(spacing: 5) {
                                    if store.isImportingZopharArchive {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "cpu")
                                    }
                                    Text("Importar VGM/VGZ")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .disabled(store.isImportingZopharArchive)
                            .help(game.originalArchiveLabel ?? "Descargar paquete .zip original de archivos VGM/VGZ con carátula")
                        }
                    }
                    .padding(.top, 4)
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            if game.tracks.isEmpty {
                ContentUnavailableView(
                    "Sin pistas en streaming",
                    systemImage: "waveform.slash",
                    description: Text(
                        game.originalArchiveURL != nil
                            ? "Este juego no ofrece streaming MP3 directo, pero puedes pulsar \"Importar VGM/VGZ\" arriba."
                            : "No se encontraron pistas reproducibles en esta ficha de Zophar."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayedGameTracks.isEmpty {
                ContentUnavailableView.search(text: searchQuery)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedTrackId) {
                    ForEach(Array(displayedGameTracks.enumerated()), id: \.element.id) { idx, entry in
                        zopharTrackRow(game: game, entry: entry, indexInAlbum: idx)
                            .tag(entry.id)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
    }

    private func zopharTrackRow(game: ZopharGamePage, entry: ZopharTrackEntry, indexInAlbum: Int) -> some View {
        let track = game.makeDirectTrack(for: entry)
        let isCurrent = store.currentTrack?.videoId == track.videoId
        let isHovered = hoveredTrackId == entry.id

        return HStack(spacing: 12) {
            Text("\(entry.trackNumber)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 28, alignment: .trailing)

            if isCurrent {
                Image(systemName: store.playback.isPlaying ? "waveform" : "pause.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 18)
            }

            Text(entry.title)
                .font(.body.weight(isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            // Keep action buttons permanently in layout (opacity-only hover) so row height & width never jitter
            HStack(spacing: 6) {
                Button {
                    store.enqueueSingleTrack(track, duplicateMsg: "Esta pista ya está en la cola")
                } label: {
                    Label("Cola", systemImage: "text.append")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Añadir esta pista al final de la cola de reproducción")

                Button {
                    store.trackForAddToPlaylistModal = track
                } label: {
                    Label("Lista", systemImage: "text.badge.plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Guardar esta pista en una lista de reproducción")
            }
            .fixedSize()
            .opacity(isHovered ? 1 : 0)
            .allowsHitTesting(isHovered)

            Text(TimeFormatting.formatDuration(entry.durationSeconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .frame(minHeight: 30)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredTrackId = hovering ? entry.id : (hoveredTrackId == entry.id ? nil : hoveredTrackId)
        }
        .onTapGesture {
            selectedTrackId = entry.id
            if let realIdx = game.tracks.firstIndex(where: { $0.id == entry.id }) {
                store.playZopharAlbum(game, startIndex: realIdx)
            } else {
                store.playZopharAlbum(game, startIndex: indexInAlbum)
            }
        }
        .contextMenu {
            Button {
                if let realIdx = game.tracks.firstIndex(where: { $0.id == entry.id }) {
                    store.playZopharAlbum(game, startIndex: realIdx)
                }
            } label: {
                Label("Reproducir desde aquí", systemImage: "play.fill")
            }

            Button {
                store.enqueueSingleTrack(track, duplicateMsg: "Esta pista ya está en la cola")
            } label: {
                Label("Añadir a la cola", systemImage: "text.append")
            }

            Button {
                store.trackForAddToPlaylistModal = track
            } label: {
                Label("Guardar en lista…", systemImage: "text.badge.plus")
            }
        }
    }

    // MARK: - Navigation & Multi-Page Async Loading

    private func navigateBack() {
        nav.errorMessage = nil
        switch nav.route {
        case .systems:
            break
        case .systemDirectory, .searchResults:
            nav.route = .systems
        case .gameDetail(_, let parentSystem, let parentSearch):
            nav.loadedGame = nil
            if let parentSystem {
                nav.route = .systemDirectory(parentSystem)
            } else if let parentSearch {
                nav.route = .searchResults(parentSearch)
            } else {
                nav.route = .systems
            }
        }
    }

    private func loadSystems(forceRefresh: Bool) async {
        nav.isLoading = true
        nav.errorMessage = nil
        defer { nav.isLoading = false }
        do {
            nav.systems = try await store.zopharService.fetchSystems(forceRefresh: forceRefresh)
        } catch {
            nav.errorMessage = error.localizedDescription
        }
    }

    private func openSystem(_ system: ZopharSystem, forceRefresh: Bool = false) async {
        nav.route = .systemDirectory(system)
        nav.loadedGame = nil
        nav.loadedGames = []
        nav.loadedPageCount = 0
        nav.currentPage = 1
        nav.totalPages = 1
        nav.isLoading = true
        nav.errorMessage = nil
        defer { nav.isLoading = false }

        do {
            let page = try await store.zopharService.fetchSystemDirectory(
                systemSlug: system.slug,
                page: 1,
                forceRefresh: forceRefresh
            )
            nav.loadedGames = page.games
            nav.loadedPageCount = 1
            nav.currentPage = 1
            nav.totalPages = page.totalPages
        } catch {
            nav.errorMessage = error.localizedDescription
        }
    }

    private func runGlobalSearch(query: String) async {
        nav.route = .searchResults(query)
        nav.loadedGame = nil
        nav.loadedGames = []
        nav.loadedPageCount = 0
        nav.currentPage = 1
        nav.totalPages = 1
        nav.isLoading = true
        nav.errorMessage = nil
        defer { nav.isLoading = false }

        do {
            let page = try await store.zopharService.searchGames(query: query, page: 1)
            nav.loadedGames = page.games
            nav.loadedPageCount = 1
            nav.currentPage = 1
            nav.totalPages = page.totalPages
        } catch {
            nav.errorMessage = error.localizedDescription
        }
    }

    private func loadNextPageAppending() async {
        guard hasUnloadedPages, !nav.isLoadingMorePages else { return }
        let nextPage = nav.loadedPageCount + 1
        let activeRoute = nav.route

        nav.isLoadingMorePages = true
        defer { nav.isLoadingMorePages = false }

        do {
            let page: ZopharDirectoryPage
            switch activeRoute {
            case .systemDirectory(let system):
                page = try await store.zopharService.fetchSystemDirectory(
                    systemSlug: system.slug,
                    page: nextPage
                )
            case .searchResults(let query):
                page = try await store.zopharService.searchGames(query: query, page: nextPage)
            case .systems, .gameDetail:
                return
            }

            guard nav.route == activeRoute else { return }
            appendUniqueGames(page.games)
            nav.loadedPageCount = nextPage
            nav.currentPage = nextPage
            nav.totalPages = max(nav.totalPages, page.totalPages)
        } catch {
            store.notify("No se pudo cargar la página \(nextPage): \(error.localizedDescription)", isError: true)
        }
    }

    private func loadAllRemainingPages() async {
        guard hasUnloadedPages, !nav.isLoadingMorePages else { return }
        let activeRoute = nav.route
        let startPage = nav.loadedPageCount + 1
        let endPage = nav.totalPages
        guard startPage <= endPage else { return }

        nav.isLoadingMorePages = true
        defer { nav.isLoadingMorePages = false }

        let service = store.zopharService
        let fetchedPages: [(Int, ZopharDirectoryPage)] = await withTaskGroup(of: (Int, ZopharDirectoryPage?).self) { group in
            for p in startPage...endPage {
                group.addTask {
                    let result: ZopharDirectoryPage?
                    switch activeRoute {
                    case .systemDirectory(let system):
                        result = try? await service.fetchSystemDirectory(systemSlug: system.slug, page: p)
                    case .searchResults(let query):
                        result = try? await service.searchGames(query: query, page: p)
                    case .systems, .gameDetail:
                        result = nil
                    }
                    return (p, result)
                }
            }

            var collected: [(Int, ZopharDirectoryPage)] = []
            for await (p, page) in group {
                if let page {
                    collected.append((p, page))
                }
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard nav.route == activeRoute else { return }
        for (p, page) in fetchedPages {
            appendUniqueGames(page.games)
            nav.loadedPageCount = max(nav.loadedPageCount, p)
            nav.currentPage = max(nav.currentPage, p)
            nav.totalPages = max(nav.totalPages, page.totalPages)
        }
        store.notify("Cargados todos los juegos (\(nav.loadedGames.count) en total)")
    }

    private func appendUniqueGames(_ incoming: [ZopharGameSummary]) {
        var existingIDs = Set(nav.loadedGames.map(\.id))
        for game in incoming where !existingIDs.contains(game.id) {
            existingIDs.insert(game.id)
            nav.loadedGames.append(game)
        }
    }

    private func openGame(
        _ summary: ZopharGameSummary,
        parentSystem: ZopharSystem?,
        parentSearch: String?
    ) async {
        nav.route = .gameDetail(summary: summary, parentSystem: parentSystem, parentSearch: parentSearch)
        nav.loadedGame = nil
        nav.isLoading = true
        nav.errorMessage = nil
        defer { nav.isLoading = false }
        do {
            nav.loadedGame = try await store.zopharService.fetchGamePage(summary: summary)
        } catch {
            nav.errorMessage = error.localizedDescription
        }
    }

    private func reloadCurrentRoute(forceRefresh: Bool) async {
        switch nav.route {
        case .systems:
            await loadSystems(forceRefresh: forceRefresh)
        case .systemDirectory(let system):
            await openSystem(system, forceRefresh: forceRefresh)
        case .searchResults(let q):
            await runGlobalSearch(query: q)
        case .gameDetail(let summary, _, _):
            nav.isLoading = true
            nav.errorMessage = nil
            defer { nav.isLoading = false }
            do {
                nav.loadedGame = try await store.zopharService.fetchGamePage(summary: summary, forceRefresh: forceRefresh)
            } catch {
                nav.errorMessage = error.localizedDescription
            }
        }
    }

    private func iconName(for system: ZopharSystem) -> String {
        switch system.group {
        case "Arcade": return "arcade.stick.console"
        case "Ordenadores": return "desktopcomputer"
        default: return "gamecontroller"
        }
    }
}

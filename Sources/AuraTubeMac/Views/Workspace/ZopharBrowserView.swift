import SwiftUI
import AuraTubeCore

/// Native macOS HIG directory-tree browser for Zophar's Domain Music (`https://www.zophar.net/music`).
/// Supports Systems -> Paginated Games -> Game Soundtrack Album with real `thumbs_large` cover art,
/// instant Core Audio DSP streaming playback, on-demand original VGM/VGZ `.zip` import, and global Zophar search.
struct ZopharBrowserView: View {
    let store: AppStore
    let searchQuery: String

    private enum Route: Equatable {
        case systems
        case systemDirectory(ZopharSystem)
        case searchResults(String)
        case gameDetail(summary: ZopharGameSummary, parentSystem: ZopharSystem?, parentSearch: String?)
    }

    @State private var route: Route = .systems
    @State private var vgmOnlyFilter: Bool = true
    @State private var systems: [ZopharSystem] = []
    @State private var directoryPage: ZopharDirectoryPage = ZopharDirectoryPage(games: [], currentPage: 1, totalPages: 1)
    @State private var loadedGame: ZopharGamePage?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    @State private var selectedGameId: String?
    @State private var selectedTrackId: String?
    @State private var hoveredTrackId: String?
    @State private var remoteSearchInput: String = ""

    private var trimmedSearch: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayedSystems: [ZopharSystem] {
        var list = vgmOnlyFilter ? systems.filter(\.isVgmNative) : systems
        if !trimmedSearch.isEmpty {
            let needle = trimmedSearch.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            list = list.filter {
                $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
            }
        }
        return list
    }

    private var displayedDirectoryGames: [ZopharGameSummary] {
        let base = directoryPage.games
        guard !trimmedSearch.isEmpty else { return base }
        if case .searchResults(let activeQuery) = route,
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
        guard let game = loadedGame else { return [] }
        guard !trimmedSearch.isEmpty else { return game.tracks }
        let needle = trimmedSearch.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return game.tracks.filter {
            $0.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumbAndControlsBar
            Divider()

            if isLoading && isCurrentContentEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Cargando catálogo de Zophar's Domain…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, isCurrentContentEmpty {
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
            if systems.isEmpty {
                await loadSystems(forceRefresh: false)
            }
        }
    }

    private var isCurrentContentEmpty: Bool {
        switch route {
        case .systems: return systems.isEmpty
        case .systemDirectory, .searchResults: return directoryPage.games.isEmpty
        case .gameDetail: return loadedGame == nil
        }
    }

    // MARK: - Breadcrumb & Filter Bar

    private var breadcrumbAndControlsBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if route != .systems {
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
                        route = .systems
                        loadedGame = nil
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(route == .systems ? .semibold : .regular))
                    .foregroundStyle(route == .systems ? .primary : .secondary)

                    switch route {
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
                                route = .systemDirectory(parentSystem)
                                loadedGame = nil
                            }
                            .buttonStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        } else if let parentSearch {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            Button("Búsqueda: \"\(parentSearch)\"") {
                                route = .searchResults(parentSearch)
                                loadedGame = nil
                            }
                            .buttonStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Text(loadedGame?.title ?? summary.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                }

                Spacer()

                if isLoading {
                    ProgressView().controlSize(.small)
                }

                if route == .systems {
                    Picker("Filtro de sistemas", selection: $vgmOnlyFilter) {
                        Text("Solo VGM / VGZ").tag(true)
                        Text("Todos los sistemas").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                    .controlSize(.small)
                }

                Button {
                    Task { await reloadCurrentRoute(forceRefresh: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isLoading)
                .help("Recargar directorio desde zophar.net")
            }

            // Global Zophar search bar (or 1-click button from toolbar search)
            HStack(spacing: 8) {
                TextField("Buscar cualquier juego en zophar.net/music (ej. Sonic, Streets of Rage, OutRun)…", text: $remoteSearchInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        let q = remoteSearchInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !q.isEmpty else { return }
                        Task { await runGlobalSearch(query: q, page: 1) }
                    }

                Button {
                    let q = remoteSearchInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !q.isEmpty else { return }
                    Task { await runGlobalSearch(query: q, page: 1) }
                } label: {
                    Label("Buscar en Zophar", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(isLoading || remoteSearchInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if !trimmedSearch.isEmpty && trimmedSearch != remoteSearchInput {
                    Button("Buscar \"\(trimmedSearch)\" en Zophar") {
                        remoteSearchInput = trimmedSearch
                        Task { await runGlobalSearch(query: trimmedSearch, page: 1) }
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
        switch route {
        case .systems:
            systemsDirectoryView
        case .systemDirectory(let system):
            gamesListView(parentSystem: system, parentSearch: nil)
        case .searchResults(let query):
            gamesListView(parentSystem: nil, parentSearch: query)
        case .gameDetail(let summary, _, _):
            if let game = loadedGame {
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
                                Task { await openSystem(system, page: 1) }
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

    // MARK: - Level 2: Paginated Games List

    private func gamesListView(parentSystem: ZopharSystem?, parentSearch: String?) -> some View {
        VStack(spacing: 0) {
            if displayedDirectoryGames.isEmpty {
                ContentUnavailableView(
                    "Sin juegos en esta página",
                    systemImage: "folder",
                    description: Text(
                        trimmedSearch.isEmpty
                            ? "No se encontraron juegos en este directorio de Zophar."
                            : "Sin coincidencias locales para \"\(trimmedSearch)\". Prueba el botón \"Buscar en Zophar\" arriba."
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedGameId) {
                    ForEach(displayedDirectoryGames) { game in
                        gameSummaryRow(game, parentSystem: parentSystem, parentSearch: parentSearch)
                            .tag(game.id)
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

            if directoryPage.totalPages > 1 {
                Divider()
                HStack(spacing: 12) {
                    Button {
                        Task { await loadPage(directoryPage.currentPage - 1) }
                    } label: {
                        Label("Anterior", systemImage: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLoading || directoryPage.currentPage <= 1)

                    Spacer()

                    Text("Página \(directoryPage.currentPage) de \(directoryPage.totalPages)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        Task { await loadPage(directoryPage.currentPage + 1) }
                    } label: {
                        Label("Siguiente", systemImage: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLoading || !directoryPage.hasNextPage)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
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
            // Editorial Album Header with real Zophar Cover Artwork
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

            if isHovered {
                HStack(spacing: 6) {
                    Button {
                        store.enqueueSingleTrack(track, duplicateMsg: "Esta pista ya está en la cola")
                    } label: {
                        Image(systemName: "text.append")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Añadir a la cola")

                    Button {
                        store.trackForAddToPlaylistModal = track
                    } label: {
                        Image(systemName: "text.badge.plus")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Guardar en lista")
                }
            }

            Text(TimeFormatting.formatDuration(entry.durationSeconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredTrackId = hovering ? entry.id : (hoveredTrackId == entry.id ? nil : hoveredTrackId)
        }
        .onTapGesture {
            selectedTrackId = entry.id
            // Play album starting at this track so Next/Prev advance through the full game soundtrack!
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

    // MARK: - Navigation & Async Loading

    private func navigateBack() {
        errorMessage = nil
        switch route {
        case .systems:
            break
        case .systemDirectory, .searchResults:
            route = .systems
        case .gameDetail(_, let parentSystem, let parentSearch):
            loadedGame = nil
            if let parentSystem {
                route = .systemDirectory(parentSystem)
            } else if let parentSearch {
                route = .searchResults(parentSearch)
            } else {
                route = .systems
            }
        }
    }

    private func loadSystems(forceRefresh: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            systems = try await store.zopharService.fetchSystems(forceRefresh: forceRefresh)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openSystem(_ system: ZopharSystem, page: Int) async {
        route = .systemDirectory(system)
        loadedGame = nil
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            directoryPage = try await store.zopharService.fetchSystemDirectory(
                systemSlug: system.slug,
                page: page
            )
        } catch {
            directoryPage = ZopharDirectoryPage(games: [], currentPage: page, totalPages: 1)
            errorMessage = error.localizedDescription
        }
    }

    private func runGlobalSearch(query: String, page: Int) async {
        route = .searchResults(query)
        loadedGame = nil
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            directoryPage = try await store.zopharService.searchGames(query: query, page: page)
        } catch {
            directoryPage = ZopharDirectoryPage(games: [], currentPage: page, totalPages: 1)
            errorMessage = error.localizedDescription
        }
    }

    private func openGame(
        _ summary: ZopharGameSummary,
        parentSystem: ZopharSystem?,
        parentSearch: String?
    ) async {
        route = .gameDetail(summary: summary, parentSystem: parentSystem, parentSearch: parentSearch)
        loadedGame = nil
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            loadedGame = try await store.zopharService.fetchGamePage(summary: summary)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadPage(_ nextPage: Int) async {
        let clamped = max(1, min(directoryPage.totalPages, nextPage))
        switch route {
        case .systemDirectory(let system):
            await openSystem(system, page: clamped)
        case .searchResults(let q):
            await runGlobalSearch(query: q, page: clamped)
        case .systems, .gameDetail:
            break
        }
    }

    private func reloadCurrentRoute(forceRefresh: Bool) async {
        switch route {
        case .systems:
            await loadSystems(forceRefresh: forceRefresh)
        case .systemDirectory(let system):
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            do {
                directoryPage = try await store.zopharService.fetchSystemDirectory(
                    systemSlug: system.slug,
                    page: directoryPage.currentPage,
                    forceRefresh: forceRefresh
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        case .searchResults(let q):
            await runGlobalSearch(query: q, page: directoryPage.currentPage)
        case .gameDetail(let summary, _, _):
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            do {
                loadedGame = try await store.zopharService.fetchGamePage(summary: summary, forceRefresh: forceRefresh)
            } catch {
                errorMessage = error.localizedDescription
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

import Foundation

public enum ZopharServiceError: LocalizedError, Sendable, Equatable {
    case invalidResponse
    case emptySearchQuery
    case noPlayableTracksFound

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "No se pudo leer la página de Zophar's Domain Music. Comprueba tu conexión."
        case .emptySearchQuery:
            return "Escribe el nombre de un juego para buscar en Zophar Music."
        case .noPlayableTracksFound:
            return "Este juego no tiene pistas reproducibles disponibles en Zophar."
        }
    }
}

/// Thread-safe actor client for browsing, searching, and resolving game soundtracks on `https://www.zophar.net/music`.
/// Uses in-memory HTML/page caching so directory navigation feels instantaneous.
public actor ZopharMusicService {
    private let loader: HTTPDataLoader
    private var cachedSystems: [ZopharSystem]?
    private var directoryCache: [String: ZopharDirectoryPage] = [:]
    private var gameCache: [String: ZopharGamePage] = [:]

    public init(loader: HTTPDataLoader = URLSessionHTTPDataLoader()) {
        self.loader = loader
    }

    public func fetchSystems(forceRefresh: Bool = false) async throws -> [ZopharSystem] {
        if !forceRefresh, let cached = cachedSystems, !cached.isEmpty {
            return cached
        }
        let url = URL(string: "https://www.zophar.net/music")!
        let html = try await fetchHTML(from: url)
        let systems = ZopharHTMLParser.parseSystemsIndex(html: html)
        guard !systems.isEmpty else {
            throw ZopharServiceError.invalidResponse
        }
        cachedSystems = systems
        return systems
    }

    public func fetchSystemDirectory(
        systemSlug: String,
        page: Int = 1,
        forceRefresh: Bool = false
    ) async throws -> ZopharDirectoryPage {
        let safePage = max(1, page)
        let cacheKey = "sys:\(systemSlug):p\(safePage)"
        if !forceRefresh, let cached = directoryCache[cacheKey] {
            return cached
        }

        let urlString = safePage == 1
            ? "https://www.zophar.net/music/\(systemSlug)"
            : "https://www.zophar.net/music/\(systemSlug)?page=\(safePage)"
        guard let url = URL(string: urlString) else {
            throw ZopharServiceError.invalidResponse
        }

        let html = try await fetchHTML(from: url)
        let parsed = ZopharHTMLParser.parseDirectoryPage(
            html: html,
            defaultSystemSlug: systemSlug,
            currentPage: safePage
        )
        directoryCache[cacheKey] = parsed
        return parsed
    }

    public func searchGames(
        query: String,
        page: Int = 1
    ) async throws -> ZopharDirectoryPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ZopharServiceError.emptySearchQuery
        }

        let safePage = max(1, page)
        let cacheKey = "search:\(trimmed.lowercased()):p\(safePage)"
        if let cached = directoryCache[cacheKey] {
            return cached
        }

        var comps = URLComponents(string: "https://www.zophar.net/music/search")!
        var items = [URLQueryItem(name: "search", value: trimmed)]
        if safePage > 1 {
            items.append(URLQueryItem(name: "page", value: String(safePage)))
        }
        comps.queryItems = items
        guard let url = comps.url else {
            throw ZopharServiceError.invalidResponse
        }

        let html = try await fetchHTML(from: url)
        let parsed = ZopharHTMLParser.parseDirectoryPage(
            html: html,
            defaultSystemSlug: nil,
            currentPage: safePage
        )
        directoryCache[cacheKey] = parsed
        return parsed
    }

    public func fetchGamePage(
        summary: ZopharGameSummary,
        forceRefresh: Bool = false
    ) async throws -> ZopharGamePage {
        let key = summary.id
        if !forceRefresh, let cached = gameCache[key] {
            return cached
        }

        let html = try await fetchHTML(from: summary.pageURL)
        let parsed = ZopharHTMLParser.parseGamePage(
            html: html,
            systemSlug: summary.systemSlug,
            gameSlug: summary.slug,
            pageURL: summary.pageURL
        )
        gameCache[key] = parsed
        return parsed
    }

    public func clearCache() {
        cachedSystems = nil
        directoryCache.removeAll()
        gameCache.removeAll()
    }

    private func fetchHTML(from url: URL) async throws -> String {
        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 15)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await loader.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ZopharServiceError.invalidResponse
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ZopharServiceError.invalidResponse
        }
        return html
    }
}

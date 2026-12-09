import Foundation

/// Abstraction over URLSession so network services stay 100% unit-testable offline.
public protocol HTTPDataLoader: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

public final class URLSessionHTTPDataLoader: HTTPDataLoader, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 15
            config.httpAdditionalHeaders = [
                "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                "Accept-Language": "es-ES,es;q=0.9,en;q=0.8"
            ]
            self.session = URLSession(configuration: config)
        }
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

public enum YouTubeServiceError: LocalizedError, Sendable, Equatable {
    case invalidVideoURL
    case emptyChannelQuery
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidVideoURL:
            return "Enlace de YouTube no válido. Pega una URL como youtube.com/watch?v=... o youtu.be/..."
        case .emptyChannelQuery:
            return "Introduce el nombre, @handle o enlace del canal de YouTube"
        case .invalidResponse:
            return "Respuesta no válida del servidor de YouTube"
        }
    }
}

import Foundation
import Network

/// Minimal loopback-only (`127.0.0.1`) HTTP server serving the embedded YouTube IFrame bridge HTML.
/// Provides a real HTTP origin & Referer for WKWebView so YouTube IFrame API does not reject playback with Error 152/153.
final class LocalLoopbackBridgeServer: @unchecked Sendable {
    private let htmlData: Data
    private let queue = DispatchQueue(label: "com.pafleraf.auratube.loopback-bridge")
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    init(html: String) {
        self.htmlData = Data(html.utf8)
    }

    func start() async throws -> URL {
        if port != 0, let existing = URL(string: "http://127.0.0.1:\(port)/player.html") {
            return existing
        }

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let listener = try NWListener(using: params)
        self.listener = listener

        let payload = self.htmlData
        listener.newConnectionHandler = { connection in
            Self.handle(connection: connection, htmlData: payload, queue: self.queue)
        }

        let assignedPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let gate = OneShotGate(continuation: continuation)

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let p = listener.port?.rawValue, p > 0 {
                        gate.resume(returning: p)
                    } else {
                        gate.resume(throwing: URLError(.cannotOpenFile))
                    }
                case .failed(let error):
                    gate.resume(throwing: error)
                case .cancelled:
                    gate.resume(throwing: URLError(.cancelled))
                default:
                    break
                }
            }

            listener.start(queue: self.queue)
        }

        self.port = assignedPort
        guard let url = URL(string: "http://127.0.0.1:\(assignedPort)/player.html") else {
            throw URLError(.badURL)
        }
        return url
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    deinit {
        listener?.cancel()
    }

    private static func handle(connection: NWConnection, htmlData: Data, queue: DispatchQueue) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
            let header = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/html; charset=utf-8",
                "Content-Length: \(htmlData.count)",
                "Cache-Control: no-store",
                "Referrer-Policy: strict-origin-when-cross-origin",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")

            var responseData = Data(header.utf8)
            responseData.append(htmlData)

            connection.send(content: responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}

private final class OneShotGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}

import Foundation
import AuraTubeCore

enum YtDlpStatus: Sendable, Equatable {
    case available(path: String, version: String)
    case notFound

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

enum YtDlpResolverError: LocalizedError, Sendable {
    case binaryNotFound
    case processFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "No se encontró yt-dlp en el sistema. Instálalo con `brew install yt-dlp` o elige su ruta en Ajustes."
        case .processFailed(let detail):
            return "yt-dlp no pudo extraer el audio: \(detail)"
        case .cancelled:
            return "Extracción de audio cancelada."
        }
    }
}

/// Resolves direct AVPlayer-compatible audio stream URLs from YouTube using system `yt-dlp`.
/// Includes automatic binary discovery, augmented PATH (so yt-dlp finds Node/Deno/Python from GUI apps),
/// task cancellation, and an in-memory TTL cache with manual invalidation for expired URLs.
actor YtDlpResolver {
    private var customPath: String?
    private var cache: [String: YtDlpResolvedStream] = [:]

    init(customPath: String? = nil) {
        self.customPath = customPath
    }

    func setCustomPath(_ path: String?) {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customPath = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    func invalidateCache(for videoId: String) {
        cache.removeValue(forKey: videoId)
    }

    func clearCache() {
        cache.removeAll()
    }

    func locateExecutable() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let customPath, !customPath.isEmpty {
            candidates.append(customPath)
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            "\(NSHomeDirectory())/.local/bin/yt-dlp",
            "/usr/bin/yt-dlp"
        ])

        for candidate in candidates {
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    func detectStatus() async -> YtDlpStatus {
        guard let executable = locateExecutable() else {
            return .notFound
        }
        do {
            let output = try await runProcess(
                executablePath: executable,
                arguments: ["--version"]
            )
            let version = String(data: output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "desconocida"
            return .available(path: executable, version: version)
        } catch {
            return .notFound
        }
    }

    func resolveStream(
        for videoId: String,
        forceRefresh: Bool = false
    ) async throws -> YtDlpResolvedStream {
        if !forceRefresh, let cached = cache[videoId], !cached.isExpired() {
            return cached
        }

        guard let executable = locateExecutable() else {
            throw YtDlpResolverError.binaryNotFound
        }

        let watchURL = "https://www.youtube.com/watch?v=\(videoId)"
        let stdout = try await runProcess(
            executablePath: executable,
            arguments: [
                "--dump-single-json",
                "--no-playlist",
                "--no-warnings",
                "--skip-download",
                watchURL
            ]
        )

        let resolved = try YtDlpOutputParser.parse(jsonData: stdout, fallbackVideoId: videoId)
        if cache.count > 48 {
            cache = cache.filter { !$0.value.isExpired() }
        }
        cache[videoId] = resolved
        return resolved
    }

    private func runProcess(
        executablePath: String,
        arguments: [String]
    ) async throws -> Data {
        let processBox = ProcessCancelBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executablePath)
                    process.arguments = arguments

                    // Ensure Homebrew/local binaries (node, deno, python3) are visible when launched from Finder/Dock
                    var env = ProcessInfo.processInfo.environment
                    let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\(NSHomeDirectory())/.local/bin"
                    if let existing = env["PATH"], !existing.isEmpty {
                        env["PATH"] = "\(extraPaths):\(existing)"
                    } else {
                        env["PATH"] = extraPaths
                    }
                    process.environment = env

                    let stdoutPipe = Pipe()
                    let stderrPipe = Pipe()
                    process.standardOutput = stdoutPipe
                    process.standardError = stderrPipe

                    processBox.set(process)

                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: YtDlpResolverError.processFailed(error.localizedDescription))
                        return
                    }

                    // Drain stdout and stderr concurrently to avoid pipe buffer deadlocks on large JSON payloads
                    let group = DispatchGroup()
                    let outBox = DataBox()
                    let errBox = DataBox()

                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outBox.set(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                        group.leave()
                    }
                    group.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errBox.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                        group.leave()
                    }

                    process.waitUntilExit()
                    group.wait()

                    if processBox.wasCancelled {
                        continuation.resume(throwing: YtDlpResolverError.cancelled)
                        return
                    }

                    let stdoutData = outBox.get()
                    let stderrData = errBox.get()

                    if process.terminationStatus == 0 && !stdoutData.isEmpty {
                        continuation.resume(returning: stdoutData)
                    } else {
                        let errText = String(data: stderrData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let snippet = errText?.components(separatedBy: .newlines).last ?? "código \(process.terminationStatus)"
                        continuation.resume(throwing: YtDlpResolverError.processFailed(snippet))
                    }
                }
            }
        } onCancel: {
            processBox.cancel()
        }
    }
}

private final class ProcessCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var wasCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func set(_ p: Process) {
        lock.lock()
        process = p
        let shouldTerminate = cancelled
        lock.unlock()
        if shouldTerminate && p.isRunning {
            p.terminate()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let p = process
        lock.unlock()
        if let p, p.isRunning {
            p.terminate()
        }
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) {
        lock.lock()
        data = value
        lock.unlock()
    }

    func get() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

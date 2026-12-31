import Foundation
import AuraTubeCore

enum ZopharArchiveImporterError: LocalizedError, Sendable {
    case missingArchiveURL
    case downloadFailed
    case extractionFailed(String)
    case noVgmFilesInArchive

    var errorDescription: String? {
        switch self {
        case .missingArchiveURL:
            return "Este juego no ofrece un paquete de archivos originales descargable en Zophar."
        case .downloadFailed:
            return "No se pudo descargar el paquete original de Zophar."
        case .extractionFailed(let detail):
            return "No se pudo descomprimir el archivo ZIP de Zophar: \(detail)"
        case .noVgmFilesInArchive:
            return "Este paquete original no contiene archivos .vgm/.vgz (usa otro formato de emulador). Puedes escuchar todas sus pistas en streaming directo."
        }
    }
}

/// Downloads Zophar's original `*(EMU).zophar.zip` archives, unpacks `.vgm`/`.vgz` files into the local
/// persistent VGM cache using macOS's built-in `/usr/bin/ditto`, parses them with `VGMParser`,
/// and attaches the game's real Zophar cover artwork (`thumbs_large`) to every imported track.
enum ZopharArchiveImporter {
    static func importOriginalVGMTracks(
        from game: ZopharGamePage,
        cacheDirectoryURL: URL
    ) async throws -> [Track] {
        guard let archiveURL = game.originalArchiveURL else {
            throw ZopharArchiveImporterError.missingArchiveURL
        }

        var request = URLRequest(url: archiveURL, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let (zipData, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ZopharArchiveImporterError.downloadFailed
        }
        guard !zipData.isEmpty else {
            throw ZopharArchiveImporterError.downloadFailed
        }

        let safeFolder = "\(game.systemSlug)-\(game.slug)"
            .replacingOccurrences(of: #"[^a-zA-Z0-9_\-]"#, with: "_", options: .regularExpression)
        let targetDir = cacheDirectoryURL
            .appendingPathComponent("Zophar", isDirectory: true)
            .appendingPathComponent(safeFolder, isDirectory: true)

        let coverURLString = game.largeCoverURL?.absoluteString ?? ""
        let gameTitle = game.title
        let consoleName = game.consoleName

        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tempZipURL = fm.temporaryDirectory.appendingPathComponent("zophar-\(UUID().uuidString).zip")
            try zipData.write(to: tempZipURL, options: [.atomic])
            defer { try? fm.removeItem(at: tempZipURL) }

            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            proc.arguments = ["-x", "-k", tempZipURL.path, targetDir.path]
            let errPipe = Pipe()
            proc.standardError = errPipe
            try proc.run()
            proc.waitUntilExit()

            guard proc.terminationStatus == 0 else {
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let msg = String(data: errData, encoding: .utf8) ?? "código \(proc.terminationStatus)"
                throw ZopharArchiveImporterError.extractionFailed(msg)
            }

            // Collect all .vgm / .vgz files recursively, sorted naturally
            let vgmURLs = collectVGMFiles(in: targetDir)

            guard !vgmURLs.isEmpty else {
                throw ZopharArchiveImporterError.noVgmFilesInArchive
            }

            var tracks: [Track] = []
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

            for fileURL in vgmURLs {
                guard let raw = try? Data(contentsOf: fileURL),
                      let parsed = try? VGMParser.parse(
                        data: raw,
                        fileName: fileURL.lastPathComponent,
                        cachedFileURL: fileURL,
                        nowMs: nowMs
                      ) else {
                    continue
                }

                var track = parsed.track
                // Attach the real Zophar cover art just like a YouTube thumbnail!
                if !coverURLString.isEmpty {
                    track.thumbnailUrl = coverURLString
                }
                if track.vgmMetadata?.gameTitle == nil {
                    track.vgmMetadata?.gameTitle = gameTitle
                }
                if track.vgmMetadata?.systemName == nil {
                    track.vgmMetadata?.systemName = consoleName
                }
                tracks.append(track)
            }

            guard !tracks.isEmpty else {
                throw ZopharArchiveImporterError.noVgmFilesInArchive
            }
            return tracks
        }.value
    }

    private static func collectVGMFiles(in directory: URL) -> [URL] {
        var vgmURLs: [URL] = []
        if let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                let ext = fileURL.pathExtension.lowercased()
                if ext == "vgm" || ext == "vgz" {
                    vgmURLs.append(fileURL)
                }
            }
        }
        vgmURLs.sort {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        return vgmURLs
    }
}

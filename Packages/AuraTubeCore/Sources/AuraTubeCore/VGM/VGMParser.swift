import Foundation
import zlib

public enum VGMParserError: LocalizedError, Sendable, Equatable {
    case fileTooSmall(String)
    case invalidMagicHeader(String)
    case gzipDecompressionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileTooSmall(let name):
            return "El archivo \"\(name)\" es demasiado pequeño para ser un VGM válido."
        case .invalidMagicHeader(let name):
            return "El archivo \"\(name)\" no tiene una cabecera VGM/VGZ válida (firma \"Vgm \" no encontrada)."
        case .gzipDecompressionFailed(let name):
            return "No se pudo descomprimir el archivo GZIP \"\(name)\"."
        }
    }
}

public struct ParsedVGMFile: Sendable {
    public let track: Track
    public let pcmSamples: [Float]
    public let sampleRate: Double
    public let synthesizedDurationSeconds: Double

    public init(
        track: Track,
        pcmSamples: [Float],
        sampleRate: Double,
        synthesizedDurationSeconds: Double
    ) {
        self.track = track
        self.pcmSamples = pcmSamples
        self.sampleRate = sampleRate
        self.synthesizedDurationSeconds = synthesizedDurationSeconds
    }
}

/// Native Swift parser & synthesizer for local `.vgm` and GZIP-compressed `.vgz` files.
/// Ported faithfully from AuraTube's `vgmParser.ts`, outputting 44.1 kHz Float PCM directly for AVAudioEngine.
public enum VGMParser {
    public static let sampleRate: Double = 44_100
    public static let sampleRateInt: Int = 44_100

    /// Automatically decompresses GZIP-compressed `.vgz` / `.vgm` buffers using system `zlib`.
    public static func maybeDecompressGzip(_ data: Data, fileName: String = "file.vgz") throws -> Data {
        guard data.count >= 2 else { return data }
        let first = data[data.startIndex]
        let second = data[data.index(after: data.startIndex)]
        guard first == 0x1f && second == 0x8b else {
            return data
        }
        return try gunzip(data, fileName: fileName)
    }

    public static func gunzip(_ data: Data, fileName: String = "file.vgz") throws -> Data {
        guard !data.isEmpty else { return Data() }

        var stream = z_stream()
        // 15 + 16 enables GZIP header decoding
        let initStatus = inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw VGMParserError.gzipDecompressionFailed(fileName)
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var ret: Int32 = Z_OK
            while ret != Z_STREAM_END {
                let produced: Int = buffer.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else {
                        ret = Z_MEM_ERROR
                        return 0
                    }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    ret = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }

                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }

                if ret == Z_STREAM_END {
                    break
                }
                if ret != Z_OK {
                    return ret
                }
            }
            return ret
        }

        guard status == Z_STREAM_END else {
            throw VGMParserError.gzipDecompressionFailed(fileName)
        }
        return output
    }

    /// Compresses raw data to GZIP format (useful for tests & utilities).
    public static func gzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            15 + 16,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw VGMParserError.gzipDecompressionFailed("gzip")
        }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = data.withUnsafeBytes { rawInput in
            if let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress {
                stream.next_in = UnsafeMutablePointer(mutating: basePtr)
                stream.avail_in = uInt(data.count)
            }

            var ret: Int32 = Z_OK
            while ret != Z_STREAM_END {
                let produced: Int = buffer.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else {
                        ret = Z_MEM_ERROR
                        return 0
                    }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    ret = deflate(&stream, Z_FINISH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
                if ret == Z_STREAM_END { break }
                if ret != Z_OK && ret != Z_BUF_ERROR { return ret }
            }
            return ret
        }

        guard status == Z_STREAM_END else {
            throw VGMParserError.gzipDecompressionFailed("gzip")
        }
        return output
    }

    /// Copies a user-selected `.vgm`/`.vgz` file into the persistent local VGM cache directory and returns its Track.
    public static func importAndCacheFile(
        from sourceURL: URL,
        cacheDirectoryURL: URL,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> ParsedVGMFile {
        try FileManager.default.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
        let rawData = try Data(contentsOf: sourceURL)
        let fileName = sourceURL.lastPathComponent
        let sanitizedName = fileName.replacingOccurrences(of: "/", with: "_")
        let cachedName = "\(rawData.count)-\(sanitizedName)"
        let destinationURL = cacheDirectoryURL.appendingPathComponent(cachedName, isDirectory: false)
        if !FileManager.default.fileExists(atPath: destinationURL.path) {
            try rawData.write(to: destinationURL, options: [.atomic])
        }
        return try parse(data: rawData, fileName: fileName, cachedFileURL: destinationURL, nowMs: nowMs)
    }

    /// Parses a `.vgm` or `.vgz` data buffer, extracts GD3 tags & sound chips, and synthesizes Float PCM samples.
    public static func parse(
        data rawData: Data,
        fileName: String,
        cachedFileURL: URL? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> ParsedVGMFile {
        let decompressed = try maybeDecompressGzip(rawData, fileName: fileName)
        let bytes = [UInt8](decompressed)

        guard bytes.count >= 64 else {
            throw VGMParserError.fileTooSmall(fileName)
        }

        // Verify "Vgm " magic header (0x56 0x67 0x6D 0x20)
        guard bytes[0] == 0x56, bytes[1] == 0x67, bytes[2] == 0x6d, bytes[3] == 0x20 else {
            throw VGMParserError.invalidMagicHeader(fileName)
        }

        let versionBcd = readUInt32LE(bytes, at: 0x08)
        let vgmVersion = formatBcdVersion(versionBcd)

        let gd3RelOffset = readUInt32LE(bytes, at: 0x14)
        let gd3AbsOffset = gd3RelOffset > 0 ? Int(0x14 + gd3RelOffset) : 0

        let totalSamples = Int(readUInt32LE(bytes, at: 0x18))
        let loopSamples = Int(readUInt32LE(bytes, at: 0x20))

        var dataOffset = 0x40
        if versionBcd >= 0x150 && bytes.count >= 0x38 {
            let relData = readUInt32LE(bytes, at: 0x34)
            if relData > 0 {
                dataOffset = Int(0x34 + relData)
            }
        }

        let detected = detectChips(bytes: bytes, dataOffset: dataOffset)
        let gd3 = parseGd3Tags(bytes: bytes, gd3AbsOffset: gd3AbsOffset)

        let cleanFileName = fileName
            .replacingOccurrences(of: #"\.(vgm|vgz)$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"[_-]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let trackTitle = gd3?.trackNameEn.nonEmpty
            ?? gd3?.trackNameJp.nonEmpty
            ?? cleanFileName.nonEmpty
            ?? "Pista VGM Local"
        let gameTitle = gd3?.gameNameEn.nonEmpty ?? gd3?.gameNameJp.nonEmpty ?? ""
        let systemName = gd3?.systemNameEn.nonEmpty ?? gd3?.systemNameJp.nonEmpty ?? "Retro Sound Hardware"
        let authorName = gd3?.authorEn.nonEmpty
            ?? gd3?.authorJp.nonEmpty
            ?? (gameTitle.isEmpty ? systemName : "\(gameTitle) (\(systemName))")

        let synthesized = synthesizePCM(
            bytes: bytes,
            dataOffset: dataOffset,
            totalSamplesHeader: totalSamples,
            snClock: detected.snClock
        )

        let headerDuration: Double = totalSamples > 0
            ? max(1.0, Double(Int((Double(totalSamples) / sampleRate).rounded())))
            : synthesized.durationSeconds

        let metadata = VgmMetadata(
            gameTitle: gameTitle.nonEmpty,
            systemName: systemName.nonEmpty,
            chips: detected.chips,
            releaseDate: gd3?.releaseDate.nonEmpty,
            vgmVersion: vgmVersion,
            loopSamples: loopSamples > 0 ? loopSamples : nil,
            fileName: fileName,
            notes: gd3?.notes.nonEmpty
        )

        let slug = makeSlug(from: fileName)
        let videoId = "vgm-\(slug)-\(rawData.count)"

        let displayTitle: String
        if !gameTitle.isEmpty && !trackTitle.lowercased().contains(gameTitle.lowercased()) {
            displayTitle = "\(trackTitle) — \(gameTitle)"
        } else {
            displayTitle = trackTitle
        }

        let track = Track(
            videoId: videoId,
            url: "vgm://\(fileName)",
            title: displayTitle,
            author: authorName,
            durationSeconds: headerDuration,
            thumbnailUrl: buildArtworkDataURI(
                gameTitle: gameTitle.isEmpty ? trackTitle : gameTitle,
                systemName: systemName,
                chips: detected.chips
            ),
            audioStreamUrl: cachedFileURL?.absoluteString,
            sourceMode: .synth,
            addedAt: nowMs,
            isLocalVgm: true,
            vgmMetadata: metadata
        )

        return ParsedVGMFile(
            track: track,
            pcmSamples: synthesized.samples,
            sampleRate: sampleRate,
            synthesizedDurationSeconds: synthesized.durationSeconds
        )
    }

    public static func buildArtworkDataURI(
        gameTitle: String,
        systemName: String,
        chips: [String]
    ) -> String {
        let chipLabel = String((chips.first ?? "VGM CHIP").prefix(18)).uppercased()
        let sysLabel = String((systemName.isEmpty ? "RETRO SYSTEM" : systemName).prefix(22)).uppercased()
        let titleInitial = String((gameTitle.isEmpty ? "VGM" : gameTitle).trimmingCharacters(in: .whitespacesAndNewlines).prefix(2)).uppercased()

        let safeChip = chipLabel.replacingOccurrences(of: #"[<>&"']"#, with: "", options: .regularExpression)
        let safeSys = sysLabel.replacingOccurrences(of: #"[<>&"']"#, with: "", options: .regularExpression)
        let safeInit = titleInitial.replacingOccurrences(of: #"[<>&"']"#, with: "", options: .regularExpression)

        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 240" width="240" height="240">
          <defs>
            <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
              <stop offset="0%" stop-color="#0B0E17"/>
              <stop offset="55%" stop-color="#151926"/>
              <stop offset="100%" stop-color="#1E160A"/>
            </linearGradient>
          </defs>
          <rect width="240" height="240" rx="28" fill="url(#bg)"/>
          <rect x="48" y="46" width="144" height="124" rx="14" fill="#090A0F" stroke="#F59E0B" stroke-width="2.5"/>
          <text x="120" y="104" text-anchor="middle" fill="#F59E0B" font-family="monospace" font-weight="700" font-size="30">\(safeInit)</text>
          <text x="120" y="132" text-anchor="middle" fill="#F8FAFC" font-family="monospace" font-weight="700" font-size="13">\(safeChip)</text>
          <text x="120" y="152" text-anchor="middle" fill="#94A3B8" font-family="sans-serif" font-weight="600" font-size="9.5">VGM · 44.1 KHZ</text>
          <text x="120" y="206" text-anchor="middle" fill="#FBBF24" font-family="monospace" font-weight="600" font-size="10.5">\(safeSys)</text>
        </svg>
        """
        let encoded = svg.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? svg
        return "data:image/svg+xml;utf8,\(encoded)"
    }

    // MARK: - Internal Helpers

    private struct DetectedChips {
        let chips: [String]
        let snClock: Double
    }

    private struct Gd3Tags {
        let trackNameEn: String
        let trackNameJp: String
        let gameNameEn: String
        let gameNameJp: String
        let systemNameEn: String
        let systemNameJp: String
        let authorEn: String
        let authorJp: String
        let releaseDate: String
        let convertedBy: String
        let notes: String
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset >= 0 && offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        guard offset >= 0 && offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func formatBcdVersion(_ bcd: UInt32) -> String {
        let major = String((bcd >> 8) & 0xff, radix: 16)
        let minorHex = String(bcd & 0xff, radix: 16)
        let minor = minorHex.count < 2 ? "0\(minorHex)" : minorHex
        return "\(major).\(minor)"
    }

    private static func detectChips(bytes: [UInt8], dataOffset: Int) -> DetectedChips {
        func readClock(_ offset: Int) -> UInt32 {
            guard offset + 4 <= dataOffset && offset + 4 <= bytes.count else { return 0 }
            return readUInt32LE(bytes, at: offset) & 0x3fff_ffff
        }

        let snClock = readClock(0x0c)
        let ym2413Clock = readClock(0x10)
        let ym2612Clock = dataOffset >= 0x30 ? readClock(0x2c) : 0
        let ym2151Clock = dataOffset >= 0x34 ? readClock(0x30) : 0
        let segaPcmClock = dataOffset >= 0x3c ? readClock(0x38) : 0
        let ym2203Clock = dataOffset >= 0x48 ? readClock(0x44) : 0
        let ym2608Clock = dataOffset >= 0x4c ? readClock(0x48) : 0
        let ym2610Clock = dataOffset >= 0x50 ? readClock(0x4c) : 0
        let ym3812Clock = dataOffset >= 0x54 ? readClock(0x50) : 0
        let ym3526Clock = dataOffset >= 0x58 ? readClock(0x54) : 0
        let y8950Clock = dataOffset >= 0x5c ? readClock(0x58) : 0
        let ymf262Clock = dataOffset >= 0x60 ? readClock(0x5c) : 0
        let ay8910Clock = dataOffset >= 0x78 ? readClock(0x74) : 0
        let gbDmgClock = dataOffset >= 0x84 ? readClock(0x80) : 0
        let nesApuClock = dataOffset >= 0x88 ? readClock(0x84) : 0
        let huc6280Clock = dataOffset >= 0xa8 ? readClock(0xa4) : 0
        let k051649Clock = dataOffset >= 0xac ? readClock(0xa8) : 0
        let pokeyClock = dataOffset >= 0xb4 ? readClock(0xb0) : 0

        var chips: [String] = []
        if ym2612Clock > 0 { chips.append("YM2612 FM") }
        if snClock > 0 { chips.append("SN76489 PSG") }
        if ym2413Clock > 0 { chips.append("YM2413 OPLL") }
        if ym2151Clock > 0 { chips.append("YM2151 OPM") }
        if segaPcmClock > 0 { chips.append("Sega PCM") }
        if ym2203Clock > 0 { chips.append("YM2203 OPN") }
        if ym2608Clock > 0 { chips.append("YM2608 OPNA") }
        if ym2610Clock > 0 { chips.append("YM2610 OPNB") }
        if ym3812Clock > 0 { chips.append("YM3812 OPL2") }
        if ym3526Clock > 0 { chips.append("YM3526 OPL") }
        if y8950Clock > 0 { chips.append("Y8950") }
        if ymf262Clock > 0 { chips.append("YMF262 OPL3") }
        if ay8910Clock > 0 { chips.append("AY-3-8910") }
        if gbDmgClock > 0 { chips.append("Game Boy DMG") }
        if nesApuClock > 0 { chips.append("NES APU 2A03") }
        if huc6280Clock > 0 { chips.append("HuC6280") }
        if k051649Clock > 0 { chips.append("Konami SCC") }
        if pokeyClock > 0 { chips.append("Atari POKEY") }

        if chips.isEmpty {
            chips.append("VGM Custom Chip")
        }

        return DetectedChips(
            chips: chips,
            snClock: snClock > 0 ? Double(snClock) : 3_579_545.0
        )
    }

    private static func parseGd3Tags(bytes: [UInt8], gd3AbsOffset: Int) -> Gd3Tags? {
        guard gd3AbsOffset > 0 && gd3AbsOffset + 12 <= bytes.count else { return nil }
        guard bytes[gd3AbsOffset] == 0x47,
              bytes[gd3AbsOffset + 1] == 0x64,
              bytes[gd3AbsOffset + 2] == 0x33,
              bytes[gd3AbsOffset + 3] == 0x20 else {
            return nil
        }

        let gd3Length = Int(readUInt32LE(bytes, at: gd3AbsOffset + 8))
        let start = gd3AbsOffset + 12
        let end = min(bytes.count, start + gd3Length)

        var strings: [String] = []
        var units: [UInt16] = []
        var pos = start

        while pos + 1 < end && strings.count < 11 {
            let code = readUInt16LE(bytes, at: pos)
            pos += 2
            if code == 0 {
                strings.append(String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines))
                units.removeAll(keepingCapacity: true)
            } else {
                units.append(code)
            }
        }
        while strings.count < 11 {
            strings.append("")
        }

        return Gd3Tags(
            trackNameEn: strings[0],
            trackNameJp: strings[1],
            gameNameEn: strings[2],
            gameNameJp: strings[3],
            systemNameEn: strings[4],
            systemNameJp: strings[5],
            authorEn: strings[6],
            authorJp: strings[7],
            releaseDate: strings[8],
            convertedBy: strings[9],
            notes: strings[10]
        )
    }

    private static func synthesizePCM(
        bytes: [UInt8],
        dataOffset: Int,
        totalSamplesHeader: Int,
        snClock: Double
    ) -> (samples: [Float], durationSeconds: Double) {
        let rawDurationSec = totalSamplesHeader > 0
            ? Int((Double(totalSamplesHeader) / sampleRate).rounded())
            : 120
        let durationSeconds = max(8, min(240, rawDurationSec))
        let maxSamples = durationSeconds * sampleRateInt
        var pcm = [Float](repeating: 0, count: maxSamples)

        // SN76489 PSG State
        var snToneFreq = [0, 0, 0]
        var snVol = [15, 15, 15, 15]
        var snPhase = [0.0, 0.0, 0.0]
        var snNoiseReg = 0
        var snLatchedChan = 0
        var snLatchedIsVol = false
        var snLfsr: UInt32 = 0x4000
        var snNoisePhase = 0.0

        // Auxiliary FM / YM / DMG / NES voices
        var fmFreq = [Double](repeating: 0, count: 6)
        var fmBlock = [Int](repeating: 4, count: 6)
        var fmKeyOn = [Bool](repeating: false, count: 6)
        var fmLevel = [Double](repeating: 0.65, count: 6)
        var fmPhase = [Double](repeating: 0, count: 6)
        var fmFnumHi = [Int](repeating: 0, count: 6)
        var dacSample = 0
        var dacActive = false

        var volTable = [Double](repeating: 0, count: 16)
        for i in 0..<15 {
            volTable[i] = pow(10.0, -Double(i * 2) / 20.0)
        }
        volTable[15] = 0

        var pos = dataOffset
        var sampleCursor = 0
        var anyAudioCommandExecuted = false
        let twoPi = Double.pi * 2.0

        func advanceSamples(_ count: Int) {
            let endSample = min(maxSamples, sampleCursor + count)
            guard endSample > sampleCursor else { return }

            for s in sampleCursor..<endSample {
                var mix = 0.0

                // 1. SN76489 Tone channels 0..2
                for ch in 0..<3 {
                    let div = snToneFreq[ch]
                    let amp = volTable[snVol[ch]]
                    if amp > 0.001 && div > 1 {
                        let freqHz = snClock / (32.0 * Double(div))
                        if freqHz >= 25 && freqHz <= 18_000 {
                            snPhase[ch] += freqHz / sampleRate
                            if snPhase[ch] >= 1.0 { snPhase[ch] -= 1.0 }
                            mix += (snPhase[ch] < 0.5 ? 1.0 : -1.0) * amp * 0.22
                        }
                    }
                }

                // 2. SN76489 Noise channel 3
                let noiseAmp = volTable[snVol[3]]
                if noiseAmp > 0.001 {
                    let shiftRate = snNoiseReg & 0x03
                    let divider: Int
                    switch shiftRate {
                    case 0: divider = 16
                    case 1: divider = 32
                    case 2: divider = 64
                    default: divider = max(16, snToneFreq[2] * 2)
                    }
                    let noiseFreq = snClock / (16.0 * Double(divider))
                    snNoisePhase += noiseFreq / sampleRate
                    if snNoisePhase >= 1.0 {
                        snNoisePhase -= 1.0
                        let isWhite = (snNoiseReg & 0x04) != 0
                        let feedback: UInt32 = isWhite
                            ? ((snLfsr & 1) ^ ((snLfsr >> 3) & 1))
                            : (snLfsr & 1)
                        snLfsr = (snLfsr >> 1) | (feedback << 14)
                    }
                    mix += ((snLfsr & 1) != 0 ? 1.0 : -1.0) * noiseAmp * 0.14
                }

                // 3. FM / YM2612 / YM2413 / YM2151 / DMG / NES voices
                for fch in 0..<6 {
                    if fmKeyOn[fch] && fmFreq[fch] > 30 && fmFreq[fch] < 14_000 {
                        fmPhase[fch] += fmFreq[fch] / sampleRate
                        if fmPhase[fch] >= 1.0 { fmPhase[fch] -= 1.0 }
                        let p = fmPhase[fch] * twoPi
                        let mod = sin(p * 2.0) * 1.15
                        let carrier = sin(p + mod)
                        mix += carrier * fmLevel[fch] * 0.16
                    }
                }

                // 4. YM2612 DAC channel 6
                if dacActive {
                    mix += (Double(dacSample - 128) / 128.0) * 0.25
                }

                let clamped = max(-0.98, min(0.98, mix))
                pcm[s] = Float(clamped)
            }
            sampleCursor = endSample
        }

        while pos < bytes.count && sampleCursor < maxSamples {
            let cmd = bytes[pos]
            pos += 1

            if cmd == 0x50 {
                guard pos < bytes.count else { break }
                let val = Int(bytes[pos])
                pos += 1
                anyAudioCommandExecuted = true
                if (val & 0x80) != 0 {
                    snLatchedChan = (val >> 5) & 0x03
                    snLatchedIsVol = (val & 0x10) != 0
                    let data4 = val & 0x0f
                    if snLatchedIsVol {
                        snVol[snLatchedChan] = data4
                    } else if snLatchedChan == 3 {
                        snNoiseReg = data4
                        snLfsr = 0x4000
                    } else {
                        snToneFreq[snLatchedChan] = (snToneFreq[snLatchedChan] & 0x3f0) | data4
                    }
                } else {
                    let data6 = val & 0x3f
                    if snLatchedIsVol {
                        snVol[snLatchedChan] = data6 & 0x0f
                    } else if snLatchedChan < 3 {
                        snToneFreq[snLatchedChan] = ((data6 << 4) | (snToneFreq[snLatchedChan] & 0x0f)) & 0x3ff
                    }
                }
            } else if cmd == 0x52 || cmd == 0x53 {
                guard pos + 1 < bytes.count else { break }
                let reg = Int(bytes[pos])
                let val = Int(bytes[pos + 1])
                pos += 2
                anyAudioCommandExecuted = true
                let portOffset = cmd == 0x53 ? 3 : 0

                if cmd == 0x52 && reg == 0x28 {
                    let chRaw = val & 0x07
                    let chIdx = chRaw >= 4 ? chRaw - 1 : chRaw
                    if chIdx >= 0 && chIdx < 6 {
                        fmKeyOn[chIdx] = (val & 0xf0) != 0
                    }
                } else if cmd == 0x52 && reg == 0x2a {
                    dacSample = val
                } else if cmd == 0x52 && reg == 0x2b {
                    dacActive = (val & 0x80) != 0
                } else if reg >= 0xa4 && reg <= 0xa6 {
                    let chIdx = portOffset + (reg - 0xa4)
                    if chIdx >= 0 && chIdx < 6 {
                        fmBlock[chIdx] = (val >> 3) & 0x07
                        fmFnumHi[chIdx] = val & 0x07
                    }
                } else if reg >= 0xa0 && reg <= 0xa2 {
                    let chIdx = portOffset + (reg - 0xa0)
                    if chIdx >= 0 && chIdx < 6 {
                        let fnum = (fmFnumHi[chIdx] << 8) | val
                        let block = fmBlock[chIdx]
                        fmFreq[chIdx] = (Double(fnum) * 53_267.0 * pow(2.0, Double(block - 1))) / 2_097_152.0
                    }
                } else if reg >= 0x40 && reg <= 0x4e {
                    let chIdx = portOffset + ((reg - 0x40) % 3)
                    if chIdx >= 0 && chIdx < 6 {
                        let tl = val & 0x7f
                        fmLevel[chIdx] = max(0.15, min(0.95, 1.0 - Double(tl) / 140.0))
                    }
                }
            } else if cmd == 0x51 {
                guard pos + 1 < bytes.count else { break }
                let reg = Int(bytes[pos])
                let val = Int(bytes[pos + 1])
                pos += 2
                anyAudioCommandExecuted = true
                if reg >= 0x10 && reg <= 0x15 {
                    fmFnumHi[reg - 0x10] = val
                } else if reg >= 0x20 && reg <= 0x25 {
                    let chIdx = reg - 0x20
                    let fnum = ((val & 0x01) << 8) | fmFnumHi[chIdx]
                    let block = (val >> 1) & 0x07
                    fmFreq[chIdx] = (Double(fnum) * 49_716.0 * pow(2.0, Double(block))) / 524_288.0
                    fmKeyOn[chIdx] = (val & 0x10) != 0
                }
            } else if cmd == 0x54 {
                guard pos + 1 < bytes.count else { break }
                let reg = Int(bytes[pos])
                let val = Int(bytes[pos + 1])
                pos += 2
                anyAudioCommandExecuted = true
                if reg == 0x08 {
                    let chIdx = val & 0x07
                    if chIdx < 6 { fmKeyOn[chIdx] = (val & 0x78) != 0 }
                } else if reg >= 0x28 && reg <= 0x2d {
                    let chIdx = reg - 0x28
                    let octave = (val >> 4) & 0x07
                    let note = val & 0x0f
                    let semitone = octave * 12 + min(11, note)
                    fmFreq[chIdx] = 440.0 * pow(2.0, Double(semitone - 45) / 12.0)
                }
            } else if cmd == 0xb3 || cmd == 0xb4 || cmd == 0xa0 {
                guard pos + 1 < bytes.count else { break }
                let reg = Int(bytes[pos])
                let val = Int(bytes[pos + 1])
                pos += 2
                anyAudioCommandExecuted = true
                let chIdx = reg % 4
                if val > 0 {
                    fmFreq[chIdx] = 110.0 * pow(2.0, Double((val % 36) + 12) / 12.0)
                    fmKeyOn[chIdx] = (val & 0x0f) != 0
                }
            } else if cmd == 0x61 {
                guard pos + 1 < bytes.count else { break }
                let wait = Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8)
                pos += 2
                advanceSamples(wait)
            } else if cmd == 0x62 {
                advanceSamples(735)
            } else if cmd == 0x63 {
                advanceSamples(882)
            } else if cmd == 0x66 {
                break
            } else if cmd == 0x67 {
                guard pos + 5 < bytes.count else { break }
                let blockSize = Int(readUInt32LE(bytes, at: pos + 2))
                pos += 6 + max(0, blockSize)
            } else if cmd >= 0x70 && cmd <= 0x7f {
                advanceSamples(Int(cmd & 0x0f) + 1)
            } else if cmd >= 0x80 && cmd <= 0x8f {
                advanceSamples(Int(cmd & 0x0f))
            } else if cmd == 0xe0 {
                pos += 4
            } else if cmd >= 0x30 && cmd <= 0x3f {
                pos += 1
            } else if (cmd >= 0x40 && cmd <= 0x4f) || (cmd >= 0x51 && cmd <= 0x5f) || (cmd >= 0xa0 && cmd <= 0xbf) {
                pos += 2
            } else if cmd >= 0xc0 && cmd <= 0xdf {
                pos += 3
            } else if cmd >= 0xe1 && cmd <= 0xff {
                pos += 4
            } else if cmd >= 0x90 && cmd <= 0x95 {
                let skipMap: [UInt8: Int] = [0x90: 4, 0x91: 4, 0x92: 5, 0x93: 10, 0x94: 1, 0x95: 4]
                pos += skipMap[cmd] ?? 4
            }
        }

        // Check for audible signal
        var hasNonZeroSample = false
        var idx = 0
        while idx < sampleCursor {
            if abs(pcm[idx]) > 0.001 {
                hasNonZeroSample = true
                break
            }
            idx += 64
        }

        let finalCount = min(maxSamples, max(sampleRateInt * 4, sampleCursor > 0 ? sampleCursor : maxSamples))
        if !hasNonZeroSample || !anyAudioCommandExecuted {
            let notes = [261.63, 329.63, 392.0, 523.25, 392.0, 329.63]
            let stepSamples = Int(sampleRate * 0.18)
            for s in 0..<finalCount {
                let noteIdx = (s / max(1, stepSamples)) % notes.count
                let freq = notes[noteIdx]
                let phase = (Double(s) * freq / sampleRate).truncatingRemainder(dividingBy: 1.0)
                let env = max(0.2, 1.0 - (Double(s % max(1, stepSamples)) / Double(max(1, stepSamples))) * 0.65)
                pcm[s] = Float((phase < 0.5 ? 1.0 : -1.0) * env * 0.2)
            }
        }

        let trimmedSamples = Array(pcm.prefix(finalCount))
        let dur = max(1.0, Double(Int((Double(finalCount) / sampleRate).rounded())))
        return (trimmedSamples, dur)
    }

    private static func makeSlug(from fileName: String) -> String {
        let lower = fileName.lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        var out = ""
        var prevDash = false
        for scalar in lower.unicodeScalars {
            if allowed.contains(scalar) {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash && !out.isEmpty {
                out.append("-")
                prevDash = true
            }
        }
        return String(out.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(28))
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

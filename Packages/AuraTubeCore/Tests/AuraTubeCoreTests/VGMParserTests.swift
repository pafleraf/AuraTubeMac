import Foundation
import Testing
@testable import AuraTubeCore

private func writeUInt32LE(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
    bytes[offset] = UInt8(value & 0xff)
    bytes[offset + 1] = UInt8((value >> 8) & 0xff)
    bytes[offset + 2] = UInt8((value >> 16) & 0xff)
    bytes[offset + 3] = UInt8((value >> 24) & 0xff)
}

private func createSyntheticVGMData(
    trackEn: String,
    gameEn: String,
    systemEn: String,
    authorEn: String,
    releaseDate: String
) -> Data {
    let headerSize = 0x40
    let dataBytes: [UInt8] = [
        0x50, 0x80 | 0x0e, // SN76489 Channel 0 tone low
        0x50, 0x10,        // SN76489 Channel 0 tone high
        0x50, 0x90,        // SN76489 Channel 0 volume max
        0x61, 0x44, 0xac,  // Wait 44100 samples (1 second)
        0x66               // EOF
    ]

    let fields = [
        trackEn, "", gameEn, "", systemEn, "", authorEn, "",
        releaseDate, "AuraTube Swift Test", "Synthetic test file"
    ]
    var gd3Units: [UInt16] = []
    for field in fields {
        gd3Units.append(contentsOf: field.utf16)
        gd3Units.append(0)
    }

    let gd3DataLen = gd3Units.count * 2
    let gd3TotalLen = 12 + gd3DataLen
    let gd3Offset = headerSize + dataBytes.count
    let totalLen = gd3Offset + gd3TotalLen

    var bytes = [UInt8](repeating: 0, count: totalLen)
    // "Vgm " magic
    bytes[0] = 0x56; bytes[1] = 0x67; bytes[2] = 0x6d; bytes[3] = 0x20
    writeUInt32LE(UInt32(totalLen - 4), into: &bytes, at: 0x04)
    writeUInt32LE(0x0000_0150, into: &bytes, at: 0x08) // v1.50
    writeUInt32LE(3_579_545, into: &bytes, at: 0x0c)   // SN76489
    writeUInt32LE(UInt32(gd3Offset - 0x14), into: &bytes, at: 0x14)
    writeUInt32LE(44_100, into: &bytes, at: 0x18)      // Total samples (1s)
    writeUInt32LE(7_670_454, into: &bytes, at: 0x2c)   // YM2612
    writeUInt32LE(UInt32(headerSize - 0x34), into: &bytes, at: 0x34)

    for (i, b) in dataBytes.enumerated() {
        bytes[headerSize + i] = b
    }

    // "Gd3 " header
    bytes[gd3Offset] = 0x47; bytes[gd3Offset + 1] = 0x64; bytes[gd3Offset + 2] = 0x33; bytes[gd3Offset + 3] = 0x20
    writeUInt32LE(0x0000_0100, into: &bytes, at: gd3Offset + 4)
    writeUInt32LE(UInt32(gd3DataLen), into: &bytes, at: gd3Offset + 8)

    var pos = gd3Offset + 12
    for code in gd3Units {
        bytes[pos] = UInt8(code & 0xff)
        bytes[pos + 1] = UInt8((code >> 8) & 0xff)
        pos += 2
    }

    return Data(bytes)
}

@Suite("VGM/VGZ Parser & Synthesizer Tests")
struct VGMParserTests {
    @Test("Parses GD3 tags, detects sound chips, and synthesizes audible Float PCM")
    func parseUncompressedVGM() throws {
        let data = createSyntheticVGMData(
            trackEn: "Green Hill Zone",
            gameEn: "Sonic the Hedgehog",
            systemEn: "Sega Mega Drive",
            authorEn: "Masato Nakamura",
            releaseDate: "1991/06/23"
        )

        let cachedURL = URL(fileURLWithPath: "/tmp/01_green_hill.vgm")
        let parsed = try VGMParser.parse(data: data, fileName: "01_green_hill.vgm", cachedFileURL: cachedURL)

        #expect(parsed.track.isLocalVgm == true)
        #expect(parsed.track.title == "Green Hill Zone — Sonic the Hedgehog")
        #expect(parsed.track.author == "Masato Nakamura")
        #expect(parsed.track.audioStreamUrl == cachedURL.absoluteString)
        #expect(parsed.track.vgmMetadata?.gameTitle == "Sonic the Hedgehog")
        #expect(parsed.track.vgmMetadata?.systemName == "Sega Mega Drive")
        #expect(parsed.track.vgmMetadata?.chips == ["YM2612 FM", "SN76489 PSG"])
        #expect(parsed.track.vgmMetadata?.vgmVersion == "1.50")
        #expect(parsed.track.thumbnailUrl.hasPrefix("data:image/svg+xml"))
        #expect(parsed.pcmSamples.count >= 44_100)
        #expect(parsed.pcmSamples.contains { abs($0) > 0.01 })
    }

    @Test("Decompresses GZIP-compressed .vgz files transparently and caches persistently")
    func parseCompressedVGZAndCache() throws {
        let rawVGM = createSyntheticVGMData(
            trackEn: "Chemical Plant Zone",
            gameEn: "Sonic 2",
            systemEn: "Mega Drive",
            authorEn: "Masato Nakamura",
            releaseDate: "1992"
        )
        let vgzData = try VGMParser.gzip(rawVGM)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("auratube-vgm-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let sourceURL = tempDir.appendingPathComponent("chemical_plant.vgz")
        let cacheDir = tempDir.appendingPathComponent("cache", isDirectory: true)
        try vgzData.write(to: sourceURL)

        let parsed = try VGMParser.importAndCacheFile(from: sourceURL, cacheDirectoryURL: cacheDir)
        #expect(parsed.track.title == "Chemical Plant Zone — Sonic 2")
        #expect(parsed.track.audioStreamUrl?.hasPrefix("file://") == true)
        if let cachedStr = parsed.track.audioStreamUrl, let cachedURL = URL(string: cachedStr) {
            #expect(FileManager.default.fileExists(atPath: cachedURL.path))
        } else {
            Issue.record("Expected valid cached file:// URL")
        }
    }

    @Test("Rejects tiny files and invalid VGM magic headers")
    func rejectsInvalidVGM() {
        #expect(throws: VGMParserError.fileTooSmall("tiny.vgm")) {
            _ = try VGMParser.parse(data: Data([0x00, 0x01, 0x02]), fileName: "tiny.vgm")
        }
        #expect(throws: VGMParserError.invalidMagicHeader("corrupt.vgm")) {
            _ = try VGMParser.parse(data: Data(repeating: 0, count: 64), fileName: "corrupt.vgm")
        }
    }

    @Test("Generates SVG data URI artwork containing detected chip label")
    func svgArtworkURI() {
        let uri = VGMParser.buildArtworkDataURI(
            gameTitle: "Streets of Rage",
            systemName: "Mega Drive",
            chips: ["YM2612 FM"]
        )
        #expect(uri.hasPrefix("data:image/svg+xml"))
        #expect(uri.removingPercentEncoding?.contains("YM2612 FM") == true)
    }
}

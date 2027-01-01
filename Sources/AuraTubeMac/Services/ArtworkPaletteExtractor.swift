import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import AuraTubeCore

/// Harmonized chromatic palette extracted from the active track's artwork or VGM hardware metadata.
struct ArtworkPalette: Equatable, Sendable {
    struct RGB: Equatable, Sendable {
        let r: Double
        let g: Double
        let b: Double

        var swiftUIColor: Color {
            Color(red: r, green: g, blue: b)
        }
    }

    let primary: RGB
    let secondary: RGB
    let accentDark: RGB
    let accentLight: RGB
    let isDefault: Bool

    static let fallback = ArtworkPalette(
        primary: RGB(r: 0.06, g: 0.52, b: 0.96),
        secondary: RGB(r: 0.44, g: 0.28, b: 0.88),
        accentDark: RGB(r: 0.24, g: 0.72, b: 1.0),
        accentLight: RGB(r: 0.0, g: 0.45, b: 0.88),
        isDefault: true
    )

    func accentColor(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? accentDark.swiftUIColor : accentLight.swiftUIColor
    }

    var primaryColor: Color { primary.swiftUIColor }
    var secondaryColor: Color { secondary.swiftUIColor }
}

/// Thread-safe actor extracting dominant & secondary vibrant colors from YouTube thumbnails
/// (via fast Core Graphics 24×24 sampling) or retro hardware palettes for `.vgm`/`.vgz` tracks.
actor ArtworkPaletteExtractor {
    static let shared = ArtworkPaletteExtractor()

    private var cache: [String: ArtworkPalette] = [:]

    func palette(for track: Track?) async -> ArtworkPalette {
        guard let track else { return .fallback }

        let key = track.thumbnailUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty,
           let url = URL(string: key),
           url.scheme == "https" || url.scheme == "http" {
            if let cached = cache[key] {
                return cached
            }

            do {
                var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
                request.setValue("AudioWaveMac/1.2", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: request)
                if let extracted = Self.extractPalette(from: data) {
                    cache[key] = extracted
                    return extracted
                }
            } catch {
                // Fall through to VGM hardware palette or default fallback
            }
        }

        if track.isLocalVgmTrack || track.vgmMetadata != nil {
            return vgmPalette(for: track)
        }

        return .fallback
    }

    // MARK: - VGM Hardware Palettes

    private func vgmPalette(for track: Track) -> ArtworkPalette {
        let sys = (track.vgmMetadata?.systemName ?? "").lowercased()
        let chips = (track.vgmMetadata?.chips ?? []).joined(separator: " ").lowercased()

        if sys.contains("mega drive") || sys.contains("genesis") || chips.contains("ym2612") {
            return ArtworkPalette(
                primary: .init(r: 0.94, g: 0.56, b: 0.08),
                secondary: .init(r: 0.49, g: 0.23, b: 0.93),
                accentDark: .init(r: 0.98, g: 0.74, b: 0.22),
                accentLight: .init(r: 0.80, g: 0.44, b: 0.02),
                isDefault: false
            )
        }
        if sys.contains("game boy") || chips.contains("dmg") {
            return ArtworkPalette(
                primary: .init(r: 0.08, g: 0.72, b: 0.50),
                secondary: .init(r: 0.08, g: 0.48, b: 0.44),
                accentDark: .init(r: 0.22, g: 0.86, b: 0.62),
                accentLight: .init(r: 0.04, g: 0.54, b: 0.36),
                isDefault: false
            )
        }
        if sys.contains("neo geo") || chips.contains("ym2610") || sys.contains("arcade") {
            return ArtworkPalette(
                primary: .init(r: 0.92, g: 0.28, b: 0.34),
                secondary: .init(r: 0.95, g: 0.58, b: 0.12),
                accentDark: .init(r: 0.99, g: 0.48, b: 0.46),
                accentLight: .init(r: 0.78, g: 0.16, b: 0.22),
                isDefault: false
            )
        }
        // Default retro synth indigo/amber
        return ArtworkPalette(
            primary: .init(r: 0.38, g: 0.36, b: 0.92),
            secondary: .init(r: 0.86, g: 0.32, b: 0.68),
            accentDark: .init(r: 0.62, g: 0.58, b: 0.99),
            accentLight: .init(r: 0.32, g: 0.26, b: 0.78),
            isDefault: false
        )
    }

    // MARK: - Core Graphics Hue-Bucket Color Extraction

    private static func extractPalette(from imageData: Data) -> ArtworkPalette? {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let width = 24
        let height = 24
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)

        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Group pixels into 12 hue buckets (30° each) weighted by saturation & mid-luminance
        struct Bucket {
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
            var weight: Double = 0
            var count: Int = 0
        }
        var buckets = Array(repeating: Bucket(), count: 12)
        var fallbackR = 0.0, fallbackG = 0.0, fallbackB = 0.0, fallbackCount = 0.0

        // Ignore outer 12% letterbox margins (many YouTube 4:3 thumbnails have black bars)
        let yStart = 3
        let yEnd = height - 3

        for y in yStart..<yEnd {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let r = Double(pixels[offset]) / 255.0
                let g = Double(pixels[offset + 1]) / 255.0
                let b = Double(pixels[offset + 2]) / 255.0

                let maxC = max(r, g, b)
                let minC = min(r, g, b)
                let delta = maxC - minC
                let lum = (maxC + minC) * 0.5

                fallbackR += r; fallbackG += g; fallbackB += b; fallbackCount += 1

                // Skip near-black, near-white, or washed-out gray pixels for vibrant hue extraction
                guard delta > 0.08, lum > 0.08, lum < 0.92 else { continue }
                let sat = delta / (1.0 - abs(2.0 * lum - 1.0))

                var hue: Double = 0
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
                } else if maxC == g {
                    hue = (b - r) / delta + 2.0
                } else {
                    hue = (r - g) / delta + 4.0
                }
                hue *= 60.0
                if hue < 0 { hue += 360.0 }

                let bucketIdx = min(11, max(0, Int(hue / 30.0)))
                // Favor saturated, mid-bright colors
                let lumScore = 1.0 - abs(lum - 0.52) * 1.4
                let w = max(0.05, sat * sat * max(0.2, lumScore))

                buckets[bucketIdx].rSum += r * w
                buckets[bucketIdx].gSum += g * w
                buckets[bucketIdx].bSum += b * w
                buckets[bucketIdx].weight += w
                buckets[bucketIdx].count += 1
            }
        }

        let ranked = buckets.enumerated()
            .filter { $0.element.weight > 0.1 }
            .sorted { $0.element.weight > $1.element.weight }

        let primaryRGB: ArtworkPalette.RGB
        let secondaryRGB: ArtworkPalette.RGB

        if let top = ranked.first {
            primaryRGB = ArtworkPalette.RGB(
                r: top.element.rSum / top.element.weight,
                g: top.element.gSum / top.element.weight,
                b: top.element.bSum / top.element.weight
            )
            // Pick a secondary bucket at least 2 hue steps (60°) away for rich dual-tone depth
            if let distinct = ranked.dropFirst().first(where: { candidate in
                let diff = abs(candidate.offset - top.offset)
                return min(diff, 12 - diff) >= 2
            }) {
                secondaryRGB = ArtworkPalette.RGB(
                    r: distinct.element.rSum / distinct.element.weight,
                    g: distinct.element.gSum / distinct.element.weight,
                    b: distinct.element.bSum / distinct.element.weight
                )
            } else {
                secondaryRGB = shiftHue(of: primaryRGB, degrees: 38)
            }
        } else if fallbackCount > 0 {
            let avg = ArtworkPalette.RGB(
                r: fallbackR / fallbackCount,
                g: fallbackG / fallbackCount,
                b: fallbackB / fallbackCount
            )
            primaryRGB = adjustHSB(avg, minSat: 0.45, targetBri: 0.72)
            secondaryRGB = shiftHue(of: primaryRGB, degrees: 32)
        } else {
            return nil
        }

        let boostedPrimary = adjustHSB(primaryRGB, minSat: 0.58, targetBri: 0.78)
        let boostedSecondary = adjustHSB(secondaryRGB, minSat: 0.52, targetBri: 0.68)
        let accentDark = adjustHSB(primaryRGB, minSat: 0.64, targetBri: 0.92)
        let accentLight = adjustHSB(primaryRGB, minSat: 0.74, targetBri: 0.62)

        return ArtworkPalette(
            primary: boostedPrimary,
            secondary: boostedSecondary,
            accentDark: accentDark,
            accentLight: accentLight,
            isDefault: false
        )
    }

    private static func adjustHSB(
        _ rgb: ArtworkPalette.RGB,
        minSat: Double,
        targetBri: Double
    ) -> ArtworkPalette.RGB {
        let color = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        let nextS = max(minSat, min(0.92, Double(s) * 1.15))
        let nextB = (Double(b) * 0.45) + (targetBri * 0.55)
        let adjusted = NSColor(
            hue: h,
            saturation: CGFloat(nextS),
            brightness: CGFloat(max(0.38, min(0.96, nextB))),
            alpha: 1.0
        ).usingColorSpace(.sRGB) ?? color

        return ArtworkPalette.RGB(
            r: Double(adjusted.redComponent),
            g: Double(adjusted.greenComponent),
            b: Double(adjusted.blueComponent)
        )
    }

    private static func shiftHue(of rgb: ArtworkPalette.RGB, degrees: Double) -> ArtworkPalette.RGB {
        let color = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        let shiftedH = (Double(h) + degrees / 360.0).truncatingRemainder(dividingBy: 1.0)
        let shifted = NSColor(
            hue: CGFloat(shiftedH < 0 ? shiftedH + 1.0 : shiftedH),
            saturation: max(s, 0.55),
            brightness: max(b, 0.65),
            alpha: 1.0
        ).usingColorSpace(.sRGB) ?? color

        return ArtworkPalette.RGB(
            r: Double(shifted.redComponent),
            g: Double(shifted.greenComponent),
            b: Double(shifted.blueComponent)
        )
    }
}

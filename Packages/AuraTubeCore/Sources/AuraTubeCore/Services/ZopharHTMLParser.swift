import Foundation

/// Pure, offline-testable HTML parsers for Zophar's Domain Music (`https://www.zophar.net/music`).
public enum ZopharHTMLParser {
    public static let baseURL = URL(string: "https://www.zophar.net")!

    private static let excludedRootSlugs: Set<String> = [
        "search", "popular", "developer", "publisher", "year", "letter", "composer"
    ]

    private static let computerSlugs: Set<String> = [
        "amiga", "atari-st", "atari-8bit", "commodore-64", "fm-towns",
        "ms-dos", "msx2", "pc-8801", "pc-9801", "sharp-x1",
        "windows", "x68000", "spectrum", "kss", "s98", "hsvc"
    ]

    /// Parses the `/music` homepage sidebar into a deduplicated directory tree of systems.
    public static func parseSystemsIndex(html: String) -> [ZopharSystem] {
        let pattern = #"<li[^>]*>\s*<a\s+href="/music/([a-z0-9\-]+)"[^>]*>(.*?)</a>\s*</li>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }

        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var results: [ZopharSystem] = []

        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let slug = ns.substring(with: match.range(at: 1)).lowercased()
            guard !excludedRootSlugs.contains(slug), !seen.contains(slug) else { continue }
            let rawName = ns.substring(with: match.range(at: 2))
            let name = decodeHTMLEntities(stripTags(rawName)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            seen.insert(slug)

            let isVgm = ZopharSystem.vgmNativeSlugs.contains(slug) || name.lowercased().contains("vgm")
            let group: String
            if slug == "arcade" {
                group = "Arcade"
            } else if computerSlugs.contains(slug) {
                group = "Ordenadores"
            } else {
                group = "Consolas"
            }

            if let pageURL = URL(string: "https://www.zophar.net/music/\(slug)") {
                results.append(
                    ZopharSystem(
                        slug: slug,
                        name: name,
                        group: group,
                        isVgmNative: isVgm,
                        pageURL: pageURL
                    )
                )
            }
        }

        return results
    }

    /// Parses a Zophar system directory page (`/music/<system>?page=N`) or search results page (`/music/search?search=...`).
    public static func parseDirectoryPage(
        html: String,
        defaultSystemSlug: String? = nil,
        currentPage: Int = 1
    ) -> ZopharDirectoryPage {
        let rowPattern = #"<tr\s+class="regularrow(?:_image)?"[^>]*>(.*?)</tr>"#
        guard let rowRegex = try? NSRegularExpression(pattern: rowPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return ZopharDirectoryPage(games: [], currentPage: currentPage, totalPages: 1)
        }

        let ns = html as NSString
        let rowMatches = rowRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var games: [ZopharGameSummary] = []

        for match in rowMatches {
            let rowHTML = ns.substring(with: match.range(at: 1))
            // Skip tracklist rows if accidentally parsed
            if rowHTML.contains(#"class="download""#) { continue }

            // Extract primary game link inside <td class="name">
            guard let nameCell = firstMatch(
                in: rowHTML,
                pattern: #"<td\s+class="name"[^>]*>(.*?)</td>"#
            ),
            let linkMatch = firstTwoCaptures(
                in: nameCell,
                pattern: #"<a\s+href="/music/([a-z0-9\-]+)/([^"?#]+)"[^>]*>(.*?)</a>"#
            ) else {
                continue
            }

            let sysSlug = linkMatch.0.lowercased()
            let gameSlug = linkMatch.1
            guard !excludedRootSlugs.contains(sysSlug) else { continue }
            let key = "\(sysSlug)/\(gameSlug)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let title = decodeHTMLEntities(stripTags(linkMatch.2)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let altNames = firstMatch(
                in: nameCell,
                pattern: #"<span\s+class="alternative_names"[^>]*>(.*?)</span>"#
            ).map { decodeHTMLEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) }

            let thumbStr = firstMatch(
                in: rowHTML,
                pattern: #"<img\s+[^>]*src="(https?://[^"]+soundcovers[^"]+)""#
            )
            let thumbURL = thumbStr.flatMap { URL(string: decodeHTMLEntities($0)) }

            let systemDisplay = firstMatch(
                in: rowHTML,
                pattern: #"<td\s+class="console"[^>]*>(.*?)</td>"#
            ).map { decodeHTMLEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) }

            if let pageURL = URL(string: "https://www.zophar.net/music/\(sysSlug)/\(gameSlug)") {
                games.append(
                    ZopharGameSummary(
                        slug: gameSlug,
                        systemSlug: defaultSystemSlug ?? sysSlug,
                        systemDisplayName: systemDisplay?.isEmpty == false ? systemDisplay : nil,
                        title: title,
                        alternativeNames: altNames?.isEmpty == false ? altNames : nil,
                        thumbnailURL: thumbURL,
                        pageURL: pageURL
                    )
                )
            }
        }

        let totalPages = parseTotalPages(html: html, currentPage: currentPage)
        return ZopharDirectoryPage(games: games, currentPage: currentPage, totalPages: totalPages)
    }

    /// Parses a full Zophar game detail page (`/music/<system>/<game>`):
    /// large cover artwork, metadata, direct MP3 tracks from `#tracklist`, and original VGM/VGZ archive link from `#mass_download`.
    public static func parseGamePage(
        html: String,
        systemSlug: String,
        gameSlug: String,
        pageURL: URL
    ) -> ZopharGamePage {
        let infoBlock = firstMatch(
            in: html,
            pattern: #"<div\s+id="music_info"[^>]*>(.*?)</div>"#
        ) ?? html

        let title = firstMatch(in: infoBlock, pattern: #"<h2[^>]*>(.*?)</h2>"#)
            .map { decodeHTMLEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? gameSlug.replacingOccurrences(of: "-", with: " ").capitalized

        let releaseDate = extractInfoField(in: infoBlock, label: "Release date")
        let consoleName = extractInfoField(in: infoBlock, label: "Console") ?? systemSlug
        let developer = extractInfoField(in: infoBlock, label: "Developer")
        let publisher = extractInfoField(in: infoBlock, label: "Publisher")
        let rippedBy = extractInfoField(in: infoBlock, label: "Ripped by")

        // Large cover image (strictly before related games block)
        let preTracklistHTML: String
        if let range = html.range(of: #"<table id="tracklist""#, options: .caseInsensitive) {
            preTracklistHTML = String(html[..<range.lowerBound])
        } else {
            preTracklistHTML = html
        }

        let largeCoverStr = firstMatch(
            in: preTracklistHTML,
            pattern: #"<img\s+[^>]*src="(https?://[^"]+soundcovers[^"]+)""#
        )
        let largeCoverURL = largeCoverStr.flatMap { URL(string: decodeHTMLEntities($0)) }

        // Original music archive link (`*(EMU).zophar.zip` or "Download original music files")
        let massDownloadBlock = firstMatch(
            in: html,
            pattern: #"<div\s+id="mass_download"[^>]*>(.*?)</div>"#
        ) ?? ""

        let archivePair = parseOriginalArchive(in: massDownloadBlock)

        // Tracklist rows (`<table id="tracklist"> ... </table>`)
        let tracklistBlock = firstMatch(
            in: html,
            pattern: #"<table\s+id="tracklist"[^>]*>(.*?)</table>"#
        ) ?? ""

        let tracks = parseTracklist(block: tracklistBlock)

        return ZopharGamePage(
            slug: gameSlug,
            systemSlug: systemSlug,
            title: title,
            consoleName: consoleName,
            releaseDate: releaseDate,
            developer: developer,
            publisher: publisher,
            rippedBy: rippedBy,
            largeCoverURL: largeCoverURL,
            pageURL: pageURL,
            tracks: tracks,
            originalArchiveURL: archivePair?.url,
            originalArchiveLabel: archivePair?.label
        )
    }

    /// Parses `"MM:SS"` or `"H:MM:SS"` duration strings into seconds.
    public static func parseDuration(_ raw: String) -> Double {
        let parts = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 2 {
            return max(1, parts[0] * 60 + parts[1])
        }
        if parts.count == 3 {
            return max(1, parts[0] * 3600 + parts[1] * 60 + parts[2])
        }
        return 120
    }

    // MARK: - Internal Parsing Helpers

    private static func parseTotalPages(html: String, currentPage: Int) -> Int {
        var maxPage = max(1, currentPage)

        // 1. Explicit "Page X of Y" counter present on Zophar pagination headers
        if let counterMatch = firstMatch(
            in: html,
            pattern: #"Page\s+\d+\s+of\s+(\d+)"#
        ), let total = Int(counterMatch), total > maxPage {
            maxPage = total
        }

        // 2. Fallback / cross-check against pagination ?page=N links
        if let pagBlock = firstMatch(in: html, pattern: #"<div\s+class="pagination"[^>]*>(.*?)</div>"#),
           let regex = try? NSRegularExpression(pattern: #"[?&]page=(\d+)"#) {
            let ns = pagBlock as NSString
            let matches = regex.matches(in: pagBlock, range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 2 {
                if let num = Int(ns.substring(with: m.range(at: 1))), num > maxPage {
                    maxPage = num
                }
            }
        }

        return maxPage
    }

    private static func extractInfoField(in block: String, label: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: label)
        let pattern = #"<span\s+class="infoname"[^>]*>\s*"# + escaped + #":?\s*</span>\s*<span\s+class="infodata"[^>]*>(.*?)</span>"#
        guard let raw = firstMatch(in: block, pattern: pattern) else { return nil }
        let cleaned = decodeHTMLEntities(stripTags(raw))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func parseOriginalArchive(in block: String) -> (url: URL, label: String)? {
        guard !block.isEmpty else { return nil }
        let pattern = #"<a\s+href="(https?://[^"]+\.(?:zip|7z))"[^>]*>.*?<p[^>]*>(.*?)</p>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = block as NSString
        let matches = regex.matches(in: block, range: NSRange(location: 0, length: ns.length))
        for m in matches where m.numberOfRanges >= 3 {
            let href = decodeHTMLEntities(ns.substring(with: m.range(at: 1)))
            let label = decodeHTMLEntities(stripTags(ns.substring(with: m.range(at: 2))))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if label.lowercased().contains("original") || href.lowercased().contains("emu") {
                if let url = URL(string: href) {
                    return (url, label)
                }
            }
        }
        return nil
    }

    private static func parseTracklist(block: String) -> [ZopharTrackEntry] {
        guard !block.isEmpty else { return [] }
        let rowPattern = #"<tr[^>]*class="[^"]*trackrow[^"]*"[^>]*>(.*?)</tr>"#
        guard let rowRegex = try? NSRegularExpression(pattern: rowPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }

        let ns = block as NSString
        let matches = rowRegex.matches(in: block, range: NSRange(location: 0, length: ns.length))
        var tracks: [ZopharTrackEntry] = []

        for (idx, m) in matches.enumerated() {
            let row = ns.substring(with: m.range(at: 1))
            guard let urlStr = firstMatch(
                in: row,
                pattern: #"<td\s+class="download"[^>]*>\s*<a\s+href="(https?://[^"]+)""#
            ),
            let streamURL = URL(string: decodeHTMLEntities(urlStr)) else {
                continue
            }

            let numText = firstMatch(in: row, pattern: #"<td\s+class="number"[^>]*>(.*?)</td>"#)
                .map { stripTags($0).filter(\.isNumber) }
            let trackNum = Int(numText ?? "") ?? (idx + 1)

            let name = firstMatch(in: row, pattern: #"<td\s+class="name"[^>]*>(.*?)</td>"#)
                .map { decodeHTMLEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
                ?? "Pista \(trackNum)"

            let lengthRaw = firstMatch(in: row, pattern: #"<td\s+class="length"[^>]*>(.*?)</td>"#)
                .map { stripTags($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                ?? "02:00"

            tracks.append(
                ZopharTrackEntry(
                    trackNumber: trackNum,
                    title: name,
                    durationSeconds: parseDuration(lengthRaw),
                    streamURL: streamURL
                )
            )
        }

        return tracks
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else {
            return nil
        }
        return ns.substring(with: m.range(at: 1))
    }

    private static func firstTwoCaptures(in text: String, pattern: String) -> (String, String, String)? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 4 else {
            return nil
        }
        return (
            ns.substring(with: m.range(at: 1)),
            ns.substring(with: m.range(at: 2)),
            ns.substring(with: m.range(at: 3))
        )
    }

    private static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    public static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")

        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed()
            for m in matches {
                if let code = UInt32(ns.substring(with: m.range(at: 1))),
                   let scalar = UnicodeScalar(code) {
                    result = (result as NSString).replacingCharacters(in: m.range, with: String(scalar))
                }
            }
        }
        return result
    }
}

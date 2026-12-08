import Foundation

/// Canonical 11-character YouTube video ID extractor.
/// Supports standard watch URLs, youtu.be links, /shorts/, /live/, /embed/, /v/, and raw 11-char IDs.
/// Enforces exact domain boundaries to reject lookalike domains.
public enum YouTubeIDExtractor {
    private static let allowedIDChars = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"
    )

    private static let allowedPathPrefixes: Set<String> = ["shorts", "live", "embed", "v"]

    public static func isValidVideoID(_ candidate: String) -> Bool {
        guard candidate.count == 11 else { return false }
        return candidate.unicodeScalars.allSatisfy { allowedIDChars.contains($0) }
    }

    public static func extract(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if isValidVideoID(trimmed) {
            return trimmed
        }

        let normalizedURLString: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            normalizedURLString = trimmed
        } else {
            normalizedURLString = "https://\(trimmed)"
        }

        if let components = URLComponents(string: normalizedURLString),
           let host = components.host?.lowercased(),
           !host.isEmpty {
            if host == "youtu.be" || host.hasSuffix(".youtu.be") {
                let segments = components.path.split(separator: "/").map(String.init)
                if let first = segments.first, isValidVideoID(first) {
                    return first
                }
                return nil
            }

            let isYouTubeDomain =
                host == "youtube.com" ||
                host.hasSuffix(".youtube.com") ||
                host == "youtube-nocookie.com" ||
                host.hasSuffix(".youtube-nocookie.com")

            if isYouTubeDomain {
                if let vParam = components.queryItems?.first(where: { $0.name == "v" })?.value,
                   isValidVideoID(vParam) {
                    return vParam
                }
                let segments = components.path.split(separator: "/").map(String.init)
                if segments.count >= 2,
                   allowedPathPrefixes.contains(segments[0].lowercased()),
                   isValidVideoID(segments[1]) {
                    return segments[1]
                }
                return nil
            }

            // Input parsed as a URL with a hostname; do not fall back to loose regex for non-YouTube domains
            if host.contains(".") {
                return nil
            }
        }

        // Fallback regex only if URLComponents failed on unformatted text containing an explicit YouTube host
        let pattern = #"(?:^|\/\/|(?:www\.|m\.|music\.)?)(?:youtube\.com\/(?:watch\?(?:.*&)?v=|v\/|embed\/|shorts\/|live\/)|youtu\.be\/)([a-zA-Z0-9_-]{11})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range),
              match.numberOfRanges >= 2,
              let idRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        return String(trimmed[idRange])
    }
}

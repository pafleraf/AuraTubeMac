import Foundation

public struct ParsedYouTubeFeed: Sendable, Equatable {
    public let channelName: String?
    public let episodes: [ChannelEpisode]
}

/// Parses YouTube public Atom XML feeds (`https://www.youtube.com/feeds/videos.xml?channel_id=...`)
/// using Foundation's native `XMLParser`.
public enum YouTubeRSSParser {
    public static func parse(
        data: Data,
        channelId: String,
        fallbackChannelName: String,
        maxEntries: Int = 10,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> ParsedYouTubeFeed {
        let delegate = Delegate(maxEntries: maxEntries)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        _ = parser.parse()

        let resolvedChannelName = delegate.feedAuthorName?.nonEmptyTrimmed
            ?? delegate.feedTitle?.nonEmptyTrimmed
            ?? fallbackChannelName

        let episodes: [ChannelEpisode] = delegate.entries.enumerated().compactMap { idx, entry in
            guard let vid = entry.videoId?.nonEmptyTrimmed,
                  let title = entry.title?.nonEmptyTrimmed else {
                return nil
            }
            let pubMs = entry.publishedRaw.flatMap(parseISO8601Millis)
                ?? (nowMs - Int64(idx) * 3_600_000)
            let thumb = entry.thumbnailUrl?.nonEmptyTrimmed
                ?? "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
            let epAuthor = entry.authorName?.nonEmptyTrimmed ?? resolvedChannelName

            return ChannelEpisode(
                videoId: vid,
                url: "https://www.youtube.com/watch?v=\(vid)",
                title: title,
                author: epAuthor,
                channelId: channelId,
                channelName: resolvedChannelName,
                durationSeconds: 360,
                thumbnailUrl: thumb,
                addedAt: nowMs,
                publishedAt: pubMs
            )
        }

        return ParsedYouTubeFeed(
            channelName: delegate.feedAuthorName?.nonEmptyTrimmed ?? delegate.feedTitle?.nonEmptyTrimmed,
            episodes: episodes
        )
    }

    private static func parseISO8601Millis(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let formatterFractional = ISO8601DateFormatter()
        formatterFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatterFractional.date(from: trimmed) {
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        let formatterStandard = ISO8601DateFormatter()
        formatterStandard.formatOptions = [.withInternetDateTime]
        if let date = formatterStandard.date(from: trimmed) {
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        return nil
    }

    private struct RawEntry {
        var videoId: String?
        var title: String?
        var publishedRaw: String?
        var authorName: String?
        var thumbnailUrl: String?
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        let maxEntries: Int
        var feedTitle: String?
        var feedAuthorName: String?
        var entries: [RawEntry] = []

        private var inEntry = false
        private var inAuthor = false
        private var currentEntry = RawEntry()
        private var currentElement = ""
        private var currentText = ""

        init(maxEntries: Int) {
            self.maxEntries = maxEntries
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            currentElement = elementName
            currentText = ""

            if elementName == "entry" {
                inEntry = true
                currentEntry = RawEntry()
            } else if elementName == "author" {
                inAuthor = true
            } else if inEntry && elementName == "media:thumbnail" {
                if let url = attributeDict["url"], !url.isEmpty {
                    currentEntry.thumbnailUrl = url
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            currentText += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

            if elementName == "entry" {
                if entries.count < maxEntries {
                    entries.append(currentEntry)
                }
                inEntry = false
            } else if elementName == "author" {
                inAuthor = false
            } else if inEntry {
                switch elementName {
                case "yt:videoId":
                    currentEntry.videoId = trimmed
                case "title":
                    if currentEntry.title == nil {
                        currentEntry.title = trimmed
                    }
                case "published":
                    currentEntry.publishedRaw = trimmed
                case "name" where inAuthor:
                    currentEntry.authorName = trimmed
                default:
                    break
                }
            } else {
                switch elementName {
                case "title":
                    if feedTitle == nil && !trimmed.isEmpty {
                        feedTitle = trimmed
                    }
                case "name" where inAuthor:
                    if feedAuthorName == nil && !trimmed.isEmpty {
                        feedAuthorName = trimmed
                    }
                default:
                    break
                }
            }

            currentText = ""
            currentElement = ""
        }
    }
}

private extension String {
    var nonEmptyTrimmed: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

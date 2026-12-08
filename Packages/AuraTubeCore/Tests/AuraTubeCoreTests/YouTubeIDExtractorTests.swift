import Testing
@testable import AuraTubeCore

@Suite("YouTubeIDExtractor Tests")
struct YouTubeIDExtractorTests {
    @Test("Accepts raw 11-character video IDs")
    func rawVideoIDs() {
        #expect(YouTubeIDExtractor.extract(from: "AodSJJ-ZvuI") == "AodSJJ-ZvuI")
        #expect(YouTubeIDExtractor.extract(from: "  34GOO-dOZNU  ") == "34GOO-dOZNU")
    }

    @Test("Extracts IDs from youtube.com and legitimate subdomains")
    func standardDomains() {
        #expect(YouTubeIDExtractor.extract(from: "https://youtube.com/watch?v=AodSJJ-ZvuI") == "AodSJJ-ZvuI")
        #expect(YouTubeIDExtractor.extract(from: "https://www.youtube.com/watch?v=AodSJJ-ZvuI&t=42s") == "AodSJJ-ZvuI")
        #expect(YouTubeIDExtractor.extract(from: "https://m.youtube.com/watch?v=34GOO-dOZNU") == "34GOO-dOZNU")
        #expect(YouTubeIDExtractor.extract(from: "https://music.youtube.com/watch?v=q0fBw_zgcCk") == "q0fBw_zgcCk")
        #expect(YouTubeIDExtractor.extract(from: "https://www.youtube-nocookie.com/embed/DWcJFNfaw9c") == "DWcJFNfaw9c")
    }

    @Test("Extracts IDs from youtu.be, shorts, live, and embed paths")
    func alternatePaths() {
        #expect(YouTubeIDExtractor.extract(from: "https://youtu.be/AodSJJ-ZvuI?si=123") == "AodSJJ-ZvuI")
        #expect(YouTubeIDExtractor.extract(from: "youtube.com/shorts/34GOO-dOZNU") == "34GOO-dOZNU")
        #expect(YouTubeIDExtractor.extract(from: "https://www.youtube.com/live/q0fBw_zgcCk") == "q0fBw_zgcCk")
    }

    @Test("Rejects lookalike or non-YouTube domains")
    func rejectsLookalikeDomains() {
        #expect(YouTubeIDExtractor.extract(from: "https://notyoutube.com.example/watch?v=AodSJJ-ZvuI") == nil)
        #expect(YouTubeIDExtractor.extract(from: "https://fakeyoutube.com/watch?v=AodSJJ-ZvuI") == nil)
        #expect(YouTubeIDExtractor.extract(from: "https://youtube.com.evil.org/watch?v=AodSJJ-ZvuI") == nil)
        #expect(YouTubeIDExtractor.extract(from: "https://notyoutu.be/AodSJJ-ZvuI") == nil)
        #expect(YouTubeIDExtractor.extract(from: "") == nil)
    }
}

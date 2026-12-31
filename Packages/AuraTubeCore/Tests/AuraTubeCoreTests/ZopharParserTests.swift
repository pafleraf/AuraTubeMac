import Foundation
import Testing
@testable import AuraTubeCore

@Suite("Zophar Music HTML Parser & Direct Stream Tests")
struct ZopharParserTests {
    @Test("Parses Zophar /music root systems and tags VGM-native platforms")
    func parsesSystemsIndex() {
        let html = """
        <ul>
          <li><a href="/music/nintendo-snes-spc">SNES</a></li>
          <li><a href="/music/sega-master-system-vgm">Sega Master System</a></li>
          <li><a href="/music/sega-mega-drive-genesis">Sega Genesis / Mega Drive</a></li>
          <li><a href="/music/arcade">Arcade</a></li>
          <li><a href="/music/pc-8801">PC-88</a></li>
          <li><a href="/music/popular">Top 100 Games</a></li>
          <li><a href="/music/search">Search</a></li>
        </ul>
        """

        let systems = ZopharHTMLParser.parseSystemsIndex(html: html)
        #expect(systems.count == 5)
        #expect(systems.first(where: { $0.slug == "sega-mega-drive-genesis" })?.isVgmNative == true)
        #expect(systems.first(where: { $0.slug == "sega-master-system-vgm" })?.isVgmNative == true)
        #expect(systems.first(where: { $0.slug == "arcade" })?.group == "Arcade")
        #expect(systems.first(where: { $0.slug == "pc-8801" })?.group == "Ordenadores")
        #expect(systems.first(where: { $0.slug == "nintendo-snes-spc" })?.isVgmNative == false)
    }

    @Test("Parses paginated Zophar directory with covers, alternative names, and total pages")
    func parsesDirectoryPage() {
        let html = """
        <div class="pagination">
          <p class="counter">Page 1 of 12</p>
          <li><a title="2" href="?page=2" class="pagenav">2</a></li>
          <li><a title="5" href="?page=5" class="pagenav">5</a></li>
        </div>
        <table>
          <tr class="regularrow">
            <td class="name"><a href="/music/sega-mega-drive-genesis/action-52">Action 52</a></td>
          </tr>
          <tr class="regularrow_image">
            <td class="image"><a href="/music/sega-mega-drive-genesis/aladdin"><img src="https://fi.zophar.net/soundcovers/sega-mega-drive-genesis/thumbs_small/genesis_aladdin_label.jpg" alt="Aladdin"></a></td>
            <td class="name"><a href="/music/sega-mega-drive-genesis/aladdin">Aladdin</a><br><span class="alternative_names">Disney&#39;s Aladdin</span></td>
          </tr>
        </table>
        """

        let page = ZopharHTMLParser.parseDirectoryPage(
            html: html,
            defaultSystemSlug: "sega-mega-drive-genesis",
            currentPage: 1
        )

        #expect(page.totalPages == 12)
        #expect(page.hasNextPage == true)
        #expect(page.games.count == 2)
        #expect(page.games[0].slug == "action-52")
        #expect(page.games[0].thumbnailURL == nil)
        #expect(page.games[1].slug == "aladdin")
        #expect(page.games[1].alternativeNames == "Disney's Aladdin")
        #expect(page.games[1].thumbnailURL?.absoluteString.contains("thumbs_small/genesis_aladdin_label.jpg") == true)
        #expect(page.games[1].inferredLargeCoverURL?.absoluteString.contains("thumbs_large/genesis_aladdin_label.jpg") == true)
    }

    @Test("Parses Zophar game detail page with large cover, #tracklist MP3s, and EMU ZIP archive")
    func parsesGameDetailPage() {
        let html = """
        <img src="https://fi.zophar.net/soundcovers/sega-mega-drive-genesis/thumbs_large/genesis_aladdin_label.jpg" alt="Aladdin">
        <div id="music_info">
          <h2>Aladdin</h2>
          <p><span class="infoname">Release date:</span> <span class="infodata">Feb 20th, <a href="/music/year/1993">1993</a></span></p>
          <p><span class="infoname">Console:</span> <span class="infodata">Sega Mega Drive / Genesis (VGM)</span></p>
          <p><span class="infoname">Developer:</span> <span class="infodata"><a href="/music/developer/virgin">Virgin</a></span></p>
          <p><span class="infoname">Publisher:</span> <span class="infodata"><a href="/music/publisher/sega">Sega</a></span></p>
          <p><span class="infoname">Ripped by:</span> <span class="infodata">LucasVB</span></p>
        </div>
        <div id="mass_download">
          <a href="https://fi.zophar.net/soundfiles/sega-mega-drive-genesis/aladdin/plfxdqut/Aladdin%20%28MP3%29.zophar.zip"><p>Download all files as MP3 (115 MB)</p></a>
          <a href="https://fi.zophar.net/soundfiles/sega-mega-drive-genesis/aladdin/Aladdin%20%28EMU%29.zophar.zip"><p>Download original music files (469 KB)</p></a>
        </div>
        <table id="tracklist">
          <tr class="regularrow trackrow">
            <td class="number">1.</td>
            <td class="name">Storyline</td>
            <td class="length">1:08</td>
            <td class="download"><a href="https://fi.zophar.net/soundfiles/sega-mega-drive-genesis/aladdin/01%20-%20Storyline.mp3">Download</a></td>
          </tr>
          <tr class="regularrow trackrow">
            <td class="number">3.</td>
            <td class="name">Prince Ali</td>
            <td class="length">4:56</td>
            <td class="download"><a href="https://fi.zophar.net/soundfiles/sega-mega-drive-genesis/aladdin/03%20-%20Prince%20Ali.mp3">Download</a></td>
          </tr>
        </table>
        """

        let pageURL = URL(string: "https://www.zophar.net/music/sega-mega-drive-genesis/aladdin")!
        let game = ZopharHTMLParser.parseGamePage(
            html: html,
            systemSlug: "sega-mega-drive-genesis",
            gameSlug: "aladdin",
            pageURL: pageURL
        )

        #expect(game.title == "Aladdin")
        #expect(game.consoleName == "Sega Mega Drive / Genesis (VGM)")
        #expect(game.developer == "Virgin")
        #expect(game.publisher == "Sega")
        #expect(game.releaseDate == "Feb 20th, 1993")
        #expect(game.largeCoverURL?.absoluteString.contains("thumbs_large/genesis_aladdin_label.jpg") == true)
        #expect(game.originalArchiveURL?.absoluteString.contains("EMU") == true)
        #expect(game.tracks.count == 2)
        #expect(game.tracks[0].title == "Storyline")
        #expect(game.tracks[0].durationSeconds == 68)
        #expect(game.tracks[1].trackNumber == 3)
        #expect(game.tracks[1].durationSeconds == 296)

        // Verify Track conversion resolves to directHTTPStream adapter
        let track = game.makeDirectTrack(for: game.tracks[0])
        #expect(track.thumbnailUrl == game.largeCoverURL?.absoluteString)
        let resolved = PlaybackDomain.resolveTrackAudioSource(track)
        #expect(resolved == .resolved(source: game.tracks[0].streamURL.absoluteString, adapter: .directHTTPStream))
    }
}

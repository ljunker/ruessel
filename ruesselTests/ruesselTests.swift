import Foundation
import Testing
import SwiftData
@testable import ruessel

@Suite("Feed-Parser")
struct FeedParserTests {
    @Test func parsesRSS2() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <channel>
            <title>Beispiel &amp; Co</title>
            <link>https://example.com</link>
            <description>Nachrichten</description>
            <image><title>Logo</title><url>https://example.com/logo.png</url></image>
            <item>
              <title>Erster Artikel</title>
              <link>https://example.com/1</link>
              <guid>abc-1</guid>
              <description><![CDATA[<p>Kurz <b>fett</b></p>]]></description>
              <content:encoded><![CDATA[<p>Voller Inhalt <img src="https://example.com/a.jpg"></p>]]></content:encoded>
              <dc:creator>Erika</dc:creator>
              <pubDate>Sat, 12 Dec 2026 10:00:00 GMT</pubDate>
            </item>
            <item>
              <title>Zweiter</title>
              <link>https://example.com/2</link>
              <pubDate>Fri, 11 Dec 2026 08:30:00 +0100</pubDate>
            </item>
          </channel>
        </rss>
        """
        let feed = try FeedParser.parse(Data(xml.utf8))
        #expect(feed.title == "Beispiel & Co")
        #expect(feed.siteURL == "https://example.com")
        #expect(feed.items.count == 2)
        let first = try #require(feed.items.first)
        #expect(first.title == "Erster Artikel")
        #expect(first.id == "abc-1")
        #expect(first.author == "Erika")
        #expect(first.contentHTML?.contains("Voller Inhalt") == true)
        #expect(first.imageURL == "https://example.com/a.jpg")
        #expect(first.published != nil)
        #expect(feed.items[1].published != nil)
    }

    @Test func parsesAtom() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Atom Blog</title>
          <link href="https://blog.example.com/" rel="alternate"/>
          <link href="https://blog.example.com/atom.xml" rel="self"/>
          <updated>2026-12-12T10:00:00Z</updated>
          <entry>
            <title type="html">Hallo &lt;Welt&gt;</title>
            <link href="https://blog.example.com/hallo" rel="alternate"/>
            <id>urn:uuid:1</id>
            <published>2026-12-10T09:15:30.123Z</published>
            <updated>2026-12-12T10:00:00Z</updated>
            <author><name>Max</name></author>
            <summary>Zusammenfassung</summary>
            <content type="html">&lt;p&gt;Inhalt&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let feed = try FeedParser.parse(Data(xml.utf8))
        #expect(feed.title == "Atom Blog")
        #expect(feed.siteURL == "https://blog.example.com/")
        let entry = try #require(feed.items.first)
        #expect(entry.link == "https://blog.example.com/hallo")
        #expect(entry.id == "urn:uuid:1")
        #expect(entry.author == "Max")
        #expect(entry.contentHTML == "<p>Inhalt</p>")
        // `published` wins over `updated`.
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-12-10T09:15:30Z"))
        #expect(abs(try #require(entry.published).timeIntervalSince(expected)) < 1)
    }

    @Test func parsesRDF() throws {
        let xml = """
        <?xml version="1.0"?>
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
          <channel rdf:about="https://rdf.example.com/">
            <title>RDF Feed</title>
            <link>https://rdf.example.com/</link>
          </channel>
          <item rdf:about="https://rdf.example.com/a">
            <title>RDF Artikel</title>
            <link>https://rdf.example.com/a</link>
            <dc:date>2026-12-01T12:00:00+01:00</dc:date>
          </item>
        </rdf:RDF>
        """
        let feed = try FeedParser.parse(Data(xml.utf8))
        #expect(feed.title == "RDF Feed")
        #expect(feed.items.count == 1)
        #expect(feed.items.first?.published != nil)
    }

    @Test func parsesJSONFeed() throws {
        let json = """
        {
          "version": "https://jsonfeed.org/version/1.1",
          "title": "JSON Blog",
          "home_page_url": "https://json.example.com/",
          "items": [
            { "id": "1", "url": "https://json.example.com/1", "title": "Eins",
              "content_html": "<p>Hi</p>", "date_published": "2026-12-05T08:00:00Z",
              "authors": [{ "name": "Ana" }] },
            { "id": "2", "content_text": "Nur Text ohne Titel" }
          ]
        }
        """
        let feed = try FeedParser.parse(Data(json.utf8))
        #expect(feed.title == "JSON Blog")
        #expect(feed.items.count == 2)
        #expect(feed.items[0].author == "Ana")
        #expect(feed.items[0].published != nil)
        #expect(feed.items[1].title == "Nur Text ohne Titel")
    }

    @Test func rejectsHTML() {
        let html = "<!DOCTYPE html><html><head><title>x</title></head><body></body></html>"
        #expect(throws: FeedParserError.self) {
            try FeedParser.parse(Data(html.utf8))
        }
    }

    @Test func articleKeyIsStable() {
        let item = ParsedItem(id: "abc", title: "T")
        #expect(item.key(feedURL: "https://a") == item.key(feedURL: "https://a"))
        #expect(item.key(feedURL: "https://a") != item.key(feedURL: "https://b"))
    }

    @Test(arguments: [
        "Sat, 12 Dec 2026 10:00:00 GMT",
        "Sat, 12 Dec 2026 10:00:00 +0000",
        "12 Dec 2026 10:00:00 GMT",
        "2026-12-12T10:00:00Z",
        "2026-12-12T11:00:00+01:00",
    ])
    func parsesDates(_ string: String) throws {
        let date = try #require(DateParser.parse(string))
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-12-12T10:00:00Z"))
        #expect(date == expected)
    }
}

@Suite("Feed-Suche")
struct FeedDiscoveryTests {
    @Test func normalizesInput() {
        #expect(FeedFetcher.normalize("heise.de")?.absoluteString == "https://heise.de")
        #expect(FeedFetcher.normalize("feed://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(FeedFetcher.normalize("ftp://example.com") == nil)
        #expect(FeedFetcher.normalize("   ") == nil)
    }

    @Test(arguments: [
        "https://www.reddit.com/r/OnePiece/top/?t=week",
        "https://old.reddit.com/r/swift/.rss",
        "https://redd.it/abc123",
    ])
    func recognizesReddit(_ string: String) throws {
        let url = try #require(URL(string: string))
        #expect(DiscontinuedFeedService.check(url) != nil)
    }

    @Test func doesNotFlagOtherSites() throws {
        let url = try #require(URL(string: "https://notreddit.com/feed"))
        #expect(DiscontinuedFeedService.check(url) == nil)
    }

    @Test func findsAdvertisedFeeds() throws {
        let html = """
        <html><head>
        <link rel="stylesheet" href="/style.css">
        <link rel="alternate" type="application/rss+xml" title="RSS" href="/feed.xml">
        <LINK REL="alternate" TYPE="application/atom+xml" HREF="https://other.example.com/atom">
        </head></html>
        """
        let base = try #require(URL(string: "https://example.com/blog/"))
        let links = FeedFetcher.feedLinks(inHTML: html, baseURL: base).map(\.absoluteString)
        #expect(links == ["https://example.com/feed.xml", "https://other.example.com/atom"])
    }
}

@Suite("OPML")
struct OPMLTests {
    @Test func roundTrip() throws {
        let entries = [
            OPMLEntry(title: "Ohne Ordner", feedURL: "https://a.example.com/feed", siteURL: "https://a.example.com", folder: nil),
            OPMLEntry(title: "Tech & Co", feedURL: "https://b.example.com/rss?x=1&y=2", siteURL: nil, folder: "Tech"),
            OPMLEntry(title: "News", feedURL: "https://c.example.com/atom", siteURL: nil, folder: "Nachrichten"),
        ]
        let parsed = try OPML.parse(OPML.export(entries))
        #expect(Set(parsed.map(\.feedURL)) == Set(entries.map(\.feedURL)))
        #expect(parsed.first { $0.title == "Tech & Co" }?.folder == "Tech")
        #expect(parsed.first { $0.title == "Ohne Ordner" }?.folder == nil)
    }

    @Test func parsesNestedOutlines() throws {
        let xml = """
        <opml version="1.0"><body>
          <outline text="Blogs">
            <outline text="Swift" type="rss" xmlUrl="https://swift.org/atom.xml"/>
          </outline>
          <outline text="Solo" type="rss" xmlUrl="https://solo.example.com/rss"/>
        </body></opml>
        """
        let entries = try OPML.parse(Data(xml.utf8))
        #expect(entries.count == 2)
        #expect(entries[0].folder == "Blogs")
        #expect(entries[1].folder == nil)
    }
}

@Suite("Podcasts")
struct PodcastTests {
    /// Trimmed excerpt of https://ct-uplink.podigee.io/feed/mp3 (duration in seconds, channel cover).
    static let ctUplink = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
      <channel>
        <title>c’t uplink - der Podcast aus Nerdistan</title>
        <atom:link href="https://ct-uplink.podigee.io/feed/mp3" rel="self"/>
        <link>https://www.heise.de/thema/ct-uplink</link>
        <itunes:image href="https://images.podigee-cdn.net/cover.jpg"/>
        <itunes:owner><itunes:name>c’t Magazin</itunes:name><itunes:email>podcasts@heise.de</itunes:email></itunes:owner>
        <podcast:guid>206be2cd-219c-5363-bf2a-0414dce3071b</podcast:guid>
        <item>
          <title>Der optimale Selbstbau-PC – trotz Speicherkrise | c’t uplink</title>
          <itunes:title>Der optimale Selbstbau-PC – trotz Speicherkrise | c’t uplink</itunes:title>
          <pubDate>Sat, 19 Dec 2026 05:30:00 +0000</pubDate>
          <link>https://ct-uplink.podigee.io/684-der-optimale-selbstbau-pc</link>
          <guid isPermaLink="false">feaf326331cdb2b694d2e211d0887f95</guid>
          <description>Wer einen Selbstbau-PC hat, kommt besser durch die Hardwarekrise.</description>
          <itunes:author>c’t Magazin</itunes:author>
          <enclosure url="https://audio.podigee-cdn.net/2682642-m-abc.mp3?source=feed" type="audio/mpeg" length="29729606"/>
          <itunes:duration>2107</itunes:duration>
          <podcast:transcript url="https://main.podigee-cdn.net/t.vtt" type="text/vtt"/>
        </item>
      </channel>
    </rss>
    """

    /// Trimmed excerpt of https://eigenpod.de/feed/mp3/ (hh:mm:ss, episode cover, chapters).
    static let eigenraum = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:psc="http://podlove.org/simple-chapters" xmlns:content="http://purl.org/rss/1.0/modules/content/">
      <channel>
        <title>Eigenraum</title>
        <link>https://eigenpod.de</link>
        <podcast:person img="https://eigenpod.de/tom.jpg">Thomas Kahle</podcast:person>
        <itunes:image href="https://eigenpod.de/cover.png"/>
        <item>
          <title>EIG066 Natürliche Intelligenz (mit Johannes)</title>
          <link>https://eigenpod.de/eig066-natuerliche-intelligenz-mit-johannes/</link>
          <pubDate>Fri, 30 Oct 2026 19:47:41 +0000</pubDate>
          <guid isPermaLink="false">1c2e13be-6a6d-443a-bd3b-b40576194529</guid>
          <atom:link rel="http://podlove.org/deep-link" href="https://eigenpod.de/eig066/#" />
          <description><![CDATA[Heute spreche ich mit Johannes Lederer.]]></description>
          <enclosure url="https://eigenpod.de/podlove/file/247/s/feed/c/mp3/EIG066.mp3" length="113408249" type="audio/mpeg"/>
          <itunes:duration>01:54:12</itunes:duration>
          <itunes:image href="https://eigenpod.de/cover-gast.png"/>
          <psc:chapters version="1.2">
            <psc:chapter start="00:00:00.000" title="Intro"/>
          </psc:chapters>
          <podcast:person img="https://eigenpod.de/tom.jpg">Thomas Kahle</podcast:person>
          <content:encoded><![CDATA[<p>Heute spreche ich mit Johannes.</p><ul><li>Lean</li></ul>]]></content:encoded>
        </item>
      </channel>
    </rss>
    """

    @Test func parsesCtUplink() throws {
        let feed = try FeedParser.parse(Data(Self.ctUplink.utf8))
        #expect(feed.isPodcast)
        #expect(feed.imageURL == "https://images.podigee-cdn.net/cover.jpg")
        let episode = try #require(feed.items.first)
        #expect(episode.title == "Der optimale Selbstbau-PC – trotz Speicherkrise | c’t uplink")
        #expect(episode.audioURL == "https://audio.podigee-cdn.net/2682642-m-abc.mp3?source=feed")
        #expect(episode.audioType == "audio/mpeg")
        #expect(episode.duration == 2107)
        #expect(episode.imageURL == nil)
    }

    @Test func parsesEigenraum() throws {
        let feed = try FeedParser.parse(Data(Self.eigenraum.utf8))
        #expect(feed.isPodcast)
        #expect(feed.title == "Eigenraum")
        #expect(feed.siteURL == "https://eigenpod.de")
        #expect(feed.imageURL == "https://eigenpod.de/cover.png")
        let episode = try #require(feed.items.first)
        #expect(episode.title == "EIG066 Natürliche Intelligenz (mit Johannes)")
        #expect(episode.link == "https://eigenpod.de/eig066-natuerliche-intelligenz-mit-johannes/")
        #expect(episode.audioURL == "https://eigenpod.de/podlove/file/247/s/feed/c/mp3/EIG066.mp3")
        #expect(episode.duration == 6852.0)
        #expect(episode.imageURL == "https://eigenpod.de/cover-gast.png")
        #expect(episode.author == nil)
    }

    @Test func regularFeedIsNoPodcast() throws {
        let xml = """
        <rss version="2.0"><channel><title>Blog</title>
          <item><title>A</title><enclosure url="https://example.com/a.jpg" type="image/jpeg"/></item>
          <item><title>B</title></item>
        </channel></rss>
        """
        let feed = try FeedParser.parse(Data(xml.utf8))
        #expect(!feed.isPodcast)
        #expect(feed.items.first?.audioURL == nil)
        #expect(feed.items.first?.imageURL == "https://example.com/a.jpg")
    }

    @Test(arguments: [
        ("2107", 2107.0), ("45:10", 2710.0), ("01:54:12", 6852.0), ("3600.5", 3600.5),
    ])
    func parsesDurations(input: String, expected: Double) {
        #expect(DurationParser.parse(input) == expected)
    }

    @Test func rejectsInvalidDurations() {
        #expect(DurationParser.parse("") == nil)
        #expect(DurationParser.parse("abc") == nil)
        #expect(DurationParser.parse("1:2:3:4") == nil)
    }

    @Test func showNotesKeepParagraphs() {
        #expect(ShowNotes.text(from: "<p>Eins &amp; zwei</p><ul><li>Lean</li><li>KI</li></ul>")
                == "Eins & zwei\n\n• Lean\n\n• KI")
    }

    @MainActor @Test func positionIsStoredAndSynced() throws {
        let container = try ModelContainer.ruessel(inMemory: true)
        let context = container.mainContext
        let episode = Episode(key: "k1", feedURL: "https://eigenpod.de/feed/mp3/", feedTitle: "Eigenraum",
                              title: "EIG066", link: nil, summary: nil, notesHTML: nil,
                              audioURL: "https://eigenpod.de/EIG066.mp3", audioType: "audio/mpeg",
                              duration: 6852, imageURL: nil, published: .now)
        context.insert(episode)

        context.updateState(of: episode, position: 754)
        try context.save()
        #expect(episode.position == 754)
        #expect(episode.isInProgress)
        let state = try #require(try context.fetch(FetchDescriptor<EpisodeState>()).first)
        #expect(state.episodeKey == "k1")
        #expect(state.position == 754)

        context.updateState(of: episode, played: true)
        #expect(episode.position == 0)
        #expect(state.isPlayed)
        #expect(try context.fetchCount(FetchDescriptor<EpisodeState>()) == 1)
    }

    @Test func fileNameKeepsExtension() throws {
        let mp3 = try #require(URL(string: "https://audio.podigee-cdn.net/2682642-m-abc.mp3?source=feed"))
        #expect(EpisodeFiles.fileName(key: "k", audioURL: mp3, mimeType: "audio/mpeg") == "k.mp3")
        let noExt = try #require(URL(string: "https://example.com/download/247"))
        #expect(EpisodeFiles.fileName(key: "k", audioURL: noExt, mimeType: "audio/x-m4a") == "k.m4a")
    }
}

import Foundation
import Testing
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

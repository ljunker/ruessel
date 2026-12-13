import Foundation
import CryptoKit

// MARK: - Parsed value types

/// A feed as parsed from the network, independent of persistence.
nonisolated struct ParsedFeed: Sendable, Equatable {
    var title: String
    var siteURL: String?
    var description: String?
    var items: [ParsedItem]
}

nonisolated struct ParsedItem: Sendable, Equatable {
    var id: String?
    var title: String
    var link: String?
    var author: String?
    var summary: String?
    var contentHTML: String?
    var imageURL: String?
    var published: Date?

    /// A stable key identifying this item across refreshes and devices.
    func key(feedURL: String) -> String {
        let identity = id ?? link ?? "\(title)|\(published?.timeIntervalSince1970 ?? 0)"
        let digest = SHA256.hash(data: Data("\(feedURL)|\(identity)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated enum FeedParserError: LocalizedError, Equatable {
    case unsupportedFormat
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "Das ist kein bekanntes Feed-Format (RSS, Atom oder JSON Feed)."
        case .malformed(let reason): "Der Feed konnte nicht gelesen werden: \(reason)"
        }
    }
}

// MARK: - Parser entry point

/// Parses RSS 2.0, RSS 1.0 (RDF), Atom and JSON Feed documents.
nonisolated enum FeedParser {
    static func parse(_ data: Data) throws -> ParsedFeed {
        if looksLikeJSON(data) {
            return try JSONFeedParser.parse(data)
        }
        return try XMLFeedParser.parse(data)
    }

    private static func looksLikeJSON(_ data: Data) -> Bool {
        for byte in data.prefix(64) {
            switch byte {
            case 0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF: continue // whitespace / BOM
            case UInt8(ascii: "{"): return true
            default: return false
            }
        }
        return false
    }
}

// MARK: - JSON Feed

private nonisolated enum JSONFeedParser {
    struct Document: Decodable {
        var title: String?
        var home_page_url: String?
        var description: String?
        var items: [Item]?
    }

    struct Item: Decodable {
        var id: String?
        var url: String?
        var title: String?
        var content_html: String?
        var content_text: String?
        var summary: String?
        var image: String?
        var date_published: String?
        var authors: [Author]?
        var author: Author?
    }

    struct Author: Decodable {
        var name: String?
    }

    static func parse(_ data: Data) throws -> ParsedFeed {
        let doc: Document
        do {
            doc = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw FeedParserError.unsupportedFormat
        }
        let items = (doc.items ?? []).map { item in
            ParsedItem(
                id: item.id,
                title: item.title ?? (item.summary ?? item.content_text).map { String($0.prefix(80)) } ?? "Ohne Titel",
                link: item.url,
                author: item.authors?.first?.name ?? item.author?.name,
                summary: item.summary ?? item.content_text.map { String($0.prefix(300)) },
                contentHTML: item.content_html ?? item.content_text.map(HTMLText.escape),
                imageURL: item.image,
                published: item.date_published.flatMap(DateParser.parse)
            )
        }
        return ParsedFeed(title: doc.title ?? "", siteURL: doc.home_page_url,
                          description: doc.description, items: items)
    }
}

// MARK: - XML (RSS / RDF / Atom)

private nonisolated final class XMLFeedParser: NSObject, XMLParserDelegate {
    private enum Kind { case unknown, rss, atom }

    private var kind: Kind = .unknown
    private var feed = ParsedFeed(title: "", items: [])
    private var current: ParsedItem?
    private var text = ""
    private var stack: [String] = []

    static func parse(_ data: Data) throws -> ParsedFeed {
        let delegate = XMLFeedParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        let ok = parser.parse()
        if delegate.kind == .unknown {
            throw FeedParserError.unsupportedFormat
        }
        // Accept partially parsed feeds as long as something useful was found.
        if !ok && delegate.feed.items.isEmpty {
            throw FeedParserError.malformed(parser.parserError?.localizedDescription ?? "Unbekannter Fehler")
        }
        return delegate.feed
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = elementName.lowercased()
        stack.append(name)
        text = ""

        switch name {
        case "rss", "rdf:rdf": kind = .rss
        case "feed" where stack.count == 1: kind = .atom
        case "item", "entry": current = ParsedItem(title: "")
        case "link" where kind == .atom:
            // Atom links carry the URL in attributes.
            let rel = attributes["rel"] ?? "alternate"
            guard rel == "alternate", let href = attributes["href"], !href.isEmpty else { break }
            if current != nil {
                if current?.link == nil { current?.link = href }
            } else if feed.siteURL == nil {
                feed.siteURL = href
            }
        case "enclosure", "media:content", "media:thumbnail":
            if let url = attributes["url"], current?.imageURL == nil {
                let type = attributes["type"] ?? attributes["medium"] ?? "image"
                if type.hasPrefix("image") || name == "media:thumbnail" {
                    current?.imageURL = url
                }
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let name = elementName.lowercased()
        let value = HTMLText.unwrapCDATA(text.trimmingCharacters(in: .whitespacesAndNewlines))
        defer {
            stack.removeLast()
            text = ""
        }

        if name == "item" || name == "entry" {
            if var item = current {
                if item.title.isEmpty {
                    item.title = item.summary.map { String(HTMLText.plain($0).prefix(80)) } ?? "Ohne Titel"
                }
                if item.imageURL == nil, let html = item.contentHTML ?? item.summary {
                    item.imageURL = HTMLText.firstImage(in: html)
                }
                feed.items.append(item)
            }
            current = nil
            return
        }

        guard !value.isEmpty else { return }

        if current != nil {
            switch name {
            case "title": current?.title = HTMLText.plain(value)
            case "link": if current?.link == nil { current?.link = value }
            case "guid", "id": current?.id = value
            case "description", "summary":
                current?.summary = value
            case "content:encoded", "content":
                current?.contentHTML = value
            case "author", "dc:creator", "name":
                if current?.author == nil { current?.author = value }
            case "pubdate", "published", "dc:date", "updated":
                if current?.published == nil || name != "updated" {
                    current?.published = DateParser.parse(value) ?? current?.published
                }
            default: break
            }
        } else {
            // Channel-level elements (direct children of channel/feed).
            let parent = stack.dropLast().last ?? ""
            guard parent == "channel" || parent == "feed" else { return }
            switch name {
            case "title": feed.title = HTMLText.plain(value)
            case "link": if feed.siteURL == nil { feed.siteURL = value }
            case "description", "subtitle": feed.description = value
            default: break
            }
        }
    }
}

// MARK: - Helpers

nonisolated enum DateParser {
    private static let rfc822Formats = [
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, d MMM yyyy HH:mm:ss zzz",
        "EEE, d MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm zzz",
        "dd MMM yyyy HH:mm:ss zzz",
        "d MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy",
        "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd",
    ]

    static func parse(_ string: String) -> Date? {
        let value = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = iso8601(value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        for format in rfc822Formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    private static func iso8601(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

nonisolated enum HTMLText {
    /// Strips tags and decodes the most common entities.
    static func plain(_ html: String) -> String {
        var result = html.replacing(/<[^>]+>/, with: " ")
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'",
                        "&apos;": "'", "&nbsp;": " ", "&#8217;": "’", "&#8220;": "“", "&#8221;": "”",
                        "&#8211;": "–", "&#8212;": "—", "&hellip;": "…", "&#8230;": "…"]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Some feeds (e.g. tagesschau.de) entity-escape their CDATA section, so the
    /// markers end up as literal text. Strip them.
    static func unwrapCDATA(_ text: String) -> String {
        guard text.hasPrefix("<![CDATA[") else { return text }
        var inner = text.dropFirst("<![CDATA[".count)
        if inner.hasSuffix("]]>") { inner = inner.dropLast("]]>".count) }
        return inner.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Length of the visible text of an HTML fragment.
    static func textLength(_ html: String) -> Int {
        plain(html).count
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    static func firstImage(in html: String) -> String? {
        guard let match = html.firstMatch(of: /<img[^>]+src\s*=\s*["']([^"']+)["']/) else { return nil }
        return String(match.1)
    }
}

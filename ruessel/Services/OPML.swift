import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// OPML subscription lists, resolved from the file extension (falls back to XML).
    nonisolated static let opml = UTType(filenameExtension: "opml", conformingTo: .xml) ?? .xml
}

/// A flat description of a subscription inside an OPML document.
nonisolated struct OPMLEntry: Sendable, Equatable {
    var title: String
    var feedURL: String
    var siteURL: String?
    var folder: String?
}

nonisolated enum OPML {
    // MARK: Parsing

    static func parse(_ data: Data) throws -> [OPMLEntry] {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() || !delegate.entries.isEmpty else {
            throw FeedParserError.malformed(parser.parserError?.localizedDescription ?? "Ungültige OPML-Datei")
        }
        return delegate.entries
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var entries: [OPMLEntry] = []
        /// Stack of outline titles; `nil` for outlines that are feeds themselves.
        private var folders: [String?] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String] = [:]) {
            guard elementName.lowercased() == "outline" else { return }
            let title = attributes["title"] ?? attributes["text"] ?? ""
            if let xmlURL = attributes["xmlUrl"] ?? attributes["xmlurl"] {
                entries.append(OPMLEntry(title: title, feedURL: xmlURL, siteURL: attributes["htmlUrl"],
                                         folder: folders.compactMap { $0 }.last))
                folders.append(nil)
            } else {
                folders.append(title.isEmpty ? nil : title)
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            if elementName.lowercased() == "outline", !folders.isEmpty { folders.removeLast() }
        }
    }

    // MARK: Writing

    static func export(_ entries: [OPMLEntry], title: String = "Rüssel Abonnements") -> Data {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(escape(title))</title>
            <dateCreated>\(Date.now.formatted(.iso8601))</dateCreated>
          </head>
          <body>

        """
        func line(_ entry: OPMLEntry, indent: String) -> String {
            var attributes = "type=\"rss\" text=\"\(escape(entry.title))\" title=\"\(escape(entry.title))\" xmlUrl=\"\(escape(entry.feedURL))\""
            if let site = entry.siteURL { attributes += " htmlUrl=\"\(escape(site))\"" }
            return "\(indent)<outline \(attributes)/>\n"
        }
        let grouped = Dictionary(grouping: entries, by: \.folder)
        for entry in grouped[nil] ?? [] {
            xml += line(entry, indent: "    ")
        }
        for folder in grouped.keys.compactMap({ $0 }).sorted() {
            xml += "    <outline text=\"\(escape(folder))\" title=\"\(escape(folder))\">\n"
            for entry in grouped[folder] ?? [] {
                xml += line(entry, indent: "      ")
            }
            xml += "    </outline>\n"
        }
        xml += "  </body>\n</opml>\n"
        return Data(xml.utf8)
    }

    private static func escape(_ string: String) -> String {
        string.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Wraps OPML data for `fileExporter`.
struct OPMLDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.opml, .xml]
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

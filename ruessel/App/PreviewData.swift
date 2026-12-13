#if DEBUG
import Foundation
import SwiftData
import SwiftUI

/// Sample data for SwiftUI previews.
enum PreviewData {
    static func container() -> ModelContainer {
        // swiftlint:disable:next force_try
        let container = try! ModelContainer.ruessel(inMemory: true)
        let context = container.mainContext
        let tech = Folder(name: "Tech")
        context.insert(tech)
        let feeds = [
            Feed(url: "https://www.swift.org/atom.xml", title: "Swift.org", siteURL: "https://www.swift.org", folder: tech),
            Feed(url: "https://daringfireball.net/feeds/main", title: "Daring Fireball", siteURL: "https://daringfireball.net", folder: tech),
            Feed(url: "https://www.tagesschau.de/index~atom.xml", title: "tagesschau.de", siteURL: "https://www.tagesschau.de"),
        ]
        feeds.forEach(context.insert)
        let samples: [(Int, String, String)] = [
            (0, "What's new in Swift: November 2026 Edition", "Neuigkeiten aus der Swift-Community, neue Proposals und Releases."),
            (1, "Ein Blick auf die neuen Macs", "Erste Eindrücke von der neuen Hardware und was sie für Entwickler bedeutet."),
            (2, "Wetter: Am Wochenende wird es frostig", "Der Deutsche Wetterdienst erwartet Nachtfrost in weiten Teilen des Landes."),
            (2, "Bundestag berät über Haushalt", "Die Abgeordneten debattieren in dieser Woche den Etat für das kommende Jahr."),
        ]
        for (index, sample) in samples.enumerated() {
            let feed = feeds[sample.0]
            let article = Article(
                key: "preview-\(index)", feedURL: feed.url, feedTitle: feed.title, title: sample.1,
                link: "https://example.com/\(index)", author: index == 0 ? "Swift Team" : nil,
                summary: sample.2,
                contentHTML: "<p>\(sample.2)</p><p>Lorem ipsum dolor sit amet, consectetur adipiscing elit. Integer posuere erat a ante.</p><blockquote>Ein Zitat zur Auflockerung.</blockquote>",
                imageURL: nil, published: .now.addingTimeInterval(TimeInterval(-3600 * (index * 5 + 1)))
            )
            article.isRead = index == 3
            article.isStarred = index == 1
            context.insert(article)
        }
        return container
    }
}

#Preview("Hauptfenster") {
    @Previewable @AppStorage("didOnboard") var didOnboard = true
    let container = PreviewData.container()
    ContentView()
        .environment(AppModel(container: container))
        .modelContainer(container)
        .frame(width: 1100, height: 650)
}

#Preview("Leseansicht (live)") {
    let container = PreviewData.container()
    let article = Article(
        key: "preview-live", feedURL: "https://www.heise.de/rss/heise-atom.xml", feedTitle: "heise online News",
        title: "heise-Angebot: iX-Workshop: Linux-Server härten mit Verschlüsselung und Zugriffskontrolle",
        link: "https://www.heise.de/news/iX-Workshop-Linux-Server-haerten-mit-Verschluesselung-und-Zugriffskontrolle-11546865.html",
        author: "Ilona Krause",
        summary: "Linux-Server und Netzwerkdienste effektiv und umfassend vor Angriffen schützen – von physischer Sicherheit über Verschlüsselung und 2FA bis hin zu SELinux.",
        contentHTML: "<p>Linux-Server und Netzwerkdienste effektiv und umfassend vor Angriffen schützen.</p>",
        imageURL: "https://www.heise.de/scale/geometry/450/q80//imgs/18/5/2/1/2/5/9/4/Linux-Server_Ticker-16x9-157f2b0b93787dc4.jpeg",
        published: .now
    )
    container.mainContext.insert(article)
    return NavigationStack {
        ReaderView(article: article)
    }
    .environment(AppModel(container: container))
    .modelContainer(container)
}

#Preview("Onboarding") {
    let container = PreviewData.container()
    OnboardingView {}
        .environment(AppModel(container: container))
}
#endif

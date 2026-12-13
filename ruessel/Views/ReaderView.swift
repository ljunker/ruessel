import SwiftUI
import SwiftData
import WebKit

/// Shows a single article in a clean, readable layout.
struct ReaderView: View {
    let article: Article
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme

    @State private var page: WebPage?
    @State private var isLoadingFullText = false

    var body: some View {
        Group {
            if let page {
                WebView(page)
            } else {
                Color.clear
            }
        }
        .overlay(alignment: .top) {
            if isLoadingFullText {
                HStack(spacing: 8) {
                    ElephantView(mood: .loading)
                        .frame(width: 28, height: 28)
                    Text("Rüssel holt den ganzen Artikel …")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: .capsule)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.default, value: isLoadingFullText)
        .navigationTitle(article.feedTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    context.updateState(of: article, starred: !article.isStarred)
                } label: {
                    Label(article.isStarred ? "Nicht mehr merken" : "Merken",
                          systemImage: article.isStarred ? "star.fill" : "star")
                }
                .help(article.isStarred ? "Nicht mehr merken" : "Merken")

                Button {
                    context.updateState(of: article, read: !article.isRead)
                } label: {
                    Label(article.isRead ? "Als ungelesen markieren" : "Als gelesen markieren",
                          systemImage: article.isRead ? "circle" : "circle.fill")
                }
                .help(article.isRead ? "Als ungelesen markieren" : "Als gelesen markieren")

                if let url = articleURL {
                    ShareLink(item: url)
                    Button {
                        openURL(url)
                    } label: {
                        Label("Im Browser öffnen", systemImage: "safari")
                    }
                    .help("Im Browser öffnen")
                }
            }
        }
        .task(id: article.key) {
            if !article.isRead {
                context.updateState(of: article, read: true)
            }
            load()
            await loadFullTextIfNeeded()
        }
        .onChange(of: colorScheme) { load() }
    }

    private var articleURL: URL? {
        article.link.flatMap(URL.init(string:))
    }

    private func load() {
        let page = self.page ?? makePage()
        self.page = page
        page.load(html: ReaderHTML.render(article), baseURL: articleURL ?? URL(string: "about:blank")!)
    }

    /// Teaser-only feeds: fetch the original page and show the full article text.
    private func loadFullTextIfNeeded() async {
        let isCurrent = article.fullContentHTML != nil && article.fullContentVersion >= ArticleExtractor.version
        guard !isCurrent, let url = articleURL else { return }
        let feedLength = HTMLText.textLength(article.contentHTML ?? article.summary ?? "")
        guard feedLength < ArticleExtractor.fullTextThreshold else { return }

        isLoadingFullText = true
        defer { isLoadingFullText = false }
        let key = article.key
        guard let html = await ArticleExtractor.extract(from: url),
              !Task.isCancelled, article.key == key,
              // Only replace the feed text if we really found more.
              HTMLText.textLength(html) > max(feedLength * 3 / 2, feedLength + 200) else { return }
        article.fullContentHTML = html
        article.fullContentVersion = ArticleExtractor.version
        try? context.save()
        load()
    }

    private func makePage() -> WebPage {
        var configuration = WebPage.Configuration()
        // Feed content is untrusted: no scripts.
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        let open = openURL
        return WebPage(configuration: configuration, navigationDecider: ExternalLinkDecider { url in
            open(url)
        })
    }
}

/// Opens tapped links in the default browser instead of navigating inside the reader.
private struct ExternalLinkDecider: WebPage.NavigationDeciding {
    let open: (URL) -> Void

    func decidePolicy(for action: WebPage.NavigationAction,
                      preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
        if action.navigationType == .linkActivated, let url = action.request.url {
            open(url)
            return .cancel
        }
        return .allow
    }
}

/// Builds the reader HTML document for an article.
enum ReaderHTML {
    static func render(_ article: Article) -> String {
        var body: String
        if let full = article.fullContentHTML, !full.isEmpty {
            body = full
            // The lead paragraph usually lives in the page header, which extraction removes.
            // The feed summary is that lead – put it back if the body doesn't contain it.
            if let summary = article.summary, summary.count > 40,
               !HTMLText.plain(full).contains(String(summary.prefix(60))) {
                body = "<p class=\"lead\">\(HTMLText.escape(summary))</p>" + body
            }
            // Same for the lead image.
            if let image = article.imageURL, !full.contains("<img") {
                body = "<p><img src=\"\(HTMLText.escape(image))\" alt=\"\"></p>" + body
            }
        } else {
            body = (article.contentHTML ?? article.summary.map(HTMLText.escape) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            body = HTMLText.unwrapCDATA(body)
        }
        let date = article.published.formatted(date: .long, time: .shortened)
        let minutes = max(1, Int((Double(HTMLText.plain(body).split(separator: " ").count) / 200).rounded()))
        let byline = [article.author, date, "\(minutes) Min. Lesezeit"].compactMap { $0 }.joined(separator: " · ")
        let host = article.link.flatMap { URL(string: $0)?.host() }?
            .replacingOccurrences(of: "www.", with: "")
        let footer = article.link.map { link in
            "<footer><a class=\"source\" href=\"\(HTMLText.escape(link))\">Originalartikel auf \(HTMLText.escape(host ?? "der Website")) öffnen →</a></footer>"
        } ?? ""
        let titleHTML: String
        if let link = article.link {
            titleHTML = "<a href=\"\(HTMLText.escape(link))\">\(HTMLText.escape(article.title))</a>"
        } else {
            titleHTML = HTMLText.escape(article.title)
        }
        return """
        <!DOCTYPE html>
        <html lang="de">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="script-src 'none'">
        <style>\(css)</style>
        </head>
        <body>
        <article>
          <header>
            <p class="feed">\(HTMLText.escape(article.feedTitle))</p>
            <h1>\(titleHTML)</h1>
            <p class="byline">\(HTMLText.escape(byline))</p>
          </header>
          <div class="content">\(body)</div>
          \(footer)
        </article>
        </body>
        </html>
        """
    }

    private static let css = """
    :root {
      color-scheme: light dark;
      --text: #1d1d1f; --muted: #6e6e73; --accent: #2f6fdf; --rule: rgba(0,0,0,0.08);
      --code-bg: rgba(127,127,127,0.12);
    }
    @media (prefers-color-scheme: dark) {
      :root { --text: #e8e8ed; --muted: #98989d; --accent: #6aa1ff; --rule: rgba(255,255,255,0.12); }
    }
    html { font: -apple-system-body; -webkit-text-size-adjust: 100%; }
    body {
      margin: 0; padding: 32px 24px 64px; color: var(--text);
      font-family: -apple-system, system-ui, sans-serif; font-size: 1.1rem; line-height: 1.7;
      -webkit-font-smoothing: antialiased; text-rendering: optimizeLegibility;
    }
    article { max-width: 38em; margin: 0 auto; }

    header { margin-bottom: 28px; padding-bottom: 20px; border-bottom: 1px solid var(--rule); }
    .feed { color: var(--accent); font-weight: 700; font-size: 0.78rem; text-transform: uppercase;
            letter-spacing: 0.08em; margin: 0 0 10px; }
    h1 { font-size: 2rem; line-height: 1.18; letter-spacing: -0.02em; font-weight: 750; margin: 0 0 12px; }
    h1 a { color: inherit; text-decoration: none; }
    .byline { color: var(--muted); font-size: 0.88rem; margin: 0; }

    .content > p.lead, .content > p:first-of-type:not(:has(img)) { font-size: 1.18rem; line-height: 1.6; font-weight: 500; }
    p { margin: 0 0 1.15em; }
    h2, h3, h4 { line-height: 1.3; letter-spacing: -0.01em; margin: 1.8em 0 0.6em; }
    h2 { font-size: 1.35rem; } h3 { font-size: 1.18rem; } h4 { font-size: 1.05rem; }
    a { color: var(--accent); text-decoration: underline; text-decoration-thickness: 1px;
        text-underline-offset: 2px; text-decoration-color: color-mix(in srgb, var(--accent) 40%, transparent); }
    strong, b { font-weight: 650; }
    ul, ol { padding-left: 1.3em; margin: 0 0 1.15em; } li { margin: 0.3em 0; }

    img, video, iframe { display: block; max-width: 100%; height: auto; border-radius: 12px; margin: 0 auto; }
    p > img:only-child, figure { margin: 1.6em 0; }
    .content > p:first-child > img:only-child, .content > figure:first-child { margin-top: 0; }
    figure { margin-left: 0; margin-right: 0; }
    figcaption { color: var(--muted); font-size: 0.82rem; line-height: 1.45; margin-top: 8px; text-align: center; }

    blockquote { margin: 1.5em 0; padding: 2px 0 2px 1.1em; border-left: 3px solid var(--accent);
                 color: var(--muted); font-style: italic; }
    pre, code { font-family: ui-monospace, Menlo, monospace; font-size: 0.88em; }
    code { background: var(--code-bg); padding: 1px 5px; border-radius: 5px; }
    pre { overflow-x: auto; padding: 14px 16px; border-radius: 10px; background: var(--code-bg); line-height: 1.5; }
    pre code { background: none; padding: 0; }
    hr { border: none; border-top: 1px solid var(--rule); margin: 2em 0; }
    table { border-collapse: collapse; max-width: 100%; display: block; overflow-x: auto; font-size: 0.92rem; }
    th, td { border-bottom: 1px solid var(--rule); padding: 6px 10px; text-align: left; }

    @media (max-width: 520px) {
      body { padding: 20px 18px 56px; }
      h1 { font-size: 1.6rem; }
    }

    footer { margin-top: 40px; padding-top: 20px; border-top: 1px solid var(--rule); text-align: center; }
    a.source { display: inline-block; font-size: 0.92rem; font-weight: 600; text-decoration: none;
               padding: 10px 18px; border-radius: 999px; background: color-mix(in srgb, var(--accent) 12%, transparent); }
    """
}

/// Placeholder when nothing is selected.
struct NoArticleView: View {
    var body: some View {
        MascotMessageView(title: "Wähle einen Artikel",
                          message: "Rüssel hält ihn schon für dich bereit.")
    }
}

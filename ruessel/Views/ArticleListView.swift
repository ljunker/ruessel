import SwiftUI
import SwiftData

/// Wraps the filtered list and owns the "only unread" toggle.
struct ArticleListView: View {
    let selection: SidebarItem
    @Binding var selectedArticle: Article?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @AppStorage("onlyUnread") private var onlyUnread = false

    @Query private var folders: [Folder]
    @Query private var feeds: [Feed]

    var body: some View {
        FilteredArticleList(feedURLs: feedURLs, selection: selection, onlyUnread: onlyUnread,
                            selectedArticle: $selectedArticle)
            .navigationTitle(title)
            .toolbar {
                ToolbarItemGroup {
                    Toggle(isOn: $onlyUnread) {
                        Label("Nur ungelesene", systemImage: "line.3.horizontal.decrease")
                    }
                    .help("Nur ungelesene Artikel zeigen")

                    Button {
                        Task { await app.refresh() }
                    } label: {
                        Label("Aktualisieren", systemImage: "arrow.clockwise")
                    }
                    .disabled(app.isRefreshing)
                    .help("Alle Feeds aktualisieren")
                }
            }
            .refreshable { await app.refresh() }
    }

    /// Feed URLs the current selection is limited to (`nil` = no restriction).
    private var feedURLs: [String]? {
        switch selection {
        case .all, .unread, .starred: nil
        case .feed(let id): feeds.first { $0.persistentModelID == id }.map { [$0.url] } ?? []
        case .folder(let id): feeds.filter { $0.folder?.persistentModelID == id }.map(\.url)
        case .podcasts, .podcast: [] // Podcasts are shown by `EpisodeListView`.
        }
    }

    private var title: String {
        switch selection {
        case .all: "Alle Artikel"
        case .unread: "Ungelesen"
        case .starred: "Gemerkt"
        case .feed(let id): feeds.first { $0.persistentModelID == id }?.displayTitle ?? "Feed"
        case .folder(let id): folders.first { $0.persistentModelID == id }?.name ?? "Ordner"
        case .podcasts, .podcast: "Podcasts"
        }
    }
}

private struct FilteredArticleList: View {
    let selection: SidebarItem
    @Binding var selectedArticle: Article?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var articles: [Article]

    init(feedURLs: [String]?, selection: SidebarItem, onlyUnread: Bool, selectedArticle: Binding<Article?>) {
        self.selection = selection
        self._selectedArticle = selectedArticle
        let urls = feedURLs ?? []
        let restrict = feedURLs != nil
        let unreadOnly = onlyUnread || selection == .unread
        let starredOnly = selection == .starred
        _articles = Query(
            filter: #Predicate<Article> { article in
                (!restrict || urls.contains(article.feedURL))
                    && (!unreadOnly || !article.isRead)
                    && (!starredOnly || article.isStarred)
            },
            sort: \Article.published, order: .reverse
        )
    }

    var body: some View {
        List(selection: $selectedArticle) {
            ForEach(articles) { article in
                ArticleRow(article: article)
                    .tag(article)
                    .swipeActions(edge: .leading) {
                        Button {
                            context.updateState(of: article, read: !article.isRead)
                        } label: {
                            Label(article.isRead ? "Ungelesen" : "Gelesen",
                                  systemImage: article.isRead ? "circle.fill" : "checkmark.circle")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        Button {
                            context.updateState(of: article, starred: !article.isStarred)
                        } label: {
                            Label(article.isStarred ? "Nicht merken" : "Merken",
                                  systemImage: article.isStarred ? "star.slash" : "star")
                        }
                        .tint(.yellow)
                    }
                    .contextMenu { menu(for: article) }
            }
        }
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 280, ideal: 340)
        #endif
        .overlay {
            if articles.isEmpty {
                if app.isRefreshing {
                    MascotMessageView(mood: .loading, title: "Rüssel schnüffelt nach Neuem …")
                } else if selection == .starred {
                    MascotMessageView(title: "Nichts gemerkt",
                                      message: "Wische einen Artikel zur Seite oder tippe auf den Stern, um ihn zu merken.")
                } else {
                    MascotMessageView(mood: .sleeping, title: "Alles gelesen!",
                                      message: "Rüssel macht ein Nickerchen, bis neue Artikel kommen.")
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button {
                    context.markAllRead(articles)
                } label: {
                    Label("Alle als gelesen markieren", systemImage: "checkmark.circle")
                }
                .disabled(articles.allSatisfy(\.isRead))
                .help("Alle als gelesen markieren")
            }
        }
    }

    @ViewBuilder
    private func menu(for article: Article) -> some View {
        Button(article.isRead ? "Als ungelesen markieren" : "Als gelesen markieren",
               systemImage: article.isRead ? "circle.fill" : "checkmark.circle") {
            context.updateState(of: article, read: !article.isRead)
        }
        Button(article.isStarred ? "Nicht mehr merken" : "Merken",
               systemImage: article.isStarred ? "star.slash" : "star") {
            context.updateState(of: article, starred: !article.isStarred)
        }
        if let link = article.link, let url = URL(string: link) {
            Divider()
            Link(destination: url) { Label("Im Browser öffnen", systemImage: "safari") }
            ShareLink(item: url)
        }
    }
}

struct ArticleRow: View {
    let article: Article

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(article.isRead ? Color.clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(article.feedTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if article.isStarred {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("Gemerkt")
                    }
                    Text(article.published, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(article.title)
                    .font(.headline)
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(3)
                if let summary = article.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            if let image = article.imageURL, let url = URL(string: image) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.secondary.opacity(0.1)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(.rect(cornerRadius: 8))
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(article.isRead ? Text("Gelesen") : Text("Ungelesen"))
    }
}

import SwiftUI
import SwiftData

struct SidebarView: View {
    @Binding var selection: SidebarItem?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context

    @Query(sort: \Folder.sortIndex) private var folders: [Folder]
    @Query(sort: \Feed.title) private var allFeeds: [Feed]
    @Query(filter: #Predicate<Episode> { $0.position > 0 && !$0.isPlayed }) private var startedEpisodes: [Episode]
    @Query(filter: #Predicate<Article> { !$0.isRead }) private var unreadArticles: [Article]
    @Query(filter: #Predicate<Article> { $0.isStarred }) private var starredArticles: [Article]

    @State private var showSettings = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renamingFolder: Folder?
    @State private var renamingFeed: Feed?
    @State private var renameText = ""

    /// Regular (non-podcast) feeds.
    private var feeds: [Feed] { allFeeds.filter { !$0.isPodcast } }
    private var podcasts: [Feed] { allFeeds.filter(\.isPodcast) }

    var body: some View {
        @Bindable var app = app
        let unread = Dictionary(grouping: unreadArticles, by: \.feedURL).mapValues(\.count)

        List(selection: $selection) {
            Section {
                Label("Alle Artikel", systemImage: "tray.full")
                    .tag(SidebarItem.all)
                Label("Ungelesen", systemImage: "circle.inset.filled")
                    .badge(unreadArticles.count)
                    .tag(SidebarItem.unread)
                Label("Gemerkt", systemImage: "star")
                    .badge(starredArticles.count)
                    .tag(SidebarItem.starred)
            }

            if !folders.isEmpty {
                Section("Ordner") {
                    ForEach(folders) { folder in
                        let folderFeeds = feeds.filter { $0.folder == folder }
                        DisclosureGroup {
                            ForEach(folderFeeds) { feed in
                                feedRow(feed, unread: unread[feed.url] ?? 0)
                            }
                        } label: {
                            Label(folder.name, systemImage: "folder")
                                .badge(folderFeeds.reduce(0) { $0 + (unread[$1.url] ?? 0) })
                                .tag(SidebarItem.folder(folder.persistentModelID))
                                .contextMenu { folderMenu(folder) }
                                .dropDestination(for: String.self) { urls, _ in
                                    move(feedURLs: urls, to: folder)
                                }
                        }
                    }
                }
            }

            Section("Feeds") {
                ForEach(feeds.filter { $0.folder == nil }) { feed in
                    feedRow(feed, unread: unread[feed.url] ?? 0)
                }
            }

            if !podcasts.isEmpty {
                let started = Dictionary(grouping: startedEpisodes, by: \.feedURL).mapValues(\.count)
                Section("Podcasts") {
                    Label("Alle Folgen", systemImage: "headphones")
                        .badge(startedEpisodes.count)
                        .tag(SidebarItem.podcasts)
                    ForEach(podcasts) { podcast in
                        feedRow(podcast, unread: started[podcast.url] ?? 0)
                    }
                }
            }
        }
        .navigationTitle("Rüssel")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        #endif
        .overlay {
            if allFeeds.isEmpty {
                MascotMessageView(title: "Noch keine Feeds",
                                  message: "Füttere Rüssel mit deinem ersten Feed.")
            }
        }
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button("Einstellungen", systemImage: "gearshape") { showSettings = true }
            }
            #endif
            ToolbarItem {
                Menu {
                    Button("Feed hinzufügen …", systemImage: "plus") { app.isAddingFeed = true }
                    Button("Neuer Ordner …", systemImage: "folder.badge.plus") {
                        newFolderName = ""
                        showNewFolder = true
                    }
                } label: {
                    Label("Hinzufügen", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $app.isAddingFeed) {
            AddFeedView()
        }
        #if os(iOS)
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
        }
        #endif
        .alert("Neuer Ordner", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") { createFolder() }
        }
        .alert("Umbenennen", isPresented: Binding(
            get: { renamingFolder != nil || renamingFeed != nil },
            set: { if !$0 { renamingFolder = nil; renamingFeed = nil } }
        )) {
            TextField("Name", text: $renameText)
            Button("Abbrechen", role: .cancel) {}
            Button("Sichern") { applyRename() }
        }
    }

    /// `badge` is the unread count for feeds and the number of started episodes for podcasts.
    private func feedRow(_ feed: Feed, unread badge: Int) -> some View {
        let item = feed.isPodcast ? SidebarItem.podcast(feed.persistentModelID) : .feed(feed.persistentModelID)
        return FeedLabel(feed: feed)
            .badge(badge)
            .tag(item)
            .draggable(feed.url)
            .contextMenu {
                Button("Umbenennen …", systemImage: "pencil") {
                    renameText = feed.title
                    renamingFeed = feed
                }
                if !feed.isPodcast {
                    Menu("In Ordner verschieben", systemImage: "folder") {
                        Button("Kein Ordner") { feed.folder = nil }
                        ForEach(folders) { folder in
                            Button(folder.name) { feed.folder = folder }
                        }
                    }
                }
                Button("Aktualisieren", systemImage: "arrow.clockwise") {
                    Task { await app.refresh(onlyFeedURL: feed.url) }
                }
                if let site = feed.siteURL, let url = URL(string: site) {
                    Link(destination: url) { Label("Website öffnen", systemImage: "safari") }
                }
                Divider()
                Button("Abo beenden", systemImage: "trash", role: .destructive) {
                    if selection == item { selection = .all }
                    app.unsubscribe(feed)
                }
            }
    }

    @ViewBuilder
    private func folderMenu(_ folder: Folder) -> some View {
        Button("Umbenennen …", systemImage: "pencil") {
            renameText = folder.name
            renamingFolder = folder
        }
        Button("Ordner löschen", systemImage: "trash", role: .destructive) {
            if selection == .folder(folder.persistentModelID) { selection = .all }
            app.delete(folder)
        }
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Folder(name: name, sortIndex: (folders.map(\.sortIndex).max() ?? -1) + 1))
        try? context.save()
    }

    private func applyRename() {
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        renamingFolder?.name = name
        renamingFeed?.title = name
        renamingFolder = nil
        renamingFeed = nil
        try? context.save()
    }

    @discardableResult
    private func move(feedURLs: [String], to folder: Folder) -> Bool {
        let moved = feeds.filter { feedURLs.contains($0.url) }
        moved.forEach { $0.folder = folder }
        return !moved.isEmpty
    }
}

/// Feed title with its favicon.
struct FeedLabel: View {
    let feed: Feed

    var body: some View {
        Label {
            Text(feed.displayTitle)
                .lineLimit(1)
        } icon: {
            AsyncImage(url: feed.isPodcast ? (feed.imageURL.flatMap(URL.init(string:)) ?? feed.iconURL) : feed.iconURL) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: feed.lastError != nil ? "exclamationmark.triangle"
                      : feed.isPodcast ? "mic" : "dot.radiowaves.up.forward")
                    .foregroundStyle(feed.lastError == nil ? Color.accentColor : .orange)
            }
            .frame(width: 16, height: 16)
            .clipShape(.rect(cornerRadius: 3))
        }
        .help(feed.lastError ?? feed.url)
    }
}

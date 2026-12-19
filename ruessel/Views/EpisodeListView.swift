import SwiftUI
import SwiftData

/// Lists the episodes of one podcast (or of all podcasts) and owns the "only unplayed" toggle.
struct EpisodeListView: View {
    let selection: SidebarItem
    @Binding var selectedEpisode: Episode?
    @Environment(AppModel.self) private var app
    @AppStorage("onlyUnplayed") private var onlyUnplayed = false

    @Query private var feeds: [Feed]

    var body: some View {
        FilteredEpisodeList(feedURL: feedURL, onlyUnplayed: onlyUnplayed, selectedEpisode: $selectedEpisode)
            .navigationTitle(title)
            .toolbar {
                ToolbarItemGroup {
                    Toggle(isOn: $onlyUnplayed) {
                        Label("Nur ungespielte", systemImage: "line.3.horizontal.decrease")
                    }
                    .help("Nur ungespielte Folgen zeigen")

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

    private var feed: Feed? {
        guard case .podcast(let id) = selection else { return nil }
        return feeds.first { $0.persistentModelID == id }
    }

    /// `nil` = episodes of all podcasts.
    private var feedURL: String? {
        guard case .podcast = selection else { return nil }
        return feed?.url ?? ""
    }

    private var title: String {
        feed?.displayTitle ?? "Alle Folgen"
    }
}

private struct FilteredEpisodeList: View {
    @Binding var selectedEpisode: Episode?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query private var episodes: [Episode]

    init(feedURL: String?, onlyUnplayed: Bool, selectedEpisode: Binding<Episode?>) {
        _selectedEpisode = selectedEpisode
        let url = feedURL ?? ""
        let restrict = feedURL != nil
        _episodes = Query(
            filter: #Predicate<Episode> { episode in
                (!restrict || episode.feedURL == url) && (!onlyUnplayed || !episode.isPlayed)
            },
            sort: \Episode.published, order: .reverse
        )
    }

    var body: some View {
        List(selection: $selectedEpisode) {
            ForEach(episodes) { episode in
                EpisodeRow(episode: episode)
                    .tag(episode)
                    .swipeActions(edge: .leading) {
                        Button {
                            togglePlayed(episode)
                        } label: {
                            Label(episode.isPlayed ? "Ungespielt" : "Gespielt",
                                  systemImage: episode.isPlayed ? "circle.fill" : "checkmark.circle")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        if episode.isDownloaded {
                            Button(role: .destructive) {
                                deleteDownload(episode)
                            } label: {
                                Label("Download löschen", systemImage: "trash")
                            }
                        }
                    }
                    .contextMenu { EpisodeMenu(episode: episode) }
            }
        }
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 280, ideal: 340)
        #endif
        .overlay {
            if episodes.isEmpty {
                if app.isRefreshing {
                    MascotMessageView(mood: .loading, title: "Rüssel schnüffelt nach Neuem …")
                } else {
                    MascotMessageView(mood: .sleeping, title: "Keine Folgen",
                                      message: "Hier erscheinen die Folgen deiner Podcasts.")
                }
            }
        }
    }

    private func togglePlayed(_ episode: Episode) {
        if app.player.isCurrent(episode), !episode.isPlayed { app.player.stop() }
        context.updateState(of: episode, played: !episode.isPlayed)
        try? context.save()
    }

    private func deleteDownload(_ episode: Episode) {
        if app.player.isCurrent(episode) { app.player.stop() }
        app.downloads.deleteDownload(episode)
    }
}

/// Context menu actions shared by list rows and the detail view.
struct EpisodeMenu: View {
    let episode: Episode
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context

    var body: some View {
        if episode.isDownloaded {
            Button("Abspielen", systemImage: "play") { app.player.play(episode) }
            Button("Download löschen", systemImage: "trash", role: .destructive) {
                if app.player.isCurrent(episode) { app.player.stop() }
                app.downloads.deleteDownload(episode)
            }
        } else if app.downloads.isDownloading(episode) {
            Button("Download abbrechen", systemImage: "xmark") { app.downloads.cancel(episode.key) }
        } else {
            Button("Laden", systemImage: "arrow.down.circle") { app.downloads.download(episode) }
        }
        Button(episode.isPlayed ? "Als ungespielt markieren" : "Als gespielt markieren",
               systemImage: episode.isPlayed ? "circle.fill" : "checkmark.circle") {
            if app.player.isCurrent(episode), !episode.isPlayed { app.player.stop() }
            context.updateState(of: episode, played: !episode.isPlayed)
            try? context.save()
        }
        if let link = episode.link, let url = URL(string: link) {
            Divider()
            Link(destination: url) { Label("Im Browser öffnen", systemImage: "safari") }
            ShareLink(item: url)
        }
    }
}

struct EpisodeRow: View {
    let episode: Episode
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            EpisodeArtwork(url: episode.imageURL, size: 56)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(episode.feedTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(episode.published, format: .dateTime.day().month().year())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(episode.title)
                    .font(.headline)
                    .foregroundStyle(episode.isPlayed ? .secondary : .primary)
                    .lineLimit(3)
                HStack(spacing: 8) {
                    EpisodeActionButton(episode: episode)
                    statusText
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if episode.isInProgress, let duration = episode.duration, duration > 0 {
                        ProgressView(value: min(episode.position / duration, 1))
                            .frame(maxWidth: 80)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(episode.isPlayed ? Text("Gespielt") : Text("Ungespielt"))
    }

    @ViewBuilder private var statusText: some View {
        if episode.isPlayed {
            Text("Gespielt")
        } else if episode.isInProgress, let remaining = episode.remaining {
            Text("noch \(PodcastTime.format(remaining))")
        } else if let duration = episode.duration {
            Text(PodcastTime.format(duration))
        }
    }
}

/// Download → progress → play/pause, depending on the episode's state.
struct EpisodeActionButton: View {
    let episode: Episode
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let progress = app.downloads.progress[episode.key] {
                Button {
                    app.downloads.cancel(episode.key)
                } label: {
                    ZStack {
                        ProgressView(value: progress)
                            .progressViewStyle(.circular)
                        Image(systemName: "stop.fill")
                            .font(.system(size: 7))
                    }
                    .frame(width: 22, height: 22)
                }
                .accessibilityLabel("Download abbrechen")
                .help("Download abbrechen")
            } else if episode.isDownloaded {
                let playing = app.player.isCurrent(episode) && app.player.isPlaying
                Button {
                    playing ? app.player.pause() : app.player.play(episode)
                } label: {
                    Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                }
                .accessibilityLabel(playing ? "Pause" : "Abspielen")
                .help(playing ? "Pause" : "Abspielen")
            } else {
                Button {
                    app.downloads.download(episode)
                } label: {
                    Image(systemName: app.downloads.errors[episode.key] == nil
                          ? "arrow.down.circle" : "exclamationmark.arrow.circlepath")
                        .font(.title2)
                }
                .accessibilityLabel("Laden")
                .help(app.downloads.errors[episode.key] ?? "Laden")
            }
        }
        // Keeps taps on the button from selecting the list row.
        .buttonStyle(.borderless)
        .foregroundStyle(Color.accentColor)
    }
}

/// Square cover image with a placeholder.
struct EpisodeArtwork: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Color.secondary.opacity(0.12)
                    Image(systemName: "mic")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size / 8))
        .accessibilityHidden(true)
    }
}

enum PodcastTime {
    /// "1:02:03" or "45:10".
    static func format(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0).rounded())
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

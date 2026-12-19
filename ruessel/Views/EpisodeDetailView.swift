import SwiftUI
import SwiftData

/// Details of one podcast episode: cover, download / play actions and show notes.
struct EpisodeDetailView: View {
    let episode: Episode
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    EpisodeArtwork(url: episode.imageURL, size: 120)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(episode.feedTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(episode.title)
                            .font(.title2.bold())
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            Text(episode.published, format: .dateTime.day().month(.wide).year())
                            if let duration = episode.duration {
                                Text("·")
                                Text(PodcastTime.format(duration))
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }

                actions

                if app.player.isCurrent(episode) {
                    PlayerControlsView()
                        .padding()
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
                }

                if !notes.isEmpty {
                    Divider()
                    Text(notes)
                        .textSelection(.enabled)
                }
            }
            .padding()
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(episode.feedTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    EpisodeMenu(episode: episode)
                } label: {
                    Label("Mehr", systemImage: "ellipsis")
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if let progress = app.downloads.progress[episode.key] {
            HStack(spacing: 12) {
                ProgressView(value: progress) {
                    Text("Wird geladen … \(progress, format: .percent.precision(.fractionLength(0)))")
                        .font(.callout)
                }
                Button("Abbrechen", role: .cancel) { app.downloads.cancel(episode.key) }
            }
        } else if episode.isDownloaded {
            if !app.player.isCurrent(episode) {
                Button {
                    app.player.play(episode)
                } label: {
                    Label(playTitle, systemImage: "play.fill")
                        .frame(maxWidth: 320)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    app.downloads.download(episode)
                } label: {
                    Label("Laden", systemImage: "arrow.down.circle")
                        .frame(maxWidth: 320)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                if let error = app.downloads.errors[episode.key] {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if episode.isInProgress {
                    Text("Du warst bei \(PodcastTime.format(episode.position)).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var playTitle: String {
        episode.isInProgress ? "Fortsetzen ab \(PodcastTime.format(episode.position))" : "Abspielen"
    }

    private var notes: String {
        ShowNotes.text(from: episode.notesHTML ?? episode.summary ?? "")
    }
}

/// Scrubber, skip buttons, play/pause and speed for the current episode.
struct PlayerControlsView: View {
    @Environment(AppModel.self) private var app
    /// Position while the user drags the slider; `nil` when not dragging.
    @State private var scrubPosition: Double?

    var body: some View {
        let player = app.player
        VStack(spacing: 12) {
            Slider(
                value: Binding(get: { scrubPosition ?? player.currentTime },
                               set: { scrubPosition = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                if !editing, let scrubPosition {
                    player.seek(to: scrubPosition)
                    self.scrubPosition = nil
                }
            }
            .accessibilityLabel("Position")

            HStack {
                Text(PodcastTime.format(scrubPosition ?? player.currentTime))
                Spacer()
                Text("-" + PodcastTime.format(max(player.duration - (scrubPosition ?? player.currentTime), 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            HStack(spacing: 32) {
                Menu {
                    Picker("Geschwindigkeit", selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                        ForEach(AudioPlayer.rates, id: \.self) { rate in
                            Text(rate.formatted() + "×").tag(rate)
                        }
                    }
                } label: {
                    Text(player.rate.formatted() + "×")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 44)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Geschwindigkeit")

                Button { player.skip(by: -AudioPlayer.skipBackward) } label: {
                    Image(systemName: "gobackward.15").font(.title2)
                }
                .accessibilityLabel("15 Sekunden zurück")

                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 52))
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen")
                .keyboardShortcut(.space, modifiers: [])

                Button { player.skip(by: AudioPlayer.skipForward) } label: {
                    Image(systemName: "goforward.30").font(.title2)
                }
                .accessibilityLabel("30 Sekunden vor")

                Color.clear.frame(width: 44, height: 1)
            }
            .buttonStyle(.borderless)
        }
    }
}

/// Compact player shown at the bottom of the window while an episode is loaded.
struct MiniPlayerView: View {
    let episode: Episode
    var onSelect: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        HStack(spacing: 12) {
            Button(action: onSelect) {
                HStack(spacing: 10) {
                    EpisodeArtwork(url: episode.imageURL, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(episode.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(episode.feedTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Zeigt die Folge an")

            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Abspielen")

            Button { player.skip(by: AudioPlayer.skipForward) } label: {
                Image(systemName: "goforward.30")
                    .font(.title3)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("30 Sekunden vor")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            if player.duration > 0 {
                ProgressView(value: min(player.currentTime / player.duration, 1))
                    .progressViewStyle(.linear)
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .frame(maxWidth: 560)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

enum ShowNotes {
    /// Turns show-note HTML into readable plain text, keeping paragraph breaks.
    static func text(from html: String) -> String {
        let marker = "\u{E000}"
        let withBreaks = html.replacing(/<(br\s*\/?|\/p|\/li|\/h[1-6]|\/div)>/.ignoresCase(), with: marker)
            .replacing(/<li[^>]*>/.ignoresCase(), with: marker + "• ")
        return withBreaks.components(separatedBy: marker)
            .map(HTMLText.plain)
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}

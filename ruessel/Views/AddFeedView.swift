import SwiftUI
import SwiftData

/// Sheet for subscribing to a new feed by URL (feed or website address).
struct AddFeedView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Folder.sortIndex) private var folders: [Folder]

    @State private var input = ""
    @State private var title = ""
    @State private var folder: Folder?
    @State private var found: (url: URL, feed: ParsedFeed)?
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Adresse", text: $input, prompt: Text("z. B. heise.de oder https://…/feed.xml"))
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit { Task { await search() } }
                        .onChange(of: input) {
                            found = nil
                            errorMessage = nil
                        }
                } footer: {
                    Text("Du kannst eine Feed-Adresse oder einfach die Adresse einer Website eingeben – Rüssel sucht den Feed selbst.")
                }

                if isSearching {
                    HStack(spacing: 12) {
                        ElephantView(mood: .loading)
                            .frame(width: 44, height: 44)
                        Text("Rüssel schnüffelt …")
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    HStack(spacing: 12) {
                        ElephantView(mood: .confused, animated: false)
                            .frame(width: 44, height: 44)
                        Text(errorMessage)
                            .foregroundStyle(.secondary)
                    }
                }

                if let found {
                    Section("Gefunden") {
                        TextField("Name", text: $title)
                        LabeledContent("Adresse", value: found.url.absoluteString)
                        if found.feed.isPodcast {
                            LabeledContent("Podcast-Folgen", value: found.feed.items.count, format: .number)
                        } else {
                            LabeledContent("Artikel", value: found.feed.items.count, format: .number)
                            Picker("Ordner", selection: $folder) {
                                Text("Kein Ordner").tag(Folder?.none)
                                ForEach(folders) { folder in
                                    Text(folder.name).tag(Optional(folder))
                                }
                            }
                        }
                    }
                    if let latest = found.feed.items.first {
                        Section(found.feed.isPodcast ? "Neueste Folge" : "Neuester Artikel") {
                            Text(latest.title)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Feed hinzufügen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if found != nil {
                        Button("Abonnieren") { Task { await subscribe() } }
                    } else {
                        Button("Suchen") { Task { await search() } }
                            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }

    private func search() async {
        guard !isSearching else { return }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            let result = try await FeedFetcher().discover(input)
            if app.isSubscribed(result.url) {
                errorMessage = "Diesen Feed hast du schon abonniert."
                return
            }
            found = result
            title = result.feed.title
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func subscribe() async {
        guard let found else { return }
        dismiss()
        await app.subscribe(url: found.url, parsed: found.feed, title: title,
                            folder: found.feed.isPodcast ? nil : folder)
    }

}

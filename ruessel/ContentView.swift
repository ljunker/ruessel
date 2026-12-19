import SwiftUI
import SwiftData

/// Root view: sidebar · article list · reader.
struct ContentView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: SidebarItem? = .all
    @State private var selectedArticle: Article?
    @AppStorage("didOnboard") private var didOnboard = false
    @AppStorage(ArticleListPosition.storageKey) private var listPosition = ArticleListPosition.leading
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Article list to the right of the reader – only in regular width, so compact
    /// layouts keep collapsing into a navigation stack.
    private var showsListOnTrailingSide: Bool {
        #if os(iOS)
        listPosition == .trailing && horizontalSizeClass == .regular
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if showsListOnTrailingSide {
                // NavigationSplitView can't reorder columns, so the reader goes into
                // the (wide) content column and the list into the detail column.
                NavigationSplitView {
                    SidebarView(selection: $selection)
                } content: {
                    readerColumn
                        .navigationSplitViewColumnWidth(min: 400, ideal: 2000, max: 2000)
                } detail: {
                    articleListColumn
                }
            } else {
                NavigationSplitView {
                    SidebarView(selection: $selection)
                } content: {
                    articleListColumn
                } detail: {
                    readerColumn
                }
            }
        }
        .onChange(of: selection) { selectedArticle = nil }
        .sheet(isPresented: Binding(get: { !didOnboard }, set: { if !$0 { didOnboard = true } })) {
            OnboardingView { didOnboard = true }
        }
        .alert("Fehler", isPresented: Binding(
            get: { app.lastErrorMessage != nil },
            set: { if !$0 { app.lastErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.lastErrorMessage ?? "")
        }
    }

    @ViewBuilder private var articleListColumn: some View {
        if let selection {
            ArticleListView(selection: selection, selectedArticle: $selectedArticle)
        } else {
            MascotMessageView(title: "Wähle links eine Liste aus")
        }
    }

    @ViewBuilder private var readerColumn: some View {
        if let selectedArticle {
            ReaderView(article: selectedArticle)
        } else {
            NoArticleView()
        }
    }
}

/// First-launch welcome screen.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    var onFinish: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            ElephantView(mood: .idle)
                .frame(width: 160, height: 160)
            Text("Willkommen bei Rüssel")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text("Rüssel sammelt für dich Neuigkeiten aus deinen Lieblings-Websites. Abonniere Feeds, sortiere sie in Ordner und lies alles an einem Ort – auf iPhone, iPad und Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            VStack(spacing: 10) {
                Button {
                    onFinish()
                    // Wait for the onboarding sheet to disappear before presenting the next one.
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        app.isAddingFeed = true
                    }
                } label: {
                    Text("Ersten Feed hinzufügen")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button("Später") { onFinish() }
            }
        }
        .padding(32)
        .frame(maxWidth: 480)
        .interactiveDismissDisabled()
    }
}

#Preview {
    let container = try! ModelContainer.ruessel(inMemory: true)
    ContentView()
        .environment(AppModel(container: container))
        .modelContainer(container)
}

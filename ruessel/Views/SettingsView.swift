import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Refresh interval options in minutes.
enum RefreshInterval: Int, CaseIterable, Identifiable {
    case fifteen = 15, thirty = 30, hour = 60, threeHours = 180, manual = 0

    var id: Int { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .fifteen: "Alle 15 Minuten"
        case .thirty: "Alle 30 Minuten"
        case .hour: "Stündlich"
        case .threeHours: "Alle 3 Stunden"
        case .manual: "Nur manuell"
        }
    }

    static let storageKey = "refreshInterval"
    static let defaultValue = RefreshInterval.thirty

    static var current: RefreshInterval {
        let raw = UserDefaults.standard.object(forKey: storageKey) as? Int ?? defaultValue.rawValue
        return RefreshInterval(rawValue: raw) ?? defaultValue
    }
}

/// Where the article list sits relative to the reader (iPad, regular width only).
enum ArticleListPosition: String, CaseIterable, Identifiable {
    case leading, trailing

    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .leading: "Links"
        case .trailing: "Rechts"
        }
    }

    static let storageKey = "articleListPosition"
}

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(RefreshInterval.storageKey) private var interval = RefreshInterval.defaultValue.rawValue
    @AppStorage(ArticleListPosition.storageKey) private var listPosition = ArticleListPosition.leading

    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportDocument = OPMLDocument(data: Data())
    @State private var importMessage: String?

    var body: some View {
        Form {
            Section("Aktualisieren") {
                Picker("Feeds aktualisieren", selection: $interval) {
                    ForEach(RefreshInterval.allCases) { option in
                        Text(option.label).tag(option.rawValue)
                    }
                }
                #if os(iOS)
                Text("iOS entscheidet selbst, wann die App im Hintergrund aktualisieren darf. Das Intervall ist ein Richtwert.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                #endif
            }

            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .pad {
                Section("Darstellung") {
                    Picker("Artikelliste", selection: $listPosition) {
                        ForEach(ArticleListPosition.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            #endif

            Section("Import & Export") {
                Button("Abos aus OPML importieren …", systemImage: "square.and.arrow.down") {
                    isImporting = true
                }
                Button("Abos als OPML exportieren …", systemImage: "square.and.arrow.up") {
                    exportDocument = OPMLDocument(data: app.exportOPML())
                    isExporting = true
                }
                if let importMessage {
                    Text(importMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                HStack(spacing: 14) {
                    ElephantView(mood: .idle)
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading) {
                        Text("Rüssel").font(.headline)
                        Text("Dein kleiner RSS-Elefant")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Einstellungen")
        #if os(macOS)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        #else
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
        #endif
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.opml, .xml]) { result in
            Task { await handleImport(result) }
        }
        .fileExporter(isPresented: $isExporting, document: exportDocument, contentType: .xml,
                      defaultFilename: "Ruessel-Abos.opml") { _ in }
    }

    private func handleImport(_ result: Result<URL, any Error>) async {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let count = try await app.importOPML(data)
            importMessage = count == 1 ? "1 neuer Feed importiert." : "\(count) neue Feeds importiert."
        } catch {
            importMessage = "Import fehlgeschlagen: \(error.localizedDescription)"
        }
    }
}

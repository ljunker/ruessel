# Rüssel

Ein schlanker, werbefreier Feed-Reader für iPhone, iPad und Mac, geschrieben in SwiftUI.

## Funktionen

- **Feeds abonnieren**: RSS 2.0, RSS 1.0 (RDF), Atom und JSON Feed
- **Ordner** zum Gruppieren von Abonnements
- **Intelligente Listen**: Alle, Ungelesen, Gemerkt
- **Lesemodus**: Bei Feeds, die nur Anrisstexte liefern, wird der vollständige Artikel von der Originalseite geladen und als bereinigter Text angezeigt (ohne Skripte, Bilder von Drittanbietern oder Tracker)
- **Automatisches Aktualisieren** in einstellbaren Intervallen, unter iOS auch im Hintergrund (Background App Refresh)
- **OPML-Import und -Export** zum Umziehen von Abonnements
- **Tastaturkürzel** auf dem Mac: ⌘N (Feed hinzufügen), ⌘R (alle Feeds aktualisieren)

## Voraussetzungen

- Xcode 27 oder neuer
- iOS 27 / iPadOS 27 / macOS 27 als Deployment Target

## Projektstruktur

```
ruessel/
├── App/          App-weiter Zustand (AppModel) und Preview-Daten
├── Mascot/       Das Rüssel-Maskottchen
├── Models/       SwiftData-Modelle und ModelContainer-Konfiguration
├── Services/     Laden, Parsen und Aktualisieren von Feeds, Lesemodus, OPML
├── Views/        SwiftUI-Ansichten (Sidebar, Artikelliste, Reader, Einstellungen)
└── MyApp.swift   Einstiegspunkt, Menübefehle und Hintergrundaktualisierung
ruesselTests/     Unit-Tests (Swift Testing)
```

## Datenhaltung

Die App nutzt SwiftData mit zwei getrennten Stores:

| Store | Inhalt | Zweck |
|-------|--------|-------|
| `Cloud` | Ordner, Feeds, Artikelstatus (gelesen/gemerkt) | Vorbereitet für die Synchronisation per iCloud |
| `Cache` | Artikelinhalte | Nur lokal auf dem Gerät |

Die iCloud-Synchronisation ist derzeit noch deaktiviert. Zum Aktivieren muss die iCloud-Capability eingerichtet und in `Models/ModelContainer+Ruessel.swift` `cloudKitDatabase` auf `.private("iCloud.<bundle-id>")` gesetzt werden.

## Bauen und Testen

1. `ruessel.xcodeproj` in Xcode öffnen
2. Das Schema `ruessel` und ein Zielgerät (iOS-Simulator oder „My Mac“) wählen
3. Mit ⌘R starten, mit ⌘U die Tests ausführen

## Datenschutz

Rüssel sammelt keine Daten. Das Privacy Manifest (`PrivacyInfo.xcprivacy`) deklariert lediglich die Nutzung von `UserDefaults` für App-Einstellungen.

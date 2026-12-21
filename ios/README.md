# Erinna für iPhone (SwiftUI)

Native iPhone-App, läuft komplett auf dem iPhone, ohne Server. Installieren: siehe Notiz „Erinna iPhone-App“ im Vault (Projekte/KI-Organizer) oder Kurzfassung unten.

## Kurzfassung Installation (kostenlos)

1. Xcode aus dem Mac App Store installieren und einmal öffnen.
2. Xcode → Einstellungen → Accounts → „+“ → mit deiner Apple-ID anmelden.
3. `Erinna.xcodeproj` öffnen → links „Erinna“ → Target „Erinna“ → „Signing & Capabilities“ → Team: „(Personal Team)“.
4. iPhone per Kabel anschließen, oben als Ziel auswählen, ▶ drücken.
5. iPhone: Einstellungen → Datenschutz & Sicherheit → Entwicklermodus an. Dann Einstellungen → Allgemein → VPN & Geräteverwaltung → deiner Apple-ID vertrauen.

Mit kostenloser Apple-ID läuft die App 7 Tage, danach einfach in Xcode nochmal ▶ (Daten bleiben).

## Was drin ist

| Datei | Inhalt |
|---|---|
| `ErinnaApp.swift` | Start, Tabs (Heute, Kalender, Ziele, Eingang) |
| `TodayView.swift` | Briefing-Karte, Jetzt dran / Bald / Offen / Ziele, Termine aus dem iPhone-Kalender |
| `CalendarScreen.swift` | Woche mit Zeitraster und Jetzt-Linie, Monat, Liste |
| `GoalsInboxViews.swift` | Ziele mit Countdown, Spar-Fortschritt, Betrag pro Monat; Eingang mit allen ausgewerteten Nachrichten |
| `AddView.swift` | Text einfügen, Foto/Screenshot, PDF |
| `ItemDetailView.swift` | Eintrag bearbeiten, erledigt, morgen erinnern, ignorieren |
| `SettingsView.swift` | Briefing-Zeit, Kalender, Kontakte, Claude-Schlüssel, Siri |
| `OnboardingView.swift` | Erster Start mit Zugriffen |
| `Extractor.swift` | Erkennung: Claude (Text, Fotos, PDFs) oder offline (Regeln + Texterkennung in Fotos, PDF-Text) |
| `HeuristicJS.swift` | Die Regel-Erkennung aus `server/extract.js`, läuft in JavaScriptCore. Neu erzeugen: `node ios/tools/build-heuristic.mjs` |
| `Planner.swift` | Erinnerungsplan je Kategorie, Briefing, Doppelte, Wiederholungen |
| `Services.swift` | iPhone-Kalender (EventKit), Geburtstage (Contacts), Mitteilungen |
| `Intents.swift` | Siri „Erinna merken“, Kurzbefehl-Aktionen „An Erinna senden“ / „Datei an Erinna senden“ |
| `Store.swift` | Speicher (JSON-Datei auf dem iPhone) |

Voraussetzungen: Xcode 16 oder neuer, iOS 17 oder neuer.

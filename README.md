# Erinna – der KI-Organizer, bei dem du nichts eintippst

Erinna liest mit, was in deinen Apps ankommt (Chats, Mails, Kalender, Notizen, Fotos, PDFs), erkennt darin **Aufgaben, Termine und Ziele** und erinnert dich rechtzeitig daran. Man muss nichts mehr selbst eintragen.

> „Ja, wir müssen Reifen wechseln“ (WhatsApp) → ✅ **Reifen wechseln**, Erinnerung jeden Morgen bis erledigt
> „13.06. Arzttermin“ (Notizen) → 🩺 **Arzttermin**, Erinnerung 7, 2 und 1 Tag vorher
> „Ziel: Auto kaufen bis November, 30.000 €“ → 🎯 **Auto kaufen**, täglicher Countdown mit Sparbetrag pro Monat

| iPhone-App | Web-App |
|---|---|
| <img src="docs/screenshots/iphone-liste.png" width="280"> | <img src="docs/screenshots/web-woche.png" width="560"> |

*Screenshots mit Demo-Daten.*

## Worum es geht

To-dos entstehen heute in Chats und Mails, nicht in To-do-Apps. Klassische Organizer scheitern daran, dass man alles selbst eintragen muss. Erinna dreht das um: Die App sammelt Nachrichten aus mehreren Quellen, lässt sie von einem Sprachmodell (oder offline von einer Regel-Erkennung) auswerten und plant daraus Erinnerungen je Kategorie.

Eigenes Projekt, gestartet im Dezember 2026, entwickelt mit KI-Unterstützung (Claude Code). Konzept, Anforderungen, Tests auf dem eigenen iPhone und Produktentscheidungen von mir.

## Bestandteile

| Teil | Technik | Was er macht |
|---|---|---|
| **iOS-App** (`ios/`) | Swift, SwiftUI, EventKit, Contacts, App Intents (Siri/Kurzbefehle), Share Extension, BackgroundTasks, Vision (Texterkennung), JavaScriptCore | Native App ohne Server: Ansichten „Als Nächstes“, Kalender (Tag/Woche/Monat/Liste), Ziele, Eingang; liest den iPhone-Kalender und Geburtstage, nimmt Inhalte über das Teilen-Menü, Siri, WhatsApp-Chat-Export, Telegram und Mail (IMAP) an |
| **Server + Web-App** (`server/`, `public/`) | Node.js, Express, Web Push, IMAP (imapflow), Anthropic SDK, PWA | REST-API zum Einliefern von Nachrichten, Foto- und PDF-Upload, tägliches Briefing per Push, Kalender-Abo (`.ics`) |
| **Android-Companion** (`android/`) | Kotlin | Liest Benachrichtigungen (WhatsApp, Telegram, SMS) mit und schickt sie an den Server (geschrieben, noch nicht gebaut) |
| **Mac-Helfer** (`mac/`) | Python, Node.js, LaunchAgent | Holt Nachrichten vom Mac und reicht sie an das iPhone weiter |

## Wie die Erkennung funktioniert

1. **Einliefern:** Jede Quelle liefert Text (oder Bild/PDF) mit Absender und Zeitpunkt.
2. **Erkennen** (`server/extract.js`, `ios/Erinna/Extractor.swift`): Mit API-Schlüssel wertet ein Sprachmodell den Inhalt aus und gibt strukturiertes JSON zurück (Titel, Kategorie, Datum, Uhrzeit, Betrag, Wiederholung). Ohne Schlüssel greift eine deutsche Regel-Erkennung, die auf dem iPhone über JavaScriptCore dieselbe Logik wie der Server nutzt.
3. **Zusammenführen** (`planner.js`, `Planner.swift`, `ChangeMatcher.swift`): Doppelte Einträge aus mehreren Quellen werden zusammengelegt, Terminverschiebungen und Absagen werden erkannt, Überschneidungen gemeldet.
4. **Planen:** Jede Kategorie hat ihren eigenen Erinnerungsplan, zum Beispiel Uni-Prüfungen 14/7/3/2/1 Tage vorher, Zahlungen ab 14 Tage vorher, Aufgaben täglich bis erledigt.
5. **Lernen** (`Feedback.swift`, `LearnedView.swift`): Was als „Falsch erkannt“ markiert wird, merkt sich Erinna je Absender und Quelle. Von dort trägt sie künftig erst leiser und später gar nichts mehr ein. Alles bleibt auf dem Gerät.

## Tests

```bash
npm install
npm test     # Regel-Erkennung, Kalender- und Kontakte-Import (node:test)
```

## Starten

Ausführliche Anleitung für Server, Web-App, Postfach und Telegram: [docs/SETUP.md](docs/SETUP.md). Für die iOS-App: [ios/README.md](ios/README.md).

Kurz: `npm install && npm start`, dann http://localhost:3000 öffnen. Ohne API-Schlüssel läuft die Offline-Erkennung, mit `ANTHROPIC_API_KEY` die KI-Erkennung.

## Datenschutz und Grenzen

- Die iOS-App speichert alles lokal auf dem Gerät. Zugangsdaten (Mail, Telegram, API-Schlüssel) liegen im iOS-Schlüsselbund, nicht im Code.
- Apple erlaubt keiner App, WhatsApp oder iMessage direkt zu lesen. Auf dem iPhone geht das nur über Teilen, Chat-Export und Kurzbefehle; automatisches Mitlesen ist nur auf Android möglich.
- Prototyp für einen Nutzer: kein Login, Speicherung als JSON-Datei. Für ein echtes Produkt bräuchte es Konten, eine Datenbank, Verschlüsselung und Hosting in der EU.

# Erinna – der KI-Organizer, bei dem du nichts eintippst

Erinna liest mit, was in deinen Apps reinkommt (WhatsApp, Telegram, SMS, Notizen, Mails), erkennt darin Aufgaben, Termine und Ziele, trägt sie in deinen Kalender ein und erinnert dich jeden Tag per Push daran.

> „Ja, wir müssen Reifen wechseln“ (Papa, WhatsApp) → ✅ **Reifen wechseln**, Erinnerung jeden Morgen bis erledigt
> „13.06. Arzttermin“ (Notizen) → 📅 **Arzttermin**, Erinnerung 7 Tage, 2 Tage und 1 Tag vorher
> „Ziel: Auto kaufen bis November, 30.000 €“ → 🎯 **Auto kaufen**, täglich mit Countdown und „so viel musst du pro Monat sparen“

## Starten (Mac)

Voraussetzung: [Node.js](https://nodejs.org) 20 oder neuer.

```bash
cd erinna
npm install
npm start
```

Dann im Browser **http://localhost:3000** öffnen. Beim ersten Start legt Erinna Demo-Nachrichten an, damit du sofort was siehst. Über „Nachricht simulieren“ kannst du eigene Texte testen.

### Echte KI statt Regel-Erkennung

Ohne Schlüssel läuft eine einfache deutsche Regel-Erkennung (offline, kostenlos, versteht aber nur typische Sätze). Mit einem Claude-API-Schlüssel versteht Erinna praktisch jede Formulierung:

```bash
export ANTHROPIC_API_KEY=sk-ant-...      # Schlüssel von console.anthropic.com
npm start
```

Standard-Modell ist `claude-opus-5-5` mit niedrigem Aufwand (`effort: low`). Mit `ERINNA_MODEL=claude-haiku-5-5` wird es deutlich billiger, für den Großteil der Nachrichten reicht das wahrscheinlich, das müsste man mit echten Nachrichten testen.

### Aufs Handy holen

1. Mac und Handy im selben WLAN. Mac-IP herausfinden: `ipconfig getifaddr en0`
2. Auf dem Handy `http://<Mac-IP>:3000` öffnen.
3. **Push-Benachrichtigungen brauchen HTTPS** (außer auf localhost). Am schnellsten mit einem Tunnel:
   `npx cloudflared tunnel --url http://localhost:3000` und die angezeigte `https://…trycloudflare.com`-Adresse auf dem Handy öffnen.
4. iPhone: in Safari „Teilen → Zum Home-Bildschirm“, dann aus dem Home-Bildschirm öffnen und in den Einstellungen „Push aktivieren“ (geht ab iOS 16.4).
5. Kalender: In den Einstellungen den Kalender-Abo-Link kopieren und in Google Kalender („Per URL hinzufügen“) oder auf dem iPhone (Einstellungen → Kalender → Accounts → Kalenderabo) eintragen.

## Quellen anbinden

Erinna soll alles finden, wo Termine oder Erinnerungswürdiges stehen können. Angebunden bzw. vorbereitet:

| Quelle | Was dort typischerweise steht | Wie | Status |
|---|---|---|---|
| WhatsApp, Telegram, Signal, SMS, Instagram | „Wir müssen …“, Verabredungen, Bitten | Android-App liest neue Benachrichtigungen mit | Code fertig, nicht kompiliert |
| **E-Mail-Postfach** | Rechnungen + Zahlungsfristen, Paket-Zustellung, Flug-/Bahn-/Hotelbuchungen, Arzt-Bestätigungen (Doctolib), Uni-Mails, Kündigungsfristen, Einladungen | IMAP, alle 5 Minuten; PDF-Anhänge (Rechnung, Ticket) liest die KI mit | läuft, mit echtem Postfach ungetestet |
| **Kalender** | bestehende Termine, Uni-Stundenplan, Dienstplan | Kalender-Abo-URL (stündlich), `.ics`-Datei, Android-Kalender | läuft |
| **Kontakte** | Geburtstage | `.vcf`-Export oder Android-Kontakte, jedes Jahr automatisch | läuft |
| **Fotos & Screenshots** | Briefe (Behörde, Arzt, Strafzettel), Tickets, Chat-Screenshots, Zettel | Hochladen, Teilen-Menü, Android: neue Screenshots automatisch (optional) | läuft mit KI-Schlüssel |
| **PDFs** | Verträge (Kündigungsfrist), Rechnungen, Bescheide | Hochladen, Teilen-Menü, Mail-Anhänge | läuft mit KI-Schlüssel |
| **Sprachnotiz** | „Erinner mich, dass …“ | Mikrofon-Knopf in der App (Spracherkennung des Browsers) | läuft (Chrome, Safari) |
| Notizen | alles Mögliche | Teilen-Menü, iOS-Kurzbefehl → `/api/ingest`, `.txt`/`.md` hochladen | läuft |
| Telegram-Bot | weitergeleitete Nachrichten | Webhook `/webhooks/telegram` | läuft |
| Später | Google Keep, Notion, Obsidian-Vault, Gmail-/Outlook-API (OAuth), Banking (Lastschriften), Paket-APIs | | geplant |

Die KI ordnet jeden Eintrag einer **Kategorie** zu, und jede Kategorie hat ihren eigenen Erinnerungsplan:

| Kategorie | Beispiel | Erinnert … |
|---|---|---|
| 📅 Termin, 🩺 Gesundheit, ✈️ Reise | Treffen, Arzt, Flug | 7, 2, 1 Tage vorher und am Tag |
| 🎓 Uni | Klausur, Abgabe | 14, 7, 3, 2, 1 Tage vorher und am Tag |
| 🎂 Geburtstag | Mama | 7 Tage, 1 Tag vorher, am Tag, jedes Jahr |
| 📦 Paket | DHL kommt morgen | am Vortag und am Tag |
| 💶 Zahlung | Stromrechnung 84,20 € | 14 und 7 Tage vorher, dann täglich |
| ⏰ Frist, 📄 Vertrag | Rückmeldung, Fitnessstudio kündigen | 60/30/14/7 Tage vorher, dann täglich |
| ✅ Aufgabe | Reifen wechseln | jeden Tag, bis erledigt |
| 🎯 Ziel | Auto kaufen, 30.000 € | jeden Tag mit Countdown und Betrag pro Monat |

### E-Mail-Postfach verbinden (IMAP)

```bash
export ERINNA_IMAP_HOST=imap.gmail.com      # GMX: imap.gmx.net, Web.de: imap.web.de, Outlook: outlook.office365.com
export ERINNA_IMAP_USER=deine.adresse@gmail.com
export ERINNA_IMAP_PASS=app-passwort         # Gmail: 2-Faktor an, dann myaccount.google.com/apppasswords
npm start
```

Erinna liest nur Mails, die nach Terminen, Rechnungen, Buchungen, Paketen oder Fristen klingen, und überspringt Newsletter. Beim ersten Start werden die letzten 14 Tage gelesen. Lange Mails werden nach 8.000 Zeichen abgeschnitten.

### Kalender verbinden

In der App: **Hinzufügen → Kalender-Abo** und die iCal-Adresse einfügen (Google Kalender: Einstellungen → Kalender → „Privatadresse im iCal-Format“). Oder eine `.ics`-Datei hochladen.

### Telegram-Bot

Bot bei @BotFather anlegen, dann Webhook setzen und Nachrichten an den Bot weiterleiten:

```bash
curl -F "url=https://<deine-adresse>/webhooks/telegram" -F "secret_token=<ERINNA_TOKEN>" \
  "https://api.telegram.org/bot<BOT_TOKEN>/setWebhook"
```

### Schutz

Setze `ERINNA_TOKEN=irgendwas-langes`, sobald der Server übers Internet erreichbar ist. Dann akzeptieren `/api/ingest`, `/api/upload` und `/webhooks/telegram` nur Anfragen mit `Authorization: Bearer <token>` oder `?token=<token>`. Die Web-App selbst hat im Prototyp **keinen Login**, also nicht öffentlich ins Netz stellen.

## API

| Methode | Pfad | Zweck |
|---|---|---|
| POST | `/api/ingest` | `{source, sender, text, receivedAt?}` → erkennt und speichert Aufgaben/Termine/Ziele |
| POST | `/api/upload` | `{filename, mediaType, data(base64)}`: Foto, PDF, `.ics`, `.vcf`, Text |
| POST | `/api/sources/calendar` | `{url}`: Kalender-Abo hinzufügen |
| POST | `/api/sources/mail/check` | Postfach sofort abrufen |
| GET | `/api/items` | alle erkannten Einträge |
| PATCH | `/api/items/:id` | `{status: "done"|"dismissed"|"open"}`, `{snoozeDays: 1}`, `{title, date, time}` |
| GET | `/api/digest` | das heutige Briefing |
| POST | `/api/push/test` | Briefing sofort als Push schicken |
| GET | `/calendar.ics` | Kalender-Abo mit Erinnerungen |
| POST | `/webhooks/telegram` | Telegram-Bot-Webhook |

## Aufbau

```
server/
  index.js     HTTP-Server, Push, tägliches Briefing (Standard 08:00), Demo-Daten
  extract.js   Erkennung: Claude (Text, Fotos, PDFs, strukturierte JSON-Ausgabe) oder Offline-Regeln
  importers.js Kalender (.ics) und Geburtstage (.vcf), ohne KI
  mail.js      Postfach per IMAP lesen
  planner.js   Duplikate zusammenführen, Erinnerungsplan je Kategorie, Briefing-Text
  ics.js       Kalender-Abo
  store.js     Speicher (JSON-Datei in data/)
public/        Web-App (PWA): Kalender (Tag/Woche/Monat/Liste), Heute, Ziele, Quellen, Eingang
android/       Companion-App (Kotlin): Benachrichtigungen, Kalender, Geburtstage, Screenshots, Teilen-Menü
```

Tests: `npm test` (Regel-Erkennung, Kalender- und Kontakte-Import).

## Ehrliche Grenzen des Prototyps

- **iPhone:** Apple lässt keine App WhatsApp-Chats, iMessage oder Apple Notizen lesen. Auf dem iPhone geht es nur über Teilen/Kurzbefehle, Telegram-Bot und Mail. Das automatische Mitlesen funktioniert nur auf Android.
- **WhatsApp:** Es gibt keine offizielle Schnittstelle für private Chats. Erinna sieht nur, was als Benachrichtigung ankommt (stummgeschaltete Chats und alte Nachrichten nicht).
- Ein Nutzer, kein Login, Daten als JSON-Datei. Für ein echtes Produkt: Konten, Datenbank, Verschlüsselung, Hosting in der EU.
- Die Android-App ist geschrieben, aber hier nicht gebaut worden (kein Android SDK). In Android Studio öffnen (`android/`) und auf dem Handy starten.
- Der Claude-Weg (auch Fotos und PDFs) ist programmiert, aber ohne API-Schlüssel nicht live getestet. Fällt er aus, nimmt Erinna automatisch die Regel-Erkennung.
- Der Postfach-Abruf ist programmiert, aber nicht mit einem echten Postfach getestet.
- Die Offline-Regel-Erkennung versteht nur typische Sätze. Für den echten Einsatz ist die KI nötig.

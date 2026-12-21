# Erinna für den Mac

Ein Hintergrund-Dienst, der alle 5 Minuten neue Nachrichten und Notizen liest, darin Aufgaben und Termine erkennt und sie selbst einträgt.

**Quellen (nur lesen):** WhatsApp (Mac-App), iMessage/SMS, Apple Notizen, Obsidian-Vault (ohne `Projekte/KI-Organizer/erinna` und Chat-Protokolle).

**Ausgabe:**
- Termine kommen in den Kalender **Erinna** (sonst „Privat“), mit Erinnerungen:
  - Termin, Arzt, Reise, Uni, Geburtstag: 2 Tage und 1 Tag vorher
  - Zahlung, Frist, Vertrag: 7 Tage und 1 Tag vorher
  - Paket: 1 Tag vorher
  - ganztägige Termine um 9:00 Uhr; Termine mit Uhrzeit zusätzlich 1 Stunde vorher
- Dringende Sachen („Mama: du sollst kochen“) werden als **Erinnerung** angelegt und poppen auch auf dem iPhone auf.
- Unsicheres, Vergangenes und Ziele landen nur im **Eingang**: `~/Library/Application Support/Erinna-Mac/inbox.json`

Jeder Eintrag zeigt seine Quelle: `Erinna · WhatsApp · Name · 03.11.`, darunter das Zitat und am Ende `erinna:<id>`. Die iPhone-App kann diese Zeilen auslesen.

**Erkennung:** Claude, wenn ein Schlüssel im Schlüsselbund liegt, sonst die Offline-Regeln aus `ios/tools/heuristic.bundle.js`. Offline kommen nur Termine in den Kalender, Aufgaben nur in den Eingang, Obsidian wird übersprungen. Mit Claude gehen die Nachrichtentexte an die Claude-API.

## Befehle

```bash
./install.sh                                  # Dienst starten (alle 5 Min.) + Mac wach halten am Strom
./uninstall.sh                                # alles wieder entfernen
/usr/bin/python3 erinna_mac.py --dry-run --days 3   # Test: nichts eintragen, nur Zahlen
```

Claude-Schlüssel hinterlegen (von console.anthropic.com → API Keys):

```bash
security add-generic-password -s app.erinna.mac -a anthropic -w <SCHLÜSSEL> -U
```

Einstellungen (Modell, Kalendername, Quellen an/aus) stehen in `~/Library/Application Support/Erinna-Mac/config.json`, z. B. `"model": "claude-haiku-5-5"` für günstiger.

Für iMessage braucht Python einmal **Festplattenvollzugriff** (Systemeinstellungen → Datenschutz & Sicherheit → Festplattenvollzugriff → „+“). Hinzufügen: `/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app` (das ist das Programm, das macOS hinter `/usr/bin/python3` tatsächlich prüft; im Auswahlfenster mit ⌘⇧G den Pfad eintippen oder die App aus dem Finder in die Liste ziehen).

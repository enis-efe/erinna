#!/bin/bash
# Erinna (Mac) entfernen. Kalender-Einträge und der Ordner mit Zustand/Eingang bleiben erhalten.
LA="$HOME/Library/LaunchAgents"
for l in app.erinna.mac app.erinna.mac.awake; do
  launchctl bootout "gui/$(id -u)/$l" 2>/dev/null || true
  rm -f "$LA/$l.plist"
done
rm -rf "$HOME/Library/Application Support/Erinna-Mac/app"
echo "Erinna-Hintergrunddienst entfernt."
echo "Zustand und Eingang liegen noch in: $HOME/Library/Application Support/Erinna-Mac (bei Bedarf selbst löschen)"

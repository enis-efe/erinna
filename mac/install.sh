#!/bin/bash
# Erinna (Mac) installieren: Hintergrund-Dienst alle 5 Minuten + Mac wach halten (am Strom).
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
LA="$HOME/Library/LaunchAgents"
SUP="$HOME/Library/Application Support/Erinna-Mac"
APP="$SUP/app"
mkdir -p "$LA" "$SUP" "$APP"
# Programm außerhalb von ~/Documents ablegen: Hintergrunddienste dürfen dort nicht lesen
cp "$DIR/erinna_mac.py" "$DIR/bridge.js" "$APP/"
cp "$DIR/../ios/tools/heuristic.bundle.js" "$APP/"

cat > "$LA/app.erinna.mac.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>app.erinna.mac</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/python3</string><string>$APP/erinna_mac.py</string>
  </array>
  <key>StartInterval</key><integer>300</integer>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$SUP/launchd.out.log</string>
  <key>StandardErrorPath</key><string>$SUP/launchd.err.log</string>
</dict></plist>
PLIST

cat > "$LA/app.erinna.mac.awake.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>app.erinna.mac.awake</string>
  <key>ProgramArguments</key><array><string>/usr/bin/caffeinate</string><string>-s</string></array>
  <key>KeepAlive</key><true/>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST

for l in app.erinna.mac app.erinna.mac.awake; do
  launchctl bootout "gui/$(id -u)/$l" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$LA/$l.plist"
done
echo "Erinna läuft. Log: $SUP/erinna.log"

#!/bin/zsh
# Baut Notch Island und legt die App nach ~/Applications/Notch Island.app.
set -euo pipefail
ROOT="${0:A:h}"
SCRATCH="$HOME/Library/Caches/NotchIsland-build"
APP="${NOTCH_APP:-$HOME/Applications/Notch Island.app}"
CERT="${NOTCH_CERT:-Notch Island Lokal}"

swift build -c release --package-path "$ROOT" --scratch-path "$SCRATCH"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/helpers"
cp "$SCRATCH/release/NotchIsland" "$APP/Contents/MacOS/NotchIsland"
cp "$ROOT"/helpers/*.py "$APP/Contents/Resources/helpers/"
cp "$ROOT/config.example.json" "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.notchisland.mac</string>
  <key>CFBundleName</key><string>Notch Island</string>
  <key>CFBundleDisplayName</key><string>Notch Island</string>
  <key>CFBundleExecutable</key><string>NotchIsland</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# Mit eigenem Zertifikat signiert erkennt macOS die App am Zertifikat statt an der Prüfsumme:
# die Bedienungshilfen-Freigabe (After Effects) bleibt dann über Neubauten erhalten. Anleitung im README.
# Ohne Zertifikat wird ad hoc signiert, dann muss die Freigabe nach jedem Bau neu erteilt werden.
if security find-certificate -c "$CERT" >/dev/null 2>&1; then
  codesign --force --sign "$CERT" "$APP" >/dev/null
else
  echo "Hinweis: Zertifikat „$CERT“ fehlt, signiere ad hoc (siehe README, Abschnitt Signatur)." >&2
  codesign --force --sign - "$APP" >/dev/null
fi
echo "Gebaut: $APP"

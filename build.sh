#!/bin/bash
# Baut Aether.app in den Ordner build/.
# Aufruf im Terminal:  bash build.sh        (danach: open build/Aether.app)
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP="build/Aether.app"

echo "→ Kompiliere Aether ($CONFIG) …"
# Ohne Whole-Module-Optimierung: die hängt mit Xcode 27.2 bei diesem Projekt.
swift build -c "$CONFIG" --arch arm64 -Xswiftc -no-whole-module-optimization
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 -Xswiftc -no-whole-module-optimization --show-bin-path)"

echo "→ Packe die App …"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Aether" "$APP/Contents/MacOS/Aether"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Kompatibilitätsliste (mitgelieferte Kopie; Aether lädt täglich die aktuelle von GitHub).
cp compatibility.json "$APP/Contents/Resources/compatibility.json"
# Verbesserte Engine-Dateien (siehe EngineFixes.swift).
ditto Support/EngineFixes "$APP/Contents/Resources/EngineFixes"
# Sparkle (automatische Updates) ins Bundle legen.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# Lokale Signatur, damit macOS die App ohne Entwickler-Account startet.
xattr -cr "$APP"   # Finder-Infos u. ä. stören die Signatur
codesign --force --deep --sign - "$APP" >/dev/null

echo "✓ Fertig: $APP"

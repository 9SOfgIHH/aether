#!/bin/bash
# Baut, signiert und notarisiert Aether für ein Release.
#
# Voraussetzungen (einmalig):
#   - „Developer ID Application“-Zertifikat im Schlüsselbund
#   - Notarisierungs-Zugang im Schlüsselbund speichern:
#       xcrun notarytool store-credentials aether --apple-id <Apple-ID> --team-id <Team-ID>
#
# Aufruf:  bash scripts/release.sh
# Ergebnis: dist/Aether-<Version>.dmg (signiert, notarisiert, „gestapelt“)
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${AETHER_SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${AETHER_NOTARY_PROFILE:-aether}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)"
APP="build/Aether.app"
DMG="dist/Aether-$VERSION.dmg"

bash build.sh release

echo "→ Signiere mit „$IDENTITY“ (Hardened Runtime) …"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "→ Erstelle $DMG …"
mkdir -p dist
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Programme"
rm -f "$DMG"
hdiutil create -volname "Aether $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "→ Notarisiere (dauert meist 1–5 Minuten) …"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

echo "→ Prüfe Gatekeeper …"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
shasum -a 256 "$DMG"
echo "✓ Fertig: $DMG"

#!/bin/bash
# Baut, signiert und notarisiert Aether für ein Release.
#
# Voraussetzungen (einmalig):
#   - „Developer ID Application“-Zertifikat im Schlüsselbund
#   - Notarisierungs-Zugang im Schlüsselbund speichern:
#       xcrun notarytool store-credentials aether --apple-id <Apple-ID> --team-id <Team-ID>
#
# Aufruf:  bash scripts/release.sh
# Ergebnis: dist/Aether.dmg (signiert, notarisiert, „gestapelt“) und dist/appcast.xml für Sparkle.
# Beide Dateien gehören ins GitHub-Release v<Version> (die App sucht dort nach Updates).
#
# Der geheime Sparkle-Schlüssel liegt nur im Schlüsselbund (Konto „aether“), nie im Repo.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${AETHER_SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${AETHER_NOTARY_PROFILE:-aether}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' Support/Info.plist)"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
SPARKLE=1
if grep -q AETHER_SPARKLE_PUBLIC_KEY Support/Info.plist; then
  echo "⚠ Kein Sparkle-Schlüssel (SUPublicEDKey) – Release ohne automatische Updates, keine appcast.xml."
  SPARKLE=0
fi
APP="build/Aether.app"
DMG="dist/Aether.dmg"

bash build.sh release

# Saubere Kopie außerhalb des Projektordners: Finder/iCloud hängen sonst
# Zusatzattribute an, die eine Developer-ID-Signatur ungültig machen.
mkdir -p dist
STAGE="$(mktemp -d)"
ditto --norsrc --noextattr "$APP" "$STAGE/Aether.app"
xattr -cr "$STAGE/Aether.app"

echo "→ Signiere mit „$IDENTITY“ (Hardened Runtime) …"
# Mitgelieferte Engine-Dateien (x86_64, siehe EngineFixes.swift) – die Notarisierung verlangt
# für jede ausführbare Datei eine Developer-ID-Signatur.
for f in "$STAGE/Aether.app/Contents/Resources/EngineFixes/"*.so; do
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$f"
done
# Sparkle von innen nach außen signieren (so verlangt es die Sparkle-Doku).
SPK="$STAGE/Aether.app/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPK/XPCServices/Installer.xpc"
codesign --force --options runtime --timestamp --sign "$IDENTITY" --preserve-metadata=entitlements "$SPK/XPCServices/Downloader.xpc"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPK/Autoupdate"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$SPK/Updater.app"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$STAGE/Aether.app/Contents/Frameworks/Sparkle.framework"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$STAGE/Aether.app"
codesign --verify --strict --verbose=2 "$STAGE/Aether.app"

echo "→ Erstelle $DMG …"
ln -s /Applications "$STAGE/Programme"
rm -f "$DMG"
hdiutil create -volname "Aether $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

if [ "${SKIP_NOTARIZE:-0}" != "1" ]; then
  echo "→ Notarisiere (dauert meist 1–5 Minuten) …"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"

  echo "→ Prüfe Gatekeeper …"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
fi

if [ "$SPARKLE" = "0" ]; then
  shasum -a 256 "$DMG"
  echo "✓ Fertig: $DMG (ohne appcast.xml)"
  echo "  Veröffentlichen: gh release create v$VERSION $DMG --title \"Aether $VERSION\""
  exit 0
fi

# Sparkle-Update-Liste: erst NACH dem Stapeln signieren, sonst stimmt die Signatur nicht mehr.
echo "→ Signiere das Update für Sparkle …"
SIG="$("$SPARKLE_BIN/sign_update" --account aether "$DMG")"   # sparkle:edSignature="…" length="…"
cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Aether</title>
    <link>https://github.com/9SOfgIHH/aether</link>
    <item>
      <title>Aether $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <link>https://github.com/9SOfgIHH/aether/releases/tag/v$VERSION</link>
      <enclosure url="https://github.com/9SOfgIHH/aether/releases/download/v$VERSION/Aether.dmg" type="application/octet-stream" $SIG/>
    </item>
  </channel>
</rss>
XML

shasum -a 256 "$DMG"
echo "✓ Fertig: $DMG und dist/appcast.xml"
echo "  Veröffentlichen: gh release create v$VERSION $DMG dist/appcast.xml --title \"Aether $VERSION\""

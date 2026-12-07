#!/bin/sh
# Builds dist/Whitespring.app (universal: Apple silicon and Intel) and dist/Whitespring-<version>.dmg.
#
#   scripts/build-app.sh                 ad-hoc signature: for trying it on a few Macs (each one allows it once in
#                                        System Settings → Privacy & Security → «Open Anyway»)
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
#                                        signed with hardened runtime and a secure timestamp; add the three NOTARY_*
#                                        variables to notarize and staple it (an App Store Connect API key):
#   NOTARY_KEY=/path/AuthKey.p8 NOTARY_KEY_ID=… NOTARY_ISSUER=…
#
# No secret is ever written to the repository: the identity lives in the Keychain, the API key in a file you keep.
set -eu
cd "$(dirname "$0")/.."
VERSION=$(cat VERSION)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
DIST=dist
APP="$DIST/Whitespring.app"
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# One binary per architecture, then one universal file (the Command Line Tools cannot build both in one go).
for ARCH in arm64 x86_64; do
  swift build -c release --arch "$ARCH" --product Whitespring
done
lipo -create -output "$APP/Contents/MacOS/Whitespring" \
  ".build/arm64-apple-macosx/release/Whitespring" ".build/x86_64-apple-macosx/release/Whitespring"
strip -x "$APP/Contents/MacOS/Whitespring"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"

# The icon, from the Whitespring mark.
ICONSET="$DIST/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for S in 16 32 128 256; do
  sips -z $S $S Resources/icon-512.png --out "$ICONSET/icon_${S}x${S}.png" >/dev/null
  sips -z $((S * 2)) $((S * 2)) Resources/icon-512.png --out "$ICONSET/icon_${S}x${S}@2x.png" >/dev/null
done
cp Resources/icon-512.png "$ICONSET/icon_512x512.png"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

DMG="$DIST/Whitespring-$VERSION.dmg"
STAGE="$DIST/dmg"
rm -rf "$STAGE" "$DMG" && mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Whitespring" -srcfolder "$STAGE" -format UDZO -fs HFS+ "$DMG"
rm -rf "$STAGE"
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"; fi

if [ -n "${SIGN_IDENTITY:-}" ] && [ -n "${NOTARY_KEY:-}" ]; then
  xcrun notarytool submit "$DMG" --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait
  xcrun stapler staple "$DMG"
fi

echo "$APP ($(du -sh "$APP" | cut -f1))"
echo "$DMG ($(du -h "$DMG" | cut -f1))"

#!/bin/bash
# Crée l'installeur dist/ComptaFactures-<version>.dmg : application universelle (Apple et Intel)
# à glisser dans le dossier Applications.
# Prérequis : Xcode (ou les outils en ligne de commande Xcode avec Swift 5.9+), macOS 13+.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Ressources/Info.plist)"
NOM="ComptaFactures"
DIST="dist"
TRAVAIL="$DIST/travail"
DMG="$DIST/$NOM-$VERSION.dmg"

echo "Compilation universelle (arm64 + x86_64)…"
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -vE '^\[[0-9]+/[0-9]+\]' || true
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf "$TRAVAIL" "$DMG"
APP="$TRAVAIL/$NOM.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/$NOM" "$APP/Contents/MacOS/$NOM"
cp Ressources/Info.plist "$APP/Contents/Info.plist"
echo -n "APPL????" > "$APP/Contents/PkgInfo"

# Signature : « Developer ID Application » si disponible (distribution), sinon ad hoc.
IDENTITE="$(security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)"
if [ -n "$IDENTITE" ]; then
    echo "Signature : $IDENTITE"
    codesign --force --options runtime --timestamp \
        --entitlements /dev/stdin --sign "$IDENTITE" "$APP" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>com.apple.security.automation.apple-events</key><true/>
</dict></plist>
EOF
else
    echo "Signature ad hoc (aucun certificat Developer ID) : au premier lancement sur un autre Mac,"
    echo "il faudra autoriser l'app dans Réglages Système > Confidentialité et sécurité."
    codesign --force --deep --sign - "$APP"
fi
codesign --verify --strict "$APP"

# Contenu du disque : l'application et un raccourci vers Applications.
ln -s /Applications "$TRAVAIL/Applications"
hdiutil create -quiet -volname "$NOM $VERSION" -srcfolder "$TRAVAIL" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$TRAVAIL"

if [ -n "$IDENTITE" ]; then
    codesign --sign "$IDENTITE" --timestamp "$DMG"
    echo "Pour la notarisation : xcrun notarytool submit \"$DMG\" --keychain-profile <profil> --wait && xcrun stapler staple \"$DMG\""
fi

echo
echo "Installeur prêt : $(pwd)/$DMG"

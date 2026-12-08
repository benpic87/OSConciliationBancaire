#!/bin/bash
# Compile l'application et assemble le paquet ComptaFactures.app dans le dossier courant.
# Prérequis : Xcode (ou les outils en ligne de commande Xcode avec Swift 5.9+), macOS 13+.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release 2>&1

BIN="$(swift build -c release --show-bin-path)"
APP="ComptaFactures.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ComptaFactures" "$APP/Contents/MacOS/ComptaFactures"
cp Ressources/Info.plist "$APP/Contents/Info.plist"
echo -n "APPL????" > "$APP/Contents/PkgInfo"

# Signature ad hoc : nécessaire pour que macOS rattache l'autorisation « Automatisation » (Mail) à l'application.
codesign --force --deep --sign - "$APP" 2>&1

echo
echo "Application prête : $(pwd)/$APP"
echo "Lancez-la avec : open \"$APP\""

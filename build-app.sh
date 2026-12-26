#!/bin/zsh
# Compile CadranAgents et produit build/Cadran Agents.app (Command Line Tools suffisent).
# Version : fichier VERSION (ex. 1.1), tag de release v<VERSION>.
# Usage : ./build-app.sh            -> build/Cadran Agents.app
#         ./build-app.sh install    -> copie aussi dans /Applications
#         ./build-app.sh zip        -> build/CadranAgents.zip pour une release, et son SHA-256
#         ./build-app.sh notarize   -> comme zip, après validation par Apple (compte développeur payant)
#
# Signature officielle, facultative (sans elle, signature locale « ad hoc ») :
#   SIGN_IDENTITY="Developer ID Application: Nom (EQUIPE)" ./build-app.sh zip
#   NOTARY_PROFILE=<profil>   profil du trousseau, créé une fois par `xcrun notarytool store-credentials <profil>`
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Cadran Agents.app"
VERSION=$(tr -d '[:space:]' < VERSION)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
if [[ "${1:-}" == "notarize" && ( -z "${SIGN_IDENTITY:-}" || -z "${NOTARY_PROFILE:-}" ) ]]; then
  echo "notarize demande SIGN_IDENTITY et NOTARY_PROFILE (voir l'en-tête de ce script)." >&2
  exit 1
fi
mkdir -p build
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/CadranAgents/*.swift -o build/CadranAgents

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Icône : Resources/AppIcon.icns, regénérée par « CadranAgents --icon <dossier> » puis iconutil.
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Grille de prix livrée avec l'app (remplacée par la liste publiée si celle-ci est plus récente).
cp Resources/prices.json "$APP/Contents/Resources/prices.json"
cp Resources/herdr.png "$APP/Contents/Resources/herdr.png"
# La licence suit chaque copie de l'app.
cp LICENSE.md NOTICE "$APP/Contents/Resources/"
# Langues : la clé est le texte français, le fichier français se déduit donc de l'anglais.
cp -R Resources/en.lproj Resources/fr.lproj "$APP/Contents/Resources/"
sed -E 's/^("([^"\\]|\\.)*") = .*$/\1 = \1;/' Resources/en.lproj/Localizable.strings > "$APP/Contents/Resources/fr.lproj/Localizable.strings"
plutil -lint -s "$APP"/Contents/Resources/*.lproj/*.strings
cp build/CadranAgents "$APP/Contents/MacOS/CadranAgents"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Cadran Agents</string>
  <key>CFBundleDisplayName</key><string>Cadran Agents</string>
  <key>CFBundleIdentifier</key><string>io.github.grafikid-lab.cadran-agents</string>
  <key>CFBundleExecutable</key><string>CadranAgents</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>fr</string></array>
  <key>NSHumanReadableCopyright</key><string>© 2026 grafikid-lab. PolyForm Shield License 1.0.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>To show the exact tab of a session open in Terminal or iTerm2.</string>
</dict>
</plist>
PLIST
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  # Exécution renforcée, exigée par Apple ; la seule exception demandée : piloter Terminal, iTerm2 et Ghostty.
  cat > build/entitlements.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.automation.apple-events</key><true/></dict></plist>
PLIST
  codesign --force --options runtime --timestamp --entitlements build/entitlements.plist --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP" >/dev/null
fi
echo "OK : $APP ($VERSION, build $BUILD)"

if [[ "${1:-}" == "notarize" ]]; then
  ditto -c -k --norsrc --noextattr --keepParent "$APP" build/notarisation.zip
  xcrun notarytool submit build/notarisation.zip --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"   # échoue si Apple a refusé : pas d'archive non validée
  rm -f build/notarisation.zip
fi

if [[ "${1:-}" == "zip" || "${1:-}" == "notarize" ]]; then
  # Archive de release sans attributs étendus ni fichiers AppleDouble (._*), et son empreinte :
  # la mise à jour intégrée refuse un zip sans CadranAgents.zip.sha256 correspondant dans la release.
  rm -f build/CadranAgents.zip build/CadranAgents.zip.sha256
  ditto -c -k --norsrc --noextattr --keepParent "$APP" build/CadranAgents.zip
  (cd build && shasum -a 256 CadranAgents.zip > CadranAgents.zip.sha256)
  cat build/CadranAgents.zip.sha256
  echo "Release : gh release create v$VERSION build/CadranAgents.zip build/CadranAgents.zip.sha256"
fi

if [[ "${1:-}" == "install" ]]; then
  rm -rf "/Applications/Cadran Agents.app"
  cp -R "$APP" /Applications/
  echo "Installé : /Applications/Cadran Agents.app"
fi

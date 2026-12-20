#!/bin/zsh
# Baut die App in Release und packt sie in ein DMG zum Herunterladen, etwa für ein GitHub-Release:
# build/MacMiniDisc-<Version>.dmg mit der App und einem Verweis auf den Ordner „Programme“.
# Die App ist nur ad hoc signiert und nicht notarisiert; wie sie sich trotzdem öffnen lässt,
# steht im README unter „Download“.
# Aufruf aus dem Projektordner: Tools/build-dmg.sh
set -e
Tools/build-app.sh Release
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [[ $BRANCH == main ]]; then
    APP=build/MacMiniDisc.app
else
    APP=build/${BRANCH:t}/MacMiniDisc.app
fi
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $APP/Contents/Info.plist)
DMG=build/MacMiniDisc-$VERSION.dmg

STAGE=$(mktemp -d)
trap 'rm -rf $STAGE' EXIT
ditto $APP $STAGE/MacMiniDisc.app
ln -s /Applications $STAGE/Applications
hdiutil create -volname "MacMiniDisc $VERSION" -srcfolder $STAGE -fs HFS+ -format UDZO -ov $DMG >/dev/null
echo "$DMG ($(du -h $DMG | cut -f1))"

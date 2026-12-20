#!/bin/zsh
# Baut die App des ausgecheckten Branches. Auf main ersetzt sie build/MacMiniDisc.app, auf einem
# Feature-Branch dessen eigene App mit demselben Namen in einem Unterordner, benannt nach dem
# letzten Teil des Branch-Namens (feature/roundup → build/roundup/MacMiniDisc.app). Der Build-Cache
# liegt in build/DerivedData.noindex: Spotlight übergeht Ordner mit .noindex, die Kopie unter
# Build/Products taucht also nicht als weitere App auf.
# Aufruf aus dem Projektordner: Tools/build-app.sh [Release|Debug]   (Standard: Release)
set -e
CONFIG=${1:-Release}
DD=build/DerivedData.noindex
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [[ $BRANCH == main ]]; then
    APP=build/MacMiniDisc.app
else
    APP=build/${BRANCH:t}/MacMiniDisc.app
fi

xcodebuild -project MacMiniDisc.xcodeproj -scheme MacMiniDisc -configuration $CONFIG \
    -destination 'platform=macOS' -derivedDataPath $DD build

rm -rf $APP
mkdir -p ${APP:h}
ditto $DD/Build/Products/$CONFIG/MacMiniDisc.app $APP
echo "$APP ($CONFIG, Build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' $APP/Contents/Info.plist))"

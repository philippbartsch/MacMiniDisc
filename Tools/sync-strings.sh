#!/bin/zsh
# Gleicht die String-Kataloge mit dem Quelltext ab: Neue Texte kommen hinzu, nicht mehr
# verwendete markiert xcstringstool als veraltet („stale“). Xcode tut das beim Bauen selbst,
# xcodebuild nicht. Vorher einmal bauen:
#   xcodebuild -project MacMiniDisc.xcodeproj -scheme MacMiniDisc -derivedDataPath build/DerivedData.noindex build
# Aufruf aus dem Projektordner: Tools/sync-strings.sh [DerivedData-Pfad]
set -e
DD=${1:-build/DerivedData.noindex}
BUILD=$DD/Build/Intermediates.noindex

sync() {
    local catalog=$1 dir=$2
    local files=(${(f)"$(find $dir -name '*.stringsdata' ! -name 'ExtractedAppShortcutsMetadata.stringsdata')"})
    if [[ -z $files[1] ]]; then echo "Keine .stringsdata in $dir – erst bauen."; exit 1; fi
    xcrun xcstringstool sync $catalog --stringsdata $files
    echo "$catalog: $(xcrun xcstringstool print $catalog | grep -c '') Einträge"
}

sync MacMiniDisc/Localizable.xcstrings $BUILD/MacMiniDisc.build/Debug/MacMiniDisc.build
sync Packages/NetMDKit/Sources/NetMDKit/Localizable.xcstrings $BUILD/NetMDKit.build/Debug/NetMDKit-t.build
sync Packages/NetMDKit/Sources/AudioPipeline/Localizable.xcstrings $BUILD/NetMDKit.build/Debug/AudioPipeline-t.build
sync Packages/NetMDKit/Sources/AudioCD/Localizable.xcstrings $BUILD/NetMDKit.build/Debug/AudioCD-t.build

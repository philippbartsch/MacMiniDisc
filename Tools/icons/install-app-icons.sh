#!/bin/zsh
# Übernimmt die drei App-Symbole in das Projekt. Erwartet die randlosen Quadrate mit
# 1024 × 1024 Pixeln aus macminidisc_icons.py:
#   Tools/icons/install-app-icons.sh rauchglas-1024.png klarglas-1024.png retro-1024.png
#
# - MacMiniDisc/AppIcon.icon: Symbol im App-Bundle im Format von Icon Composer, mit Rauchglas.
#   macOS legt selbst die Form der App-Symbole darüber, ohne graues Quadrat.
# - Bilder „AppIconDunkel“, „AppIconHell“ und „AppIconRetro“ im Asset-Katalog: daraus setzt die App
#   das Symbol im Dock und zeigt die Vorschau in den Einstellungen (`AppIconStyle`).
set -e
if [[ $# -ne 3 ]]; then echo "Aufruf: $0 rauchglas-1024.png klarglas-1024.png retro-1024.png"; exit 1; fi
DARK=$1 LIGHT=$2 RETRO=$3
APP=${0:A:h:h:h}/MacMiniDisc

for f in $DARK $LIGHT $RETRO; do
    size=$(sips -g pixelWidth -g pixelHeight $f | awk '/pixel/ {print $2}' | sort -u)
    if [[ $size != 1024 ]]; then echo "$f ist nicht 1024 × 1024 Pixel."; exit 1; fi
done

ICON=$APP/AppIcon.icon
rm -rf $ICON
mkdir -p $ICON/Assets
cp $DARK $ICON/Assets/rauchglas.png
# Eine Ebene ohne Glaseffekte: Das Bild bringt Glanz und Schatten schon mit.
cat > $ICON/icon.json <<'JSON'
{
  "fill" : "automatic",
  "groups" : [
    {
      "layers" : [
        {
          "glass" : false,
          "image-name" : "rauchglas.png",
          "name" : "rauchglas"
        }
      ],
      "shadow" : {
        "kind" : "neutral",
        "opacity" : 0.5
      },
      "specular" : false,
      "translucency" : {
        "enabled" : false,
        "value" : 0.5
      }
    }
  ],
  "supported-platforms" : {
    "squares" : [
      "macOS"
    ]
  }
}
JSON

for pair in "AppIconDunkel:$DARK" "AppIconHell:$LIGHT" "AppIconRetro:$RETRO"; do
    set=$APP/Assets.xcassets/${pair%%:*}.imageset src=${pair#*:}
    rm -rf $set
    mkdir -p $set
    cp $src $set/${${src:t}:r}.png
    print -r -- "{
  \"images\" : [
    { \"filename\" : \"${${src:t}:r}.png\", \"idiom\" : \"universal\" }
  ],
  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }
}" > $set/Contents.json
done
echo "App-Symbole übernommen: AppIcon.icon, AppIconDunkel, AppIconHell, AppIconRetro"

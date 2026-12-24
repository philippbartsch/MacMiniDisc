# App-Symbole

Quelle der drei App-Symbole von MacMiniDisc: eine MiniDisc von oben, randlos, ohne Marken. Auf der
Klappe steht ein eingraviertes „MD“.

- **Rauchglas** (dunkel): Symbol im App-Bundle, Standard.
- **Klarglas** (hell): wählbar in den Einstellungen unter „App-Symbol“; die App setzt es dann zur
  Laufzeit ins Dock (`AppIconStyle`).
- **Retro** (beige): ebenso wählbar. Gehäuse mit Rillen, Regenbogen und orange Klappe in den Farben
  der Darstellung „Retro“ (`Theme.swift`).

## Neu erzeugen

`macminidisc_icons.py` zeichnet alle drei als randlose Quadrate mit 1024 × 1024 Pixeln. Es braucht
numpy und Pillow; die kommen nur in eine vorübergehende Python-Umgebung außerhalb des Projekts:

```sh
python3 -m venv "$TMPDIR/mmd-icons-venv"
"$TMPDIR/mmd-icons-venv/bin/pip" install numpy pillow
"$TMPDIR/mmd-icons-venv/bin/python" -I Tools/icons/macminidisc_icons.py "$TMPDIR/mmd-icons"
Tools/icons/install-app-icons.sh "$TMPDIR/mmd-icons/rauchglas-1024.png" "$TMPDIR/mmd-icons/klarglas-1024.png" "$TMPDIR/mmd-icons/retro-1024.png"
rm -rf "$TMPDIR/mmd-icons-venv" "$TMPDIR/mmd-icons"
```

Mit `--vorschau` schreibt das Skript zusätzlich `app-icons-vorschau.png` (alle Symbole groß und in
128/64/32/16 px, auf hellem und dunklem Grund) und `app-icons-klappe.png` (die Klappe in 1:1).

`install-app-icons.sh` schreibt:

- `MacMiniDisc/AppIcon.icon`: Bundle-Symbol im Format von Icon Composer, eine Ebene ohne
  Glaseffekte. macOS legt selbst die Form der App-Symbole darüber, ohne graues Quadrat.
- `AppIconDunkel`, `AppIconHell` und `AppIconRetro` im Asset-Katalog: die randlosen Originale. Für
  das Dock legt die App sie selbst in die Form der System-Symbole (`IconShape`), weil macOS ein zur
  Laufzeit gesetztes Symbol nicht formt.

## Schriftzug „MD“

- Inter Display Black, gefüllt und eingraviert: dunkle Vertiefung, oben ein Schattenrand, darunter
  eine feine Lichtkante. In Rauchglas und Klarglas gleich, in Retro cremefarben ausgelegt.
- Auf 1,35-fache Höhe und 1,1-fache Breite gestreckt, auf dem sichtbaren Teil der Klappe etwas
  zum Rand hin versetzt.
- Einstellbar über die Parameter `md_*` von `draw()`: Text, Mitte, Höhe, Breite, Streckung.
  `md_filled=False` zeichnet nur die Kontur; dafür braucht das Skript zusätzlich scipy. Retro hat
  nur `md_center`, an `draw_retro()`.
- `fonts/InterDisplay-Black-MD.otf` enthält nur die Buchstaben M, D und H (H misst die Versalhöhe)
  aus [Inter](https://github.com/rsms/inter), lizenziert unter der SIL Open Font License 1.1
  (`fonts/OFL.txt`).

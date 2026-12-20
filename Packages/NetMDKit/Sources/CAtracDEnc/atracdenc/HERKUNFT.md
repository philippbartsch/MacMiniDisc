# atracdenc (Auszug)

Dieser Ordner enthält unveränderte Dateien aus **atracdenc**, dem freien ATRAC-Encoder von
Daniil Cherednik und Mitwirkenden:

- Quelle: <https://github.com/dcherednik/atracdenc>
- Commit: `cb170709f836cb43dc0312455188c791159d81dc` (master, 8. September 2026)
- Lizenz: GNU Lesser General Public License 2.1 oder später, siehe `LICENSE`

Übernommen sind nur die Dateien, die der ATRAC3-Encoder (`TAtrac3Encoder`) braucht. Die Pfade
unter `src/` entsprechen denen im Original. `atrac/at1/atrac1.cpp` und
`atrac/at3p/at3p_tables.cpp` sind nur dabei, weil `atrac/atrac_scale.cpp` seine Skalierer auch
für ATRAC1 und ATRAC3plus ausprägt und deren Tabellen braucht. Nicht übernommen sind das
Kommandozeilenprogramm, Dateiformate (WAV, OMA, AEA, RIFF, RM), der Decoder, ATRAC1- und
ATRAC3plus-Encoder, libgha und die Tests.

Enthaltene Fremdteile mit eigener Lizenz (Hinweise jeweils im Dateikopf):

- `src/lib/fft/kissfft_impl/`: KISS FFT von Mark Borgerding, BSD-3-Clause
- `src/atrac/at3p/ff/atrac3plus_data.h`: aus FFmpeg, Maxim Poliakovski, LGPL-2.1 oder später

MacMiniDisc ruft den Encoder über die eigene C-Schnittstelle in `../include/CAtracDEnc.h`
(`../LPEncoder.cpp`) auf.

## Aktualisieren

1. atracdenc klonen und den gewünschten Commit auschecken.
2. Die Dateien unter `src/` durch die gleichnamigen aus dem Original ersetzen. Neue
   Abhängigkeiten zeigt `clang++ -std=c++17 -MM -Isrc -Isrc/lib -Isrc/lib/fft/kissfft_impl` für
   die `.cpp`-Dateien.
3. Commit und Datum oben anpassen, `swift test` laufen lassen.

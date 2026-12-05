#!/bin/bash
# Turns every song folder in a Keyfall library that has score.pdf but no song.json into a playable song.
# Usage: tools/convert_pending.sh "<library folder>"   (iCloud: ~/Library/Mobile Documents/com~apple~CloudDocs/Keyfall)
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="$HERE/.bin/pdf2song"
if [ ! -x "$BIN" ]; then
  swiftc -O -o "$BIN" "$HERE/cli/main.swift" "$HERE/../Keyfall/Convert/Rational.swift" "$HERE/../Keyfall/Convert/PDFVectors.swift" \
    "$HERE/../Keyfall/Convert/MuseScorePDF.swift" "$HERE/../Keyfall/Model/Song.swift"
fi
for dir in "$1"/*/; do
  [ -f "$dir/score.pdf" ] && [ ! -f "$dir/song.json" ] || continue
  echo "== $dir"
  "$BIN" "$dir/score.pdf" "$dir/song.json" || echo "could not convert, read it by eye"
done

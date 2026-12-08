#!/bin/bash
# Runs every wetool command over a corpus of synthetic, randomly damaged TEX and PKG files and
# counts the exit codes. Anything other than 0 (success) or 1 (a reported error) is a crash or a hang.
#
# Usage: Scripts/fuzz-wetool.sh <work dir> [damaged copies per seed file, default 60]
# The work dir is created and filled with small files; remove it afterwards. Build wetool first
# (tools/with-build-lock.sh swift build -j 2). Nothing is compiled here.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:?usage: fuzz-wetool.sh <work dir> [count]}"
COUNT="${2:-60}"
TOOL="$HERE/.build/debug/wetool"
[ -x "$TOOL" ] || { echo "build wetool first: $TOOL is missing" >&2; exit 2; }
mkdir -p "$WORK/corpus" "$WORK/out"
python3 -I "$HERE/Scripts/make-damaged-corpus.py" "$WORK/corpus" "$COUNT" || exit 2
CODES="$WORK/codes.txt"
: > "$CODES"
# perl's alarm ends a command that hangs; it then exits with 142. The first argument is the label
# under which the exit code is counted.
run() { local label="$1"; shift; perl -e 'alarm 20; exec @ARGV' "$TOOL" "$@" >/dev/null 2>&1; echo "$? $label" >> "$CODES"; }
cd "$WORK/corpus" || exit 2
for f in *.tex; do
  run "tex info" tex info "$f"
  run "tex png" tex png "$f" "$WORK/out/o.png"
  run "tex png --frame" tex png "$f" "$WORK/out/o.png" --frame 1
  run "tex payload" tex payload "$f" "$WORK/out/o.bin"
done
for f in *.pkg; do
  run "pkg list" pkg list "$f"
  run "scan" scan "$f"
  rm -rf "$WORK/out/x"
  run "pkg extract" pkg extract "$f" "$WORK/out/x"
done
sort "$CODES" | uniq -c
BAD="$(grep -cv '^[01] ' "$CODES")"
echo "runs: $(wc -l < "$CODES" | tr -d ' ')   crashes or hangs: $BAD"
[ "$BAD" -eq 0 ]

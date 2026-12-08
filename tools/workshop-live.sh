#!/bin/bash
# The live shape check of the Workshop catalogue (increment 11 contract, "tools and bundle").
# It asks Steam's PUBLIC Workshop pages a handful of questions, signed out, and prints which of
# the keys and pieces the catalogue's parsers stand on are there. Run it before a merge, and
# whenever the window shows «Steam изменил формат страницы Мастерской».
#
#   tools/workshop-live.sh [--out <folder>] [--save-pages] [--requests N] [--pace S] [--bin <driftglass-library>]
#
#   --out         where the report goes (default: content/reports/workshop-live-<date-time>, git-ignored)
#   --save-pages  also keep the replies in <out>/pages, to read them again with
#                 `driftglass-library workshop parse browse|item|author <file>` without asking Steam twice
#   --requests    at most this many requests (1 to 12; default 12; a healthy run needs 8, the rest
#                 is room for a second try after HTTP 429 or 5xx)
#   --pace        seconds between the starts of two requests (1.5 or more; default 1.5)
#   --bin         the driftglass-library to use (default: the debug build of Packages/LibraryKit,
#                 built through tools/with-build-lock.sh when it is missing)
#
# What it does, and what it never does:
#   - at most 12 requests, at least 1.5 s apart: GET steamcommunity.com (four browse queries, the
#     item page and the author page of the first result, the item page of an approved preset) and
#     one POST to api.steampowered.com (GetPublishedFileDetails for the first result and for an id
#     that does not exist);
#   - every browse query requires the tags Approved and Everyone and excludes Questionable and
#     Mature; the item and author pages are those of the first result of such a query;
#   - texts only: no picture is fetched;
#   - signed out: no cookie, no key, no account; nothing of this Mac, its user or his library is
#     sent; no library, no Steam folder and no steam:// address is opened; Steam is not started.
#
# Exit code: 0 every step ok; 2 a step failed (the report says which key or piece is missing);
# 5 Steam could not be reached at all; 64 wrong usage.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT=""; SAVE=0; REQUESTS=12; PACE=1.5; BIN=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --out) OUT="${2:?}"; shift 2 ;;
    --save-pages) SAVE=1; shift ;;
    --requests) REQUESTS="${2:?}"; shift 2 ;;
    --pace) PACE="${2:?}"; shift 2 ;;
    --bin) BIN="${2:?}"; shift 2 ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "workshop-live: unknown option $1" >&2; exit 64 ;;
  esac
done
if [ -z "$BIN" ]; then
  BIN="$ROOT/Packages/LibraryKit/.build/debug/driftglass-library"
  if [ ! -x "$BIN" ]; then
    echo "workshop-live: building driftglass-library (debug) through the build lock" >&2
    (cd "$ROOT/Packages/LibraryKit" && "$ROOT/tools/with-build-lock.sh" swift build -j 2 --product driftglass-library) >&2 || { echo "workshop-live: the build failed" >&2; exit 1; }
  fi
fi
[ -x "$BIN" ] || { echo "workshop-live: $BIN is not an executable" >&2; exit 1; }
[ -n "$OUT" ] || OUT="$ROOT/content/reports/workshop-live-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT" || exit 1

# The check opens no library. Should a later change make it try, it finds an empty throw-away
# place, never the owner's library or his Steam folder.
EMPTY="$(mktemp -d "${TMPDIR:-/tmp}/dg-wslive-XXXXXX")" || exit 1
trap 'rm -rf "$EMPTY"' EXIT

ARGS=(workshop check --requests "$REQUESTS" --pace "$PACE" --report-json "$OUT/report.json")
[ "$SAVE" = 1 ] && ARGS+=(--save-pages "$OUT/pages")
echo "workshop-live: at most $REQUESTS signed-out requests, $PACE s apart; Approved and Everyone only; texts only"
DRIFTGLASS_LIBRARY_ROOT="$EMPTY/library" DRIFTGLASS_STEAM_ROOT="$EMPTY/steam" "$BIN" "${ARGS[@]}" 2> "$OUT/errors.txt" | tee "$OUT/report.txt"
STATUS=${PIPESTATUS[0]}
[ -s "$OUT/errors.txt" ] && cat "$OUT/errors.txt" >&2
echo "workshop-live: exit $STATUS; report in $OUT"
exit "$STATUS"

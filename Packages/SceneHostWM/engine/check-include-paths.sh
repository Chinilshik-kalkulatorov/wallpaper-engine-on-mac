#!/bin/bash
# Proves, from the build.ninja a configure of the engine wrote, that no compile step of the engine
# can find a header of Homebrew in place of one of vendor/_build/static (increment 8).
#
#   engine/check-include-paths.sh <build.ninja> <static include dir> [<allowed dir> ...]
#
# Every include directory of every compile step (-I, -isystem, -iquote, -idirafter, -F,
# -iframework, in the INCLUDES and FLAGS of each edge) is read. A directory under /opt/homebrew or
# /usr/local fails the check unless it is one of the allowed directories (build-engine.sh allows
# only the include folder of the nlohmann-json keg, which holds nothing but nlohmann/). Until the
# review of increment 8, nlohmann_json's imported target added `-isystem /opt/homebrew/include` to
# 78 compile steps ahead of the static include folder, so ScriptEngine.cpp took Homebrew's
# quickjs.h and WPTexImageParser.cpp Homebrew's lz4.h. At least one step must name the static
# include folder.
#
# Prints one line per offending directory and step, then a summary. Exit 0 when nothing offends,
# 1 when something does, 64 on wrong arguments.
set -euo pipefail

[ "$#" -ge 2 ] || { echo "usage: check-include-paths.sh <build.ninja> <static include dir> [<allowed dir> ...]" >&2; exit 64; }
NINJA="$1"; STATIC_INCLUDE="$2"; shift 2
[ -f "$NINJA" ] || { echo "check-include-paths: no file $NINJA" >&2; exit 64; }
ALLOWED="$*"

awk -v static="$STATIC_INCLUDE" -v allowed="$ALLOWED" '
  BEGIN {
    n = split(allowed, list, " ")
    for (i = 1; i <= n; i++) { a = list[i]; sub(/\/+$/, "", a); ok[a] = 1 }
    sub(/\/+$/, "", static)
    bad = 0; steps = 0; with_static = 0
  }
  function judge(dir) {
    sub(/\/+$/, "", dir)
    if (dir == static) { seen_static = 1; return }
    if ((dir ~ /^\/opt\/homebrew(\/|$)/ || dir ~ /^\/usr\/local(\/|$)/) && !(dir in ok)) {
      printf "HOMEBREW INCLUDE: %s in the compile step of %s\n", dir, source
      bad++
    }
  }
  function finish() { if (compiling) { steps++; if (seen_static) with_static++ } }
  /^build / {
    finish()
    compiling = 0; seen_static = 0; source = ""
    # build <outputs>: <rule> <inputs> ...: a compile rule of CMake is named *_COMPILER__*
    if (match($0, /: [A-Za-z0-9_.+-]*COMPILER__[A-Za-z0-9_.+-]* /)) {
      compiling = 1
      rest = substr($0, RSTART + RLENGTH)
      split(rest, parts, " ")
      source = parts[1]
    }
    next
  }
  compiling && /^  (INCLUDES|FLAGS) = / {
    line = $0
    sub(/^  (INCLUDES|FLAGS) = /, "", line)
    count = split(line, word, " ")
    for (i = 1; i <= count; i++) {
      w = word[i]
      if (w == "-I" || w == "-isystem" || w == "-iquote" || w == "-idirafter" || w == "-F" || w == "-iframework") {
        if (i < count) { judge(word[i + 1]); i++ }
      } else if (w ~ /^-isystem./) { judge(substr(w, 9)) }
      else if (w ~ /^-iquote./) { judge(substr(w, 8)) }
      else if (w ~ /^-idirafter./) { judge(substr(w, 11)) }
      else if (w ~ /^-iframework./) { judge(substr(w, 12)) }
      else if (w ~ /^-I./) { judge(substr(w, 3)) }
      else if (w ~ /^-F./) { judge(substr(w, 3)) }
    }
  }
  END {
    finish()
    if (with_static == 0) { print "NO STEP names the static include folder " static; bad++ }
    printf "include paths: %d compile steps read, %d of them name %s, %d Homebrew include directories outside the allowed ones\n", steps, with_static, static, (with_static == 0 ? bad - 1 : bad)
    exit (bad > 0 ? 1 : 0)
  }
' "$NINJA"

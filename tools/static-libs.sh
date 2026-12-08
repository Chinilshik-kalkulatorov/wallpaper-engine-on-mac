#!/bin/bash
# Builds the static libraries the two scene hosts link, so that neither host loads anything of
# Homebrew at run time (docs/02-architecture.md, "Increment 8 contract: packaging", section
# "Static libraries for the scene hosts").
#
#   tools/static-libs.sh            build what is missing (a second run builds nothing)
#   tools/static-libs.sh --check    print what is there; verify every downloaded archive against the
#                                   SHA-256 recorded for it, every built .a, header and licence text
#                                   against manifest.sha256, every stamp against provenance.tsv, and
#                                   Homebrew's SPIRV-Cross against its line; exit 0 only when all holds
#   tools/static-libs.sh --clean    remove what this script built (vendor/_build/static, except
#                                   the downloaded archives in downloads/); nothing else
#
# What comes from where (all into vendor/_build/static, which git ignores):
#   brotli, quickjs-ng, glslang, SPIRV-Tools and SPIRV-Headers: the release archive the Homebrew
#     formula names (`brew info --json=v2 <formula>`), downloaded over https from the project's own
#     repository on github.com and checked against the SHA-256 the formula records (a mismatch
#     stops everything, the file is deleted), unpacked into a new folder of its own under src/,
#     built from outside with CMake and Ninja (static, Release, position independent, the minimum
#     system of the bundle, -j 3, every configure and build through tools/with-build-lock.sh),
#     installed into lib/ and include/. No script of an archive is run except by its own CMake
#     build (SPIRV-Tools generates tables with Python from there).
#   lz4 and libpng: Homebrew's own static archives (liblz4.a, libpng16.a) and headers, copied.
#   SPIRV-Cross: not copied. The mirage host links Homebrew's static archives of it through the
#     module map of vendor/mirage, as before; it is recorded here because its code is in the host.
#
# Versions: the ones the bundle carried as dynamic libraries until increment 7. Where Homebrew no
# longer names that release, the formula's release is built and PROVENANCE.md says so (brotli:
# the bundle had 1.1.0, the formula names 1.2.1).
#
# Next to the libraries: licenses/<library>-LICENSE*.txt (the licence texts), provenance.tsv (one
# line per library: name, version, URL or source file, SHA-256, licence, note; no dates, so the
# engine build can take it as part of its fingerprint) and PROVENANCE.md (the same for people,
# with the configure arguments). tools/build-app.sh copies both into Contents/Resources/Licenses.
# manifest.sha256: the SHA-256 of every archive, header and licence text here and of Homebrew's
# SPIRV-Cross archives and headers. provenance.tsv and manifest.sha256 are removed when a run starts
# and written only at its end, so a run that stops half way leaves --check failing.
#
# A library's stamp (stamps/<name>) holds its version, SHA-256, minimum system, CMake arguments and
# the stamps of the libraries it is compiled against (SPIRV-Tools: SPIRV-Headers; glslang: both),
# so a new SPIRV-Tools builds glslang again.
#
# The minimum system is the bundle's: the highest macOS that a Package.swift of a program the
# bundle carries declares (tools/build-app.sh takes the highest minos of those programs; each one's
# minos is its package's platform). DRIFTGLASS_STATIC_MIN_SYSTEM overrides it.
#
# Bash 3.2. Do NOT wrap this script in the build lock: it takes the lock for each library itself.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/vendor/_build/static"
LOCK="$ROOT/tools/with-build-lock.sh"
SELF="$ROOT/tools/static-libs.sh"
JOBS=3
MIN_FREE_GIB=6
BREW=/opt/homebrew
PYTHON="$BREW/opt/python@3.10/bin/python3.10"
CC=/usr/bin/clang
CXX=/usr/bin/clang++
# The libraries in build order (SPIRV-Tools needs the headers, glslang needs SPIRV-Tools).
DOWNLOADED="spirv-headers spirv-tools glslang brotli quickjs-ng"
COPIED="lz4 libpng"

say() { echo "[static-libs] $*" >&2; }
die() { say "error: $*"; exit 1; }
free_gib() { df -g /System/Volumes/Data | awk 'NR==2 {print $4}'; }

# --- What each library is ------------------------------------------------------------------------
# lib_info <name> sets: REPO (github owner/name), BUNDLED (the version the bundle carried),
# ARCHIVES (the .a files under lib/ it must leave), HEADERS (headers under include/ it must leave),
# LICENSES ("<file in the source> ..." for downloads, absolute paths for copies), SPDX (from the
# formula), CMAKE_ARGS (beyond the common ones), DEPENDS (the libraries of this script it is
# compiled against: their stamps are part of its stamp, so a new SPIRV-Headers rebuilds SPIRV-Tools
# and glslang, a new SPIRV-Tools rebuilds glslang), LICENSE_MARK (a phrase its licence text must
# contain, beyond a copyright notice).
lib_info() {
  REPO=""; BUNDLED=""; ARCHIVES=""; HEADERS=""; LICENSES=""; CMAKE_ARGS=""; DEPENDS=""; LICENSE_MARK=""
  case "$1" in
    spirv-headers)
      REPO="KhronosGroup/SPIRV-Headers"; BUNDLED="none"
      HEADERS="spirv/unified1/spirv.hpp spirv/unified1/spirv.h spirv/unified1/spirv.core.grammar.json"
      LICENSES="LICENSE"
      CMAKE_ARGS="-DSPIRV_HEADERS_ENABLE_TESTS=OFF -DSPIRV_HEADERS_ENABLE_INSTALL=ON" ;;
    spirv-tools)
      REPO="KhronosGroup/SPIRV-Tools"; BUNDLED="1.4.363.0"
      ARCHIVES="libSPIRV-Tools.a libSPIRV-Tools-opt.a"
      HEADERS="spirv-tools/libspirv.h spirv-tools/libspirv.hpp spirv-tools/optimizer.hpp"
      LICENSES="LICENSE"
      DEPENDS="spirv-headers"
      # The headers come from our own SPIRV-Headers source, not from Homebrew's.
      CMAKE_ARGS="-DSPIRV-Headers_SOURCE_DIR=@SRC_spirv-headers@ -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON -DSPIRV_WERROR=OFF -DSPIRV_TOOLS_BUILD_STATIC=ON -DPython3_EXECUTABLE=$PYTHON" ;;
    glslang)
      REPO="KhronosGroup/glslang"; BUNDLED="16.6.0"
      ARCHIVES="libglslang.a libglslang-default-resource-limits.a"
      HEADERS="glslang/Include/glslang_c_interface.h glslang/Public/resource_limits_c.h glslang/Public/ShaderLang.h"
      LICENSES="LICENSE.txt"
      # Compiled with ENABLE_OPT against SPIRV-Tools' C++ headers (optimizer.hpp, libspirv.hpp).
      DEPENDS="spirv-headers spirv-tools"
      # As Homebrew's formula builds it (the optimizer on, SPIRV-Tools found outside), less the
      # command-line programs and the tests, which no host needs.
      CMAKE_ARGS="-DBUILD_EXTERNAL=OFF -DALLOW_EXTERNAL_SPIRV_TOOLS=ON -DENABLE_OPT=ON -DENABLE_CTEST=OFF -DGLSLANG_TESTS=OFF -DENABLE_GLSLANG_BINARIES=OFF" ;;
    brotli)
      REPO="google/brotli"; BUNDLED="1.1.0"
      ARCHIVES="libbrotlicommon.a libbrotlidec.a"
      HEADERS="brotli/decode.h brotli/types.h brotli/port.h brotli/shared_dictionary.h"
      LICENSES="LICENSE"
      CMAKE_ARGS="-DBROTLI_DISABLE_TESTS=ON -DBROTLI_BUILD_TOOLS=OFF" ;;
    quickjs-ng)
      REPO="quickjs-ng/quickjs"; BUNDLED="0.18.0"
      ARCHIVES="libqjs.a"
      HEADERS="quickjs.h"
      LICENSES="LICENSE"
      # Homebrew's formula adds quickjs-libc (std and os modules: files, processes) to the
      # library; the engine never uses it, so it is left out here.
      CMAKE_ARGS="-DQJS_BUILD_LIBC=OFF -DQJS_BUILD_EXAMPLES=OFF" ;;
    lz4)
      BUNDLED="1.10.0"
      ARCHIVES="liblz4.a"
      HEADERS="lz4.h lz4hc.h lz4frame.h"
      # Homebrew's keg holds only the repository's summary ("lib uses BSD 2-Clause, ..."), without
      # the notice and the conditions. The licence of lib/ (what liblz4.a is made of) is the header
      # comment of lz4.h: the copyright line and the BSD 2-Clause text. Written by write_licence.
      LICENSES="lz4.h-header $BREW/opt/lz4/LICENSE"
      LICENSE_MARK="Redistribution and use in source and binary forms" ;;
    libpng)
      BUNDLED="1.6.59"
      ARCHIVES="libpng16.a"
      HEADERS="png.h pngconf.h pnglibconf.h libpng16/png.h libpng16/pngconf.h libpng16/pnglibconf.h"
      LICENSES="$BREW/opt/libpng/LICENSE" ;;
    *) die "no such library: $1" ;;
  esac
}

# The minimum system of the bundle: the highest `.macOS(...)` that the manifests of the packages
# whose programs it carries declare.
min_system() {
  if [ -n "${DRIFTGLASS_STATIC_MIN_SYSTEM:-}" ]; then echo "$DRIFTGLASS_STATIC_MIN_SYSTEM"; return; fi
  local manifest found best=""
  for manifest in DriftglassApp WallpaperAgent SceneHostMirage SceneHostWM; do
    [ -f "$ROOT/Packages/$manifest/Package.swift" ] || continue
    # .macOS("26.0") or .macOS(.v15) / .macOS(.v14_4)
    found="$(sed -n 's/.*\.macOS("\([0-9.]*\)").*/\1/p; s/.*\.macOS(\.v\([0-9_]*\)).*/\1/p' "$ROOT/Packages/$manifest/Package.swift" | head -1 | tr '_' '.')"
    [ -n "$found" ] || continue
    case "$found" in *.*) ;; *) found="$found.0" ;; esac
    if [ -z "$best" ] || [ "$(printf '%s\n%s\n' "$best" "$found" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$found" ]; then
      best="$found"
    fi
  done
  [ -n "$best" ] || die "no platform found in the manifests under Packages/"
  echo "$best"
}

# formula_field <formula> <key path>: one value of Homebrew's formula (JSON API, read through plutil).
FORMULA_CACHE=""
formula_json() {
  local file="$FORMULA_CACHE/$1.json"
  if [ ! -s "$file" ]; then
    HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 "$BREW/bin/brew" info --json=v2 "$1" > "$file" 2>/dev/null \
      || die "brew info --json=v2 $1 failed"
  fi
  echo "$file"
}
formula_field() { plutil -extract "formulae.0.$2" raw -o - "$(formula_json "$1")" 2>/dev/null; }

# The common CMake arguments of every library.
common_cmake_args() {
  echo "-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=$CC -DCMAKE_CXX_COMPILER=$CXX" \
       "-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$1" \
       "-DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_C_FLAGS=-fPIC -DCMAKE_CXX_FLAGS=-fPIC -DBUILD_SHARED_LIBS=OFF" \
       "-DCMAKE_INSTALL_PREFIX=$S -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_INCLUDEDIR=include -DCMAKE_PREFIX_PATH=$S" \
       "-DCMAKE_IGNORE_PREFIX_PATH=$BREW;/usr/local -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF -DCMAKE_FIND_FRAMEWORK=NEVER"
}

# The environment of a build: Homebrew's cmake and ninja are tools only; no pkg-config file and no
# library of Homebrew is found (PKG_CONFIG_LIBDIR is ours alone).
build_env() {
  env -i HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" LANG=C LC_ALL=C ZERO_AR_DATE=1 \
    PATH="$BREW/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    PKG_CONFIG_LIBDIR="$S/lib/pkgconfig" PKG_CONFIG_PATH="" \
    "$@"
}

# The line a library leaves in its stamp: what it was built from and how, and the stamps of the
# libraries it is compiled against (DEPENDS). A library whose stamp says the same and whose files
# are all there is not built again; one whose dependency was built anew is built again too.
stamp_line() {  # <name> <version> <sha256> <target> <cmake args> [<DEPENDS>]
  local after="" dep
  for dep in ${6:-}; do
    [ -f "$S/stamps/$dep" ] || die "$1: the stamp of $dep, which it is compiled against, is missing"
    after="$after,$dep:$(shasum -a 256 < "$S/stamps/$dep" | cut -c1-16)"
  done
  printf '%s %s %s target=%s config=%s%s\n' "$1" "$2" "$3" "$4" "$(printf '%s' "$5" | shasum -a 256 | cut -c1-16)" \
    "${after:+ after=${after#,}}"
}

# The licence text of a library into licenses/<name>-LICENSE.txt (<name>-<file>.txt for a
# download). <source> is a file, or "lz4.h-header": the header comment of the copied lz4.h (the
# copyright notice and the BSD 2-Clause text of lz4's lib/).
write_copied_licence() {  # <name> <keg> <sources...>
  local name="$1" keg="$2" out="$S/licenses/$1-LICENSE.txt" source first=1
  shift 2
  : > "$out.new"
  for source in "$@"; do
    [ "$first" = "1" ] || printf '\n----------------------------------------------------------------------\n\n' >> "$out.new"
    first=0
    case "$source" in
      lz4.h-header)
        [ -f "$keg/include/lz4.h" ] || die "$name: no lz4.h in $keg/include to take the licence from"
        echo "The licence of lz4's lib/ (liblz4.a), from the header comment of lz4.h $(basename "$keg"):" >> "$out.new"
        echo >> "$out.new"
        awk '{ print } /\*\// { exit }' "$keg/include/lz4.h" >> "$out.new" ;;
      *)
        [ -f "$source" ] || die "$name: no licence file $source"
        [ "$source" = "$BREW/opt/lz4/LICENSE" ] && printf "The repository's own summary of its licences (%s):\n\n" "$source" >> "$out.new"
        cat "$source" >> "$out.new" ;;
    esac
  done
  mv "$out.new" "$out"
}

# The manifest of what the hosts are compiled against and link: a SHA-256 of every archive of
# every library, every header under include/, every licence text, and Homebrew's SPIRV-Cross
# archives and headers (linked in place by the mirage host). --check recomputes all of it.
write_manifest() {  # <spirv-cross keg>
  local name file
  {
    for name in $DOWNLOADED $COPIED; do
      lib_info "$name"
      for file in $ARCHIVES; do (cd "$S" && shasum -a 256 "lib/$file"); done
    done
    (cd "$S" && find include licenses -type f | LC_ALL=C sort | while IFS= read -r file; do shasum -a 256 "$file"; done)
    for file in "$1"/lib/libspirv-cross-*.a; do shasum -a 256 "$file"; done
    find "$1/include/spirv_cross" -type f | LC_ALL=C sort | while IFS= read -r file; do shasum -a 256 "$file"; done
  } > "$S/manifest.sha256.new"
  mv "$S/manifest.sha256.new" "$S/manifest.sha256"
}

# The CMake arguments of a downloaded library beyond the common ones, and the stamp a build of it
# would leave now (after lib_info and with the formula's version and SHA-256).
cmake_args_of() { echo "$CMAKE_ARGS" | sed "s|@SRC_spirv-headers@|$S/src/spirv-headers-$(formula_field spirv-headers versions.stable)|g"; }
download_stamp() {  # <name> <version> <sha256> <target>
  stamp_line "$1" "$2" "$3" "$4" "$(common_cmake_args "$4") $(cmake_args_of)" "$DEPENDS"
}

products_present() {  # <name>: every .a and header of it is there
  local file
  lib_info "$1"
  for file in $ARCHIVES; do [ -f "$S/lib/$file" ] || return 1; done
  for file in $HEADERS; do [ -f "$S/include/$file" ] || return 1; done
  return 0
}

# --- Internal: one library's configure, build and install, run under the build lock --------------
if [ "${1:-}" = "--build-one" ]; then
  name="$2"; src="$3"; target="$4"; args="$5"
  logs="$S/logs"
  mkdir -p "$logs"
  [ "$(free_gib)" -ge "$MIN_FREE_GIB" ] || die "only $(free_gib) GiB free, need $MIN_FREE_GIB"
  rm -rf "$S/build/$name"
  # shellcheck disable=SC2086
  build_env cmake -S "$src" -B "$S/build/$name" $(common_cmake_args "$target") $args > "$logs/$name-configure.log" 2>&1 \
    || { tail -30 "$logs/$name-configure.log" >&2; die "$name: configure failed (log: $logs/$name-configure.log)"; }
  build_env cmake --build "$S/build/$name" -j "$JOBS" > "$logs/$name-build.log" 2>&1 \
    || { tail -40 "$logs/$name-build.log" >&2; die "$name: build failed (log: $logs/$name-build.log)"; }
  build_env cmake --install "$S/build/$name" > "$logs/$name-install.log" 2>&1 \
    || { tail -30 "$logs/$name-install.log" >&2; die "$name: install failed (log: $logs/$name-install.log)"; }
  exit 0
fi

# --- --clean -------------------------------------------------------------------------------------
if [ "${1:-}" = "--clean" ]; then
  [ "$#" -eq 1 ] || die "--clean takes no further argument"
  for part in src build build-support lib include share bin logs stamps licenses provenance.tsv manifest.sha256 PROVENANCE.md min-system; do
    if [ -e "$S/$part" ]; then rm -rf "${S:?}/$part"; say "removed vendor/_build/static/$part"; fi
  done
  say "kept vendor/_build/static/downloads (the verified archives; delete it by hand to download again)"
  exit 0
fi

# --- --check -------------------------------------------------------------------------------------
# Recomputes everything rather than trusting the files that say what was built: the SHA-256 of
# every archive, header and licence against manifest.sha256, every stamp against provenance.tsv
# (both are written only at the end of a run that went through, and removed at its start, so an
# interrupted run leaves this failing), and Homebrew's SPIRV-Cross against its provenance line.
if [ "${1:-}" = "--check" ]; then
  [ "$#" -eq 1 ] || die "--check takes no further argument"
  [ -f "$S/provenance.tsv" ] || { say "nothing complete: vendor/_build/static/provenance.tsv is missing (never built, or the last run did not finish: run tools/static-libs.sh)"; exit 1; }
  [ -f "$S/manifest.sha256" ] || { say "nothing complete: vendor/_build/static/manifest.sha256 is missing (run tools/static-libs.sh)"; exit 1; }
  target="$(min_system)"
  bad=0
  minos_bad=0
  # Every line of the manifest that does not verify ("<path>: FAILED", or a missing file).
  manifest_failures="$(cd "$S" && shasum -a 256 -c manifest.sha256 2>&1 | grep -v ': OK$' || true)"
  in_manifest() { awk -v p="$1" '{ sub(/^[0-9a-f]+  /, "") } $0 == p { found = 1 } END { exit !found }' "$S/manifest.sha256"; }
  failed_in_manifest() { printf '%s\n' "$manifest_failures" | grep -qF "$1:"; }
  printf '%-14s %-10s %-9s %s\n' "library" "version" "state" "what was checked"
  for name in $DOWNLOADED $COPIED; do
    lib_info "$name"
    line="$(awk -F '\t' -v n="$name" '$1 == n' "$S/provenance.tsv")"
    if [ -z "$line" ]; then printf '%-14s %-10s %-9s %s\n' "$name" "-" "MISSING" "no line in provenance.tsv"; bad=1; continue; fi
    version="$(printf '%s' "$line" | cut -f2)"; origin="$(printf '%s' "$line" | cut -f3)"; sha="$(printf '%s' "$line" | cut -f4)"
    notes=""; state="ok"
    case " $DOWNLOADED " in
      *" $name "*)
        archive="$S/downloads/$name-$version.tar.gz"
        if [ ! -f "$archive" ]; then state="BAD"; notes="archive missing"
        elif [ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" != "$sha" ]; then state="BAD"; notes="archive SHA-256 differs from the recorded one"
        else notes="archive SHA-256 ok"; fi ;;
      *)
        copy="$S/lib/$(echo "$ARCHIVES" | cut -d' ' -f1)"
        if [ ! -f "$copy" ]; then state="BAD"; notes="copy missing"
        elif [ "$(shasum -a 256 "$copy" | cut -d' ' -f1)" != "$sha" ]; then state="BAD"; notes="copy SHA-256 differs from the recorded one"
        else notes="copy SHA-256 ok (from $origin)"; fi ;;
    esac
    # The stamp says what was really built or copied last; it must be what provenance.tsv names.
    stamp_head="$(cut -d' ' -f1-3 "$S/stamps/$name" 2>/dev/null || true)"
    if [ "$stamp_head" != "$name $version $sha" ]; then
      state="BAD"; notes="$notes; stamps/$name says \"${stamp_head:-nothing}\", provenance.tsv \"$name $version $sha\""
    else notes="$notes; stamp agrees"; fi
    missing=""
    for file in $ARCHIVES; do [ -f "$S/lib/$file" ] || missing="$missing lib/$file"; done
    for file in $HEADERS; do [ -f "$S/include/$file" ] || missing="$missing include/$file"; done
    if [ -n "$missing" ]; then state="BAD"; notes="$notes; missing:$missing"
    else notes="$notes; $(echo $ARCHIVES | wc -w | tr -d ' ') .a and $(echo $HEADERS | wc -w | tr -d ' ') headers present"; fi
    # Every archive and header of it is the one the manifest recorded at the end of the last run.
    changed=""
    for file in $ARCHIVES; do
      in_manifest "lib/$file" || { changed="$changed lib/$file (not in the manifest)"; continue; }
      failed_in_manifest "lib/$file" && changed="$changed lib/$file"
    done
    for file in $HEADERS; do failed_in_manifest "include/$file" && changed="$changed include/$file"; done
    if [ -n "$changed" ]; then state="BAD"; notes="$notes; SHA-256 differs from manifest.sha256:$changed"
    elif [ -n "$ARCHIVES" ]; then notes="$notes; archive SHA-256 match the manifest"; fi
    # Every object file of every archive is for arm64 and no newer system than the bundle's.
    for file in $ARCHIVES; do
      [ -f "$S/lib/$file" ] || continue
      newest="$(otool -l "$S/lib/$file" 2>/dev/null | awk '$1 == "minos" { print $2 }' | sort -t. -k1,1n -k2,2n | tail -1)"
      if [ -n "$newest" ] && [ "$(printf '%s\n%s\n' "$newest" "$target" | sort -t. -k1,1n -k2,2n | tail -1)" != "$target" ]; then
        state="BAD"; minos_bad=1; notes="$notes; $file has objects for macOS $newest, the bundle's minimum is $target"
      fi
      [ "$(lipo -archs "$S/lib/$file" 2>/dev/null)" = "arm64" ] || { state="BAD"; notes="$notes; $file is not arm64 only"; }
    done
    # A licence text that is one: a copyright notice, and the phrase its licence must contain.
    licence_count=0
    for licence in "$S/licenses/$name"-*; do
      [ -f "$licence" ] || continue
      licence_count=$((licence_count + 1))
      grep -qi "copyright" "$licence" || { state="BAD"; notes="$notes; $(basename "$licence") holds no copyright notice"; }
      if [ -n "$LICENSE_MARK" ] && ! grep -qF "$LICENSE_MARK" "$licence"; then
        state="BAD"; notes="$notes; $(basename "$licence") lacks \"$LICENSE_MARK\""
      fi
    done
    [ "$licence_count" -gt 0 ] || { state="BAD"; notes="$notes; no licence text"; }
    [ "$state" = "ok" ] || bad=1
    printf '%-14s %-10s %-9s %s\n' "$name" "$version" "$state" "$notes; licence files $licence_count"
  done
  # SPIRV-Cross: Homebrew's static archives, linked in place by the mirage host. Its keg must still
  # be the release provenance.tsv names, with the same archives (and the manifest's headers).
  line="$(awk -F '\t' '$1 == "spirv-cross"' "$S/provenance.tsv")"
  keg="$(cd "$BREW/opt/spirv-cross" 2>/dev/null && pwd -P || true)"
  if [ -z "$line" ]; then printf '%-14s %-10s %-9s %s\n' "spirv-cross" "-" "MISSING" "no line in provenance.tsv"; bad=1
  elif [ -z "$keg" ]; then printf '%-14s %-10s %-9s %s\n' "spirv-cross" "-" "BAD" "Homebrew's spirv-cross is not installed"; bad=1
  else
    version="$(printf '%s' "$line" | cut -f2)"; sha="$(printf '%s' "$line" | cut -f4)"; notes=""; state="ok"
    [ "$(basename "$keg")" = "$version" ] || { state="BAD"; notes="Homebrew's keg is $(basename "$keg"), provenance.tsv names $version; "; }
    for archive in c core msl glsl hlsl cpp reflect util; do
      [ -f "$keg/lib/libspirv-cross-$archive.a" ] || { state="BAD"; notes="${notes}libspirv-cross-$archive.a missing; "; }
    done
    if [ "$(cat "$keg"/lib/libspirv-cross-*.a 2>/dev/null | shasum -a 256 | cut -d' ' -f1)" != "$sha" ]; then
      state="BAD"; notes="${notes}its archives differ from the recorded SHA-256; "
    else notes="${notes}archives' SHA-256 ok (Homebrew's, linked in place); "; fi
    if printf '%s\n' "$manifest_failures" | grep -qF "/spirv-cross/"; then state="BAD"; notes="${notes}an archive or header differs from manifest.sha256; "
    else notes="${notes}archives and headers match the manifest; "; fi
    licence="$S/licenses/spirv-cross-LICENSE.txt"
    { [ -f "$licence" ] && grep -qi copyright "$licence"; } || { state="BAD"; notes="${notes}no licence text; "; }
    [ "$state" = "ok" ] || bad=1
    printf '%-14s %-10s %-9s %s\n' "spirv-cross" "$version" "$state" "${notes}licence files $([ -f "$licence" ] && echo 1 || echo 0)"
  fi
  # Anything else of the manifest (a header of a library no row names, a licence text) that changed.
  others="$(printf '%s\n' "$manifest_failures" | grep -v '^$' | grep -vF '/spirv-cross/' || true)"
  if [ -n "$others" ]; then
    echo "BAD: these files differ from manifest.sha256 (or are missing):"; printf '%s\n' "$others" | sed 's/^/     /'; bad=1
  else echo "manifest.sha256: all $(wc -l < "$S/manifest.sha256" | tr -d ' ') files verified (archives, headers, licences, SPIRV-Cross)"; fi
  dylibs="$(ls "$S/lib"/*.dylib 2>/dev/null || true)"
  [ -z "$dylibs" ] || { echo "BAD: dynamic libraries in lib/: $dylibs"; bad=1; }
  # Every library a pkg-config file of lib/pkgconfig names must be an archive in lib/.
  for pc in "$S"/lib/pkgconfig/*.pc; do
    [ -f "$pc" ] || continue
    for wanted in $(sed -n 's/^Libs:\(.*\)$/\1/p' "$pc" | tr ' ' '\n' | sed -n 's/^-l//p'); do
      case "$wanted" in m|z|c++|pthread|dl) continue ;; esac
      [ -f "$S/lib/lib$wanted.a" ] || { echo "BAD: lib/pkgconfig/$(basename "$pc") names -l$wanted, which is not in lib/"; bad=1; }
    done
  done
  [ -f "$S/PROVENANCE.md" ] || { echo "BAD: PROVENANCE.md missing"; bad=1; }
  if [ "$(cat "$S/min-system" 2>/dev/null)" != "$target" ]; then
    echo "BAD: built for macOS $(cat "$S/min-system" 2>/dev/null || echo '?'), the bundle's minimum is now $target (run tools/static-libs.sh)"; bad=1
  fi
  # vendor/mirage compiles its shader shim against Homebrew's glslang headers (its manifest is not
  # ours to change); the archives the mirage host links must be the same release, header for header.
  if [ -d "$BREW/include/glslang" ] && diff -rq "$BREW/include/glslang" "$S/include/glslang" > /dev/null 2>&1; then
    echo "glslang headers: Homebrew's (which vendor/mirage compiles against) and ours are identical"
  else
    echo "BAD: Homebrew's glslang headers in $BREW/include/glslang differ from vendor/_build/static/include/glslang (or are missing):"
    echo "     the mirage host would be compiled against other headers than the archives it links"; bad=1
  fi
  if [ "$minos_bad" = "1" ]; then
    echo "minimum system of the bundle: $target; some object files of the archives need a newer system (see above)"
  else
    echo "minimum system of the bundle: $target; every object file of the archives: no newer"
  fi
  echo "size: $(du -sh "$S" | cut -f1) in vendor/_build/static (lib $(du -sh "$S/lib" 2>/dev/null | cut -f1), include $(du -sh "$S/include" 2>/dev/null | cut -f1), src $(du -sh "$S/src" 2>/dev/null | cut -f1), downloads $(du -sh "$S/downloads" 2>/dev/null | cut -f1))"
  if [ "$bad" = "0" ]; then echo "static libraries: all present and verified"; exit 0; fi
  echo "static libraries: NOT complete (run tools/static-libs.sh)"; exit 1
fi

# --- --stamp <name>: the stamp a build of that library would leave now (for the tests: a changed
# stamp of a library it is compiled against changes it, so the build would build it again) -------
if [ "${1:-}" = "--stamp" ]; then
  [ "$#" -eq 2 ] || die "--stamp takes the name of one library"
  FORMULA_CACHE="$(mktemp -d "${TMPDIR:-/tmp}/dg-static-libs.XXXXXX")"
  trap 'rm -rf "$FORMULA_CACHE"' EXIT
  lib_info "$2"
  case " $DOWNLOADED " in
    *" $2 "*)
      download_stamp "$2" "$(formula_field "$2" versions.stable)" "$(formula_field "$2" urls.stable.checksum)" "$(min_system)" ;;
    *) die "--stamp: $2 is not built by this script (only $DOWNLOADED are)" ;;
  esac
  exit 0
fi

[ "$#" -eq 0 ] || die "unknown argument: $1 (usage: tools/static-libs.sh [--check | --clean | --stamp <library>])"

# --- Build ---------------------------------------------------------------------------------------
START=$(date +%s)
[ -x "$LOCK" ] || die "no build lock at $LOCK"
for tool in cmake ninja brew; do [ -x "$BREW/bin/$tool" ] || die "Homebrew $tool is missing"; done
[ -x "$PYTHON" ] || die "no Python at $PYTHON (SPIRV-Tools generates its tables with it during its CMake build)"
TARGET="$(min_system)"
say "minimum system of the bundle: macOS $TARGET"
if [ -f "$ROOT/build/Driftglass.app/Contents/Info.plist" ]; then
  built_min="$(plutil -extract LSMinimumSystemVersion raw -o - "$ROOT/build/Driftglass.app/Contents/Info.plist" 2>/dev/null || true)"
  [ -z "$built_min" ] || [ "$built_min" = "$TARGET" ] || say "note: build/Driftglass.app declares macOS $built_min"
fi
mkdir -p "$S/downloads" "$S/src" "$S/build" "$S/lib" "$S/include" "$S/stamps" "$S/licenses" "$S/logs"
# provenance.tsv and manifest.sha256 say "complete": they go now and come back only at the end of
# a run that went through, so a run that stops half way leaves --check failing.
rm -f "$S/provenance.tsv" "$S/manifest.sha256"
FORMULA_CACHE="$(mktemp -d "${TMPDIR:-/tmp}/dg-static-libs.XXXXXX")"
trap 'rm -rf "$FORMULA_CACHE"' EXIT
DU_BEFORE="$(du -sk "$S" | cut -f1)"
FREE_BEFORE="$(free_gib)"
BUILT=""

PROV="$FORMULA_CACHE/provenance.tsv"
: > "$PROV"
CONFIG_NOTES="$FORMULA_CACHE/config.md"
: > "$CONFIG_NOTES"

for name in $DOWNLOADED; do
  lib_info "$name"
  version="$(formula_field "$name" versions.stable || true)"
  url="$(formula_field "$name" urls.stable.url || true)"
  sha="$(formula_field "$name" urls.stable.checksum || true)"
  spdx="$(formula_field "$name" license || echo unknown)"
  [ -n "$version" ] && [ -n "$url" ] && [ -n "$sha" ] || die "$name: the formula names no release archive with a SHA-256"
  case "$url" in
    "https://github.com/$REPO/archive/refs/tags/"*) ;;
    *) die "$name: the formula's archive $url is not a release archive of github.com/$REPO" ;;
  esac
  note="the version the bundle carried"; [ "$BUNDLED" = "none" ] && note="headers only, the release that goes with SPIRV-Tools"
  [ "$BUNDLED" = "none" ] || [ "$version" = "$BUNDLED" ] || note="the bundle carried $BUNDLED; Homebrew's formula names only $version, which is built"
  archive="$S/downloads/$name-$version.tar.gz"
  # 1. The archive, checked.
  if [ ! -f "$archive" ] || [ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" != "$sha" ]; then
    rm -f "$archive" "$archive.part"
    say "$name $version: downloading $url"
    curl --proto '=https' --tlsv1.2 -fsSL --retry 2 --max-time 600 -o "$archive.part" "$url" || { rm -f "$archive.part"; die "$name: download failed"; }
    got="$(shasum -a 256 "$archive.part" | cut -d' ' -f1)"
    if [ "$got" != "$sha" ]; then
      rm -f "$archive.part"
      die "$name: SHA-256 MISMATCH: the formula records $sha, the download is $got; nothing more is done"
    fi
    mv "$archive.part" "$archive"
    say "$name $version: SHA-256 $sha matches the formula"
  fi
  src="$S/src/$name-$version"
  args="$(cmake_args_of)"
  stamp="$(download_stamp "$name" "$version" "$sha" "$TARGET")"
  if [ -f "$S/stamps/$name" ] && [ "$(cat "$S/stamps/$name")" = "$stamp" ] && [ -d "$src" ] && products_present "$name"; then
    say "$name $version: built already (stamp matches), nothing to do"
  else
    # 2. A new folder of its own for the source.
    rm -rf "$src" "$S/stamps/$name"
    mkdir -p "$src"
    tar -xzf "$archive" -C "$src" --strip-components 1 || die "$name: the archive does not unpack"
    # 3. Configure, build and install under one hold of the build lock.
    say "$name $version: configure, build (-j $JOBS) and install, through the build lock"
    "$LOCK" "$SELF" --build-one "$name" "$src" "$TARGET" "$args" || die "$name: not built"
    rm -rf "$S/build/$name"
    products_present "$name" || die "$name: built, but not every .a and header of it is in vendor/_build/static"
    echo "$stamp" > "$S/stamps/$name"
    BUILT="$BUILT $name"
  fi
  for licence in $LICENSES; do
    [ -f "$src/$licence" ] || die "$name: no licence file $licence in the source"
    cp "$src/$licence" "$S/licenses/$name-$(basename "$licence" .txt).txt"
  done
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$version" "$url" "$sha" "$spdx" "$note" >> "$PROV"
  { echo "### $name $version"
    echo
    echo "- archive: $url"
    echo "- SHA-256: \`$sha\` (the formula's; checked before unpacking)"
    echo "- licence (formula): $spdx; text: licenses/$name-*.txt"
    echo "- version: $note"
    echo "- produced: $(for file in $ARCHIVES; do printf 'lib/%s ' "$file"; done)$( [ -n "$ARCHIVES" ] || printf 'headers only')"
    echo "- CMake arguments beyond the common ones: \`$args\`"
    [ -z "$DEPENDS" ] || echo "- compiled against (built again whenever one of them is): $DEPENDS"
    echo; } >> "$CONFIG_NOTES"
done

for name in $COPIED; do
  lib_info "$name"
  keg="$(cd "$BREW/opt/$name" && pwd -P)"
  version="$(basename "$keg")"
  spdx="$(formula_field "$name" license || echo unknown)"
  note="the version the bundle carried"
  [ "$version" = "$BUNDLED" ] || note="the bundle carried $BUNDLED; Homebrew's installed keg is $version, which is copied"
  first="$(echo "$ARCHIVES" | cut -d' ' -f1)"
  [ -f "$keg/lib/$first" ] || die "$name: Homebrew has no static archive $keg/lib/$first"
  sha="$(shasum -a 256 "$keg/lib/$first" | cut -d' ' -f1)"
  stamp="$(stamp_line "$name" "$version" "$sha" "$TARGET" "copy")"
  if [ -f "$S/stamps/$name" ] && [ "$(cat "$S/stamps/$name")" = "$stamp" ] && products_present "$name"; then
    say "$name $version: copied already (stamp matches), nothing to do"
  else
    rm -f "$S/stamps/$name"
    for file in $ARCHIVES; do cp "$keg/lib/$file" "$S/lib/$file"; chmod 644 "$S/lib/$file"; done
    for file in $HEADERS; do
      mkdir -p "$(dirname "$S/include/$file")"
      cp "$keg/include/$file" "$S/include/$file"; chmod 644 "$S/include/$file"
    done
    # The pkg-config files, pointing at this folder (the engine's CMake finds lz4 through one,
    # FreeType's finds libpng through CMake's own module, which looks here first).
    mkdir -p "$S/lib/pkgconfig"
    for pc in "$keg"/lib/pkgconfig/*.pc; do
      [ -f "$pc" ] || continue
      sed "s|^prefix=.*|prefix=$S|" "$pc" > "$S/lib/pkgconfig/$(basename "$pc")"
    done
    [ "$name" = "libpng" ] && ln -sf libpng16.a "$S/lib/libpng.a"
    echo "$stamp" > "$S/stamps/$name"
    BUILT="$BUILT $name"
    say "$name $version: copied Homebrew's static archive and headers from $keg"
  fi
  # shellcheck disable=SC2086
  write_copied_licence "$name" "$keg" $LICENSES
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$version" "$keg/lib/$first" "$sha" "$spdx" "$note" >> "$PROV"
  { echo "### $name $version"
    echo
    echo "- Homebrew's own static archive: $keg/lib/$first (SHA-256 \`$sha\`), headers from $keg/include"
    echo "- licence (formula): $spdx; text: licenses/$name-LICENSE.txt"
    echo "- version: $note"
    echo; } >> "$CONFIG_NOTES"
done

# SPIRV-Cross: linked by the mirage host from Homebrew's static archives (vendor/mirage's module
# map); recorded and its licence kept, nothing copied.
SPIRV_CROSS_KEG="$(cd "$BREW/opt/spirv-cross" && pwd -P)"
keg="$SPIRV_CROSS_KEG"
[ -f "$keg/lib/libspirv-cross-core.a" ] || die "spirv-cross: Homebrew has no static archives in $keg/lib"
[ -d "$keg/include/spirv_cross" ] || die "spirv-cross: Homebrew has no headers in $keg/include/spirv_cross"
cp "$keg/LICENSE" "$S/licenses/spirv-cross-LICENSE.txt"
printf '%s\t%s\t%s\t%s\t%s\t%s\n' "spirv-cross" "$(basename "$keg")" "$keg/lib/libspirv-cross-*.a" \
  "$(cat "$keg"/lib/libspirv-cross-*.a | shasum -a 256 | cut -d' ' -f1)" "$(formula_field spirv-cross license || echo unknown)" \
  "Homebrew's static archives, linked in place by the mirage host through vendor/mirage (not copied)" >> "$PROV"

# Nothing dynamic may be in lib/: a -L to it must never find a dylib. SPIRV-Tools always builds a
# shared variant too (SPIRV-Tools-shared, no option turns it off) and its CMake package names it,
# so a later configure of glslang would stop if it were simply deleted: it moves to
# build-support/, out of every search path, and the package file says where it went. No host
# links it (they name their archives by full path).
for dylib in "$S/lib"/*.dylib; do
  [ -f "$dylib" ] || continue
  mkdir -p "$S/build-support"
  mv "$dylib" "$S/build-support/"
  for config in "$S"/lib/cmake/*/*.cmake; do
    grep -q "/lib/$(basename "$dylib")" "$config" || continue
    sed -i '' "s|/lib/$(basename "$dylib")|/build-support/$(basename "$dylib")|g" "$config"
  done
  say "moved $(basename "$dylib") (built by SPIRV-Tools unasked) to vendor/_build/static/build-support"
done
# Its pkg-config file goes with it (it names -lSPIRV-Tools-shared, which lib/ no longer holds).
for pc in "$S"/lib/pkgconfig/*.pc; do
  [ -f "$pc" ] || continue
  for wanted in $(sed -n 's/^Libs:\(.*\)$/\1/p' "$pc" | tr ' ' '\n' | sed -n 's/^-l//p'); do
    [ -f "$S/build-support/lib$wanted.dylib" ] || continue
    mkdir -p "$S/build-support/pkgconfig"
    mv "$pc" "$S/build-support/pkgconfig/"
    say "moved lib/pkgconfig/$(basename "$pc") (it names lib$wanted.dylib) to vendor/_build/static/build-support/pkgconfig"
    break
  done
done
if ls "$S/lib"/*.dylib >/dev/null 2>&1; then die "dynamic libraries are in vendor/_build/static/lib: $(ls "$S/lib"/*.dylib)"; fi
rm -rf "${S:?}/bin" "$S/build"
echo "$TARGET" > "$S/min-system"
{ echo "# Static libraries of the scene hosts"
  echo
  echo "Made by tools/static-libs.sh. Minimum system: macOS $TARGET (the bundle's). Every download is"
  echo "the release archive Homebrew's formula names, from the project's own repository on github.com,"
  echo "checked against the SHA-256 the formula records before it was unpacked into a folder of its"
  echo "own under src/, and built from outside with CMake $(cmake --version | head -1 | awk '{print $3}'),"
  echo "Ninja $(ninja --version) and $($CC --version | head -1)."
  echo
  echo "Common CMake arguments: \`$(common_cmake_args "$TARGET")\`"
  echo
  echo "| library | version | from | SHA-256 | licence | note |"
  echo "|---|---|---|---|---|---|"
  awk -F '\t' '{ printf "| %s | %s | %s | `%s` | %s | %s |\n", $1, $2, $3, $4, $5, $6 }' "$PROV"
  echo
  cat "$CONFIG_NOTES"
  echo "glslang's licence (the formula's SPDX) includes GPL-3.0-or-later: that is the Bison skeleton of"
  echo "its generated parser (MachineIndependent/glslang_tab.cpp), which carries Bison's exception"
  echo "allowing it in a program under any licence; see licenses/glslang-LICENSE.txt."
  echo
  echo "lz4's licence text is the header comment of its lz4.h (the copyright notice and the BSD"
  echo "2-Clause text of its lib/, which liblz4.a is made of), followed by the repository's summary."
  echo
  echo "manifest.sha256 (beside this file) holds the SHA-256 of every archive, header and licence text"
  echo "here and of Homebrew's SPIRV-Cross archives and headers; \`tools/static-libs.sh --check\`"
  echo "recomputes them."
} | sed "s|$ROOT/|<project>/|g" > "$S/PROVENANCE.md"
# Last: the manifest, then provenance.tsv (together they say "complete").
write_manifest "$SPIRV_CROSS_KEG"
mv "$PROV" "$S/provenance.tsv"

END=$(date +%s)
say "done in $((END - START)) s; built or copied:${BUILT:- nothing (everything was there)}"
say "vendor/_build/static: $(du -sh "$S" | cut -f1) (was $((DU_BEFORE / 1024)) MiB); free disk $FREE_BEFORE -> $(free_gib) GiB"

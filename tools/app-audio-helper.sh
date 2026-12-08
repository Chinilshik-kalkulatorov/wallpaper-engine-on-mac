#!/bin/bash
# The audio helper application of the bundle (increment 6 contract, "Agent: audio response" and
# "Bundle"): Contents/Helpers/Driftglass Audio.app around the executable driftglass-audio of
# Packages/WallpaperAgent. macOS attributes the system-audio permission to the responsible code of
# the process that asks; an application started through LaunchServices is its own responsible
# code, so the capture runs in this small application, seen as «Wallpaper Engine» (increment 11)
# with the app's icon, whose stable signature keeps the permission across updates.
# tools/build-app.sh uses this script; it is a script of its own so that its logic can be tried on
# a stand-in executable without a whole build.
#
#   tools/app-audio-helper.sh assemble <driftglass-audio> <AppIcon.icns> <version> <build number> <destination .app>
#       Makes the bundle: Contents/MacOS/driftglass-audio, Contents/Info.plist (below),
#       Contents/Resources/AppIcon.icns, Contents/Resources/{ru,en}.lproj/InfoPlist.strings,
#       Contents/PkgInfo. Prints the path. Signs nothing. <version> is 1.0.0 or, for a round build,
#       1.0.0-r1: CFBundleShortVersionString gets the plain part, DriftglassBuildRound the round.
#   tools/app-audio-helper.sh entitlements <file>
#       Writes the helper's entitlements: com.apple.security.device.audio-input and nothing else.
#   tools/app-audio-helper.sh check <helper .app> [<certificate leaf hash>]
#       Prints and verifies the Info.plist (identifier, names, LSUIElement, the usage text, the
#       version), the names (as `names` below), the one entitlement, the hardened runtime, and,
#       when a hash is given, that the whole designated requirement is
#       `identifier "local.driftglass.audio" and certificate leaf = H"<hash>"`. Exits 1 on the
#       first thing that is wrong.
#   tools/app-audio-helper.sh usage
#       Prints the usage text of the system-audio permission (it goes into both Info.plists).
#   tools/app-audio-helper.sh visible-name
#       Prints the name the program is seen under on this Mac: «Wallpaper Engine».
#   tools/app-audio-helper.sh strings <bundle .app>
#       Writes Contents/Resources/ru.lproj/InfoPlist.strings and en.lproj/InfoPlist.strings of any
#       bundle of ours, each with CFBundleName and CFBundleDisplayName = the visible name.
#   tools/app-audio-helper.sh names <bundle .app>
#       Verifies the names of any bundle of ours (the application and this helper): CFBundleName
#       is the visible name, CFBundleDisplayName equals the file name without ".app",
#       LSHasLocalizedDisplayName is true, and both strings files carry both keys with the visible
#       name. Exits 1 on the first thing that is wrong.
#
# The names (increment 11 contract, rule 1 and "tools and bundle"; measured on macOS 26.5.2):
# Finder-level names follow the FILE name unless the raw CFBundleDisplayName equals the file name
# and <language>.lproj/InfoPlist.strings carries the name to show. So the file stays
# «Driftglass Audio.app», the raw display name is «Driftglass Audio», and the strings files of
# Russian and English say «Wallpaper Engine». The identifier, the entitlement, the executable and
# the file name are what they were: the owner's permission is stored for them.
#
# The Info.plist: CFBundleIdentifier local.driftglass.audio, CFBundleName «Wallpaper Engine»,
# CFBundleDisplayName «Driftglass Audio», LSHasLocalizedDisplayName, LSUIElement (no Dock icon, no
# menu bar), the app's icon, NSAudioCaptureUsageDescription in truthful Russian, the version of
# the app.
set -euo pipefail

IDENTIFIER="local.driftglass.audio"
EXECUTABLE="driftglass-audio"
# What macOS shows in its question. True to what the helper does: it hands the newest fraction of
# a second of the sound that plays to the wallpapers (a ring that is overwritten all the time) and
# keeps and sends nothing; the microphone is never opened.
VISIBLE_NAME="Wallpaper Engine"
USAGE="$VISIBLE_NAME слушает звук, который играет на этом Mac, только чтобы обои реагировали на музыку. Обоям передаются лишь последние доли секунды звука; ничего не сохраняется и никуда не отправляется. Микрофон не используется."

minos_of() { vtool -show-build "$1" 2>/dev/null | awk '$1 == "minos" { print $2; exit }'; }

# The two strings files of a bundle: the name that is shown instead of the file name.
write_strings() {  # $1 = a bundle
  local language file
  for language in ru en; do
    mkdir -p "$1/Contents/Resources/$language.lproj"
    file="$1/Contents/Resources/$language.lproj/InfoPlist.strings"
    printf '"CFBundleName" = "%s";\n"CFBundleDisplayName" = "%s";\n' "$VISIBLE_NAME" "$VISIBLE_NAME" > "$file"
    plutil -lint "$file" >/dev/null
  done
}
# The names of a bundle, as the contract wants them; prints what it read. Returns 1 with a line on
# standard error at the first thing that is wrong.
check_names() {  # $1 = a bundle
  local bundle="${1%/}" plist file language key found base
  plist="$bundle/Contents/Info.plist"
  [ -f "$plist" ] || { echo "app-audio-helper: no Info.plist in $bundle" >&2; return 1; }
  base="$(basename "$bundle" .app)"
  found="$(plutil -extract CFBundleName raw -o - "$plist" 2>/dev/null || true)"
  [ "$found" = "$VISIBLE_NAME" ] || { echo "app-audio-helper: CFBundleName of $bundle is \"$found\", not \"$VISIBLE_NAME\"" >&2; return 1; }
  found="$(plutil -extract CFBundleDisplayName raw -o - "$plist" 2>/dev/null || true)"
  [ "$found" = "$base" ] || { echo "app-audio-helper: CFBundleDisplayName of $bundle is \"$found\"; it must equal the file name \"$base\", or the strings files are not used" >&2; return 1; }
  found="$(plutil -extract LSHasLocalizedDisplayName raw -o - "$plist" 2>/dev/null || true)"
  [ "$found" = "true" ] || { echo "app-audio-helper: LSHasLocalizedDisplayName of $bundle is not true" >&2; return 1; }
  for language in ru en; do
    file="$bundle/Contents/Resources/$language.lproj/InfoPlist.strings"
    [ -f "$file" ] || { echo "app-audio-helper: $bundle has no $language.lproj/InfoPlist.strings" >&2; return 1; }
    plutil -lint "$file" >/dev/null 2>&1 || { echo "app-audio-helper: $file is not a strings file plutil can read" >&2; return 1; }
    for key in CFBundleName CFBundleDisplayName; do
      found="$(plutil -extract "$key" raw -o - "$file" 2>/dev/null || true)"
      [ "$found" = "$VISIBLE_NAME" ] || { echo "app-audio-helper: $key in $file is \"$found\", not \"$VISIBLE_NAME\"" >&2; return 1; }
    done
    [ "$(plutil -convert json -o - "$file" 2>/dev/null | tr ',' '\n' | grep -c '":')" = "2" ] \
      || { echo "app-audio-helper: $file carries other keys than CFBundleName and CFBundleDisplayName" >&2; return 1; }
  done
  # Braces: without them bash takes the first byte of » for a part of the variable's name.
  echo "  names of $(basename "$bundle"): CFBundleName «${VISIBLE_NAME}», CFBundleDisplayName «${base}» (the file name), LSHasLocalizedDisplayName, ru.lproj and en.lproj InfoPlist.strings both «${VISIBLE_NAME}»"
}

case "${1:-}" in
  usage)
    # The same text goes into the Info.plist of Driftglass.app itself: macOS takes the
    # application that contains the helper as the subject of the permission (tccd: "subject
    # Sub:{local.driftglass.app}Resp:{local.driftglass.audio}") and refuses to ask "without
    # NSAudioCaptureUsageDescription key" when that application lacks the text (seen on the
    # owner's Mac on 2026-11-29).
    printf '%s\n' "$USAGE"
    ;;
  visible-name)
    printf '%s\n' "$VISIBLE_NAME"
    ;;
  strings)
    [ "$#" -eq 2 ] && [ -d "$2/Contents" ] || { echo "usage: $0 strings <bundle .app>" >&2; exit 64; }
    write_strings "${2%/}"
    ;;
  names)
    [ "$#" -eq 2 ] || { echo "usage: $0 names <bundle .app>" >&2; exit 64; }
    check_names "$2" || exit 1
    ;;
  assemble)
    [ "$#" -eq 6 ] || { echo "usage: $0 assemble <driftglass-audio> <AppIcon.icns> <version> <build number> <destination .app>" >&2; exit 64; }
    binary="$2"; icon="$3"; version="${4%%-*}"; build="$5"; helper="${6%/}"
    # A round build (1.0.0-r1) keeps a plain CFBundleShortVersionString and names its round apart.
    round=""
    case "$4" in *-*) round="${4#*-}" ;; esac
    [[ "$version" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo "app-audio-helper: \"$4\" is not a version like 1.0.0 or 1.0.0-r1" >&2; exit 64; }
    [[ "$round" =~ ^[a-z0-9]*$ ]] || { echo "app-audio-helper: \"$round\" is not a round like r1" >&2; exit 64; }
    [ -x "$binary" ] && [ -f "$binary" ] || { echo "app-audio-helper: no executable at $binary" >&2; exit 1; }
    [ -f "$icon" ] || { echo "app-audio-helper: no icon at $icon" >&2; exit 1; }
    case "$helper" in *.app) ;; *) echo "app-audio-helper: the destination must end in .app" >&2; exit 64 ;; esac
    minimum="$(minos_of "$binary")"
    [ -n "$minimum" ] || { echo "app-audio-helper: vtool reports no minimum system for $binary" >&2; exit 1; }
    rm -rf "$helper"
    mkdir -p "$helper/Contents/MacOS" "$helper/Contents/Resources"
    cp "$binary" "$helper/Contents/MacOS/$EXECUTABLE"
    cp "$icon" "$helper/Contents/Resources/AppIcon.icns"
    printf 'APPL????' > "$helper/Contents/PkgInfo"
    cat > "$helper/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$IDENTIFIER</string>
    <key>CFBundleName</key><string>$VISIBLE_NAME</string>
    <key>CFBundleDisplayName</key><string>$(basename "$helper" .app)</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleExecutable</key><string>$EXECUTABLE</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleDevelopmentRegion</key><string>ru</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$build</string>
    <key>LSMinimumSystemVersion</key><string>$minimum</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAudioCaptureUsageDescription</key><string>$USAGE</string>
</dict>
</plist>
PLIST
    if [ -n "$round" ]; then
      plutil -insert DriftglassBuildRound -string "$round" "$helper/Contents/Info.plist"
    fi
    plutil -lint "$helper/Contents/Info.plist" >/dev/null
    write_strings "$helper"
    echo "$helper"
    ;;
  entitlements)
    [ "$#" -eq 2 ] || { echo "usage: $0 entitlements <file>" >&2; exit 64; }
    cat > "$2" <<'ENTITLEMENTS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.audio-input</key><true/>
</dict>
</plist>
ENTITLEMENTS
    ;;
  check)
    [ "$#" -ge 2 ] || { echo "usage: $0 check <helper .app> [<certificate leaf hash>]" >&2; exit 64; }
    helper="${2%/}"; leaf="${3:-}"
    plist="$helper/Contents/Info.plist"
    value() { plutil -extract "$1" raw -o - "$plist" 2>/dev/null || true; }
    fail() { echo "app-audio-helper: $*" >&2; exit 1; }
    [ -f "$plist" ] || fail "no Info.plist in $helper"
    [ -x "$helper/Contents/MacOS/$EXECUTABLE" ] || fail "no executable Contents/MacOS/$EXECUTABLE in $helper"
    [ -f "$helper/Contents/Resources/AppIcon.icns" ] || fail "no icon in $helper"
    echo "audio helper: $helper"
    for key in CFBundleIdentifier CFBundleName CFBundleDisplayName LSHasLocalizedDisplayName CFBundleExecutable CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion LSUIElement; do
      echo "  $key = $(value "$key")"
    done
    echo "  DriftglassBuildRound = $(value DriftglassBuildRound) (empty in the build that is installed)"
    echo "  NSAudioCaptureUsageDescription = $(value NSAudioCaptureUsageDescription)"
    [ "$(value CFBundleIdentifier)" = "$IDENTIFIER" ] || fail "CFBundleIdentifier is not $IDENTIFIER"
    [ "$(basename "$helper")" = "Driftglass Audio.app" ] || fail "the helper's file name is \"$(basename "$helper")\", not \"Driftglass Audio.app\" (the agent starts it by that name)"
    check_names "$helper" || exit 1
    case "$USAGE" in "$VISIBLE_NAME "*) ;; *) fail "the usage text does not begin with $VISIBLE_NAME" ;; esac
    [ "$(value CFBundleExecutable)" = "$EXECUTABLE" ] || fail "CFBundleExecutable is not $EXECUTABLE"
    [ "$(value LSUIElement)" = "true" ] || fail "LSUIElement is not true"
    [ "$(value NSAudioCaptureUsageDescription)" = "$USAGE" ] || fail "the usage text is not the one of this script"
    codesign --verify --strict --verbose=1 "$helper" >/dev/null 2>&1 || fail "the signature of $helper does not verify"
    # Exactly one entitlement, the audio input.
    keys="$(codesign -d --entitlements - --xml "$helper" 2>/dev/null | plutil -convert json -o - - 2>/dev/null | tr ',' '\n' | grep -o '"com\.apple[^"]*"' || true)"
    echo "  entitlements: ${keys:-none}"
    [ "$keys" = '"com.apple.security.device.audio-input"' ] || fail "the helper must carry exactly com.apple.security.device.audio-input"
    flags="$(codesign -dv "$helper" 2>&1 | sed -n 's/^CodeDirectory .*flags=\(0x[0-9a-f]*\)(\([^)]*\)).*$/\2/p')"
    echo "  code directory flags: ${flags:-?}"
    case ",$flags," in *,runtime,*) ;; *) fail "the helper is not signed with the hardened runtime" ;; esac
    identifier="$(codesign -dv "$helper" 2>&1 | sed -n 's/^Identifier=//p')"
    [ "$identifier" = "$IDENTIFIER" ] || fail "the signature's identifier is $identifier, not $IDENTIFIER"
    requirement="$(codesign -d -r- "$helper" 2>&1 | sed -n 's/^#* *designated => //p')"
    echo "  designated requirement: ${requirement:-?}"
    if [ -n "$leaf" ]; then
      # The whole text, not a part of it: the owner's permission is stored for this requirement.
      lower="$(printf '%s' "$leaf" | tr '[:upper:]' '[:lower:]')"
      expected="identifier \"$IDENTIFIER\" and certificate leaf = H\"$lower\""
      [ "$requirement" = "$expected" ] || fail "the designated requirement is not the expected text: $expected"
      echo "  the designated requirement is the expected text (identifier $IDENTIFIER, certificate $lower)"
    fi
    echo "audio helper: ok"
    ;;
  *)
    echo "usage: $0 usage|visible-name|assemble|entitlements|strings|names|check …" >&2
    exit 64
    ;;
esac

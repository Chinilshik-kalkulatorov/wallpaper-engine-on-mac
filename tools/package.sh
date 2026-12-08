#!/bin/bash
# Makes the disk image Driftglass is installed from: build/Driftglass-<version>.dmg.
#
#   tools/package.sh [--source <bundle>] [--output <folder>]
#
#   --source   the bundle to put into the image (default: build/Driftglass.app of this project)
#   --output   the folder the image is written to (default: build/ of this project)
#
# What it does, in this order:
#   1. checks the bundle: a folder (not a symbolic link) whose Info.plist names
#      local.driftglass.app and a version like 0.8.0 (the image is named after it), a valid
#      signature (codesign --verify --deep --strict), and only files of the kinds tools/build-app.sh
#      puts in (programs and other files without an extension, *.plist, *.icns, *.txt, *.md,
#      *.json other than project.json and scene.json, the InfoPlist.strings of a *.lproj folder
#      (the visible name «Wallpaper Engine», increment 11), and anything under
#      Contents/Resources/Licenses that is not one of those two names): nothing of the owner's
#      content may ever be in the image, so a picture, a page, a video, a sound or a package of a
#      wallpaper refuses the bundle;
#   2. puts together, in a folder of its own under $TMPDIR: a copy of the bundle (ditto), a link
#      to /Applications and «Как установить.txt» (plain Russian, the text of
#      Packages/DriftglassApp/README.md, round 3, "What the image's «Как установить.txt» should
#      say now": installing, the first start with the wizard, the purchased Steam row of the
#      amendment of 2026-12-02 («ЗАПУСТИТЬ» / «ЗАКРЫТЬ», «Перезапустить Steam», the Steam client
#      downloading and updating, «Сверить подписки со Steam»; no non-Steam shortcut any more), the
#      tabs, «Реакция на звук» and its one switch in System Settings, rules, hot keys and
#      profiles, the -control command line, how to remove it). build/steam-artwork, the pictures
#      for the old non-Steam shortcut, is stale since that amendment: nothing uses it, and this
#      script does not put it into the image;
#   3. makes a compressed image of it (UDZO) with the volume name «Driftglass <version>» (a round
#      build of 1.0.0 is named with its round: Driftglass-1.0.0-r1.dmg, «Driftglass 1.0.0-r1»);
#   4. signs the image with the local identity of this Mac when tools/signing-identity.sh print
#      finds it (only through tools/signing-identity.sh codesign; no timestamp is asked for, so
#      nothing goes to the network), and leaves it unsigned with a WARNING line otherwise;
#   5. checks the image: hdiutil verify; the signature of the image when it was signed; attached
#      read-only without showing it in Finder (-nobrowse, a mount point of its own under $TMPDIR),
#      it must hold exactly the three entries above, the application's signature must verify in
#      it and its code must be the very code of the source (same cdhash); detached again;
#   6. moves the image into place (an older image of the same version is replaced) and prints its
#      size, SHA-256 and signature.
#
# It starts no application, installs nothing and touches nothing outside the output folder and
# its own folders under $TMPDIR, which it removes (also when it fails; an image it attached is
# detached). Signing goes through the build lock like every signature on this Mac: started
# without the lock, the script starts itself again through tools/with-build-lock.sh.
# Exit status: 0 the image is made and checked, 1 refused or failed, 64 wrong arguments (checked
# before the lock is waited for).
#
# DRIFTGLASS_PACKAGE_TEST_FAULT=term-during-attach sends this script SIGTERM while hdiutil attach
# runs (for checking that an image attached when a signal arrives is detached again); nothing else
# reads it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOCK="/tmp/driftglass-build.lock"
OUR_IDENTIFIER="local.driftglass.app"
INSTRUCTIONS="Как установить.txt"

# Are we already running under the build lock (is its holder one of our ancestors)?
under_lock() {
  local holder pid
  holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
  [ -n "$holder" ] || return 1
  pid=$$
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    [ "$pid" = "$holder" ] && return 0
    pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
  done
  return 1
}
usage() {
  [ "$#" -eq 0 ] || echo "package: $*" >&2
  echo "usage: tools/package.sh [--source <bundle>] [--output <folder>]" >&2
  exit 64
}

# The arguments first: a wrong one is said at once, without waiting for the lock.
SOURCE="$ROOT/build/Driftglass.app"
OUTPUT="$ROOT/build"
arguments=("$@")
while [ "$#" -gt 0 ]; do
  case "$1" in
    --source|--output)
      [ "$#" -ge 2 ] && [ -n "$2" ] || usage "$1 needs a value"
      if [ "$1" = --source ]; then SOURCE="$2"; else OUTPUT="$2"; fi
      shift 2 ;;
    *) usage "unknown argument \"$1\"" ;;
  esac
done

if ! under_lock; then
  exec "$ROOT/tools/with-build-lock.sh" "$0" ${arguments[@]+"${arguments[@]}"}
fi

say() { echo "package: $*"; }
fail() { echo "package: FAILED: $*" >&2; exit 1; }

# 1. The bundle.
SOURCE="${SOURCE%/}"
[ -d "$SOURCE" ] && [ ! -L "$SOURCE" ] || fail "$SOURCE is not a bundle folder"
INFO="$SOURCE/Contents/Info.plist"
[ -f "$INFO" ] || fail "$SOURCE has no Contents/Info.plist"
IDENTIFIER="$(plutil -extract CFBundleIdentifier raw -o - "$INFO" 2>/dev/null || true)"
[ "$IDENTIFIER" = "$OUR_IDENTIFIER" ] || fail "$SOURCE is not Driftglass (identifier \"$IDENTIFIER\")"
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$INFO" 2>/dev/null || true)"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || fail "the version in $INFO is \"$VERSION\", not a plain version"
# A round build of 1.0.0 (tools/build-app.sh writes DriftglassBuildRound: r1, r2) names its round
# in the image too, so that it cannot be taken for the release.
ROUND="$(plutil -extract DriftglassBuildRound raw -o - "$INFO" 2>/dev/null || true)"
[[ "$ROUND" =~ ^[a-z0-9]*$ ]] || fail "DriftglassBuildRound in $INFO is \"$ROUND\", not a round like r1"
NAMED="$VERSION${ROUND:+-$ROUND}"
codesign --verify --deep --strict "$SOURCE" 2>/dev/null || fail "the signature of $SOURCE does not verify (codesign --verify --deep --strict)"
# Every file must be of a kind the bundle is made of; anything else (a picture, a page, a video, a
# sound, a package or a project of a wallpaper) refuses it. An extension is the part after the last
# dot when it is one to six letters or digits ("arrayvec-0.7.6-LICENSE-APACHE" has none).
foreign=()
while IFS= read -r -d '' file; do
  relative="${file#"$SOURCE"/}"
  name="${relative##*/}"
  lower="$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')"
  extension=""
  [[ "$lower" =~ \.([a-z0-9]{1,6})$ ]] && extension="${BASH_REMATCH[1]}"
  case "$lower" in
    project.json|scene.json) foreign+=("$relative"); continue ;;
  esac
  case "$relative" in
    Contents/Resources/Licenses/*) case "$extension" in ""|txt|md|json|apache|mit|bsd|unicode) continue ;; esac ;;
    # The names of the application and of its audio helper for Russian and English (build-app.sh).
    Contents/Resources/ru.lproj/InfoPlist.strings|Contents/Resources/en.lproj/InfoPlist.strings) continue ;;
    "Contents/Helpers/Driftglass Audio.app/Contents/Resources/ru.lproj/InfoPlist.strings") continue ;;
    "Contents/Helpers/Driftglass Audio.app/Contents/Resources/en.lproj/InfoPlist.strings") continue ;;
  esac
  case "$extension" in
    ""|plist|icns|txt|md|json) ;;
    *) foreign+=("$relative") ;;
  esac
done < <(find "$SOURCE" \( -type f -o -type l \) -print0)
[ "${#foreign[@]}" -eq 0 ] || fail "the bundle carries files that tools/build-app.sh does not put in (nothing of the owner's content may go into the image): ${foreign[*]:0:5}$([ "${#foreign[@]}" -le 5 ] || echo " and $(( ${#foreign[@]} - 5 )) more")"
mkdir -p "$OUTPUT"
OUTPUT="$(cd "$OUTPUT" && pwd)"
free_gib() { df -g "$OUTPUT" | awk 'NR==2 {print $4}'; }
[ "$(free_gib)" -ge 6 ] || fail "only $(free_gib) GiB free on the disk of $OUTPUT; at least 6 are kept free on this Mac"
IMAGE="$OUTPUT/Driftglass-$NAMED.dmg"
VOLUME="Driftglass $NAMED"
say "bundle $SOURCE: $IDENTIFIER $NAMED, $(du -sk "$SOURCE" | awk '{print $1}') KiB, signature verified"

# Folders of its own, removed at the end whatever happens; an image it attached is detached.
TEMPORARY="${TMPDIR:-/tmp}"
STAGE="$(mktemp -d "${TEMPORARY%/}/dg-pkg-stage.XXXXXX")"
MOUNT="$(mktemp -d "${TEMPORARY%/}/dg-pkg-mount.XXXXXX")"
# The same folder as the system names it (/var is /private/var), for comparing with hdiutil info.
MOUNT_REAL="$(cd "$MOUNT" && pwd -P)"
PARTIAL="$OUTPUT/.Driftglass-$NAMED.partial-$$.dmg"
ATTACHED=0
# Is anything attached at our mount point? (hdiutil info lists every mounted image's mount points.)
mounted() { hdiutil info 2>/dev/null | awk -F'\t' -v a="$MOUNT" -v b="$MOUNT_REAL" '$NF == a || $NF == b { found = 1 } END { exit !found }'; }
cleanup() {
  # ATTACHED is set before hdiutil attach is called: a signal that arrives while it runs is handled
  # only after it has returned, by which time the image may be attached. Detaching what is not
  # attached fails harmlessly; hdiutil info is asked as well.
  if [ "$ATTACHED" = 1 ] || mounted; then
    hdiutil detach "$MOUNT" -quiet 2>/dev/null || hdiutil detach "$MOUNT" -force -quiet 2>/dev/null || true
  fi
  rm -rf "$STAGE"
  if mounted; then
    # Never remove the file behind an attached image.
    echo "package: WARNING: the image is still attached at $MOUNT; detach it with: hdiutil detach \"$MOUNT\"; then remove $PARTIAL" >&2
    return
  fi
  rmdir "$MOUNT" 2>/dev/null || true
  rm -f "$PARTIAL"
}
trap 'status=$?; cleanup; exit $status' EXIT
trap 'exit 130' INT TERM HUP

# 2. What goes into the image.
ditto "$SOURCE" "$STAGE/Driftglass.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/$INSTRUCTIONS" <<EOF
Wallpaper Engine (Driftglass $NAMED) — как установить и как удалить

Это личная программа для этого Mac. Не продукт авторов Wallpaper Engine.

УСТАНОВКА
Закройте окно Wallpaper Engine, если оно открыто (обои при этом продолжают работать).
Перетащите Driftglass.app на значок «Applications» в этом окне и согласитесь заменить. Из папки
проекта то же самое делает команда tools/app-install.sh: она сама выгрузит программу обоев,
заменит приложение и запустит её снова.

ПЕРВЫЙ ЗАПУСК
Откройте Wallpaper Engine из Steam (кнопка «ЗАПУСТИТЬ» у Wallpaper Engine в библиотеке) или из
«Программ». Окно само запускает программу обоев; macOS может показать уведомление, что
driftglass-agent работает в фоне. Обои остаются на рабочем столе и после закрытия окна.
На новой библиотеке откроется мастер первого запуска: качество, запуск при входе в систему,
реакция на звук, оформление окна. Всё это потом меняется в «Настройках».
Программа подписана подписью этого Mac и не заверена Apple: она сделана для этого Mac.

STEAM
Wallpaper Engine запускается из своей купленной строки в библиотеке Steam: «▶ ЗАПУСТИТЬ»
открывает окно на вкладке «Установлено», «✕ ЗАКРЫТЬ» закрывает окно, обои продолжают работать.
Отдельный ярлык «Driftglass» в Steam больше не нужен: если он остался, удалите его в Steam.
Если Steam обновил запись Wallpaper Engine и кнопка «ЗАПУСТИТЬ» пропала, внизу окна появится
строка об этом с кнопкой «Перезапустить Steam»: программа закроет Steam, вернёт кнопку и
запустит Steam снова. Больше ничего в файлах Steam программа не меняет.
Обои из Мастерской скачивает сам Steam, как на Windows: «Подписаться» открывает страницу обоев в
Steam, нажмите там «Подписаться»; Steam скачает их, Wallpaper Engine сам добавит их в библиотеку и
покажет. Обновления Steam тоже скачивает сам; «Настройки → Общее → Обновлять автоматически»
решает, ставить ли их сразу. «Сверить подписки со Steam» сравнивает библиотеку со списком
подписок Steam.

ВКЛАДКИ
«Установлено» — ваши обои; «Рекомендации» — подборки из Мастерской (★ подписаться на ряд,
👍 / 👎, «+» — свой ряд по слову, автору или коллекции, «Больше» — весь ряд); «Мастерская» —
поиск, фильтры, страницы. «Установлено ▾ → Настроить заставку» выбирает обои для заставки.

РЕАКЦИЯ НА ЗВУК
Обои, которые двигаются под музыку, слушают звук, который играет на этом Mac. Для этого macOS
один раз спрашивает разрешение: «Конфиденциальность и безопасность» → «Запись экрана и
системного звука» → «Только запись системного звука» → Wallpaper Engine. В программе это
«Настройки → Общее → Реакция на звук»: там видно, слышит ли она звук, и есть кнопки «Запросить
разрешение» и «Открыть Системные настройки». Звук нужен только обоям: он не сохраняется и
никуда не отправляется.

ПРАВИЛА, ГОРЯЧИЕ КЛАВИШИ, ПРОФИЛИ
«Настройки → Ещё → Правила для приложений…»: что делать с обоями, когда запущена или выбрана
другая программа. «Горячие клавиши…»: пауза, звук, следующие обои и другие; работают без
особых разрешений. Профили (раскладка мониторов и обои на каждом) сохраняются и загружаются в
«Мониторах» и в меню обоев в строке меню.

КОМАНДНАЯ СТРОКА
/Applications/Driftglass.app/Contents/MacOS/Driftglass -control pause|play|stop|mute|unmute|
nextWallpaper|closeWallpaper|getWallpaper, а также openWallpaper -file <путь>, openPlaylist
-playlist <имя>, openProfile -profile <имя>, applyProperties -properties RAW~({…})~END; с
-monitor N (0 — главный монитор) или -location. Коды выхода: 0 — сделано, 1 — отказ (причина
выводится), 2 — обои не запущены, 64 — ошибка в команде.

КАК УДАЛИТЬ
«Настройки» → «О приложении» → «Удалить…» (или меню программы → «Удалить…»). Откроется список
того, что будет удалено, с размерами, и того, что останется. Библиотека обоев остаётся, если не
включить её отдельный переключатель. Пока идёт удаление, Steam должен быть закрыт: программа
уберёт свою кнопку «ЗАПУСТИТЬ» из записи Wallpaper Engine. Саму запись Wallpaper Engine в Steam
и её папку удаляет кнопка «Удалить» в Steam. Приложение переносится в Корзину (Корзина не
очищается). Не удаляйте программу простым перетаскиванием в Корзину: программа обоев и её
задание останутся. Разрешение на звук снимают в Системных настройках.
EOF

# 3. The image.
hdiutil create -quiet -volname "$VOLUME" -srcfolder "$STAGE" -format UDZO -imagekey zlib-level=9 -ov "$PARTIAL" \
  || fail "hdiutil create did not make the image"

# 4. The signature of the image.
SIGNED="none"
if "$ROOT/tools/signing-identity.sh" print >/dev/null 2>&1; then
  "$ROOT/tools/signing-identity.sh" codesign --force --timestamp=none --identifier "Driftglass-$NAMED" "$PARTIAL" >/dev/null \
    || fail "the image could not be signed with the local identity"
  SIGNED="local identity"
else
  echo "package: WARNING: tools/signing-identity.sh print finds no signing identity: the image is NOT signed" >&2
fi

# 5. The checks.
hdiutil verify -quiet "$PARTIAL" || fail "hdiutil verify refuses the image"
if [ "$SIGNED" != "none" ]; then
  codesign --verify --strict "$PARTIAL" 2>/dev/null || fail "the signature of the image does not verify"
fi
ATTACHED=1
if [ "${DRIFTGLASS_PACKAGE_TEST_FAULT:-}" = term-during-attach ]; then (sleep 0.2; kill -TERM $$) & fi
hdiutil attach "$PARTIAL" -readonly -nobrowse -noautoopen -noverify -mountpoint "$MOUNT" -quiet || fail "the image could not be attached"
entries="$(cd "$MOUNT" && find . -mindepth 1 -maxdepth 1 ! -name '.*' -print | sed 's|^\./||' | LC_ALL=C sort | tr '\n' '|')"
expected="$(printf '%s\n' "Applications" "Driftglass.app" "$INSTRUCTIONS" | LC_ALL=C sort | tr '\n' '|')"
# The file system of the image may store the name of the instructions decomposed; compare it as one.
normalize() { /usr/bin/iconv -f UTF-8-MAC -t UTF-8 2>/dev/null <<< "$1" || printf '%s' "$1"; }
[ "$(normalize "$entries")" = "$(normalize "$expected")" ] || fail "the image holds \"$entries\", not \"$expected\""
[ -L "$MOUNT/Applications" ] && [ "$(readlink "$MOUNT/Applications")" = "/Applications" ] || fail "the link to /Applications is not right in the image"
[ -s "$MOUNT/$INSTRUCTIONS" ] || fail "«${INSTRUCTIONS}» is missing or empty in the image"
codesign --verify --deep --strict "$MOUNT/Driftglass.app" 2>/dev/null || fail "the application's signature does not verify inside the image"
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
source_hash="$(cdhash "$SOURCE")"
image_hash="$(cdhash "$MOUNT/Driftglass.app")"
[ -n "$source_hash" ] && [ "$source_hash" = "$image_hash" ] || fail "the application in the image is not the source's code (cdhash $image_hash, source $source_hash)"
[ "$(plutil -extract CFBundleShortVersionString raw -o - "$MOUNT/Driftglass.app/Contents/Info.plist")" = "$VERSION" ] \
  || fail "the version in the image is not $VERSION"
hdiutil detach "$MOUNT" -quiet || fail "the image could not be detached from $MOUNT"
ATTACHED=0

# 6. Into place.
mv -f "$PARTIAL" "$IMAGE"
size="$(stat -f %z "$IMAGE")"
sha="$(shasum -a 256 "$IMAGE" | awk '{print $1}')"
authority=""
[ "$SIGNED" = "none" ] || authority="$(codesign -dvv "$IMAGE" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
say "image $IMAGE"
say "  volume «${VOLUME}»: Driftglass.app, a link to /Applications, «${INSTRUCTIONS}»"
say "  $size bytes, SHA-256 $sha"
say "  signature: $SIGNED${authority:+ ($authority)}; hdiutil verify passed; attached read-only without Finder, the application's signature verified in it (cdhash $image_hash), detached"

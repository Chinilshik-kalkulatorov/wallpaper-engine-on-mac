#!/bin/bash
# The code-signing identity of this Mac's builds: a self-signed certificate "Driftglass Local
# Signing" with its private key, in a keychain file of its own under vendor/_signing (ignored by
# git, never committed). Why: macOS keeps a privacy permission (the system-audio recording of the
# agent) for a program whose signature it can recognise again. An ad-hoc signature is recognised
# only by the hash of the very build, so every update would ask the owner again; a signature made
# with the same certificate is recognised across builds (designated requirement: identifier plus
# the certificate's hash).
#
# What this touches: only the files in vendor/_signing. The keychain is never added to the
# owner's keychain search list (a list changed by `create-keychain` is put back exactly as it
# was), no trust setting is changed, nothing needs an administrator, nothing raises a dialog.
#
#   tools/signing-identity.sh ensure   create the identity once (default); prints its hash
#   tools/signing-identity.sh unlock   unlock the keychain for signing; prints KEYCHAIN=… and IDENTITY=…
#   tools/signing-identity.sh print    prints KEYCHAIN=… and IDENTITY=… when it exists (exit 1 otherwise)
#   tools/signing-identity.sh codesign <codesign arguments without --sign>…
#                                      signs with the identity and exits with codesign's status
#
# `codesign --keychain` finds no identity in a keychain that is not on the search list (seen on
# macOS 26.5.2), so the codesign mode puts the keychain on the user's search list for the one
# codesign call and puts the list back exactly as it was right after, also when codesign fails or
# the script is interrupted. Builds are serialised by tools/with-build-lock.sh, so two signings
# never overlap.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/vendor/_signing"
KC="$DIR/driftglass-signing.keychain-db"
PWFILE="$DIR/keychain-password"
NAME="Driftglass Local Signing"
OPENSSL=/usr/bin/openssl   # LibreSSL: its PKCS#12 files are the kind `security import` reads
mode="${1:-ensure}"

identity_hash() {
  /usr/bin/security find-identity -p codesigning "$KC" 2>/dev/null \
    | awk -v name="\"$NAME\"" 'index($0, name) && $2 ~ /^[0-9A-F]{40}$/ { print $2; exit }'
}

unlock() { /usr/bin/security unlock-keychain -p "$(cat "$PWFILE")" "$KC"; }

search_list() {   # the user's keychain search list, one path per line
  /usr/bin/security list-keychains -d user | while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%\"}"; line="${line#\"}"
    [ -n "$line" ] && printf '%s\n' "$line"
  done
}

case "$mode" in
  codesign)
    shift
    [ -f "$KC" ] && [ -f "$PWFILE" ] || { echo "no signing identity: run tools/signing-identity.sh ensure" >&2; exit 1; }
    unlock
    hash="$(identity_hash)"; [ -n "$hash" ] || { echo "the keychain holds no identity \"$NAME\"" >&2; exit 1; }
    LIST=(); while IFS= read -r k; do [ "$k" = "$KC" ] || LIST+=("$k"); done < <(search_list)   # a leftover of an interrupted run goes
    [ "${#LIST[@]}" -gt 0 ] || { echo "could not read the keychain search list" >&2; exit 1; }
    put_back() { /usr/bin/security list-keychains -d user -s "${LIST[@]}"; }
    trap put_back EXIT INT TERM HUP
    /usr/bin/security list-keychains -d user -s "${LIST[@]}" "$KC"
    status=0
    /usr/bin/codesign --keychain "$KC" --sign "$hash" "$@" || status=$?
    put_back; trap - EXIT INT TERM HUP
    exit "$status" ;;
  print)
    [ -f "$KC" ] && [ -f "$PWFILE" ] || exit 1
    hash="$(identity_hash)"; [ -n "$hash" ] || exit 1
    echo "KEYCHAIN=$KC"; echo "IDENTITY=$hash"; exit 0 ;;
  unlock)
    [ -f "$KC" ] && [ -f "$PWFILE" ] || { echo "no signing identity: run tools/signing-identity.sh ensure" >&2; exit 1; }
    unlock
    hash="$(identity_hash)"; [ -n "$hash" ] || { echo "the keychain holds no identity \"$NAME\"" >&2; exit 1; }
    echo "KEYCHAIN=$KC"; echo "IDENTITY=$hash"; exit 0 ;;
  ensure) ;;
  *) echo "usage: $0 [ensure|unlock|print]" >&2; exit 2 ;;
esac

if [ -f "$KC" ] && [ -f "$PWFILE" ]; then
  unlock
  hash="$(identity_hash)"
  if [ -n "$hash" ]; then echo "identity exists: $hash ($NAME) in $KC"; exit 0; fi
  echo "the keychain $KC exists without the identity; move it away by hand and run this again" >&2
  exit 1
fi
[ ! -e "$KC" ] || { echo "$KC exists without its password file; move it away by hand" >&2; exit 1; }

mkdir -p "$DIR"; chmod 700 "$DIR"
WORK="$(mktemp -d "$DIR/make.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
umask 077
"$OPENSSL" rand -hex 24 > "$PWFILE"
P12PASS="$("$OPENSSL" rand -hex 16)"

cat > "$WORK/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
  -out "$WORK/identity.p12" -passout "pass:$P12PASS"

# `create-keychain` may add the new file to the user's search list: remember the list and put
# it back exactly, so the owner's keychains are left as they were.
BEFORE=()
while IFS= read -r line; do
  line="${line#"${line%%[![:space:]]*}"}"; line="${line%\"}"; line="${line#\"}"
  [ -n "$line" ] && BEFORE+=("$line")
done < <(/usr/bin/security list-keychains -d user)
/usr/bin/security create-keychain -p "$(cat "$PWFILE")" "$KC"
/usr/bin/security list-keychains -d user -s "${BEFORE[@]}"
/usr/bin/security set-keychain-settings "$KC"          # no automatic lock while a build signs
unlock
/usr/bin/security import "$WORK/identity.p12" -k "$KC" -P "$P12PASS" -T /usr/bin/codesign >/dev/null
/usr/bin/security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$(cat "$PWFILE")" "$KC" >/dev/null
cp "$WORK/cert.pem" "$DIR/certificate.pem"
hash="$(identity_hash)"
[ -n "$hash" ] || { echo "the identity was not found after the import" >&2; exit 1; }
echo "identity created: $hash ($NAME) in $KC"
echo "search list unchanged: $(/usr/bin/security list-keychains -d user | tr -d ' \n')"

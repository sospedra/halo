#!/bin/sh
# Installs Halo, a native macOS app, from its latest GitHub release:
#   curl -fsSL https://github.com/sospedra/halo/releases/latest/download/install.sh | sh
# It checks the SHA-256, the signature, the team and the notarization before Halo.app goes into place.
# HALO_BASE_URL     the folder with Halo.zip and checksums.txt. Default: the latest release.
# HALO_INSTALL_DIR  the folder for Halo.app. Default: /Applications when writable, else ~/Applications.
# HALO_NO_OPEN=1    installs Halo without opening it.
set -eu

TEAM_ID="LL826YGHVV"
BUNDLE_ID="me.sospedra.halo"
MIN_MACOS=15
BASE_URL="${HALO_BASE_URL:-https://github.com/sospedra/halo/releases/latest/download}"
WORK=""
STAGED=""

say() { printf '%s\n' "$*"; }

fail() {
  printf 'Halo was not installed: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [ -n "$STAGED" ]; then rm -rf "$STAGED"; fi
  if [ -n "$WORK" ]; then rm -rf "$WORK"; fi
}

check_macos() {
  version="$(sw_vers -productVersion)"
  major="${version%%.*}"
  if ! [ "$major" -ge "$MIN_MACOS" ] 2>/dev/null; then
    fail "Halo needs macOS $MIN_MACOS or later. This Mac runs macOS $version."
  fi
}

fetch() { # $1: a file of the release
  curl -fsSL --proto-redir =https -o "$WORK/$1" "$BASE_URL/$1" || fail "could not download $BASE_URL/$1."
}

verify_checksum() {
  expected="$(awk '$2 == "Halo.zip" || $2 == "*Halo.zip" { print $1; exit }' "$WORK/checksums.txt")"
  [ -n "$expected" ] || fail "checksums.txt lists no SHA-256 for Halo.zip."
  actual="$(shasum -a 256 "$WORK/Halo.zip" | awk '{ print $1 }')"
  [ "$actual" = "$expected" ] || fail "the SHA-256 of Halo.zip is $actual, but checksums.txt says $expected."
  say "The SHA-256 of Halo.zip matches checksums.txt."
}

unpack() {
  mkdir "$WORK/unpacked"
  ditto -x -k "$WORK/Halo.zip" "$WORK/unpacked" || fail "could not unpack Halo.zip."
  [ -d "$WORK/unpacked/Halo.app" ] || fail "Halo.zip holds no Halo.app."
}

verify_team() { # $1: an app
  details="$(codesign -dv "$1" 2>&1)" || fail "could not read the signature of Halo.app."
  team="$(printf '%s\n' "$details" | sed -n 's/^TeamIdentifier=//p')"
  case "$team" in
    "$TEAM_ID") ;;
    "" | "not set") fail "Halo.app carries no team signature. Halo's team is $TEAM_ID." ;;
    *) fail "Halo.app is signed by team $team, not by Halo's team $TEAM_ID." ;;
  esac
  identifier="$(printf '%s\n' "$details" | sed -n 's/^Identifier=//p')"
  [ "$identifier" = "$BUNDLE_ID" ] || fail "Halo.app has the identifier $identifier, not $BUNDLE_ID."
}

verify_app() { # $1: an app
  codesign --verify --deep --strict "$1" 2>/dev/null || fail "the code signature of Halo.app is not valid."
  verify_team "$1"
  spctl --assess --type execute "$1" 2>/dev/null || fail "Gatekeeper rejects Halo.app: it is not notarized."
  say "Halo.app is signed by team $TEAM_ID and notarized."
}

target_folder() {
  folder="${HALO_INSTALL_DIR:-}"
  if [ -z "$folder" ] && [ -w /Applications ]; then folder="/Applications"; fi
  if [ -z "$folder" ]; then folder="$HOME/Applications"; fi
  mkdir -p "$folder" || fail "could not make the folder $folder."
  (cd "$folder" && pwd -P)
}

version_of() { # $1: an app
  plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist" 2>/dev/null || true
}

# True when version $1 is older than version $2. A version is dotted numbers, such as 0.10.2.
is_older() {
  [ "$1" != "$2" ] || return 1
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$1" ]
}

is_running() { # $1: an app
  for app in $(lsappinfo find bundleid="$BUNDLE_ID" 2>/dev/null); do
    if lsappinfo info -only bundlepath "$app" 2>/dev/null | grep -qF "=\"$1\""; then return 0; fi
  done
  return 1
}

# True when the copy in place must give way to version $2. Stops when that copy runs.
replaces() { # $1: the installed app, $2: the new version
  [ -d "$1" ] || return 0
  installed="$(version_of "$1")"
  if [ "$installed" = "$2" ]; then
    say "Halo $2 is already in $(dirname "$1")."
    return 1
  fi
  if is_older "$2" "$installed"; then
    say "Halo $installed in $(dirname "$1") is newer than $2. It stays."
    return 1
  fi
  if is_running "$1"; then fail "Halo $installed runs from $1. Quit Halo, then run this command again."; fi
  return 0
}

place() { # $1: the verified app, $2: the folder
  new="$(version_of "$1")"
  if ! replaces "$2/Halo.app" "$new"; then return 0; fi
  STAGED="$2/.Halo.app.$$"
  ditto "$1" "$STAGED" || fail "could not copy Halo.app into $2."
  rm -rf "$2/Halo.app"
  mv "$STAGED" "$2/Halo.app" || fail "could not move Halo.app into $2."
  STAGED=""
  say "Installed Halo $new in $2."
}

open_halo() { # $1: the installed app
  if [ "${HALO_NO_OPEN:-}" = "1" ]; then return 0; fi
  if open "$1"; then return 0; fi
  say "Open Halo from $1."
}

main() {
  check_macos
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/halo-install.XXXXXX")"
  say "Downloading Halo from $BASE_URL"
  fetch Halo.zip
  fetch checksums.txt
  verify_checksum
  unpack
  verify_app "$WORK/unpacked/Halo.app"
  folder="$(target_folder)"
  place "$WORK/unpacked/Halo.app" "$folder"
  open_halo "$folder/Halo.app"
}

# The whole script is read before main runs, so a cut download runs nothing.
main "$@"

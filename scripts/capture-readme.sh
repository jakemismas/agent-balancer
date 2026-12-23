#!/usr/bin/env bash
# Makes the README pictures in docs/media, and seven of them in design/screenshots under the
# design reference's names, from the running app. A capture build of the app, compiled with
# -DREADME_CAPTURE into its own build folder so the shipped app carries none of it, runs once per
# picture against a fresh made-up home from scripts/readme-fixture.sh. It opens the menu or Manage
# accounts through its own code over a made-up backdrop window and writes the window server's
# picture of its own windows, which needs no permission. Light and dark come from an appearance
# the capture build forces; the menu opens at the height the app gives it. With the pictures, the
# README's status transcript becomes the hero fixture's own, so the two agree.
# Safety: each copy of the app starts with env -i and only HOME (a fixture this run made, checked
# by its real path first), PATH with the fixture's fake claude first, TMPDIR inside the fixture,
# LANG and its own capture settings. The script never uses open or LaunchServices, and the
# capture build quits at once when HOME is not such a fixture. The checks on the real home, the
# output folder and each fixture live in scripts/capture-guard.sh. The screen must be unlocked; the
# script keeps the display awake while it runs.
# Usage: capture-readme.sh [--set readme|next] [--only <picture>] [--out <folder>]
#                          [--launcher <program>]
#   --set readme   the eight README pictures, copied into docs/media, and seven of them into
#                  design/screenshots under the design reference's names (the default)
#   --set next     the menu with each Next launch shape, light and dark, left in the run folder
#   --only         makes one picture of the set into the run folder and leaves docs/media and
#                  design/screenshots alone
#   --out          the folder for the app, the fixtures and the pictures (build/readme-capture)
#   --launcher     starts each copy as `<program> <app> <home> AB_NAME=value ...` instead of
#                  env -i, after the same checks
set -euo pipefail

# The real path: the app refuses an output path that names a link.
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
# It clears REAL_HOME, RUN and MARK, so only the lines below set them.
. "$ROOT/scripts/capture-guard.sh"

SET=readme
OUT="$ROOT/build/readme-capture"
LAUNCHER=""
ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --set) SET=${2:-}; shift 2 ;;
    --out) OUT=${2:-}; shift 2 ;;
    --launcher) LAUNCHER=${2:-}; shift 2 ;;
    --only) ONLY=${2:-}; shift 2 ;;
    *) echo "usage: capture-readme.sh [--set readme|next] [--only <picture>] [--out <folder>] [--launcher <program>]" >&2; exit 2 ;;
  esac
done

refuse() { echo "capture-readme: $*" >&2; exit 1; }

# Picture, target, fixture, appearance, width in points (the README's width for it), account.
case "$SET" in
  readme)
    PICTURES="hero-light hero hero light 429 -
hero-dark hero hero dark 429 -
menu-light menu menu light 429 -
menu-dark menu menu dark 429 -
manage-tokens-light manage tokens light 752 spare-b
manage-tokens-dark manage tokens dark 752 spare-b
manage-folders-light manage folders light 752 spare-b
manage-folders-dark manage folders dark 752 spare-b"
    ;;
  next)
    PICTURES="next-split-light menu hero light 441 -
next-split-dark menu hero dark 441 -
next-both-light menu next-both light 441 -
next-both-dark menu next-both dark 441 -
next-one-light menu next-one light 441 -
next-one-dark menu next-one dark 441 -"
    ;;
  *) refuse "unknown set $SET" ;;
esac
if [ -n "$ONLY" ]; then
  PICTURES="$(awk -v n="$ONLY" '$1 == n' <<EOF
$PICTURES
EOF
)"
  [ -n "$PICTURES" ] || refuse "no picture $ONLY in the set $SET"
fi

# From the user database by its real path, never from HOME or an argument.
REAL_HOME="$(user_home)" || exit 1
[ -z "$LAUNCHER" ] || [ -x "$LAUNCHER" ] || refuse "the launcher is not a program: $LAUNCHER"

# Checked by the real path of its nearest existing parent before anything is made, and again
# once it exists.
OUT="$(safe_folder "$OUT")" || exit 1
mkdir -p "$OUT"
OUT="$(real_folder "$OUT")" || refuse "cannot resolve the output folder $OUT"
safe_folder "$OUT" > /dev/null

# The window server draws no window while the screen is locked, so every picture would be empty.
if ioreg -n Root -d1 | grep -F '"CGSSessionScreenIsLocked"=Yes' > /dev/null; then
  refuse "the screen is locked: unlock it and run this again"
fi

# Manage accounts turns its actions off unless agent-balancer is at one of the app's two fixed
# paths. During a capture the app runs it only to ask for its version, as the status is fresh.
[ -x /opt/homebrew/bin/agent-balancer ] || [ -x /usr/local/bin/agent-balancer ] \
  || refuse "install agent-balancer first: Manage accounts looks for it at a fixed path"

# The capture build, in its own build folder.
SCRATCH="$ROOT/.build/readme-capture"
FLAGS=(-c release --scratch-path "$SCRATCH" -Xswiftc -DREADME_CAPTURE)
echo "capture-readme: building the capture app"
if ! swift build "${FLAGS[@]}" --product AgentBalancerBar > "$OUT/build.log" 2>&1 \
  || ! swift build "${FLAGS[@]}" --product agent-balancer >> "$OUT/build.log" 2>&1; then
  grep -E "error:" "$OUT/build.log" | cut -c1-300 >&2 || true
  refuse "the build failed, see $OUT/build.log"
fi
BIN_DIR="$(swift build "${FLAGS[@]}" --product AgentBalancerBar --show-bin-path)"
CLI="$BIN_DIR/agent-balancer"

APP="$OUT/app/AgentBalancerBar.app"
mkdir -p "$APP/Contents/MacOS"
cp -f "$BIN_DIR/AgentBalancerBar" "$APP/Contents/MacOS/AgentBalancerBar"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>AgentBalancerBar</string>
  <key>CFBundleIdentifier</key><string>app.agent-balancer.bar.capture</string>
  <key>CFBundleExecutable</key><string>AgentBalancerBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.0</string>
  <key>CFBundleVersion</key><string>0.0.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - --timestamp=none "$APP" > /dev/null 2>&1
codesign --verify "$APP"

# Wakes the display and keeps it on until this script ends, for the same reason.
caffeinate -d -u -w $$ &

# A fresh run folder: every fixture below is new, and nothing is deleted.
RUN="$(mktemp -d "$OUT/run.XXXXXX")"
RUN="$(real_folder "$RUN")" || refuse "cannot resolve the run folder $RUN"
mkdir "$RUN/fixtures" "$RUN/pictures"
MARK="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
# Every fixture of this run counts its reset times from this hour, so all its pictures and the
# README's transcript show the same times.
BASE=$(($(date +%s) / 3600 * 3600))

# Runs a program in the fixture with only these variables and the ones given before it: the app,
# the command line tool and the fake claude it starts see nothing else of this shell.
in_fixture() {
  local h=$1
  shift
  env -i HOME="$h" PATH="$h/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$h/tmp/" \
    LANG=en_US.UTF-8 "$@"
}

# Runs the command line tool in the fixture, with a terminal when it asks for a typed answer.
tool() {
  local h=$1
  shift
  check_home "$h"
  in_fixture "$h" "$CLI" "$@"
}
# The one place a typed consent is answered, and only in a fixture this run made: check_home
# refuses any other home before the answer is sent.
typed() {
  local h=$1 answer=$2
  shift 2
  check_home "$h"
  # The pipe stays open a second: script can send the end of input ahead of a line with it.
  { printf '%s\n' "$answer"; sleep 1; } | script -q /dev/null env -i HOME="$h" \
    PATH="$h/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$h/tmp/" LANG=en_US.UTF-8 \
    TERM=dumb "$CLI" "$@"
}

# Starts one copy of the app in the fixture and waits for it to quit, at most two minutes.
launch() {
  local h=$1
  shift
  check_home "$h"
  (
    cd "$h"
    if [ -n "$LAUNCHER" ]; then
      exec "$LAUNCHER" "$APP" "$h" "$@"
    fi
    # exec, so the pid below is the app's own.
    exec env -i HOME="$h" PATH="$h/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$h/tmp/" \
      LANG=en_US.UTF-8 "$@" "$APP/Contents/MacOS/AgentBalancerBar"
  ) > "$h/capture.log" 2>&1 &
  local pid=$! ticks=0
  while kill -0 "$pid" 2> /dev/null; do
    if [ "$ticks" -ge 1200 ]; then
      kill "$pid" 2> /dev/null || true
      wait "$pid" 2> /dev/null || true
      refuse "the app did not quit in time; see $h/capture.log"
    fi
    sleep 0.1
    ticks=$((ticks + 1))
  done
  wait "$pid" || refuse "the capture failed; see $h/capture.log"
}

while read -r name target fixture look width account; do
  h="$RUN/fixtures/$name"
  scripts/readme-fixture.sh "$h" "$fixture" "$BASE"
  : > "$h/.readme-capture-$MARK"
  # The app writes its pictures into build/capture here; it makes only the last folder.
  mkdir "$h/build"
  folders="$(ls "$h/.agent-balancer/accounts")"
  if [ -n "$folders" ]; then
    typed "$h" accept link --accept-source-change > "$h/setup.log" 2>&1
    for label in $folders; do
      typed "$h" "$label" link "$label" >> "$h/setup.log" 2>&1
      plutil -extract linkedLabels json -o - "$h/.agent-balancer/links.json" 2> /dev/null \
        | grep -F "\"$label\"" > /dev/null || refuse "linking $label failed; see $h/setup.log"
    done
  fi
  tool "$h" refresh >> "$h/setup.log" 2>&1 || true
  [ -f "$h/.agent-balancer/state/status.json" ] || refuse "no status document; see $h/setup.log"
  [ "$name" != hero-light ] || tool "$h" status --cached > "$RUN/hero-status.txt"
  settings=(AB_CAPTURE_FIXTURE="$MARK" AB_CAPTURE_TARGET="$target" AB_CAPTURE_APPEARANCE="$look"
    AB_CAPTURE_NAME="$name" AB_CAPTURE_WIDTH="$width")
  [ "$account" = - ] || settings+=(AB_CAPTURE_SELECT="$account")
  [ -z "${AB_CAPTURE_EVIDENCE:-}" ] || settings+=(AB_CAPTURE_EVIDENCE=1)
  launch "$h" "${settings[@]}"
  png="$h/build/capture/$name.png"
  [ -f "$png" ] || refuse "no picture for $name; see $h/capture.log"
  pixels="$(sips -g pixelWidth "$png" | awk '/pixelWidth/ {print $2}')"
  [ "$pixels" = "$((width * 2))" ] \
    || refuse "$name is $pixels pixels wide, not $((width * 2)): open the menu bar on a Retina screen"
  cp "$h/build/capture/$name"*.png "$RUN/pictures/"
  echo "capture-readme: $name"
done <<EOF
$PICTURES
EOF

if [ "$SET" = readme ] && [ -z "$ONLY" ]; then
  # Only a whole set reaches docs/media and design/screenshots.
  while read -r name _; do cp "$RUN/pictures/$name.png" "docs/media/$name.png"; done <<EOF
$PICTURES
EOF
  # The design reference keeps its own names; its render pictures show the menu and the hero.
  while read -r shot name; do cp "$RUN/pictures/$name.png" "design/screenshots/$shot.png"; done <<EOF
manage-folders-light manage-folders-light
manage-folders-dark manage-folders-dark
manage-tokens-light manage-tokens-light
manage-tokens-dark manage-tokens-dark
render-light menu-light
render-dark menu-dark
render-full-light hero-light
EOF
  echo "capture-readme: the eight pictures are in docs/media, seven of them in design/screenshots"
  # The README's status transcript of the pictured accounts: the hero fixture's own status.
  [ -s "$RUN/hero-status.txt" ] || refuse "no status of the hero fixture"
  awk -v out="$RUN/hero-status.txt" '
    skip && /^   ```$/ { skip = 0 }
    !skip { print }
    /^   \$ agent-balancer status --cached$/ {
      while ((getline line < out) > 0) print "   " line
      skip = 1
    }
  ' README.md > "$RUN/README.md"
  grep -F "   $(head -1 "$RUN/hero-status.txt")" "$RUN/README.md" > /dev/null \
    || refuse "the README has no status transcript to update"
  cp "$RUN/README.md" README.md
  echo "capture-readme: the README's status transcript is the hero fixture's"
fi
echo "capture-readme: run folder $RUN"

#!/usr/bin/env bash
# Makes one made-up home for scripts/capture-readme.sh: a config of example.com accounts, fake
# token files, folder accounts and a fake claude in .local/bin that prints canned usage, so no
# real account, token or claude is ever read or run.
# Usage: readme-fixture.sh <new folder> <fixture> [base]
# It refuses a folder that exists, and one whose real path is the home or inside its .claude or
# .agent-balancer, before it makes anything.
# Reset times count from base, in seconds since 1970 (the current hour by default), so every
# fixture of one capture run shows the same times.
# Fixtures: hero (one account next for All models and another next for Fable), next-both (one
# account next for both), next-one (Fable has no account), menu (five accounts, one limited and
# one whose sign-in was rejected), tokens and folders (five token or folder accounts, one ending
# soon).
set -euo pipefail
# It clears REAL_HOME, so only the line below sets it.
. "$(dirname "$0")/capture-guard.sh"

if [ $# -ne 2 ] && [ $# -ne 3 ]; then
  echo "usage: readme-fixture.sh <new folder> <fixture> [base]" >&2
  exit 2
fi
H=$1
NAME=$2
BASE=${3:-$(($(date +%s) / 3600 * 3600))}
case "$BASE" in
  "" | *[!0-9]*) echo "readme-fixture: the base must be seconds since 1970" >&2; exit 2 ;;
esac
case "$H" in /*) ;; *) echo "readme-fixture: the folder must be an absolute path" >&2; exit 2 ;; esac
# From the user database by its real path, never from HOME or an argument.
REAL_HOME="$(user_home)" || exit 1

# One account per line: label, kind, role, 5-hour use, weekly use, Fable use (- for no reading),
# hours to the weekly reset, mode (ok or rejected) and ends (-, soon, or days to its last day).
# Use is a fraction of the cap, as the probe reports it. Every account with a reading gets a 5-hour
# window (its first column); the home sets no menu.showFable, so the app hides the Fable meter and
# the Fable column only decides the Next launch for Fable line.
MAIN="main login main 0.18 0.41 0.12 96 ok -"
case "$NAME" in
  hero)
    ROWS="$MAIN
personal token pool 0.09 0.47 0.93 20 ok -
lab token pool 0.04 0.22 0.08 53 ok -"
    ;;
  next-both)
    ROWS="$MAIN
personal token pool 0.09 0.47 0.30 20 ok -
lab token pool 0.04 0.22 0.08 53 ok -"
    ;;
  next-one)
    ROWS="main login main 0.18 0.41 0.92 96 ok -
personal token pool 0.09 0.47 0.93 20 ok -
lab token pool 0.04 0.22 0.95 53 ok -"
    ;;
  menu)
    ROWS="$MAIN
personal token pool 0.09 0.47 0.93 20 ok -
lab folder pool 0.04 0.22 0.08 53 ok -
spare-a token pool 0.80 1.00 - 50 ok 8
spare-b folder pool 0 0 - 24 rejected soon"
    ;;
  tokens | folders)
    KIND=token
    [ "$NAME" = folders ] && KIND=folder
    ROWS="$MAIN
personal $KIND pool 0.09 0.47 0.93 20 ok -
lab $KIND pool 0.04 0.22 0.08 53 ok -
spare-a $KIND pool 0.80 1.00 - 50 ok 8
spare-b $KIND pool 0.20 0.61 0.91 108 ok soon"
    ;;
  *)
    echo "readme-fixture: unknown fixture $NAME" >&2
    exit 2
    ;;
esac

# A fresh folder only, checked by its parent's real path before anything is made; mkdir fails
# when it is already there.
H="$(safe_folder "$H")" || exit 1
mkdir "$H"
umask 077
mkdir -p "$H/.claude" "$H/.agent-balancer/tokens" "$H/.agent-balancer/accounts" \
  "$H/.local/fake-claude" "$H/tmp"
chmod 755 "$H" "$H/.local" "$H/tmp"
mkdir -m 755 "$H/.local/bin"
printf '# Shared settings of the made-up accounts.\n' > "$H/.claude/CLAUDE.md"
printf '%s\n' "$BASE" > "$H/.local/fake-claude/.base"

accounts=""
created=0
while read -r label kind role five week fable hours mode ends; do
  key="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  entry="\"label\": \"$label\", \"kind\": \"$kind\", \"role\": \"$role\", \"email\": \"$label@example.com\", \"accountKey\": \"$key\""
  case "$ends" in
    -) ;;
    soon) entry="$entry, \"endingSoon\": true" ;;
    *) entry="$entry, \"endsAt\": \"$(date -v+"$ends"d +%Y-%m-%d)\"" ;;
  esac
  if [ "$kind" = token ]; then
    # Tokens of different ages, so each shows its own days left.
    created=$((created + 9))
    entry="$entry, \"tokenCreatedAt\": \"$(date -u -v-"$created"d +%Y-%m-%dT%H:00:00Z)\""
    printf '{"env": {"CLAUDE_CODE_OAUTH_TOKEN": "fake-token-%s"}}\n' "$label" \
      > "$H/.agent-balancer/tokens/$label.json"
  fi
  if [ "$kind" = folder ]; then
    mkdir -p "$H/.agent-balancer/accounts/$label/.claude"
  fi
  accounts="$accounts${accounts:+,
}    { $entry }"
  printf 'FIVE=%s\nWEEK=%s\nFABLE=%s\nHOURS=%s\nMODE=%s\nEMAIL=%s\n' \
    "$five" "$week" "$fable" "$hours" "$mode" "$label@example.com" > "$H/.local/fake-claude/$label"
done <<EOF
$ROWS
EOF

printf '{\n  "schemaVersion": 1,\n  "sharedSource": "~/.claude",\n  "accounts": [\n%s\n  ]\n}\n' \
  "$accounts" > "$H/.agent-balancer/config.json"

# The app and the tool look for claude in ~/.local/bin first, so they find this one.
cat > "$H/.local/bin/claude" <<'FAKE'
#!/bin/sh
# Fake claude for the README fixtures: canned answers for made-up accounts, nothing else.
D="$HOME/.local/fake-claude"
echo "$*" >> "$HOME/fake-claude.log"
KEY=main
case "${CLAUDE_CONFIG_DIR:-}" in */accounts/*/.claude) KEY=$(basename "$(dirname "$CLAUDE_CONFIG_DIR")") ;; esac
prev=""
for a in "$@"; do
  [ "$prev" = "--settings" ] && KEY=$(basename "$a" .json)
  prev=$a
done
FIVE=0; WEEK=0; FABLE=-; HOURS=24; MODE=ok; EMAIL=""
[ -f "$D/$KEY" ] && . "$D/$KEY"
if [ "${1:-}" = auth ]; then
  [ "$MODE" = rejected ] && { echo '{"loggedIn":false}'; exit 1; }
  DIR=""
  [ -n "${CLAUDE_CONFIG_DIR:-}" ] && DIR=",\"configDirectory\":\"$CLAUDE_CONFIG_DIR\""
  echo "{\"loggedIn\":true,\"email\":\"$EMAIL\",\"planTier\":\"max_20x\",\"subscriptionType\":\"max\",\"loginExpiresAt\":$(($(date +%s) + 3456000))$DIR}"
  exit 0
fi
if [ "$MODE" = rejected ]; then
  echo '{"type":"result","is_error":true,"api_error_status":401,"subtype":"error_during_execution","result":"Invalid authentication credentials"}'
  exit 1
fi
BASE=$(cat "$D/.base")
R5=$(date -u -r $((BASE + 10800)) +%Y-%m-%dT%H:%M:%SZ)
R7=$(date -u -r $((BASE + HOURS * 3600)) +%Y-%m-%dT%H:%M:%SZ)
F=""
[ "$FABLE" = - ] || F=",\"seven_day_overage_included\":{\"utilization\":$FABLE,\"resetsAt\":\"$R7\"}"
echo "{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"unifiedWindows\":{\"five_hour\":{\"utilization\":$FIVE,\"resetsAt\":\"$R5\"},\"seven_day\":{\"utilization\":$WEEK,\"resetsAt\":\"$R7\"}$F}}}"
echo '{"type":"result","is_error":false,"result":"OK"}'
FAKE
chmod 755 "$H/.local/bin/claude"

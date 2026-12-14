#!/usr/bin/env bash
# Prints the CHANGELOG.md entry for a release version. A -rcN version prints the entry of its base
# version. Fails when the entry is missing, empty or over 120,000 characters.
# Usage: release-notes.sh VERSION [CHANGELOG]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
version="${1:?release-notes: needs a version}"
file="${2:-$ROOT/CHANGELOG.md}"
base="${version%%-rc*}"

notes="$(awk -v want="## $base" '
  $0 == want { on = 1; next }
  on && /^## / { exit }
  on { print }
' "$file")"
# Drop blank lines at both ends.
notes="$(printf '%s\n' "$notes" | sed -e '/./,$!d' | sed -e ':a' -e '/^\n*$/{$d;N;ba' -e '}')"
if [ -z "$(printf '%s' "$notes" | tr -d '[:space:]')" ]; then
  echo "release-notes: $file has no entry for $base." >&2
  exit 1
fi
# GitHub refuses a release body past 125,000 characters; stop well before that. Counting bytes that
# are not UTF-8 continuation bytes gives characters in every locale.
count="$(printf '%s' "$notes" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d '[:space:]')"
if [ "$count" -gt 120000 ]; then
  echo "release-notes: the entry for $base holds $count characters, over the limit of 120000. Shorten the CHANGELOG entry for this release." >&2
  exit 1
fi
printf '%s\n' "$notes"

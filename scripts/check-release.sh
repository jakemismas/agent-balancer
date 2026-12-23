#!/usr/bin/env bash
# Checks that the README's quick start, docs/RELEASING.md, the release workflow and the formula
# template agree with what scripts/package-release.sh makes: the formula name, the tap and the
# line that trusts the formula, the artifact names, the attestation line and the skill path.
# It also checks, as docs/RELEASING.md says, that the release workflow creates the tag: its Publish
# step has no if: and runs gh release create "v$VERSION" with --target "$SHA"; the Check the inputs
# step and the Publish step, before gh release create, hold the tag check that stops a run when the
# tag already exists on origin at another commit; no line passes --verify-tag or runs git push;
# and no other line names the tag (v$VERSION, v${VERSION} or v${{ inputs.version }}), refs/tags,
# ls-remote or the tag check's variables. It reads the workflow's text only, so a step that
# reaches the tag without naming it in one of these ways, such as a script the workflow runs, is
# not seen.
# It also checks that the release workflow, after its Package step and before its Attest step,
# installs the formula it built from a local tap by the commands this script holds, each line
# whole and in order, with no if:, continue-on-error: or shell: on that step or on Attest and no
# defaults: in the workflow, and that the formula template keeps the url line that step points at
# the archive.
# It also checks that the Require, Check the inputs and Publish steps take SHA from github.sha,
# that the Check the inputs, Publish and Package steps keep their commands whole and in order, that
# Check the inputs comes before Package with no if:, continue-on-error: or shell:, that the Publish
# step lists the tags again after gh release create, and that no line passes --draft or runs a
# second gh release create.
# It also checks that CI and the release run install gitleaks only with scripts/install-gitleaks.sh.
# It also checks that the guide keeps step 1's move rule (unchanged and in order) and step 3's pin
# step (shippedNotes).
# It also checks that CI keeps its jobs' time limits (every job has one) and its concurrency group
# with no key but group and cancel-in-progress, with no job-level concurrency key and no other
# workflow named ci. It reads a key plain, quoted, with spaces before the colon, a tab after it or
# as "? key", reads .yml and .yaml files, refuses a job written as a flow mapping or with an anchor,
# alias or tag and a workflow written as one flow mapping, and stops when it cannot list the
# workflows folder or read a file. It does not follow a merge key (<<:) that carries a key in, a
# name written as a block scalar, or a key set by a file that a workflow includes.
# With --made, it also reads what a dry run printed and made: the file names in the lines that
# scripts/package-release.sh --dry-run prints and the app that the zip holds against the README's
# install section, docs/RELEASING.md and the Attest and Publish steps of the release workflow, and
# the files themselves (the archive's layout, SHA256SUMS and the filled formula).
# Usage: check-release.sh [--made printed-lines-file release-folder [--owner owner]] [root]
set -euo pipefail
# Under pipefail, a pipe into grep -q or head fails when its writer is cut off, so none is used.

MADE_PRINTED=""
MADE_OUT=""
MADE_OWNER=""
if [ "${1:-}" = "--made" ]; then
  [ $# -ge 3 ] || { echo "usage: check-release.sh --made printed-lines-file release-folder [--owner owner] [root]" >&2; exit 2; }
  MADE_PRINTED="$2"
  MADE_OUT="$3"
  shift 3
  if [ "${1:-}" = "--owner" ]; then
    MADE_OWNER="${2:?--owner needs a value}"
    shift 2
  fi
  case "$MADE_PRINTED" in /*) ;; *) MADE_PRINTED="$PWD/$MADE_PRINTED" ;; esac
  case "$MADE_OUT" in /*) ;; *) MADE_OUT="$PWD/$MADE_OUT" ;; esac
fi
ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd -P)}"
cd "$ROOT"

fail=0
bad() { echo "FAIL release: $1" >&2; fail=1; }
has() { grep -qF -- "$2" "$1" || bad "$1 lacks: $2"; }
# Prints the lines nested under the first input line equal to $1, skipping blanks and comments.
block() {
  awk -v want="$1" '
    !on { if ($0 == want) { on = 1; match($0, /[^ ]/); top = RSTART - 1 }; next }
    /^[[:space:]]*(#|$)/ { next }
    { match($0, /[^ ]/); if (RSTART - 1 <= top) exit; print }
  '
}
# Prints each job of the jobs block on stdin that sets the job-level key $1, at any indentation,
# written plain, quoted, with spaces before the colon, a tab after it or as an explicit "? key".
jobs_setting() {
  awk -v key="$1" -v q="'" '
    { match($0, /[^ ]/); d = RSTART - 1; text = substr($0, RSTART) }
    NR == 1 || d <= top { top = d; job = text; sub(/:.*/, "", job); child = -1; next }
    child < 0 { child = d }
    d == child {
      k = text; sub(/^\? +/, "", k)
      if (k ~ ("^[\"" q "]?" key "[\"" q "]?[ \t]*(:([ \t]|$)|$)")) print job
    }
  '
}
# Prints each job of the jobs block on stdin that is written as a flow mapping, with an anchor, an
# alias or a tag, which a read of its lines does not follow.
unreadable_jobs() {
  awk '
    { match($0, /[^ ]/); d = RSTART - 1; text = substr($0, RSTART) }
    NR == 1 || d <= top {
      top = d; job = text; sub(/:.*/, "", job)
      rest = text; sub(/^[^:]*:[ \t]*/, "", rest)
      if (rest ~ /^[{&*!]/) print job
    }
  '
}
# Prints the first line of each job of the jobs block on stdin.
job_lines() {
  awk '{ match($0, /[^ ]/); d = RSTART - 1 } NR == 1 || d <= top { top = d; print }'
}
# Prints the top-level name of the workflow on stdin, plain or quoted, with its comment cut off.
workflow_name() {
  awk -v q="'" '
    function val(v) {
      sub(/[ \t]+#.*$/, "", v); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      if (v ~ /^".*"$/ || v ~ ("^" q ".*" q "$")) v = substr(v, 2, length(v) - 2)
      return v
    }
    pend { if ($0 ~ /^:([ \t]|$)/) { sub(/^:/, "", $0); print val($0); exit } pend = 0 }
    $0 ~ ("^\\? +[\"" q "]?name[\"" q "]?[ \t]*$") { pend = 1; next }
    $0 ~ ("^[\"" q "]?name[\"" q "]?[ \t]*:([ \t]|$)") { v = $0; sub(/^[^:]*:/, "", v); print val(v); exit }
  '
}
# Prints the first line of $1 that the lines on stdin do not equal, in order and in number, each
# read with the spaces at its ends taken off; prints nothing when they are the same lines.
first_unequal() {
  WANT="$1" awk '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    BEGIN {
      n = split(ENVIRON["WANT"], want, "\n")
      while (n > 0 && trim(want[n]) == "") n--
      i = 1
    }
    {
      if (diff == "") {
        if (i > n) diff = "an extra line: " trim($0)
        else if (trim($0) != trim(want[i])) diff = trim(want[i])
      }
      i++
    }
    END { if (diff == "" && i <= n) diff = trim(want[i]); print diff }
  '
}
# Fails, naming step $2, unless a line of the step text $1 equals $3 with the spaces at its ends
# taken off.
step_line() {
  WANT="$3" awk '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    trim($0) == ENVIRON["WANT"] { found = 1 }
    END { exit !found }
  ' <<<"$1" || bad "the $2 step of $WORKFLOW lacks the line: $3"
}
# Prints the first line of $1 that the lines on stdin do not hold in that order, each line read
# with the spaces at its ends taken off; prints nothing when they hold them all.
first_missing() {
  WANT="$1" awk '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    BEGIN {
      n = split(ENVIRON["WANT"], want, "\n")
      while (n > 0 && trim(want[n]) == "") n--
      i = 1
    }
    i <= n && trim($0) == trim(want[i]) { i++ }
    END { if (i <= n) print trim(want[i]) }
  '
}
# Prints "<line number>: <words>" for each line of the file $1, other than a comment, a line of $2
# and a line that starts gh release create "v$VERSION", that holds a match of the extended regex
# $3; the words are the matches, never the whole line.
stray_lines() {
  ALLOWED="$2" WORDS="$3" awk '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    BEGIN { n = split(ENVIRON["ALLOWED"], a, "\n"); for (i = 1; i <= n; i++) ok[trim(a[i])] = 1 }
    {
      t = trim($0)
      if (t ~ /^#/ || (t in ok) || index(t, "gh release create \"v$VERSION\" ") == 1) next
      rest = t; found = ""
      while (match(rest, ENVIRON["WORDS"])) {
        found = found (found == "" ? "" : ", ") substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
      }
      if (found != "") print NR ": " found
    }
  ' "$1"
}

PKG=scripts/package-release.sh
FORMULA=packaging/agent-balancer.rb
WORKFLOW=.github/workflows/release.yml
CI_WORKFLOW=.github/workflows/ci.yml
README=README.md
DOC=docs/RELEASING.md
for f in "$PKG" "$FORMULA" "$WORKFLOW" "$CI_WORKFLOW" "$README" "$DOC"; do
  [ -f "$f" ] || { echo "FAIL release: missing $f" >&2; exit 1; }
  [ -r "$f" ] || { echo "FAIL release: cannot read $f" >&2; exit 1; }
done
# The workflow files, .yml and .yaml, which a folder that cannot be listed would hide.
ls .github/workflows >/dev/null 2>&1 || { echo "FAIL release: cannot list .github/workflows" >&2; exit 1; }
WORKFLOW_FILES=()
for wf in .github/workflows/*.yml .github/workflows/*.yaml; do
  [ -e "$wf" ] || [ -L "$wf" ] || continue
  [ -r "$wf" ] || { echo "FAIL release: cannot read $wf" >&2; exit 1; }
  WORKFLOW_FILES+=("$wf")
done

# Names the packaging script makes.
APP_ZIP="$(sed -n 's/^APP_ZIP="\(.*\)"$/\1/p' "$PKG" | sed -n 1p)"
CLI_TEMPLATE="$(sed -n 's/^CLI_NAME="\(.*\)"$/\1/p' "$PKG" | sed -n 1p)"
[ -n "$APP_ZIP" ] || bad "no APP_ZIP in $PKG"
[ -n "$CLI_TEMPLATE" ] || bad "no CLI_NAME in $PKG"
APP_BUNDLE="${APP_ZIP%.zip}.app"
CLI_GLOB="${CLI_TEMPLATE//\$VERSION/*}.tar.gz"

# The formula's name is its file name, and its class must be that name in camel case.
NAME="$(basename "$FORMULA" .rb)"
CLASS="$(printf '%s' "$NAME" | awk -F- '{ for (i = 1; i <= NF; i++) printf "%s%s", toupper(substr($i,1,1)), substr($i,2) }')"
grep -qE "^class $CLASS < Formula$" "$FORMULA" \
  || bad "$FORMULA lacks the line: class $CLASS < Formula"
has "$PKG" 'agent-balancer.rb'
case "$NAME" in agent-balancer) ;; *) bad "the formula is $NAME, not agent-balancer" ;; esac

# README: the tap, formula name, artifact names and attestation line, in the quick start. The
# commands name the real owner, so they work when copied.
OWNER=jakemismas
install="$(awk '/^## Quick start$/ { on = 1; next } on && /^## / { exit } on { print }' "$README")"
[ -n "$install" ] || bad "README has no Quick start section"
grep -qE "^ +brew install $OWNER/tap/$NAME\$" <<<"$install" \
  || bad "the README quick start does not run: brew install $OWNER/tap/$NAME"
# Homebrew 7 refuses an untrusted tap's formula, so the quick start taps and trusts the one formula.
grep -qE "^ +brew tap $OWNER/tap\$" <<<"$install" \
  || bad "the README quick start does not run: brew tap $OWNER/tap"
grep -qE "^ +brew trust --formula $OWNER/tap/$NAME\$" <<<"$install" \
  || bad "the README quick start does not run: brew trust --formula $OWNER/tap/$NAME"
grep -qF "\`$APP_ZIP\`" <<<"$install" \
  || bad "the README quick start does not name \`$APP_ZIP\`"
grep -qF "\`$APP_BUNDLE\`" <<<"$install" \
  || bad "the README quick start does not name \`$APP_BUNDLE\`"
grep -qF 'The app is not notarized' <<<"$install" \
  || bad "the README quick start does not say: The app is not notarized"
grep -qE "^ +gh attestation verify $APP_ZIP --repo $OWNER/agent-balancer\$" <<<"$install" \
  || bad "the README attestation line is not: gh attestation verify $APP_ZIP --repo $OWNER/agent-balancer"
grep -qF "brew upgrade $NAME" "$README" || bad "the README does not name brew upgrade $NAME"
grep -qF "brew uninstall $NAME" "$README" || bad "the README does not name brew uninstall $NAME"

# The repository the attestation names is the formula's homepage repository.
grep -qE '^  homepage "https://github.com/@OWNER@/agent-balancer"$' "$FORMULA" \
  || bad "the formula homepage is not https://github.com/@OWNER@/agent-balancer"

# The workflow attests the files the README verifies and publishes the files the formula needs.
has "$WORKFLOW" "build/release/$APP_ZIP"
has "$WORKFLOW" "build/release/$CLI_GLOB"
has "$WORKFLOW" 'build/release/SHA256SUMS'
has "$WORKFLOW" 'build/release/agent-balancer.rb'
has "$WORKFLOW" 'actions/attest-build-provenance@'
has "$WORKFLOW" 'attestations: write'
has "$WORKFLOW" 'id-token: write'
has "$WORKFLOW" 'scripts/release-version.sh check'
has "$WORKFLOW" 'scripts/release-notes.sh'

# Release trust: read-only by default, write only in the release job, no tokens or secrets,
# every action pinned by SHA, and only a commit on main can release.
has "$WORKFLOW" "if: github.ref == 'refs/heads/main'"
has "$WORKFLOW" 'git merge-base --is-ancestor "$SHA" origin/main'
grep -qE '^permissions:$' "$WORKFLOW" && [ "$(awk '/^permissions:$/ { getline; print; exit }' "$WORKFLOW")" = "  contents: read" ] \
  || bad "$WORKFLOW lacks top-level permissions: contents: read"
[ "$(grep -c '^permissions:' "$WORKFLOW")" -eq 1 ] || bad "$WORKFLOW must have exactly one top-level permissions block"
[ "$(grep -c 'contents: write' "$WORKFLOW")" -eq 1 ] || bad "$WORKFLOW must grant contents: write exactly once, in the release job"
# Each refusal names the text it refused.
SECRET_WORDS='secrets\.|PERSONAL|(^|[^A-Za-z])PAT([^A-Za-z]|$)|TAP_TOKEN|HOMEBREW_TAP|\bpull_request_target\b'
for wf in "${WORKFLOW_FILES[@]}"; do
  while IFS= read -r hit; do
    [ -z "$hit" ] || bad "$wf references a secret, a personal token, a tap token or pull_request_target on line ${hit%%:*}: ${hit#*:}"
  done <<<"$(grep -noE "$SECRET_WORDS" "$wf" || true)"
  uses="$(grep -E '^[[:space:]]*-?[[:space:]]*uses:' "$wf" || true)"
  while IFS= read -r line; do
    [ -z "$line" ] || bad "$wf has an action not pinned by a 40-character SHA: ${line#*uses: }"
  done <<<"$(grep -vE 'uses: [^@ ]+@[0-9a-f]{40}( |$)' <<<"$uses" || true)"
  if [ "$wf" != "$WORKFLOW" ]; then
    while IFS= read -r hit; do
      [ -z "$hit" ] || bad "$wf grants write permissions on line ${hit%%:*}: $(sed -E 's/^ +//' <<<"${hit#*:}")"
    done <<<"$(grep -noE '^[[:space:]]*(write-all|.*: write)' "$wf" || true)"
  fi
done

# The skill path the README links is the path the formula installs.
has "$FORMULA" 'share/"agent-balancer/skill"'
has "$README" 'share/agent-balancer/skill/agent-balancer'

# The release page names the files and the commands it tells a person to run.
for want in "$APP_ZIP" "${CLI_TEMPLATE//\$VERSION/<version>}.tar.gz" 'SHA256SUMS' "$NAME.rb" 'scripts/package-release.sh --dry-run' \
  'scripts/release-version.sh' "brew install local/ab/$NAME" "brew trust --formula local/ab/$NAME"; do
  has "$DOC" "$want"
done

# The release page leaves tag creation open because the workflow creates the tag itself.
has "$WORKFLOW" 'gh release create "v$VERSION"'
has "$DOC" 'gh release create'
# The guide's move rule for a version change and its pin step, which no other check reads.
has "$DOC" 'unchanged and in order'
has "$DOC" 'shippedNotes'

# gh release create keeps a tag that already exists, whatever commit it names, so the workflow
# runs this check before it packages anything and again just before it publishes. Each line is
# compared with the spaces at its ends taken off.
IFS= read -r -d '' TAG_CHECK <<'EOF' || true
if ! tag_refs="$(git ls-remote --tags origin "refs/tags/v$VERSION" "refs/tags/v$VERSION^{}")"; then
  echo "Could not list the tags on origin for v$VERSION." >&2
  exit 1
fi
tag_commit="$(awk -v ref="refs/tags/v$VERSION" '$2 == ref { tag = $1 } $2 == ref "^{}" { peeled = $1 } END { print (peeled != "" ? peeled : tag) }' <<<"$tag_refs")"
if [ -n "$tag_commit" ] && [ "$tag_commit" != "$SHA" ]; then
  echo "Tag v$VERSION already exists on origin at $tag_commit, not at $SHA, the commit this run builds." >&2
  exit 1
fi
EOF
# After the create the tag must be there, at the commit the run built: a tag pushed between the
# check and the create is kept by gh release create at its own commit.
IFS= read -r -d '' AFTER_CHECK <<'EOF' || true
if ! tag_refs="$(git ls-remote --tags origin "refs/tags/v$VERSION" "refs/tags/v$VERSION^{}")"; then
  echo "Could not list the tags on origin for v$VERSION." >&2
  exit 1
fi
tag_commit="$(awk -v ref="refs/tags/v$VERSION" '$2 == ref { tag = $1 } $2 == ref "^{}" { peeled = $1 } END { print (peeled != "" ? peeled : tag) }' <<<"$tag_refs")"
if [ "$tag_commit" != "$SHA" ]; then
  echo "After the release was created, tag v$VERSION is on origin at '$tag_commit', not at $SHA, the commit this run built." >&2
  exit 1
fi
EOF
# A final release is built from the commit of its last release candidate, so the run that makes it
# stops when that commit is another one, or when there is no candidate.
IFS= read -r -d '' RC_CHECK <<'EOF' || true
if [ "$PRERELEASE" = "false" ]; then
  if ! rc_refs="$(git ls-remote --tags origin "refs/tags/v$VERSION-rc*")"; then
    echo "Could not list the tags on origin." >&2
    exit 1
  fi
  rc_commit="$(awk -v prefix="refs/tags/v$VERSION-rc" 'index($2, prefix) == 1 { name = $2; peeled = (name ~ /\^\{\}$/); sub(/\^\{\}$/, "", name); n = substr(name, length(prefix) + 1) + 0; if (peeled || !(n in found)) found[n] = $1; if (n > top) top = n } END { if (top > 0) print found[top] }' <<<"$rc_refs")"
  if [ -z "$rc_commit" ]; then
    echo "No release candidate of v$VERSION exists on origin. Publish a prerelease first." >&2
    exit 1
  fi
  if [ "$rc_commit" != "$SHA" ]; then
    echo "The last release candidate of v$VERSION is at $rc_commit, not at $SHA, the commit this run builds." >&2
    exit 1
  fi
fi
EOF
inputs_step="$(block '      - name: Check the inputs' <"$WORKFLOW")"
publish_step="$(block '      - name: Publish' <"$WORKFLOW")"
before_create="$(awk 'index($0, "gh release create \"v$VERSION\" ") { exit } { print }' \
  <<<"$publish_step")"
missing="$(first_missing "$TAG_CHECK" <<<"$inputs_step")"
[ -z "$missing" ] || bad "the Check the inputs step of $WORKFLOW lacks the tag check line: $missing"
missing="$(first_missing "$RC_CHECK" <<<"$inputs_step")"
[ -z "$missing" ] \
  || bad "the Check the inputs step of $WORKFLOW lacks the release candidate check line: $missing"
missing="$(first_missing "$TAG_CHECK" <<<"$before_create")"
[ -z "$missing" ] \
  || bad "the Publish step of $WORKFLOW lacks, before gh release create, the tag check line: $missing"
# The lines after the create command, whose last line is the first one with no trailing backslash.
after_create="$(awk '
  done { print; next }
  index($0, "gh release create \"v$VERSION\" ") { go = 1 }
  go && $0 !~ /\\[[:space:]]*$/ { done = 1 }
' <<<"$publish_step")"
missing="$(first_missing "$AFTER_CHECK" <<<"$after_create")"
[ -z "$missing" ] \
  || bad "the Publish step of $WORKFLOW lacks, after gh release create, the tag check line: $missing"
grep -qF 'gh release create "v$VERSION" ' <<<"$publish_step" \
  || bad "the Publish step of $WORKFLOW does not run: gh release create \"v\$VERSION\""
grep -qF -- '--target "$SHA"' <<<"$publish_step" \
  || bad "the Publish step of $WORKFLOW does not pass: --target \"\$SHA\""
# An if: key, quoted or not, may keep the step from running.
Q="'"
while IFS= read -r cond; do
  [ -z "$cond" ] \
    || bad "the Publish step of $WORKFLOW runs only on a condition: $(sed -E 's/^ +//' <<<"$cond")"
done <<<"$(grep -E "^[[:space:]]*[\"$Q]?if[\"$Q]?[[:space:]]*:" <<<"$publish_step" || true)"
while IFS=: read -r n _; do
  [ -z "$n" ] \
    || bad "$WORKFLOW passes --verify-tag on line $n, so gh release create would not make the tag"
done <<<"$(grep -nF -- '--verify-tag' "$WORKFLOW" || true)"
while IFS=: read -r n _; do
  [ -z "$n" ] || bad "$WORKFLOW runs git push on line $n; only gh release create may make the tag"
done <<<"$(grep -nE '\bgit\b.*\bpush\b' "$WORKFLOW" || true)"
# Every other line that names the tag is one of these, so a check that stops unless the tag is
# already on origin fails here.
KNOWN_TAG_LINES='if gh release view "v$VERSION" >/dev/null 2>&1; then
echo "Release v$VERSION already exists." >&2
--base-url "https://github.com/$REPO/releases/download/v$VERSION"'
TAG_WORDS='v\$\{?VERSION|v\$\{\{ *(github\.event\.)?inputs\.version|refs?/tags|ls-remote'
TAG_WORDS="$TAG_WORDS|tag_(refs|commit)"
while IFS= read -r hit; do
  [ -z "$hit" ] || bad "$WORKFLOW names the tag outside the checks this script knows, on line $hit"
done <<<"$(stray_lines "$WORKFLOW" "$TAG_CHECK$AFTER_CHECK$RC_CHECK$KNOWN_TAG_LINES" "$TAG_WORDS")"

# A formula that does not install stops the release run before anything is attested or published,
# so the install comes after Package and before Attest, and no condition on it or on Attest may
# skip it or attest after it fails.
SMOKE='      - name: Install the release formula from a local tap'
ATTEST='      - name: Attest'
line_of() { awk -v want="$1" '$0 == want { print NR; exit }' "$WORKFLOW"; }
package_at="$(line_of '      - name: Package')"
smoke_at="$(line_of "$SMOKE")"
attest_at="$(line_of "$ATTEST")"
smoke_step="$(block "$SMOKE" <"$WORKFLOW")"
attest_step="$(block "$ATTEST" <"$WORKFLOW")"
# The step's commands, matched whole and in order with comments and blank lines left out, so no
# tail such as || true, and no line put between them, lets a failed command pass.
IFS= read -r -d '' SMOKE_RUN <<'EOF' || true
shopt -s nullglob
archives=(build/release/agent-balancer-*-arm64.tar.gz)
if [ "${#archives[@]}" -ne 1 ]; then
  echo "Expected one tool archive in build/release." >&2
  exit 1
fi
archive="$PWD/${archives[0]}"
brew tap-new --no-git local/ab
tap="$(brew --repository local/ab)"
mkdir -p "$tap/Formula"
awk -v url="  url \"file://$archive\"" '/^  url "/ { $0 = url } { print }' \
  build/release/agent-balancer.rb > "$tap/Formula/agent-balancer.rb"
if [ "$(diff build/release/agent-balancer.rb "$tap/Formula/agent-balancer.rb" | grep -c '^[<>]')" != 2 ]; then
  echo "The tap formula must differ from build/release/agent-balancer.rb in its url line only." >&2
  exit 1
fi
if brew trust --help >/dev/null 2>&1; then
  brew trust --formula local/ab/agent-balancer
fi
brew install local/ab/agent-balancer
test "$(command -v agent-balancer)" = "$(brew --prefix)/bin/agent-balancer"
agent-balancer --version
test -f "$(brew --prefix)/share/agent-balancer/skill/agent-balancer/SKILL.md"
brew test local/ab/agent-balancer
brew info local/ab/agent-balancer | grep -q 'agent-balancer uninstall'
test ! -e "$HOME/.agent-balancer"
brew uninstall local/ab/agent-balancer
EOF
smoke_ok=1
if [ -z "$package_at" ] || [ -z "$smoke_at" ] || [ -z "$attest_at" ] \
  || [ "$package_at" -ge "$smoke_at" ] || [ "$smoke_at" -ge "$attest_at" ]; then
  smoke_ok=0
fi
smoke_run="$(block '        run: |' <<<"$smoke_step")"
[ "$(sed 's/^          //' <<<"$smoke_run")" = "$(printf '%s' "$SMOKE_RUN")" ] || smoke_ok=0
for text in "$smoke_step" "$attest_step"; do
  if grep -qE "^[[:space:]]*[\"$Q]?(if|continue-on-error|shell)[\"$Q]?[[:space:]]*:" <<<"$text"; then
    smoke_ok=0
  fi
done
[ "$smoke_ok" -eq 1 ] \
  || bad "$WORKFLOW must install the formula it built from a local tap after Package and before Attest"
# That step points this line at the archive it built.
grep -qxF '  url "@URL@"' "$FORMULA" || bad "$FORMULA lacks the line:   url \"@URL@\""
while IFS=: read -r n _; do
  [ -z "$n" ] \
    || bad "$WORKFLOW has a defaults: key on line $n, which can turn off the install step's stop on error"
done <<<"$(grep -nE "^[[:space:]]*[\"$Q]?defaults[\"$Q]?[[:space:]]*:" "$WORKFLOW" || true)"

# The Check the inputs, Publish and Package steps take their commit and their inputs from the
# run's own values, whole and in order, so no step publishes another commit, flag or version.
require_step="$(block '      - name: Require a commit on main' <"$WORKFLOW")"
package_step="$(block '      - name: Package' <"$WORKFLOW")"
SHA_LINE='SHA: ${{ github.sha }}'
VERSION_LINE='VERSION: ${{ inputs.version }}'
PRERELEASE_LINE='PRERELEASE: ${{ inputs.prerelease }}'
step_line "$require_step" 'Require a commit on main' "$SHA_LINE"
step_line "$inputs_step" 'Check the inputs' "$SHA_LINE"
step_line "$inputs_step" 'Check the inputs' "$VERSION_LINE"
step_line "$inputs_step" 'Check the inputs' "$PRERELEASE_LINE"
step_line "$publish_step" 'Publish' "$SHA_LINE"
step_line "$publish_step" 'Publish' "$VERSION_LINE"
step_line "$publish_step" 'Publish' "$PRERELEASE_LINE"
step_line "$package_step" 'Package' "$VERSION_LINE"
IFS= read -r -d '' INPUTS_RUN <<'EOF' || true
scripts/release-version.sh check "$VERSION" "$PRERELEASE"
scripts/release-notes.sh "$VERSION" >/dev/null
if gh release view "v$VERSION" >/dev/null 2>&1; then
  echo "Release v$VERSION already exists." >&2
  exit 1
fi
EOF
IFS= read -r -d '' PUBLISH_RUN <<'EOF' || true
scripts/release-notes.sh "$VERSION" > "$RUNNER_TEMP/release-notes.md"
flag=()
if [ "$PRERELEASE" = "true" ]; then flag=(--prerelease); fi
gh release create "v$VERSION" ${flag[@]+"${flag[@]}"} --target "$SHA" --title "v$VERSION" \
  --notes-file "$RUNNER_TEMP/release-notes.md" \
  build/release/AgentBalancerBar.zip \
  build/release/agent-balancer-*-arm64.tar.gz \
  build/release/SHA256SUMS \
  build/release/agent-balancer.rb
EOF
IFS= read -r -d '' PACKAGE_RUN <<'EOF' || true
scripts/package-release.sh --version "$VERSION" --owner "$OWNER" \
  --base-url "https://github.com/$REPO/releases/download/v$VERSION"
EOF
run_of() { block '        run: |' <<<"$1"; }
diff_line="$(first_unequal "$INPUTS_RUN$TAG_CHECK$RC_CHECK" <<<"$(run_of "$inputs_step")")"
[ -z "$diff_line" ] \
  || bad "the Check the inputs step of $WORKFLOW must keep its commands, whole and in order: $diff_line"
diff_line="$(first_unequal "$TAG_CHECK$PUBLISH_RUN$AFTER_CHECK" <<<"$(run_of "$publish_step")")"
[ -z "$diff_line" ] \
  || bad "the Publish step of $WORKFLOW must keep its commands, whole and in order: $diff_line"
diff_line="$(first_unequal "$PACKAGE_RUN" <<<"$(run_of "$package_step")")"
[ -z "$diff_line" ] \
  || bad "the Package step of $WORKFLOW must keep its commands, whole and in order: $diff_line"
# A step that checks a run may not be skipped or allowed to fail, and it runs before anything is built.
for pair in "Require a commit on main:$require_step" "Check the inputs:$inputs_step"; do
  if grep -qE "^[[:space:]]*[\"$Q]?(if|continue-on-error|shell)[\"$Q]?[[:space:]]*:" <<<"${pair#*:}"; then
    bad "the ${pair%%:*} step of $WORKFLOW has an if:, continue-on-error: or shell: key"
  fi
done
inputs_at="$(line_of '      - name: Check the inputs')"
if [ -z "$inputs_at" ] || [ -z "$package_at" ] || [ "$inputs_at" -ge "$package_at" ]; then
  bad "the Check the inputs step of $WORKFLOW must come before the Package step"
fi
# One gh release create, and it makes a public release at once.
creates="$(grep -nE '^[^#]*gh[[:space:]]+release[[:space:]]+create' "$WORKFLOW" || true)"
if [ "$(grep -c . <<<"$creates")" -gt 1 ]; then
  bad "$WORKFLOW runs gh release create more than once, on line $(sed -n '2,$p' <<<"$creates" | cut -d: -f1 | paste -sd, - | sed 's/,/, /g')"
fi
while IFS=: read -r n _; do
  [ -z "$n" ] || bad "$WORKFLOW passes --draft on line $n, so the release would not be public"
done <<<"$(grep -nE '^[^#]*--draft' "$WORKFLOW" || true)"

# CI and the release run get gitleaks from the one script that pins its version and checksum.
for wf in "$CI_WORKFLOW" "$WORKFLOW"; do
  gitleaks_step="$(block '      - name: Install gitleaks' <"$wf")"
  [ "$(block '        run: |' <<<"$gitleaks_step")" = "" ] \
    && [ "$(sed -n 's/^        run: //p' <<<"$gitleaks_step")" = 'scripts/install-gitleaks.sh' ] \
    || bad "the Install gitleaks step of $wf must run only: scripts/install-gitleaks.sh"
  while IFS=: read -r n _; do
    [ -z "$n" ] || bad "$wf installs gitleaks from Homebrew on line $n, not from scripts/install-gitleaks.sh"
  done <<<"$(grep -nE '^[^#]*brew[[:space:]]+install[[:space:]]+(.* )?gitleaks' "$wf" || true)"
done

# CI installs the formula the script writes.
has "$CI_WORKFLOW" 'build/release/agent-balancer.rb'
has "$CI_WORKFLOW" "brew install local/ab/$NAME"

# Without a limit a stalled job runs to GitHub's 360-minute default; from 360 up is no limit.
ci_jobs="$(block 'jobs:' <"$CI_WORKFLOW")" || bad "could not read the jobs of $CI_WORKFLOW"
check_job="$(block '  check:' <<<"$ci_jobs")" || bad "could not read the jobs of $CI_WORKFLOW"
install_job="$(block '  install:' <<<"$ci_jobs")" || bad "could not read the jobs of $CI_WORKFLOW"
[ "$(sed -n 's/^    timeout-minutes: //p' <<<"$check_job")" = 90 ] \
  || bad "$CI_WORKFLOW must give its check job the line timeout-minutes: 90, unquoted with no comment"
case "$(sed -n 's/^    timeout-minutes: //p' <<<"$install_job")" in
  [1-9] | [1-9][0-9] | [12][0-9][0-9] | 3[0-5][0-9]) ;;
  *) bad "$CI_WORKFLOW must give its install job a line timeout-minutes: N, N from 1 to 359, unquoted with no comment" ;;
esac
# Any other job needs the same limit.
while IFS= read -r job_line; do
  [ -n "$job_line" ] || continue
  job="$(sed -E 's/^ +//; s/:.*//' <<<"$job_line")"
  case "$job" in check | install) continue ;; esac
  job_text="$(block "$job_line" <<<"$ci_jobs")" || bad "could not read the jobs of $CI_WORKFLOW"
  case "$(sed -n 's/^    timeout-minutes: //p' <<<"$job_text")" in
    [1-9] | [1-9][0-9] | [12][0-9][0-9] | 3[0-5][0-9]) ;;
    *) bad "$CI_WORKFLOW must give its $job job a line timeout-minutes: N, N from 1 to 359, unquoted with no comment" ;;
  esac
done <<<"$(job_lines <<<"$ci_jobs")"

# Pinned whole: without its run id fallback, runs started with Run workflow would share a group.
CI_GROUP='${{ github.workflow }}-${{ github.event_name }}-${{ github.event.pull_request.number || github.run_id }}'
# Only a first attempt may cancel, so a re-run never stops the run in progress.
CI_CANCEL="\${{ github.run_attempt == '1' }}"
ci_concurrency="$(block 'concurrency:' <"$CI_WORKFLOW")" || bad "could not read the concurrency group of $CI_WORKFLOW"
grep -qxF "  group: $CI_GROUP" <<<"$ci_concurrency" \
  || bad "$CI_WORKFLOW must have the top-level concurrency line group: $CI_GROUP"
grep -qxF "  cancel-in-progress: $CI_CANCEL" <<<"$ci_concurrency" \
  || bad "$CI_WORKFLOW must have the top-level concurrency line cancel-in-progress: $CI_CANCEL"
# A third key, such as queue, changes what the group does.
while IFS= read -r line; do
  [ -n "$line" ] || continue
  key="$(sed -E 's/^ +//; s/:.*//' <<<"$line")"
  case "$key" in group | cancel-in-progress) [ "${line#  }" != "$line" ] && [ "${line#   }" = "$line" ] && continue ;; esac
  bad "$CI_WORKFLOW must not hold a concurrency key other than group and cancel-in-progress: $key"
done <<<"$ci_concurrency"

# A job-level group, or another workflow named ci in any case, lets other runs stall or cancel CI's.
ci_job_concurrency="$(jobs_setting concurrency <<<"$ci_jobs")" || bad "could not read the jobs of $CI_WORKFLOW"
while IFS= read -r job; do
  [ -z "$job" ] || bad "$CI_WORKFLOW must not set concurrency in its $job job"
done <<<"$ci_job_concurrency"
while IFS= read -r job; do
  [ -z "$job" ] || bad "$CI_WORKFLOW must not write its $job job in flow style or with an anchor, an alias or a tag"
done <<<"$(unreadable_jobs <<<"$ci_jobs")"
[ "$(sed -n 's/^name: //p' "$CI_WORKFLOW")" = ci ] \
  || bad "$CI_WORKFLOW must have the top-level line name: ci"
for wf in "${WORKFLOW_FILES[@]}"; do
  [ -f "$wf" ] && [ "$wf" != "$CI_WORKFLOW" ] || continue
  first_line="$(awk '/^[[:space:]]*(#|$)/ { next } /^---/ { next } { print; exit }' "$wf")"
  case "$first_line" in
    "{"*) bad "$wf must not be written as one flow mapping, which this check cannot read" ;;
  esac
  wf_name="$(workflow_name <"$wf" | tr '[:upper:]' '[:lower:]')"
  if [ "$wf_name" = ci ]; then
    bad "$wf must not be named ci: its runs would share CI's concurrency groups"
  fi
done

# What a dry run printed and made, read against the files that name them.
if [ -n "$MADE_PRINTED" ]; then
  if [ -z "$MADE_OWNER" ]; then
    MADE_OWNER="$(git remote get-url origin 2>/dev/null | sed -E 's#^.*github\.com[:/]([^/]+)/[^/]+$#\1#' || true)"
  fi
  [ -f "$MADE_PRINTED" ] || { echo "FAIL release: missing $MADE_PRINTED" >&2; exit 1; }
  [ -d "$MADE_OUT" ] || { echo "FAIL release: missing $MADE_OUT" >&2; exit 1; }
  made_dir="$(cd "$MADE_OUT" && pwd -P)"
  # The last printed "package-release: <version>" line and the four lines after it.
  printed="$(awk '
    /^package-release: [0-9][0-9.]*(-rc[0-9]+)?$/ { n = NR }
    { line[NR] = $0 }
    END { if (n) for (i = n; i <= n + 4 && i <= NR; i++) print line[i] }
  ' "$MADE_PRINTED")"
  made_version="$(sed -n '1s/^package-release: //p' <<<"$printed")"
  [ -n "$made_version" ] || { echo "FAIL release: $MADE_PRINTED holds no line package-release: <version>" >&2; exit 1; }
  made_path() { sed -n "${1}p" <<<"$printed" | sed -E 's/^ +//; s/ \(url .*$//'; }
  made_archive_path="$(made_path 2)"
  made_zip_path="$(made_path 3)"
  made_sums_path="$(made_path 4)"
  made_formula_path="$(made_path 5)"
  made_url="$(sed -n '5s/^.* (url \(.*\))$/\1/p' <<<"$printed")"
  made_archive="${made_archive_path##*/}"
  made_zip="${made_zip_path##*/}"
  made_sums="${made_sums_path##*/}"
  made_formula="${made_formula_path##*/}"
  made_ok=1
  for path in "$made_archive_path" "$made_zip_path" "$made_sums_path" "$made_formula_path"; do
    printed_dir="$(cd "${path%/*}" 2>/dev/null && pwd -P || true)"
    if [ -z "$path" ] || [ "$printed_dir" != "$made_dir" ] || [ ! -f "$made_dir/${path##*/}" ]; then
      bad "the dry run printed ${path##*/}, which is not in $made_dir"
      made_ok=0
    fi
  done
  [ "$made_ok" -eq 1 ] || { echo "FAIL release: the dry run output and the files it made do not match" >&2; exit 1; }

  # The app that the zip holds, and one folder in the archive.
  zip_entries="$(unzip -Z1 "$made_dir/$made_zip")" || bad "cannot read $made_zip"
  made_app="$(awk -F/ '$1 != "__MACOSX" { print $1 }' <<<"$zip_entries" | sort -u)"
  case "$made_app" in
    *.app) ;;
    *) bad "$made_zip must hold one app, not: $made_app"; made_app="" ;;
  esac
  made_template="${made_archive//$made_version/<version>}"
  made_glob="${made_archive//$made_version/*}"
  grep -qF "\`$made_zip\`" <<<"$install" \
    || bad "the dry run printed $made_zip, which the README quick start does not name"
  grep -qE "^ +gh attestation verify $made_zip --repo $OWNER/agent-balancer\$" <<<"$install" \
    || bad "the dry run printed $made_zip, which the README attestation line does not name"
  [ -z "$made_app" ] || grep -qF "\`$made_app\`" <<<"$install" \
    || bad "the zip holds $made_app, which the README quick start does not name"
  grep -qF -- "$made_template" "$DOC" \
    || bad "the dry run printed $made_archive, which $DOC does not name as $made_template"
  for name in "$made_zip" "$made_sums" "$made_formula"; do
    grep -qF -- "$name" "$DOC" || bad "the dry run printed $name, which $DOC does not name"
  done
  attest_text="$(block '      - name: Attest' <"$WORKFLOW")"
  publish_text="$(block '      - name: Publish' <"$WORKFLOW")"
  for name in "$made_zip" "$made_glob"; do
    grep -qF -- "build/release/$name" <<<"$attest_text" \
      || bad "the dry run printed $made_archive and $made_zip, but the Attest step of $WORKFLOW does not name build/release/$name"
  done
  for name in "$made_zip" "$made_glob" "$made_sums" "$made_formula"; do
    grep -qF -- "build/release/$name" <<<"$publish_text" \
      || bad "the dry run printed $name, which the Publish step of $WORKFLOW does not name as build/release/$name"
  done

  made_folder="${made_archive%.tar.gz}"
  archive_entries="$(tar -tzf "$made_dir/$made_archive")" || bad "cannot read $made_archive"
  while IFS= read -r entry; do
    [ -z "$entry" ] || case "$entry" in
      "$made_folder" | "$made_folder"/*) ;;
      *) bad "the archive $made_archive holds an entry outside the folder $made_folder: $entry" ;;
    esac
  done <<<"$archive_entries"
  for want in "$made_folder/bin/agent-balancer" "$made_folder/skill/agent-balancer/SKILL.md"; do
    grep -qxF -- "$want" <<<"$archive_entries" || bad "the archive $made_archive lacks $want"
  done

  # No AppleDouble file in either archive: plain unzip and a tar that is not macOS's unpack them as
  # files. macOS's own tar hides them from a listing, so the tar is read with Python.
  made_members="$(python3 -I -c '
import sys, tarfile
for m in tarfile.open(sys.argv[1]):
    print(m.name + "\t" + m.uname + ":" + m.gname)
' "$made_dir/$made_archive")" || bad "cannot list $made_archive with python3"
  while IFS=$'\t' read -r entry _; do
    case "/$entry" in
      */._*) bad "the archive $made_archive holds the AppleDouble file $entry" ;;
    esac
  done <<<"$made_members"
  while IFS= read -r entry; do
    case "/$entry" in
      */._*) bad "the zip $made_zip holds the AppleDouble file $entry" ;;
    esac
  done <<<"$zip_entries"
  # Every entry of the tar belongs to root, so the builder's account name and number stay out.
  made_owners="$(awk -F'\t' '{ print $2 }' <<<"$made_members" | sort -u)"
  [ "$made_owners" = "root:wheel" ] \
    || bad "the archive $made_archive holds entries owned by someone other than root:wheel: $(tr '\n' ' ' <<<"$made_owners")"
  # The programs keep no debug symbols, which name the folders of the machine that built them.
  made_tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-release.XXXXXX")"
  mkdir -p "$made_tmp/cli" "$made_tmp/app"
  tar -xzf "$made_dir/$made_archive" -C "$made_tmp/cli" "$made_folder/bin/agent-balancer" 2>/dev/null || true
  unzip -q -o "$made_dir/$made_zip" "$made_app/Contents/MacOS/*" -d "$made_tmp/app" 2>/dev/null || true
  for program in "$made_tmp/cli/$made_folder/bin/agent-balancer" "$made_tmp/app/$made_app/Contents/MacOS"/*; do
    [ -f "$program" ] || continue
    made_symbols="$(nm -a "$program" 2>/dev/null | awk 'index($0, "/Users/") { n++ } END { print n + 0 }')" || made_symbols=0
    if [ "$made_symbols" -gt 0 ]; then
      case "$program" in
        "$made_tmp/cli/"*) where="$made_archive" ;;
        *) where="$made_zip" ;;
      esac
      bad "the program ${program##*/} in $where names a user folder of the builder ($made_symbols lines of nm -a)"
    fi
  done
  rm -rf "$made_tmp"
  if grep -q 'Template' "$made_dir/$made_formula"; then
    bad "the formula $made_formula says it is a template"
  fi
  if grep -q '@[A-Z0-9.]*@' "$made_dir/$made_formula"; then
    bad "the formula $made_formula still holds a placeholder"
  fi

  [ "$(awk 'END { print NR }' "$made_dir/$made_sums")" = 2 ] \
    || bad "$made_sums must hold exactly two lines, one for $made_archive and one for $made_zip"
  for name in "$made_archive" "$made_zip"; do
    want="$(cd "$made_dir" && shasum -a 256 "$name")"
    grep -qxF -- "$want" "$made_dir/$made_sums" || bad "$made_sums does not hold the line: $want"
  done
  made_sha="$(cd "$made_dir" && shasum -a 256 "$made_archive" | awk '{ print $1 }')"
  formula_value() { sed -n "s/^  $1 \"\(.*\)\"\$/\1/p" "$made_dir/$made_formula" | sed -n 1p; }
  [ "$(formula_value url)" = "$made_url" ] && [ "${made_url##*/}" = "$made_archive" ] \
    || bad "the formula's url is $(formula_value url), not the printed $made_url"
  [ "$(formula_value version)" = "$made_version" ] \
    || bad "the formula's version is $(formula_value version), not $made_version"
  [ "$(formula_value sha256)" = "$made_sha" ] \
    || bad "the formula's sha256 is $(formula_value sha256), not $made_sha"
  [ "$(formula_value homepage)" = "https://github.com/$MADE_OWNER/agent-balancer" ] \
    || bad "the formula's homepage is $(formula_value homepage), not https://github.com/$MADE_OWNER/agent-balancer"
fi

if [ "$fail" -ne 0 ]; then exit 1; fi
echo "check-release: ok"

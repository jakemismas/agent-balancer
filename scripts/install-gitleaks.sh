#!/usr/bin/env bash
# Installs the pinned gitleaks release for a CI or release run and puts it on the PATH of the later
# steps. It refuses a download whose SHA-256 differs from GITLEAKS_SHA256, and a tool that reports
# another version. To move to a new release, set both values below to the release's version and
# the SHA-256 of its gitleaks_<version>_darwin_arm64.tar.gz.
# Usage: install-gitleaks.sh (run by the workflows; it needs RUNNER_TEMP and GITHUB_PATH)
set -euo pipefail

GITLEAKS_VERSION="8.30.1"
GITLEAKS_SHA256="b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5"

die() { echo "install-gitleaks: $1" >&2; exit 1; }

if [ -z "$GITLEAKS_VERSION" ] || [ -z "$GITLEAKS_SHA256" ]; then
  die "GITLEAKS_VERSION and GITLEAKS_SHA256 must both be set in scripts/install-gitleaks.sh"
fi

DIR="${RUNNER_TEMP:?RUNNER_TEMP is not set}/gitleaks"
ARCHIVE="gitleaks_${GITLEAKS_VERSION}_darwin_arm64.tar.gz"
mkdir -p "$DIR"
curl -fsSL --output "$DIR/$ARCHIVE" \
  "https://github.com/gitleaks/gitleaks/releases/download/v$GITLEAKS_VERSION/$ARCHIVE"
got="$(shasum -a 256 "$DIR/$ARCHIVE")"
got="${got%% *}"
[ "$got" = "$GITLEAKS_SHA256" ] \
  || die "the checksum of the download does not match: $got, not $GITLEAKS_SHA256"
tar -xzf "$DIR/$ARCHIVE" -C "$DIR" gitleaks
reported="$("$DIR/gitleaks" version)"
[ "$reported" = "$GITLEAKS_VERSION" ] \
  || die "the tool reports $reported, not $GITLEAKS_VERSION"
echo "$DIR" >> "${GITHUB_PATH:?GITHUB_PATH is not set}"
echo "install-gitleaks: $reported"

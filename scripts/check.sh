#!/usr/bin/env bash
# The project gate: typecheck, format lint, tests, safety scan, README check, release check and
# secret scan. Any failing step fails the run.
set -euo pipefail

cd "$(cd "$(dirname "$0")/.." && pwd)"

step() { printf '\n== %s ==\n' "$1"; }

# With only the Command Line Tools selected, building the tests fails now and then with
# "plugin for module 'TestingMacros' not found". Pointing the compiler at the plugin folder fixes
# it. An Xcode-selected Mac and CI never get the flag.
BUILD_FLAGS=()
CLT="/Library/Developer/CommandLineTools"
if [ "$(xcode-select -p 2>/dev/null || true)" = "$CLT" ]; then
  BUILD_FLAGS=(-Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing")
fi

step "typecheck"
swift build --build-tests --force-resolved-versions ${BUILD_FLAGS[@]+"${BUILD_FLAGS[@]}"}

step "lint"
swift format lint --strict --recursive Package.swift Sources Tests

step "tests"
TEST_HOME="$(mktemp -d "${TMPDIR:-/tmp}/ab-check-home.XXXXXX")"
trap 'rm -rf "$TEST_HOME"' EXIT
# --skip-build: the build above already carried the flag, and a rebuild here would drop it.
export HOME="$TEST_HOME"
# The test program starts every test at once, so on a slow Mac the clock of one test runs as long
# as the whole run. The parts run one after the other to keep it short. One part takes a pattern
# with --filter and each later part skips it, so the last part holds every test the others leave.
CORE_PART='^CoreTests\.'
LEAK_PART='LeakMatrixTests'
APP_PART='AppSurfaceTests'
: >"$TEST_HOME/test.log"
tests_failed=0
tests_ran=0
run_part() {
  local name="$1" part_log started status counted
  shift
  part_log="$TEST_HOME/part-$name.log"
  started=$SECONDS
  set +e
  swift test --skip-build --force-resolved-versions "$@" 2>&1 | tee "$part_log"
  status=${PIPESTATUS[0]}
  set -e
  cat "$part_log" >>"$TEST_HOME/test.log"
  counted="$(sed -nE 's/^[^ ]+ Test run with ([0-9]+) tests? in [0-9]+ suites? (passed|failed) after .*/\1/p' \
    "$part_log" | awk '{ n += $1 } END { print n + 0 }')"
  tests_ran=$((tests_ran + counted))
  printf 'part %s: %s tests in %s seconds, exit %s\n' "$name" "$counted" "$((SECONDS - started))" "$status"
  if [ "$status" -ne 0 ]; then
    tests_failed=1
    echo "part $name failed" >&2
  fi
}
run_part core --filter "$CORE_PART"
run_part leak --filter "$LEAK_PART" --skip "$CORE_PART"
run_part app --filter "$APP_PART" --skip "$CORE_PART" --skip "$LEAK_PART"
run_part rest --skip "$CORE_PART" --skip "$LEAK_PART" --skip "$APP_PART"
skipped="$(grep -cE 'Test .* skipped[.:]' "$TEST_HOME/test.log" || true)"
echo "skipped tests: $skipped"
# A disabled test and a parameterized one count once, in the list and in the run.
listed="$(swift test list --skip-build --force-resolved-versions 2>/dev/null | grep -cE '^[A-Za-z0-9_]+\.[^ ]+/' || true)"
echo "tests: the parts ran $tests_ran, the list names $listed"
if [ "$tests_ran" -ne "$listed" ] || [ "$listed" -eq 0 ]; then
  echo "tests: the parts do not hold every test" >&2
  tests_failed=1
fi
if [ "$tests_failed" -ne 0 ]; then
  echo "tests: failed" >&2
  exit 1
fi

step "safety"
scripts/check-safety.sh

step "readme"
scripts/check-readme.sh

step "release"
scripts/check-release.sh

step "secrets"
if ! command -v gitleaks >/dev/null 2>&1; then
  echo "gitleaks is required and was not found on PATH" >&2
  exit 1
fi
gitleaks_version="$(gitleaks version)"
echo "gitleaks $gitleaks_version"
if git rev-parse --verify HEAD >/dev/null 2>&1; then
  gitleaks git --no-banner --redact
fi
gitleaks dir . --no-banner --redact

printf '\ncheck: all steps passed\n'

#!/usr/bin/env bash
# Text scan of the tree for the project's safety rules. Usage: check-safety.sh [root]
# Prints "FAIL <rule>: <file>:<line>" (never the matching text) and exits 1 on any hit.
set -u

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT" || exit 1

fail=0

# Text patterns are joined from halves so this file never holds a whole forbidden string.
CL="Clau""de"
AN="Anthro""pic"

report() {
  rule=$1
  hits=$2
  [ -n "$hits" ] || return 0
  printf '%s\n' "$hits" | cut -d: -f1,2 | sort -u | while IFS= read -r where; do
    printf 'FAIL %s: %s\n' "$rule" "$where"
  done
  fail=1
}

# Every source type that can run code or touch files, not only Swift.
INCLUDES=""
for ext in swift c h m mm cpp cc cxx hpp hh hxx; do
  INCLUDES="$INCLUDES --include=*.$ext"
done

# scan <rule> <regex> <exempt path regex or empty> <dir>...
scan() {
  rule=$1
  re=$2
  exempt=$3
  shift 3
  for d in "$@"; do
    [ -e "$d" ] || continue
    hits=$(grep -rEnH $INCLUDES -e "$re" "$d" 2>/dev/null || true)
    if [ -n "$exempt" ] && [ -n "$hits" ]; then
      hits=$(printf '%s\n' "$hits" | grep -Ev "^($exempt)" || true)
    fi
    report "$rule" "$hits"
  done
}

SRC="Sources"
# Scanned trees: sources, build tool plugins and the manifest (it runs code at build time).
SCAN="Sources Plugins Package.swift"

scan keychain 'import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?Security\b|SecItem[A-Z]|SecKeychain|Keychain|kSec[A-Z]|LocalAuthentication' '' $SCAN
scan network 'URLSession|URLRequest|NSURLConnection|import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?(Network|WebKit)\b|NWConnection|NWListener|CFSocket|CFNetwork|CFStream|getStreamsToHost|getBoundStreams|\bHost\(name:|getaddrinfo|\bsocket\(|\bconnect\(|\bbind\(|\blisten\(|\bsendto\(|\b(wss?|ftp)://' '' $SCAN
# A vendor sign-in file by name. The names are those of Paths/CredentialDenylist.swift, the one
# file exempt from this scan, and are joined from halves here too.
CRED_RE="creden""tials\.json|\.clau""de\.json|au""th\.json|oauth_""creds\.json|google_""accounts\.json"
scan credfile "$CRED_RE" 'Sources/Core/Paths/CredentialDenylist\.swift:' $SCAN
# Documented sources only: no vendor conversation, log, transcript or credential store and no vendor
# endpoint is named in Sources. The bare sessions/ fragment is not scanned, since SessionsReader.swift
# and NoFollowReader.swift already use it.
SRC_RE="rollo""ut-|unifi""ed\.jsonl|transcr""ipt|cloudcode""-pa|cli-chat""-proxy|wh""am/|oauth""_creds"
scan vendorsource "$SRC_RE" '' $SCAN
# agy usage runs only on a person's refresh: its reader is named only in its own file and the
# refresh command, the runner that starts agy only there and in the pick's program lookup, and the
# usage argument list only in the engine table, the provider and that runner.
scan agyread 'AntigravityReader' 'Sources/(Core/Readings/AntigravityRefresh|agent-balancer/Commands/Refresh)\.swift:' $SCAN
scan agyread 'AgyRunner' 'Sources/Core/(Runner/AgyRunner|Readings/AntigravityRefresh|Picker/PickEngines)\.swift:' $SCAN
scan agyread 'AgyCommands\.usage' 'Sources/Core/(Providers/EngineTable|Providers/AntigravityProvider|Runner/AgyRunner)\.swift:' $SCAN
# The program itself is named only there too, so no other runner or table lookup can start agy.
scan agyread '\.agy\b|Program\(rawValue' 'Sources/Core/(Providers/EngineTable|Runner/AgyRunner|Readings/AntigravityRefresh)\.swift:' $SCAN
# A table lookup that yields the program names it as well: by the engine's name, through the list of
# specs or providers, or through the list of programs.
scan agyread '[Aa]ntigravity.*\.program\b|(\bspecs\b|\bproviders\b|(spec|provider)\(for:).*\.program\b|Program\.allCases' 'Sources/Core/(Providers/EngineTable|Runner/AgyRunner|Readings/AntigravityRefresh)\.swift:' $SCAN
# Only the files of the Runner that build the child process may name Process.
scan process '\bProcess\b|NSTask|posix_spawn|\bsystem\(|\bpopen\(|\bexecv[a-z]*\(|\bexecl[a-z]*\(|\b(v?fork|forkpty)\(|NSAppleScript|\bdlopen\(' 'Sources/Core/Runner/(ChildProcess|ClaudeRunner|ChildExchange)\.swift:' $SCAN
# In the two files that may build a child, every Process (also Foundation.Process and Process.init) is
# bound to a name and gets that name's environment set within 8 lines. A chained or unbound one fails.
PROCENV_AWK='
  { line[NR] = $0 }
  END {
    for (i = 1; i <= NR; i++) {
      s = line[i]
      if (s ~ /^[ \t]*\/\//) continue
      if (!match(s, /(^|[^A-Za-z0-9_])(Foundation\.)?Process(\.init)?\(/)) continue
      pre = substr(s, 1, RSTART - 1 + (RLENGTH > 0 && substr(s, RSTART, 1) ~ /[^A-Za-z0-9_]/))
      name = ""
      if (pre ~ /(let|var)[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*(:[^=]*)?=[ \t]*$/) {
        name = pre
        sub(/[ \t]*(:[^=]*)?=[ \t]*$/, "", name)
        sub(/.*[ \t]/, "", name)
      }
      ok = 0
      if (name != "") {
        re = "(^|[^A-Za-z0-9_.])" name "\\.environment[ \t]*=([^=]|$)"
        for (j = i + 1; j <= i + 8 && j <= NR; j++) if (line[j] ~ re) { ok = 1; break }
      }
      if (!ok) printf "%s:%d\n", FILENAME, i
    }
  }'
for f in Sources/Core/Runner/ChildProcess.swift Sources/Core/Runner/ClaudeRunner.swift Sources/Core/Runner/ChildExchange.swift; do
  [ -f "$f" ] || continue
  hits=$(LC_ALL=C awk "$PROCENV_AWK" "$f")
  report processenv "$hits"
done
# The runner starts the program directly with an argument array, never through a shell.
scan runnershell '/bin/(ba|z|da|k|c|tc)?sh\b|"-[a-z]*c"' '' Sources/Core/Runner
# Flags that change what a session or probe reads. The refused-options list names both.
scan flagbare '--bare' 'Sources/Core/Picker/RunService\.swift:' Sources
scan flagsafemode '--safe-mode' 'Sources/(Core/Runner/ClaudeRunner|Core/Picker/RunService)\.swift:' Sources
# The one line that sends a request to a child's standard input, a pipe and no file, is the only
# write or file-read spelling outside the writer and the Paths folder.
STDIN_WRITE='Sources/Core/Runner/ChildExchange\.swift:[0-9]+:[[:space:]]*try inPipe\.fileHandleForWriting\.write\(contentsOf: line\)[[:space:]]*$'
scan fileread '[cC]ontentsOf|FileHandle|\bfopen\(|\bopen\(|contents\(atPath|InputStream|\b(openat|freopen|fdopen|opendir|fdopendir|readlink|readlinkat|mmap)\(|NSData\(|Data\(referencing|UserDefaults|NSUbiquitousKeyValueStore|CFPreferences|AppStorage|enumerator\(at|subpathsOfDirectory' "Sources/Core/Paths/|$STDIN_WRITE" $SCAN
# A wrapping subtraction turns an end that has passed into a wait of centuries: compare first.
scan wrapsub '&-' '' $SCAN
scan envread 'ProcessInfo|\bgetenv\(|\bsetenv\(|\benviron\b' 'Sources/Core/Env/' $SCAN
# Only the readers named in the architecture open the default folder's settings file: `HookRecord`,
# the pick service and the `init`, `doctor` and `link` commands. `run` uses the saved verdict.
scan settingsread 'readSettings|settingsState\(|settings\.json' 'Sources/(Core/Links/HookRecord|Core/Picker/PickService|agent-balancer/Commands/(Init|Doctor|Link))\.swift:' $SCAN
# `readAgain` opens the file under the links lock for `link --accept-source-change` alone: only its
# definition and the one call in `acceptCheck` pass, so a new caller shows.
scan settingsread '\breadAgain\b' 'Sources/Core/Links/HookRecord\.swift:|Sources/Core/Links/LinkConsent\.swift:[0-9]+:[[:space:]]*let facts = try hooks\.readAgain\(\)[[:space:]]*$' $SCAN
scan settingsread 'defaultClaudeFolder' 'Sources/(Core/Env/Env|Core/Links/HookRecord|Core/Runner/ChildEnvironment|Core/Readers/SessionsReader)\.swift:' $SCAN
# A person pastes the status line into their own settings: no source names its key, so the tool
# writes it into no settings file, its own launch files included.
scan statusline "status""Line" '' $SCAN
scan secstr '"[^"]*(security |curl)[^"]*"' '' $SCAN
scan tokenstring 'CLAUDE_CODE_OAUTH_TOKEN|"tokens"|tokens/' 'Sources/Core/Tokens/' $SCAN Tests
scan tokenstring '"launch"|launch/' 'Sources/Core/Launch/' $SCAN Tests
# A token's value is read and taken out only in the file that writes the launch files, and
# TokenSecret.swift defines the call that takes it out. The app uses the same bare word for a
# motion, so only the call is matched there. A type name that ends its line, with or without the
# dot, or that a comment follows may have its call after that.
TOKEN_VALUE='Sources/Core/(Launch/LaunchFiles|Tokens/TokenSecret)\.swift:'
scan tokenvalue '\bTokenStore(\.self)?[[:space:]]*(\.[[:space:]]*read\b|(\.[[:space:]]*)?(/[/*]|$))' 'Sources/Core/Launch/LaunchFiles\.swift:' $SCAN
scan tokenvalue '\breveal[[:space:]]*\(' "$TOKEN_VALUE" $SCAN
scan tokenvalue '\breveal\b' "$TOKEN_VALUE" Sources/Core Sources/agent-balancer
# Only the Tokens and Launch modules name the token folder's path list, which is how a token file
# is opened: another file asks Tokens/TokenPaths.swift for a target or a name.
scan tokenvalue '\bTokenPaths(\.self)?[[:space:]]*(\.[[:space:]]*folders\b|(\.[[:space:]]*)?(/[/*]|$))' 'Sources/Core/(Tokens|Launch)/' $SCAN
# Only the named no-follow writer file may write or delete.
WRITER='Sources/Core/Paths/NoFollowWriter\.swift:'
# The writer's own extension that moves a full log to its older copy names one write call, on
# this one line; any other write there, or this line anywhere else, still fails.
LOG_MOVE='Sources/Core/Paths/LogRotation\.swift:[0-9]+:[[:space:]]*guard renameat\(dir, name, dir, copy\) == 0 else \{ return false \}[[:space:]]*$'
scan delete 'removeItem|trashItem|unlinkat|\bunlink\(|\brmdir\(|remove\(atPath|replaceItem|(^|[^A-Za-z0-9_.])remove\(|removeObject|removePersistentDomain|removeObjectForKey|UserDefaults|NSUbiquitousKeyValueStore|CFPreferences|AppStorage|recycle\(' "$WRITER" $SCAN
scan write 'write\(to|write\(contentsOf|\.write\(|\bfwrite\(|createFile|createDirectory|moveItem|copyItem|linkItem|createSymbolicLink|setAttributes|forWritingTo|forUpdating|\bfopen\(|\bcreat\(|O_WRONLY|O_RDWR|O_CREAT|O_APPEND|\brename[a-z]*\(|\brename(at)?x_np\(|\bsymlink[a-z]*\(|\blink[a-z]*\(|\bmkdir[a-z]*\(|\bmkstemp\(|\b[fl]?chmod(at)?\(|\b[fl]?chown(at)?\(|\bf?truncate\(|setxattr|removexattr|\bacl_(set|delete)[a-z_]*\(|\b(f?chmodx_np|mkdirx_np|mkfifox_np|f?setattrlist(at)?|openx_np|umaskx_np|[fl]?chflags(at)?)\(|OutputStream|atomically' "$WRITER|$STDIN_WRITE|$LOG_MOVE" $SCAN
# POSIX and stdio write primitives, bare write(fd, ...), copy/clone calls and timestamp changes.
scan write '(^|[^A-Za-z0-9_.])write\(|\bp?writev?\(|\b(fputs|fputc|fputws|putc|putc_unlocked|fprintf|vfprintf|dprintf|vdprintf)\(|\b(f?copyfile|fcopyfile|clonefile(at)?|fclonefileat|copy_file_range|sendfile)\(|\bexchangedata\(|\b(utimes|futimes|lutimes|utime|utimensat|futimens)\(|\b(mknod(at)?|mkfifo(at)?|fsetxattr|fremovexattr)\(' "$WRITER|$STDIN_WRITE" $SCAN
# Preference stores, descriptor re-opens and resource-value writes also write outside the no-follow writer.
scan write 'UserDefaults|NSUbiquitousKeyValueStore|CFPreferences|AppStorage|\b(freopen|openat)\(|setResourceValues?|writeTo(File|URL)|NSKeyedArchiver|NSFileCoordinator' "$WRITER" $SCAN
scan xctest 'import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?XCTest\b|XCTestCase|XCTAssert' '' $SCAN Tests

# A whole token-shaped literal is scanned below, with the address scan, over the same files.
TOKEN_RE="sk-""ant-[A-Za-z0-9_-]{20,}"

# A folder that the scans pass over holds no tracked file: no scan would read it.
if [ -e .git ]; then
  hits=$(git ls-files 2>/dev/null \
    | grep -E '(^|/)(\.build|build|\.claude|\.claude-working|\.swiftpm)/' \
    | sed 's|$|:1|' || true)
  report tracked "$hits"
fi

# One usage-page URL constant, in one named file of the app, and no other http text in Sources.
USAGE_FILE="Sources/AgentBalancerBar/UsagePage.swift"
if [ -d "$SRC" ]; then
  hits=$(grep -rEn --include='*.swift' -e 'https?:' "$SRC" 2>/dev/null | grep -v "^$USAGE_FILE:" || true)
  report http "$hits"
  if [ -f "$USAGE_FILE" ]; then
    count=$(grep -cE 'https?:' "$USAGE_FILE" || true)
    bad=$(grep -nE 'https?:' "$USAGE_FILE" | grep -vE 'https://claude\.ai/[A-Za-z0-9/_.-]*"' || true)
    if [ "${count:-0}" -gt 1 ]; then report http "$USAGE_FILE:1"; fi
    if [ -n "$bad" ]; then report http "$(printf '%s\n' "$bad" | sed "s|^|$USAGE_FILE:|")"; fi
  fi
fi

# Layout: only the known Swift targets, no other source types, plugins, symlinks or stray Swift.
PRUNE='( -name .git -o -name .build -o -name build -o -name .claude -o -name .claude-working -o -name .swiftpm -o -name node_modules ) -prune'
layout_hits=""
# shellcheck disable=SC2086
layout_hits="$layout_hits$(find . $PRUNE -o -type f \( -name '*.c' -o -name '*.h' -o -name '*.m' -o -name '*.mm' -o -name '*.cpp' -o -name '*.cc' -o -name '*.cxx' -o -name '*.hpp' -o -name '*.hh' -o -name '*.hxx' -o -name '*.modulemap' -o -name '*.xcframework' -o -name '*.a' -o -name '*.dylib' \) -print 2>/dev/null | sed 's|^\./||;s|$|:1|')
"
layout_hits="$layout_hits$(find . $PRUNE -o -type d \( -name Plugins -o -name '*.xcframework' -o -name '*.artifactbundle' \) -print 2>/dev/null | sed 's|^\./||;s|$|:1|')
"
layout_hits="$layout_hits$(find . $PRUNE -o -type l -print 2>/dev/null | sed 's|^\./||;s|$|:1|')
"
layout_hits="$layout_hits$(find . $PRUNE -o -type f -name '*.swift' -print 2>/dev/null | sed 's|^\./||' | grep -Ev '^(Sources/|Tests/|Package\.swift$)' | sed 's|$|:1|' || true)
"
# Fixtures hold recorded data and the fake program, never Swift.
layout_hits="$layout_hits$(find Tests/Fixtures -type f -name '*.swift' -print 2>/dev/null | sed 's|$|:1|')
"
for pair in "Sources:Core agent-balancer AgentBalancerBar" "Tests:CoreTests CLITests Fixtures"; do
  top=${pair%%:*}
  allowed=" ${pair#*:} "
  [ -d "$top" ] || continue
  for entry in "$top"/* "$top"/.[!.]*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    name=${entry##*/}
    case "$allowed" in *" $name "*) ;; *) layout_hits="$layout_hits$entry:1
" ;; esac
  done
done
layout_hits=$(printf '%s' "$layout_hits" | grep -v '^$' || true)
report layout "$layout_hits"

# Manifest: no plugins, binary or system targets, custom paths, extra dependencies or extra imports.
if [ -f Package.swift ]; then
  hits=$(grep -nE '\.plugin\(|plugins:|pluginCapability|\.binaryTarget|\.systemLibrary|\.macro\(|\bpath:|\bsources:|publicHeadersPath|cSettings|cxxSettings|linkerSettings|unsafeFlags|\.package\(path|Foundation|FileManager|Process|#if|#warning|#error' Package.swift || true)
  hits="$hits
$(grep -nE '^[[:space:]]*(@testable )?import ' Package.swift | grep -Ev 'import PackageDescription[[:space:]]*$' || true)
$(grep -nE 'url:' Package.swift | grep -v 'https://github.com/apple/swift-argument-parser' || true)"
  hits=$(printf '%s\n' "$hits" | grep -v '^$' | sed 's|^|Package.swift:|' || true)
  report manifest "$hits"
fi

# The resolved dependency: Package.resolved pins swift-argument-parser alone, at the revision that
# the pinned version names. A new version of it changes these two values and Package.swift together.
ARGPARSE_VERSION="1.8.2"
ARGPARSE_REVISION="6a52f3251125d74daf04fcbd5e6f08a75d074382"
if [ -f Package.resolved ]; then
  hits=""
  if [ "$(grep -c '"identity" :' Package.resolved)" != 1 ] \
    || ! grep -qE '"identity" : "swift-argument-parser"' Package.resolved; then
    hits="Package.resolved:1"
  fi
  for pair in "revision:$ARGPARSE_REVISION" "version:$ARGPARSE_VERSION"; do
    key=${pair%%:*}
    want=${pair#*:}
    found=$(grep -nE "\"$key\" : " Package.resolved | sed -n 1p)
    case "$found" in
      *"\"$key\" : \"$want\""*) ;;
      *) hits="$hits
Package.resolved:${found%%:*}"
         [ -n "$found" ] || hits="$hits"1 ;;
    esac
  done
  hits=$(printf '%s\n' "$hits" | grep -v '^$' || true)
  report resolved "$hits"
fi

# Every text file a commit can carry: each folder and file at the top of the repository, and each
# dotfile there, a new one included, but two that git leaves out.
set --
for t in Sources Tests docs skill scripts design packaging .github \
  README.md CONTRIBUTING.md CHANGELOG.md SECURITY.md CODE_OF_CONDUCT.md LICENSE llms.txt \
  Package.swift Package.resolved; do
  [ -e "$t" ] && set -- "$@" "$t"
done
for t in .[!.]*; do
  case "$t" in
    # In a linked worktree git keeps a pointer file here, which holds a local path.
    .git) continue ;;
    # The saved state of a local build, which .gitignore names.
    .slice-build-state.json) continue ;;
  esac
  [ -f "$t" ] && set -- "$@" "$t"
done

ATTR_RE="([a-z]+ed|written|made|built|done|given|wrote) (by|with|using|via|through) ($CL|$AN)"
if [ "$#" -gt 0 ]; then
  # Emails: only example.com addresses may appear. -H keeps the file name on a hit in a single file,
  # so the report prints a place and never the matching text.
  hits=$(grep -rHEnIo '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+' "$@" 2>/dev/null \
    | grep -Eiv '@([A-Za-z0-9-]+\.)*example\.com$' || true)
  report email "$hits"
  hits=$(grep -rHEnIio '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$@" 2>/dev/null || true)
  report orgid "$hits"
  # A whole token-shaped literal. Tests build theirs at run time.
  hits=$(grep -rEnHI -e "$TOKEN_RE" "$@" 2>/dev/null || true)
  report tokenliteral "$hits"
  # Attribution phrase: a past-tense verb, by/with/using/via/through, then the product or company.
  hits=$(grep -rHEnIi -e "$ATTR_RE" "$@" 2>/dev/null || true)
  report attribution "$hits"
fi

# A script under scripts/ that sets pipefail never pipes into a reader that can stop before it
# reads all its input: grep -q, -m or -l, head, sed with q, awk with exit outside END, cmp, read or
# a loop that breaks. When the reader stops, the writer dies of SIGPIPE and pipefail fails the
# pipe, so a check takes a match for none. The scan reads quotes, comments, $( ), here-documents
# and line continuations as the shell does, so a pipe split across lines is still found. It reads a
# reader behind assignments, a negation and command, env, exec, nice, timeout, nohup, time and stdbuf
# with their options, and a backslash before its name; it skips the pipes of a [[ ]] test and a loop
# that leaves only when a read fails. It does not read a reader run through xargs, sudo, eval, a
# shell function or an alias, or a pipefail that a sourced file sets; those are known limits.
PIPE_SCAN='
  BEGIN {
    d = 1; st[1] = "C"; last = ";"
    fix = "use a here-string or a reader that reads all its input (sed -n 1p, grep -c, awk with exit in END)"
  }
  # Frames: C code (also inside $( )), M $(( )), B backquotes, S single quotes, A $-single quotes,
  # D double quotes, H a here-document body that expands, Q one that does not.
  function push(t) { d++; st[d] = t; par[d] = 0 }
  # In quotes, an operator character becomes "_" in code, so code holds only real pipes and command
  # ends; raw keeps the text at the same offsets.
  function lit(c) { return index("|;&(){}<>`", c) ? "_" : c }
  function put(c, r) { oc = oc c; orw = orw r }
  function here(t,    dash, quoted, w) {
    dash = 0; quoted = 1
    if (substr(t, 1, 1) == "-") { dash = 1; t = substr(t, 2) }
    sub(/^[ \t]+/, "", t)
    if (match(t, "^" q "[^" q "]*" q) || match(t, /^"[^"]*"/)) w = substr(t, 2, RLENGTH - 2)
    else if (match(t, /^\\[^ \t;&|()<>]+/)) w = substr(t, 2, RLENGTH - 1)
    else if (match(t, /^[^ \t;&|()<>]+/)) { w = substr(t, 1, RLENGTH); quoted = 0 }
    else return
    hn++; hw[hn] = w; hq[hn] = quoted; hd[hn] = dash
  }
  function nexthere(    k) {
    if (hn == 0) return
    push(hq[1] ? "Q" : "H"); hdel[d] = hw[1]; hdash[d] = hd[1]
    for (k = 1; k < hn; k++) { hw[k] = hw[k + 1]; hq[k] = hq[k + 1]; hd[k] = hd[k + 1] }
    hn--
  }
  {
    s = $0; n = length(s); oc = ""; orw = ""; cont = 0
    if (st[d] == "H" || st[d] == "Q") {
      t = s
      if (hdash[d]) sub(/^\t+/, "", t)
      if (t == hdel[d]) { d--; cl[NR] = "\n"; rl[NR] = "\n"; nexthere(); next }
      if (st[d] == "Q") { cl[NR] = "\n"; rl[NR] = "\n"; next }
    }
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1); c2 = substr(s, i + 1, 1); top = st[d]
      if (top == "S") { if (c == q) d--; put(lit(c), c); continue }
      if (c == "\\") {
        if (i == n) { cont = 1; continue }
        put(lit(c) lit(c2), c c2); i++; continue
      }
      if (top == "A") { if (c == q) d--; put(lit(c), c); continue }
      if (top == "D" || top == "H") {
        if (c == "\"" && top == "D") { d--; put(c, c); continue }
        if (c == "$" && c2 == "(") { push(substr(s, i + 2, 1) == "(" ? "M" : "C"); put(c c2, c c2); i++; continue }
        if (c == "`") { push("B"); put(c, c); continue }
        put(lit(c), c); continue
      }
      if (c == q) { push("S"); put(c, c); continue }
      if (c == "$" && c2 == q) { push("A"); put(c c2, c c2); i++; continue }
      if (c == "\"") { push("D"); put(c, c); continue }
      if (c == "`") { if (top == "B") d--; else push("B"); put(c, c); continue }
      if (c == "$" && c2 == "(") { push(substr(s, i + 2, 1) == "(" ? "M" : "C"); put(c c2, c c2); i++; continue }
      if (d > 1 && (top == "C" || top == "M")) {
        if (c == "(") par[d]++
        else if (c == ")" && par[d]-- == 0) { d--; put(c, c); continue }
      }
      if (c == "#" && (i == 1 || index(" \t;&|()", substr(s, i - 1, 1)))) break
      if (c == "<" && c2 == "<" && top != "M" && substr(s, i + 2, 1) != "<" && substr(s, i - 1, 1) != "<") here(substr(s, i + 2))
      put(c, c)
    }
    top = st[d]
    if (top == "C" || top == "M" || top == "B") {
      t = oc; sub(/[ \t]+$/, "", t)
      if (t != "") last = substr(t, length(t))
      # After a backslash, a pipe, an and-or operator or an open paren the command goes on.
      if (cont || index("|&(", last)) put("\n", "\n")
      else { put(";\n", ";\n"); last = ";" }
    } else put("\n", "\n")
    cl[NR] = oc; rl[NR] = orw
    if (top == "C" || top == "M" || top == "B") nexthere()
  }
  # Splits args at white space outside quotes; a quoted word keeps its quotes, so it never reads
  # as an option.
  function qsplit(args, w,    n, i, c, quote, cur) {
    n = 0; quote = ""; cur = ""
    for (i = 1; i <= length(args); i++) {
      c = substr(args, i, 1)
      if (quote != "") { if (c == quote) quote = ""; cur = cur c; continue }
      if (c == "\"" || c == q) { quote = c; cur = cur c; continue }
      if (c == " " || c == "\t" || c == "\n") { if (cur != "") { w[++n] = cur; cur = "" }; continue }
      cur = cur c
    }
    if (cur != "") w[++n] = cur
    return n
  }
  function grepkind(args,    w, nw, k, j, ch) {
    nw = qsplit(args, w)
    for (k = 1; k <= nw; k++) {
      if (w[k] == "--") break
      if (w[k] ~ /^--(quiet|silent)$/) return "grep -q"
      if (w[k] ~ /^--max-count/) return "grep -m"
      if (w[k] ~ /^--files-with/) return "grep -l"
      if (w[k] !~ /^-[A-Za-z0-9]/) continue
      for (j = 2; j <= length(w[k]); j++) {
        ch = substr(w[k], j, 1)
        if (ch == "q") return "grep -q"
        if (ch == "m") return "grep -m"
        if (ch == "l" || ch == "L") return "grep -l"
        # These take a value, the rest of the word or the next one.
        if (index("efABCdD", ch)) { if (j == length(w[k])) k++; break }
      }
    }
    return ""
  }
  function sedq(r) {
    gsub(/"/, "", r); gsub(q, "", r)
    return r ~ /(^|[;{} \t\n0-9$\/!])[qQ][0-9]*[ \t]*([;}\n]|$)/
  }
  # An exit in END runs after all the input is read.
  function awkexit(r) {
    if (match(r, /(^|[^A-Za-z0-9_])END[ \t\n]*[{]/)) r = substr(r, 1, RSTART)
    return r ~ /(^|[^A-Za-z0-9_])(exit|nextfile)([^A-Za-z0-9_]|$)/
  }
  # Whether the loop that starts at offset s of code leaves before done.
  function breaks(s,    t, depth, cmd, w, nw, k) {
    t = substr(code, s); depth = 0
    # A break that only follows a failed read leaves when the input has ended.
    gsub(/read[^;&|(){}\n]*\|\|[ \t\n]*(break|return|exit)([^A-Za-z0-9_]|$)/, " ", t)
    gsub(/if[ \t]+![ \t]*read[^;&|(){}\n]*;[ \t\n]*then[ \t\n]+(break|return|exit)[ \t]*[;\n]?[ \t\n]*fi/, " ", t)
    while (t != "") {
      if (match(t, /[;&|(){}\n]/)) { cmd = substr(t, 1, RSTART - 1); t = substr(t, RSTART + 1) }
      else { cmd = t; t = "" }
      nw = split(cmd, w, /[ \t]+/)
      for (k = 1; k <= nw; k++) {
        if (w[k] == "" || w[k] ~ /^(then|else|elif|if|while|until|!)$/) continue
        if (w[k] == "do") { depth++; continue }
        if (w[k] == "done" && --depth <= 0) return 0
        if (depth > 0 && w[k] ~ /^(break|exit|return)$/) return 1
        break
      }
    }
    return 0
  }
  # The command after the pipe at offset s of code, past assignments and command or env.
  # Whether option o of wrapper command c takes the next word as its value.
  function takes(c, o) {
    if (c == "env") return o ~ /^(-u|-C|-S|--unset|--chdir|--split-string)$/
    if (c == "nice") return o ~ /^(-n|--adjustment)$/
    if (c == "timeout") return o ~ /^(-k|-s|--kill-after|--signal)$/
    if (c == "stdbuf") return o ~ /^(-i|-o|-e)$/
    if (c == "exec") return o == "-a"
    return 0
  }
  function reader(s,    t, w, name, a, e, args, rargs, kind, ln, wrap, opts, skip, dur) {
    t = substr(code, s); wrap = ""; opts = 0; skip = 0; dur = 0
    while (1) {
      if (match(t, /^[ \t\n]+/)) { s += RLENGTH; t = substr(t, RLENGTH + 1) }
      if (!match(t, /^[^ \t\n;&|()<>]+/)) return
      w = substr(t, 1, RLENGTH)
      name = w; sub(/^\\/, "", name); sub(/.*\//, "", name)
      # Words that only prefix the command: assignments, a negation and these wrappers, each
      # with its options and their values.
      if (skip) skip = 0
      else if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w == "!") ;
      else if (name ~ /^(command|env|exec|nice|timeout|nohup|time|stdbuf|builtin)$/ && !(opts && wrap == name)) { wrap = name; opts = 1; dur = 0 }
      else if (opts && w == "--") opts = 0
      else if (opts && w ~ /^-/) skip = takes(wrap, w)
      else if (opts && wrap == "timeout" && !dur && w ~ /^[0-9.]+[smhd]?$/) dur = 1
      else break
      s += RLENGTH; t = substr(t, RLENGTH + 1)
    }
    a = s + length(w)
    e = match(substr(code, a), /[;&|)]/) ? a + RSTART - 1 : length(code) + 1
    args = substr(code, a, e - a); rargs = substr(raw, a, e - a)
    kind = ""
    if (name ~ /^[ef]?grep$/) kind = grepkind(args)
    else if (name == "head" || name == "cmp" || name == "read") kind = name
    else if (name == "sed" && sedq(rargs)) kind = "sed with q"
    else if (name ~ /^[gmn]?awk$/ && awkexit(rargs)) kind = "awk with exit"
    else if ((name == "while" || name == "until") && breaks(a)) kind = "a loop that breaks"
    if (kind == "") return
    t = substr(code, 1, s - 1); ln = gsub(/\n/, "", t) + 1
    printf "FAIL pipe: %s:%d pipes into %s under pipefail; %s\n", FILENAME, ln, kind, fix
  }
  END {
    for (k = 1; k <= NR; k++) { code = code cl[k]; raw = raw rl[k] }
    if (code !~ ("-[A-Za-z]*o[ \t\n]+[\"" q "]?pipefail")) exit
    # The pipes inside [[ ... ]] are alternatives of a pattern, not pipes.
    pos = 1
    while (pos <= length(code)) {
      if (!match(substr(code, pos), /(^|[ \t\n;&|(])\[\[([ \t\n]|$)/)) break
      zs = pos + RSTART - 1 + RLENGTH
      ze = match(substr(code, zs), /[ \t\n]\]\]([ \t\n;&|)]|$)/) ? zs + RSTART - 1 : length(code) + 1
      nt++; ts[nt] = zs; te[nt] = ze; pos = ze + 1
    }
    for (i = 1; i <= length(code); i++) {
      if (substr(code, i, 1) != "|") continue
      intest = 0
      for (k = 1; k <= nt; k++) if (i >= ts[k] && i < te[k]) intest = 1
      if (intest) continue
      if (substr(code, i + 1, 1) == "|") { i++; continue }
      if (substr(code, i - 1, 1) == ">") continue
      reader(substr(code, i + 1, 1) == "&" ? i + 2 : i + 1)
    }
  }'
if [ -d scripts ]; then
  # A folder that find cannot list is named, so its scripts are never skipped without a word.
  find_errors=$(mktemp "${TMPDIR:-/tmp}/ab-find.XXXXXX")
  files=$(find scripts -type f -print 2>"$find_errors" | sort)
  unlisted=$(sed -n 's/^find: \(.*\): [A-Z][A-Za-z ]*$/FAIL pipe: \1 could not be listed/p' "$find_errors")
  if [ -s "$find_errors" ] && [ -z "$unlisted" ]; then unlisted="FAIL pipe: scripts could not be listed"; fi
  rm -f "$find_errors"
  hits=$(printf '%s\n' "$files" | while IFS= read -r f; do
    [ -n "$f" ] || continue
    LC_ALL=C awk -v q="'" "$PIPE_SCAN" "$f" || printf 'FAIL pipe: %s:1 could not be scanned\n' "$f"
  done)
  if [ -n "$unlisted" ]; then hits="$unlisted
$hits"; fi
  if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    fail=1
  fi
fi

# Local banned-string list: whole words, case-insensitive, matched across the tree.
BANNED=".claude/sprint/banned-strings.txt"
if [ -f "$BANNED" ]; then
  pat=$(mktemp "${TMPDIR:-/tmp}/ab-banned.XXXXXX")
  grep -v '^[[:space:]]*$' "$BANNED" > "$pat" || true
  if [ -s "$pat" ]; then
    hits=$(grep -rIiwnF -f "$pat" \
      --exclude-dir=.git --exclude-dir=.build --exclude-dir=build \
      --exclude-dir=.claude --exclude-dir=.claude-working --exclude-dir=.swiftpm . 2>/dev/null \
      | sed 's|^\./||' || true)
    report banned "$hits"
  fi
  rm -f "$pat"
else
  echo "banned-strings: list absent, skipped"
fi

if [ "$fail" -ne 0 ]; then
  exit 1
fi
echo "check-safety: ok"

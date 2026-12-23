# Releasing

This page describes how to cut a release and how to test the install before the release goes
public.

## What a release holds

| File | Use |
| --- | --- |
| `agent-balancer-<version>-arm64.tar.gz` | The prebuilt command line tool and the skill folder. The Homebrew formula installs it. |
| `AgentBalancerBar.zip` | The menu bar app. It is ad hoc signed and not notarized. |
| `SHA256SUMS` | The checksums of the two files above. |
| `agent-balancer.rb` | The formula, with the release URL and checksum filled in. Copy it into the `Formula` folder of your tap. |

The formula installs the prebuilt tool. It never builds from source, because building needs Swift
tools 6.2 and the Command Line Tools of macOS 14 carry an older Swift. Its `depends_on` lines name
only the Mac itself (Apple silicon, macOS 14), and the tool links only libraries that ship with
macOS, so a Mac with no developer tools installs and runs it. `scripts/package-release.sh` fails
when the tool links anything else.

## Check the files locally

1. Run `scripts/package-release.sh --dry-run`. It builds the tool and the app, writes the files
   to `build/release/`, and checks them: the archive layout, the tool's version, the app's ad hoc
   signature and minimum system version, the formula's syntax and that it has no build step.
2. CI runs the same step in its `install` job, then installs the formula from a local tap on a
   clean runner, runs `brew test` and removes it. CI runs on every pull request and by hand (Run
   workflow); a push to `main` starts no run, and the release run repeats the full check before
   it packages anything. After the dry run, CI runs `scripts/check-release.sh --made` on the lines
   it printed and the files it made: it compares their names, and the app that the zip holds, with
   the README, this page and the release workflow, and checks the archive, `SHA256SUMS` and the
   formula.
3. Check the name lists against the installed `claude`, by a byte search and never a run of it:
   list every `CLAUDE_` name it holds with
   `strings -a "$(command -v claude)" | grep -oE 'CLAUDE_[A-Z0-9_]+' | sort -u`, and compare the
   output with the lists in `Sources/Core/Env/ProtectedEnv.swift`, the ones that
   [ARCHITECTURE.md](ARCHITECTURE.md) section 4A describes. A name that a later `claude` adds
   outside the listed families passes until a release lists it. Update the lists and the version
   that the code and ARCHITECTURE.md name for the search, then land the change before step 1 of
   the next section.

## Cut a release

1. Set `Sources/Core/Version.swift` and `release` in `Tests/CLITests/ReleaseScriptTests.swift`
   to the new version, and set `previous` there to the version before it. In `CHANGELOG.md`, add
   a `## <version>` heading above the shipped entry, and move every line added since the last
   release under the new heading, unchanged and in order: between releases each change adds its
   line at the end of the newest entry, so those lines end the shipped entry. No check catches a
   moved line that you drop or put out of order, because the new entry has no pin until it ships,
   so compare the new entry with the lines you moved before you land the change. Change a moved line
   only when it is wrong under the new heading: put the new version where the line names the shipped
   release as the current one, and correct a line that a later change made false. Leave the shipped
   entry as it was at its release. Add the shipped entry's pin as step 3 says. Then land all of it
   as one change. The tests check the tool's version, the version rule and the newest
   `CHANGELOG.md` entry against `release` and `previous`, and each shipped entry against its pin,
   so a line left in a shipped entry fails them, and so does a shipped entry with no pin. The
   release notes are the `CHANGELOG.md` entry under `## <version>`, so the entry must exist and
   hold text. `scripts/release-notes.sh <version>` prints it.
2. Start the `release` workflow by hand. Its version input must equal the `Version.swift` value,
   or that value plus `-rcN` when the prerelease switch is on. `scripts/release-version.sh check
   <version> <true|false>` applies the same rule, and the workflow and `package-release.sh` both
   call it. A prerelease of `1.0.0` is `1.0.0-rc1`, `1.0.0-rc2` and so on; `1.0.0-rc` and
   `1.0.0-rc1abc` fail, and so does a plain version with the switch on.
3. The run checks the tree, packages the files, attests the archive and the zip, and creates the
   GitHub release and its tag `v<version>` with the notes. Before it attests anything, the run
   installs the formula it built from a local tap, pointed at the archive it will publish, runs
   `brew test` and removes it. When that fails, the run stops and no release or tag is made.
   `gh release create` keeps a tag that already exists, whatever commit it names, so the run
   stops before it packages anything, and again just before it publishes, when `v<version>`
   already exists on origin at another commit; its error names the tag. After it creates the
   release, it lists the tags again and fails, naming the tag, when `v<version>` is not at the
   commit it built.

   Pin the entry it released in the change that starts the next release (step 1), not in a change
   of its own. Until then no test holds the entry's text, so leave the text alone and add new
   lines only at its end. In `Tests/CLITests/ReleaseScriptTests.swift`, add the pin at the end of
   `shippedNotes`, on three lines, because the format lint refuses it on one:

   ```
   "<version>": Pin(
       bytes: <count>,
       sha256: "<SHA-256>"),
   ```

   The count and the SHA-256 are those of the entry's notes at the version's last tag: the
   release, or its last prerelease when no release followed. For the tag `v1.0.0-rc1`, the version
   is `1.0.0`. Run `git fetch --tags`, then these commands. They print the count, then the SHA-256
   followed by a dash:

   ```
   notes="$(git show <tag>:CHANGELOG.md | scripts/release-notes.sh <version> /dev/stdin)" &&
     printf '%s\n' "$notes" | wc -c && printf '%s\n' "$notes" | shasum -a 256
   ```

   When the tag or the entry is missing, they stop with an error and print neither.

   Once `Version.swift` is past the entry's version, the entry must equal its pin.
4. Update the tap by hand (see Update the tap below). After a prerelease, check the install, then
   run the workflow again from the same commit, with the plain version and the switch off, and
   update the tap again. A run builds the commit that `main` is at, so land nothing on `main`
   between the two runs. The run with the switch off checks this before it packages anything: it
   stops when the last release candidate tag `v<version>-rcN` on origin is at another commit than
   the one it builds, or when no candidate tag exists.

## Update the tap

1. Open the run's log. The Package step prints the full path of each file it made, under the
   run's checkout, and the formula's URL, then the checksum lines. For version 1.0.0 it prints:

   ```
   package-release: 1.0.0
     /Users/runner/work/agent-balancer/agent-balancer/build/release/agent-balancer-1.0.0-arm64.tar.gz
     /Users/runner/work/agent-balancer/agent-balancer/build/release/AgentBalancerBar.zip
     /Users/runner/work/agent-balancer/agent-balancer/build/release/SHA256SUMS
     /Users/runner/work/agent-balancer/agent-balancer/build/release/agent-balancer.rb (url https://github.com/<owner>/agent-balancer/releases/download/v1.0.0/agent-balancer-1.0.0-arm64.tar.gz)
   package-release: checksums (SHA-256)
     <SHA-256>  agent-balancer-1.0.0-arm64.tar.gz
     <SHA-256>  AgentBalancerBar.zip
   package-release: formula sha256 <SHA-256>
   ```

   Each `<SHA-256>` is 64 hex digits. The same files are attached to the release.
2. Download `agent-balancer.rb` and `SHA256SUMS` from the release.
3. Check that the `sha256` line in `agent-balancer.rb` equals the line for the
   `agent-balancer-<version>-arm64.tar.gz` file in `SHA256SUMS`, and that `url` names the
   release's tag.
4. Copy `agent-balancer.rb` into the `Formula` folder of the tap repository,
   `<owner>/homebrew-tap`, commit it and push. Do not run `brew bump-formula-pr`: it computes its
   own checksum from the URL.
5. Run `brew update` and `brew info <owner>/tap/agent-balancer`. It shows the new version. On a
   Mac where Homebrew 7 has not trusted the formula, `brew info` refuses it until you run
   `brew trust --formula <owner>/tap/agent-balancer`.
6. Run `brew upgrade agent-balancer`, or `brew install <owner>/tap/agent-balancer` on a Mac that
   does not have the tool yet, because `brew upgrade` fails there. Then check the install.
   `brew list --versions agent-balancer` prints the release's version, with the `-rcN` of a
   prerelease. `agent-balancer --version` prints `<version>` without the `-rcN`, then `interface`
   and its number on a second line, and `brew test <owner>/tap/agent-balancer` accepts that for
   both. Download `AgentBalancerBar.zip` from the release and run
   `gh attestation verify AgentBalancerBar.zip --repo <owner>/agent-balancer`.

## Make the repository public

Do these steps after the release smoke below passes and the release commit has landed. Each one
needs the maintainer's yes.

1. Run `gitleaks git` over the full history, and scan the history with an email pattern. Allow
   only `example.com`, the commit identity and `users.noreply.github.com`.
2. Run `git log --all -p`, every issue and pull request title, body and comment, and the release
   notes through the local banned-string list. Any hit blocks the flip. Run
   `scripts/check-safety.sh` and `scripts/check-readme.sh` on your Mac with the list in place
   before this step: CI and a clean clone have no list, and the two scripts print
   `banned-strings: list absent, skipped` there.
3. Confirm that no `CLAUDE.md` or `.claude/` file ever entered history, and that
   `git log --merges origin/main` prints nothing: each change lands as one commit by a
   fast-forward push, so `main` holds no merge commit. The step checks that shape, not a count
   of commits, which grows with every change.
4. Change the visibility to public.
5. Enable secret scanning, push protection, private vulnerability reporting and the CodeQL
   default setup.
6. Add a ruleset on `main` (linear history, the CI check required, no force pushes, no deletion).
   Set its enforcement status to Active. The form starts at Disabled, and a disabled ruleset
   restricts nothing.
7. Check that a tag ruleset lets only the maintainer move or delete a `v*` tag, or add one:
   - Set its enforcement status to Active. The form starts at Disabled.
   - Target `v*` tags, and select only the Restrict updates and Restrict deletions rules.
   - Add the maintainer's own account, a user and not a role, as the only entry in its Bypass list.
   - Leave Restrict creations clear. The release workflow creates the tag through
     `gh release create` with its `GITHUB_TOKEN`, a token of the GitHub Actions app, and GitHub
     refuses that app as a bypass actor whoever owns the repository ("Actor GitHub Actions
     integration must be part of the ruleset source or owner organization"). A Restrict creations
     rule would block the release workflow, so creating a `v*` tag stays with every account and
     workflow with write access. A `v*` tag made first at another commit stops the release run,
     whose error names the tag; as the ruleset's bypass, you can delete that tag.
   - Moving the repository from a personal account to an organization does not change this by
     itself. There, restricting creation takes a GitHub App that the organization owns, installed
     on this repository only, with write access to contents only. GitHub installs a private app
     only on the account that owns it, so an app of the maintainer's personal account cannot be
     installed on the organization. The app is the bypass of a second tag ruleset for `v*` tags,
     set to Active, that holds only the Restrict creations rule, with the maintainer's own account
     as its other bypass. Keep the app out of the first ruleset: a bypass covers every rule of its
     ruleset, so there the app could move and delete `v*` tags.
   - Keep the app's private key where only the release job, run from `main` with the
     maintainer's approval, can read it: a secret of a deployment environment that the release
     job names, whose only deployment branch is `main` and whose required reviewer is the
     maintainer. Not a repository secret: every account with write access can push a workflow
     that reads one, then make a `v*` tag through the second ruleset's bypass or copy the key.
   - Change the release workflow before you add the second ruleset: the workflow must create the
     tag with the app's token, made from that key, which it does not do today, and
     `scripts/check-release.sh` refuses the secret it needs. Added first and set to Active, the
     Restrict creations rule blocks the release workflow at its Publish step. Until the workflow
     changes, creation stays with write access.
   - After a move, check the first ruleset again, and the `main` ruleset of step 6: GitHub's page
     on transferring a repository does not list rulesets among what moves with it.
8. Protect the tap repository's `main` the same way, and add Scorecard.

## Repository description and topics

A draft for the maintainer to set in the repository's About settings at the flip, with the other
steps above. Nothing sets them before then. The words are the ones a person uses when they search
for this problem, in plain sentences.

Description:

```
For anyone with several Claude Code accounts or subscriptions: agent-balancer reads each account's five-hour and weekly usage and picks the account for your next launch. A command line tool, a macOS menu bar app and a skill. Scripts and orchestrators can ask it to pick the account.
```

Topics: `claude-code`, `claude`, `usage-limits`, `rate-limits`, `multiple-accounts`,
`account-switcher`, `load-balancer`, `orchestration`, `macos`, `menu-bar`, `cli`, `swift`.

Also add these two, so a search for an agent tool that picks an account finds it: `ai-agents` and
`agent-orchestration`. A topic that names Anthropic is left out, since the README says there is
no affiliation.

## Install smoke

Run this in a fresh macOS 14 virtual machine, or on a second Mac with its own Homebrew, with Claude
Code installed and one test account signed in. The maintainer reviews the result before the
first release goes public.

1. Put the release files in a folder with no spaces in its path, for example `~/release`.
2. Fill the formula for that folder. The dry run writes the archive, the app zip, `SHA256SUMS`
   and the formula, with a `file://` URL, to that folder and checks them:

   ```
   scripts/package-release.sh --dry-run --out ~/release
   ```

   The script refuses a folder that holds files it did not make, so use a new or empty folder.
   It ends by printing the full path of each file it made, the formula's `file://` URL and the
   checksums. For version 1.0.0 and a home folder of `/Users/example`, it prints:

   ```
   package-release: 1.0.0
     /Users/example/release/agent-balancer-1.0.0-arm64.tar.gz
     /Users/example/release/AgentBalancerBar.zip
     /Users/example/release/SHA256SUMS
     /Users/example/release/agent-balancer.rb (url file:///Users/example/release/agent-balancer-1.0.0-arm64.tar.gz)
   package-release: checksums (SHA-256)
     <SHA-256>  agent-balancer-1.0.0-arm64.tar.gz
     <SHA-256>  AgentBalancerBar.zip
   package-release: formula sha256 <SHA-256>
   package-release: dry run, nothing published
   ```

   The steps below name these files by those paths, with `~` for the home folder.

   On a machine without the source tree, put the downloaded files in `~/release` instead, edit
   the `url` line of `~/release/agent-balancer.rb` to the `file://` URL of
   `~/release/agent-balancer-<version>-arm64.tar.gz`, written with the full path as above, and
   check that the formula's `sha256` equals that file's line in `~/release/SHA256SUMS`.
3. Make a local tap and install from it:

   ```
   brew tap-new --no-git local/ab
   mkdir -p "$(brew --repository local/ab)/Formula"
   cp ~/release/agent-balancer.rb "$(brew --repository local/ab)/Formula/agent-balancer.rb"
   brew install local/ab/agent-balancer
   ```

   Homebrew 7 refuses a formula from an untrusted tap until you run
   `brew trust --formula local/ab/agent-balancer`. Trust only that formula. CI runs the same
   command when `brew trust` exists.
4. Check the tool:

   ```
   which agent-balancer
   agent-balancer --version
   agent-balancer doctor
   ls "$(brew --prefix)/share/agent-balancer/skill/agent-balancer"
   brew info local/ab/agent-balancer
   ls ~/.agent-balancer
   ```

   `which` prints `$(brew --prefix)/bin/agent-balancer`. `doctor` says setup has not run. `brew
   info` shows the caveat to run `agent-balancer uninstall` before you remove the tool. The last
   command fails, because the tool writes nothing before `init`.
5. Open the app the way a download opens it. Mark `~/release/AgentBalancerBar.zip` as downloaded,
   unzip it, move the app to Applications and follow the four steps of the install section of
   `docs/GUIDE.md`. Check that they match what macOS shows.
6. Run the smoke list of section 15 of `docs/ARCHITECTURE.md`.
7. Remove the formula with `brew uninstall local/ab/agent-balancer` and the tap with
   `brew untap local/ab`.

## Known limits of this release

- The app is ad hoc signed and not notarized, so each install and each upgrade needs the Open
  Anyway steps. The Homebrew cask waits for a signing decision.
- Release builds are arm64 only.

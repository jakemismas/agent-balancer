# Contributing

Thank you for helping. This page tells you what you need, how to build and check a change, the
rules a change must keep, and how a change lands. Follow the [code of conduct](CODE_OF_CONDUCT.md).

## Tools

- macOS 14 or later on Apple silicon and the Swift toolchain, version 6.2 or later.
- swift-format, for the format lint.
- gitleaks on your `PATH` (`brew install gitleaks`).
- The GitHub CLI (`gh`) for issues and pull requests.

`scripts/check.sh` must pass before you open a pull request.

## Build and check

```
swift build -c release
.build/release/agent-balancer --version
scripts/check.sh
```

`scripts/check.sh` runs the typecheck, the format lint, the tests, the safety scan, the README
check, the release check and the secret scan, and fails on any step. It needs gitleaks on your
`PATH` and fails without it. CI runs the same script. CI runs on every pull request and by hand
(Run workflow); a push to `main` starts no run, and the release run repeats the full check before
it packages anything. The tests step runs the tests in four parts, one after the other, so that no
test waits through the whole run. It prints the seconds of each part, runs the later parts even
when one fails, and fails when the parts ran another number of tests than `swift test list` names.
It prints the number of skipped tests. A `claude` in
`/opt/homebrew/bin` or `/usr/local/bin` on your Mac skips four of them, which run in CI.

A build writes into `.build/` in your checkout, and the app and release scripts write into
`build/`. Both are ignored by git. The toolchain keeps its intermediate files in folders of
`.build/out/` whose names end in `.noindex`, so Spotlight skips them. To keep the rest of a build
out of Spotlight too, clone into a folder whose name ends in `.noindex`. `scripts/check.sh` runs
the tests with a temporary home folder in `TMPDIR`, which it removes when it ends, a failed run
included. It leaves `.build/` in place: run `swift package clean` to empty it, and delete `build/`
by hand.

`scripts/build-app.sh` builds the menu bar app into `build/`. `scripts/render-views.sh` builds the
app and the command line tool, draws the app's views into `build/renders/` and runs the README
check. Both scripts work from the checkout's real path, so they also run from a checkout opened
through a link. Both exit 1 in a clone inside the home's `.claude` folder, since the app writes
nothing there.

`scripts/capture-readme.sh` makes the README pictures in `docs/media/` from the running app: a
capture build of the app opens the menu and Manage accounts over a made-up backdrop, once per
picture, in a fresh made-up home from `scripts/readme-fixture.sh`, so the pictures show made-up
accounts only. It also writes the README's status transcript from the pictured home, so the two
agree. Run it on a Retina screen while you are signed in and the screen is unlocked; it needs no
permission, and the shipped app holds none of its code. It refuses to run unless `agent-balancer`
is installed at `/opt/homebrew/bin` or `/usr/local/bin`, where Manage accounts looks for it, and it
refuses an output folder that is your home or inside its `.claude` or `.agent-balancer`.

## Working in the code

First reads:

- The [module map](docs/ARCHITECTURE.md#module-map) at the top of `docs/ARCHITECTURE.md`: each
  folder of `Sources/`, its job, what it depends on and what uses it.
- [docs/CONTRACT.md](docs/CONTRACT.md) for anything a caller sees.
- `scripts/check-safety.sh` for the rules the scan enforces. It matches text, so a rule applies to
  comments and strings too.

Run one suite:

```
swift build --build-tests
swift test --skip-build --filter <SuiteName>
```

A command line test runs the built `agent-balancer`, so build first. On a Mac with only the Command
Line Tools, add the plugin flags that `scripts/check.sh` passes.

Test layout:

- `Tests/CoreTests` holds unit tests of `Sources/Core`, including the view models.
- `Tests/CLITests` runs the built tool under a temporary home with the fake `claude`, and holds the
  tests that read the docs and the sources.
- `Tests/Fixtures` holds recorded outputs, the golden files and the fake `claude` in `bin/`.

No test shows a window, activates the app, posts a notification or writes the pasteboard. Tests
reach those calls only through injected seams, and `NoScreenTests` reads every test source and
fails on a banned call.

To add a test, copy the nearest suite and use Swift Testing (`import Testing`), never XCTest. Give
each test its own temporary home. Build a planted token from split strings, so the source never
holds a whole one. Filter the output of a run that plants tokens before you print it.

## Safety rules

`scripts/check.sh` runs `scripts/check-safety.sh`, a text scan of the sources, so
`scripts/check-safety.sh` fails the build when a change breaks one of these rules:

- No network code: no `URLSession`, Network framework or socket calls, and no web address but the
  usage page.
- No Keychain or Security framework calls, and no source names `.credentials.json` or
  `.claude.json`.
- No shell execution and no child processes outside the `Runner` module: no source outside it
  names `Process`, `NSTask`, `NSAppleScript` or `posix_spawn`, or calls `system`, `popen`,
  `dlopen`, a function whose name starts with `execv` or `execl`, or a fork call that the scan
  matches with `(v?fork` and `forkpty)`. Only the `ChildProcess` and `ClaudeRunner` files inside
  the module can name them. A test also checks that the `claude` runner builds no shell command.
- The token and launch folders are named only in their own modules, `Tokens` and `Launch`, and in
  no test. Only `LaunchFiles.swift` takes a token's value out, and no file outside those two
  modules names `TokenPaths.folders`, `TokenStore.read` or `reveal()`.
- Only the `Paths` module reads files, and only the no-follow writer writes or deletes them.
- Every folder and file at the top of the repository, dotfiles included, uses example.com email
  addresses only and holds no organization id, no attribution line and no whole token. No file
  under `.build`, `build`, `.claude`, `.claude-working` or `.swiftpm` is tracked by git.

The scan matches names in the text, so it catches only what it names. Keep these by hand as
well: pictures and tests use made-up accounts only, and never put a real token, address or home
path in an issue, a commit or a test.

## Issue first

Open an issue before a large change, and describe the change with a description, acceptance
criteria you can test and non-goals. Branch from the issue and open the pull request with
`Fixes #<number>`.

Output that callers rely on is a contract. If a change alters a field, an exit code or a rule in
[docs/CONTRACT.md](docs/CONTRACT.md), say so in the issue. A change to that page needs the
maintainer's decision. Update the page and the golden-output tests in the same change, and bump
`schemaVersion` when a stable field changes. A new optional field does not need a bump.

## Landing

Each change lands as one commit on `main`. Fold review fixes into that commit instead of adding
fix-up commits, keep the subject under 70 characters in the imperative mood, and add a line at
the end of the newest entry of [CHANGELOG.md](CHANGELOG.md). The maintainer folds your pull
request into one commit, keeps you as its author and lands it by a fast-forward push to `main`
after the checks pass. The merge button is not used.

## License

By contributing you agree that your work is licensed under the MIT license in
[LICENSE](LICENSE).

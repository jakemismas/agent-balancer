# Architecture

This document is the binding, living design of agent-balancer. A change to a contract below
updates this file in the same change. Section numbers and titles are stable because other
documents and issues cite them.

## Start here

This section is an index. It holds no rule of its own: where it and a numbered section differ, the
numbered section wins.

### The map

- `Sources/Core/` is the library with all the logic and no UI. The module map below lists its
  folders, and section 4 holds the file layout.
- `Sources/agent-balancer/` is the command line tool: one file per command in `Commands/`.
- `Sources/AgentBalancerBar/` is the menu bar app. It draws what `Sources/Core/ViewModels/` builds
  and reaches the tool through `CLIRunner`.
- `Tests/CoreTests/` and `Tests/CLITests/` hold the tests, `scripts/` the checks and the build
  scripts, and `docs/` this file, `docs/CONTRACT.md` and the guides.
- Read the binding design rules first. They hold in every change.

### If you change X, read Y

| If you change | Read | Code | Tests |
|---|---|---|---|
| How `pick` chooses an account | 7.1, 7.2, 7.3 | `Sources/Core/Picker/Picker.swift` | `Tests/CoreTests/PickerTests.swift` |
| The launch recipe or the caller settings allowlist | 4A.2, 4A.3 | `Sources/Core/Launch/CallerSettings.swift` | `Tests/CoreTests/CallerSettingsTests.swift` |
| An account kind, or the checks a kind makes at pick time | 4A.1, 4A.5 | `Sources/Core/Accounts/AccountKind.swift` | `Tests/CoreTests/KindFamiliesTests.swift` |
| A token account, `login` or the token file | 4A.4, 13 | `Sources/Core/Tokens/TokenAccounts.swift` | `Tests/CLITests/TokenAccountsCLITests.swift` |
| A folder account | 5.1, 5.7, 4A.5 | `Sources/Core/Accounts/FolderKind.swift` | `Tests/CoreTests/FolderAccountsTests.swift` |
| Shared sessions: `share-sessions`, or who may ask for it | 5.1, 8, 14 (T13, T29) | `Sources/Core/Links/SessionsLink.swift` | `Tests/CoreTests/LinkApplyTests.swift` |
| Folder trust: `trust ensure`, or the copy `run` makes | 5.8, 6.2, 14 (T28) | `Sources/Core/Trust/TrustCarry.swift` | `Tests/CLITests/TrustCLITests.swift` |
| A Codex folder account, its `login`, `logout` or `remove` | Providers (Codex), 13 | `Sources/Core/Accounts/CodexFolder.swift` | `Tests/CLITests/CodexFolderCLITests.swift` |
| The line and exit status of `run --report-limit` | 4A.2 (Run), 6.2 | `Sources/Core/Picker/LimitReport.swift` | `Tests/CLITests/LimitReportCLITests.swift` |
| A child process or the environment it gets | 6.2, rules 7 and 8 | `Sources/Core/Runner/ChildEnvironment.swift` | `Tests/CoreTests/ChildEnvironmentTests.swift` |
| The probe or how a usage reading is read | 6.1, 6.2, 6.3 | `Sources/Core/Readers/ProbeReader.swift` | `Tests/CoreTests/ProbeReaderTests.swift` |
| Refresh timing or the daily cost | 6.4 | `Sources/Core/Readings/Refresher.swift` | `Tests/CLITests/RefreshCLITests.swift` |
| The `status --json` document | 10.1, 13 | `Sources/Core/Status/StatusBuilder.swift` | `Tests/CLITests/StatusContractCLITests.swift` |
| The `pick --json` output or exit codes | 10.2, 16 | `Sources/agent-balancer/Commands/Pick.swift` | `Tests/CLITests/PickCLITests.swift` |
| The MCP server or its two tools | 16 | `Sources/Core/MCP/MCPServer.swift` | `Tests/CLITests/MCPCLITests.swift` |
| The `events` or `history` answers | 10.3, 10.4 | `Sources/Core/History/Queries.swift` | `Tests/CoreTests/HistoryTests.swift` |
| Error codes, messages or account states | 9 | `Sources/Core/Models/Errors.swift` | `Tests/CoreTests/StatusBuilderTests.swift` |
| In-use detection | 8, 4A.6 | `Sources/Core/Readers/SessionsReader.swift` | `Tests/CLITests/StatusCLITests.swift` |
| The config file or its bounds | 7.1 | `Sources/Core/Config/ConfigStore.swift` | `Tests/CoreTests/ConfigBoundsTests.swift` |
| Any write or delete under the data folder, or a permission | 13, rules 5 and 10 | `Sources/Core/Paths/NoFollowWriter.swift` | `Tests/CoreTests/PathsTests.swift` |
| `uninstall` or the install steps | 12 | `Sources/Core/Uninstall/Uninstall.swift` | `Tests/CLITests/UninstallRunCLITests.swift` |
| The menu bar app or the Manage accounts window | 11 | `Sources/AgentBalancerBar/StatusMenu.swift` | `Tests/CLITests/StatusMenuTests.swift` |
| The skill file for a user's Claude | 4A.7 | `skill/agent-balancer/SKILL.md` | `Tests/CLITests/SkillFileTests.swift` |
| The engine table | Module map, Providers | `Sources/Core/Providers/EngineTable.swift` | `Tests/CoreTests/EngineTableTests.swift` |
| The Antigravity reader, its shape or its setting | Providers (Antigravity) | `Sources/Core/Providers/AntigravityShape.swift` | `Tests/CoreTests/AntigravityShapeTests.swift` |
| A script or the check that gates a change | Build settings, 15 | `scripts/check.sh` | `Tests/CLITests/SafetyScriptTests.swift` |

### Binding contracts

- **Binding design rules**: the thirteen rules that hold in every change. `scripts/check-safety.sh`
  scans rules 1, 2, 4, 7, 9 and 10 as text, checks which readers open the settings file (rule 3) and
  scans for emails (rule 13); rules 3, 5, 6, 8, 11 and 12 are behavior that tests cover.
- **Launch recipe and the ambient rule**: 4A.2 and 4A.3. Every recipe carries one `--settings`
  file, and a caller's settings pass the allowlist or the pick exits 1.
- **Fail closed per kind**: 4A.5. `pick` returns a recipe for an account only when its kind's checks
  pass.
- **Child process environments**: 6.2. Two environments exist, and no key or token passes through.
- **Data folder layout and permissions**: 13. Modes, access list checks and the no-follow writer.
- **JSON schemas**: 10 (`status`, `pick`, `events`, `history`). `docs/CONTRACT.md` states the same
  fields for callers.
- **Threat model**: 14. Each threat names the rule or test that holds it.
- **The contract callers use**: 16, with `docs/CONTRACT.md` and `docs/ORCHESTRATORS.md`.

## Module map

This map is read from the code. Core is one library target, so the compiler lets any Core folder
use any other. The folders below do call each other in both directions in places; the lists show
the calls that exist, not a layering the build enforces. `Env`, `Models`, `Paths` and `Scrub` are
shared by most folders, so the lists leave them out unless a folder has no other link. Section 4
holds the file layout and the contracts, and section 13 the permission rules.

Core, in `Sources/Core/`:

- **Env**, `Sources/Core/Env/`: the one reader of the process environment (`Env`, `ToolContext`),
  the shared list of environment names that never reach a child (`ProtectedEnv`), the terminal
  check for a typed consent (`ConsentTerminal`) and the look at the programs that started the tool
  (`ConsentCaller`, 5.1), which asks the kernel and reads no environment. Depends on: `Models` for
  messages and errors. Used by: nearly every other folder.
- **Scrub**, `Sources/Core/Scrub/`: redacts token-like text (`Scrubber`) and makes labels and times
  safe to print (`Display`, `LocalTime`). Depends on: `Env`. Used by: most folders and every
  command's output.
- **Models**, `Sources/Core/Models/`: plain data and the error vocabulary (`Account`, `Kind`,
  `Reading`, `StateCode`, `Issue`, `ToolError`, `Messages`, the `config.json` and `status.json`
  shapes), and `BoundedJSON`, the one door from bytes to a JSON parser (threat T27).
  `MessagesSessions.swift` holds the texts of `Messages` about sharing sessions. Depends on:
  `Paths` and `Scrub` for a few helpers, and on types of `Accounts`, `Config`, `Launch`, `Links`,
  `Readers` and `Readings` that its values name. Used by: every folder.
- **Paths**, `Sources/Core/Paths/`: every file read, write, delete and lock under the data folder.
  `NoFollowWriter` is the only file that writes or deletes (its `LogRotation.swift` extension
  holds the one rename that moves a full log to its older copy) and holds the one call that moves a
  folder (`moveFolder`, section 13), `NoFollowReader` the only reader,
  `Layout` names every folder and lock file, `AccessList` and `FileStamp` read modes and access
  lists, and `RenderOutput` checks the folder the app's render flags write into. Depends on: `Env`
  and `Models`. Used by: every folder that touches a file.
- **Runner**, `Sources/Core/Runner/`: starts `claude` (`ClaudeRunner`, with `ProbeForm` for the
  probe command line) and the agent-balancer tool (`CLIRunner`, for the app) through one child
  process runner (`ChildProcess`) with an argument array, a timeout and an output cap. Also
  `ChildEnvironment` (the two child environments of section 6.2), `ProgramCheck` and
  `ToolInterface` (the version the app and the tool share). Depends on: `Env`, `Paths`, `Scrub`,
  `Models`, and `Picker` for the shell quoting of a path in a printed command. Used by:
  `Accounts`, `Launch`, `Links`, `Readers`, `Readings`, `Tokens`, `Picker`, `Trust`, `ViewModels`.
- **Readers**, `Sources/Core/Readers/`: turn `claude` output and session files into typed values:
  `AuthStatusReader`, `ProbeReader` and `SessionsReader` (the live sessions of the default
  folder and of each folder account, and which account holds each). Depends on: `Runner`,
  `Accounts`, `Config`, `Launch`, `Links`, `Readings`, and `ViewModels` for
  `SnapshotDates`, the one ISO 8601 reader. Used by: `Accounts`,
  `Doctor`, `History`, `Launch`, `Links`, `Models`, `Picker`, `Readings`, `Status`, `Tokens`,
  `Uninstall`, `ViewModels`.
- **Accounts**, `Sources/Core/Accounts/`: the checks that differ per account kind. `AccountKinds`
  serves a handler for a login or folder account (`LoginKind`, `FolderKind`); a token account has
  no handler there and is served by `TokenKind` and the Tokens folder, so a new kind needs both.
  A Codex folder account has its own folder and steps instead (`CodexFolder`, `CodexSignIn`).
  Also the sign-in state (`SignIn.swift`), the `signin-check` report and the sign-in notice
  record. Depends on: `Config`, `History`, `Links`, `Readers`, `Runner`, `Status`, `Tokens`, and
  `ViewModels` for `SnapshotDates`. Used
  by: `Config`, `Doctor`, `History`, `Links`, `Models`, `Picker`, `Readers`, `Readings`,
  `Status`, `Tokens`, `Trust`, `Uninstall`, `ViewModels`.
- **Config**, `Sources/Core/Config/`: load, validate and save `config.json` (`ConfigStore`,
  `ConfigValidator`, `ConfigLimits`). Depends on: `Accounts` and `Launch` for folder and caller
  setting checks. Used by: every command and most folders.
- **Launch**, `Sources/Core/Launch/`: the per-launch settings file that carries a token
  (`LaunchFiles`), the lease of an open pick (`LeaseStore`), the removal of unclaimed files
  (`Upkeep`) and the check of a caller's settings (`CallerSettings`). Depends on: `Tokens`,
  `Readers`, `Readings`, `Runner`, `Config`. Used by: `Picker`, `Tokens`, `Readers`, `Readings`,
  `Status`, `Doctor`, `Uninstall`, `Config`, `Models`.
- **Tokens**, `Sources/Core/Tokens/`: the token file and the life of a token account: store and
  secret (`TokenStore`, `TokenSecret`), capture from `claude setup-token` or a paste
  (`TokenCapture`), `TokenLogin`, and add, replace and remove under the pick lock
  (`TokenAccounts`). Depends on: `Launch`, `Runner`, `Readers`, `Readings`, `Status`, `History`,
  `Accounts`, `Config`, and `Picker` for `PickLock`, the one pick lock guard. Used by: the
  commands, `Accounts`, `Launch`, `Links`, `Picker`, `Readings`, `Status`, `Doctor`, `Uninstall`,
  `History`.
- **Links**, `Sources/Core/Links/`: the hook record (`HookRecord`, the one reader of the default
  folder's settings file), the links of folder accounts into the shared config (`Linker`), the
  link that shares a folder account's sessions (`SessionsLink`, 5.1) and the verdict `verify` saves
  (`Verifier`). Depends on: `Accounts`, `Config`, `History`, `Runner`, `Readers` for the live
  sessions, and `Tokens` for the pick lock.
  Used by: `Accounts`, `Picker`, `Readers`, `Status`, `History`, `Doctor`, `Trust`, `Uninstall`,
  `Models`.
- **Trust**, `Sources/Core/Trust/`: copies the trust a person gave a folder on one Claude Code
  account to another (`TrustCarry`, section 5.8): which folders are refused, which accounts are
  asked, one lock per trust list and folder, and the report that decides. It reaches Claude Code
  through `ClaudeRunner.trustReport` and `ClaudeRunner.recordTrust` only. Depends on: `Runner`,
  `Providers` for the version window and the runner, `Readings` for the version text and the
  command's end, `Accounts` for the folder check, `Links` for the hash, `Config`. Used by: the
  `trust` command and `Picker`, for `run`.
- **Readings**, `Sources/Core/Readings/`: probes accounts in parallel, one lock per account, and
  saves one reading file each (`Refresher`, `ReadingStore`, `ReadingMerge`), with the bounds on
  reset times and the advice to turn off a five-hour window (`ResetBounds`, `FiveHourSuggestion`).
  Depends on: `Runner`, `Readers`, `Accounts`, `Config`, `History`, `Launch`, `Status`, `Tokens`.
  Used by: `Picker`, `Status`, `Tokens`, `Launch`, `Readers`, `History`, `Trust`, `ViewModels`,
  `Models`.
- **History**, `Sources/Core/History/`: append-only readings history and events (`ReadingHistory`,
  `EventLog`), the change of state into events (`Transitions`) and the answers to `events` and
  `history` (`EventsQuery` and `HistoryQuery`, in `Queries.swift`). The files are written during a
  status rebuild. Depends on: `Accounts`, `Config`, `Links`, `Picker`, `Readers`, `Readings`,
  `Tokens`, and `ViewModels` for `SnapshotDates`. Used by: `Status`, `Picker`, `Readings`, `Accounts`, `Links`, `Tokens`, `Doctor`,
  `Uninstall`, `ViewModels`.
- **Status**, `Sources/Core/Status/`: merges readings, sign-in checks and sessions into
  `state/status.json` and the history (`StatusBuilder`, whose `rebuild` ends every writing
  command), holds the text `status --json` prints (`Sources/Core/Status/StatusJSON.swift`, which
  the MCP server's `status` tool shares), and lets the terminate signal end a command only
  between safe writes (`TerminateGate`). Depends on: `History`, `Readings`, `Readers`, `Accounts`, `Links`, `Launch`,
  `Tokens`, `Picker`, `Config`. Used by: `Picker`, `Readings`, `Tokens`, `Accounts`, `Uninstall`,
  and most writing commands, through `Shared.rebuildStatus`.
- **Picker**, `Sources/Core/Picker/`: `Picker.decide` is the pure decision; `PickService` does the
  work around it (checks, refresh, the pick lock, the launch file, the lease); `RunService`
  prepares `run`; `PickResult` holds the result and the recipe. Depends on: `Readings`, `Launch`,
  `Links`, `Accounts`, `Status`, `History`, `Readers`, `Runner`, `Tokens`, `Config`, and `Trust` for
  `run` alone. Used by: the
  `pick` and `run` commands, `Status`, `History`, `Tokens`, `ViewModels`, `Runner`.
- **Providers**, `Sources/Core/Providers/`: the engine table (`EngineTable`, constants only: the
  programs, their argument lists, home variables, kinds and read policies) and the provider types
  (`Provider`, `ReadOutcome`, `ChildCommand`, `LaunchRecipe`), the Claude Code adapter
  (`ClaudeProvider`), the Codex and Antigravity providers with the one shape each reads
  (`CodexContract`, `AntigravityShape`) and the one place that builds the runner
  (`ProviderSeam`). Depends on: `Models`, `Runner`, `Launch`, `Readers`, `Accounts`, `Picker`.
  Used by: `Readings`, `Picker`, `Trust`,
  `Status` and the commands. See "Providers" below.
- **MCP**, `Sources/Core/MCP/`: the MCP server of `agent-balancer mcp` (`MCPServer`:
  newline-delimited JSON-RPC 2.0 on standard input and output, read by `MCPLineReader`, which
  keeps at most one line of 1 MiB), its two tools (`MCPTool` and `MCPTools`: `status`, the
  document of `status --json --cached` without any email, plan name or session name, and
  `pick`, `PickService.answer` as `--caller launcher`) and the
  setup lines `mcp --print-config` prints (`MCPSetup`). Its rule: exactly these two tools; it
  writes only through the pick and the status rebuild, so nothing outside the data folder; a pick
  runs the same sign-in checks and usage probes the `pick` command runs, and the server starts no
  other program; it opens no socket, never runs a recipe, and its standard output carries only its
  replies. Depends on: `Status`, `Picker`, `Config`, and `Runner` for `CLIRunner`'s fixed paths.
  Used by: the `mcp` command.
- **Doctor**, `Sources/Core/Doctor/`: the `doctor` checks that need no `claude`. Depends on:
  `Launch`, `Uninstall`, `Tokens`, `Links`, `Readers`, `History`, `Accounts`, `Config`. Used by:
  the `doctor` command.
- **Uninstall**, `Sources/Core/Uninstall/`: the plan for `uninstall` and the removal of what the
  tool made. Depends on: `Tokens`, `Links`, `Launch`, `Status`, `History`, `Readers`, `Accounts`,
  `Config`. Used by: the `uninstall` command and `Doctor`.
- **ViewModels**, `Sources/Core/ViewModels/`: what the app shows, as values with no UI code:
  `StatusReader`, `MenuBuilder`, `MenuController`, `ManageViewModel`, `RefreshChanges`,
  `SetupChecklist` and `SignInNotices`, and `OneLineStatus`, the line `status --line` prints from
  the saved status. Depends on: `Runner` (`CLIRunner`), `Picker`, `Readings`, `Readers`, `History`,
  `Accounts`, `Config`. Used by: the app, the `status` command for `status --line`, and `Readers`,
  `History` and `Accounts` for `SnapshotDates` (`StatusSnapshot.swift`). The app writes no file;
  its actions run the command line tool.
- `Sources/Core/Version.swift`: the release number the tool and the app report. Used by: `Runner`.

The command line tool, `Sources/agent-balancer/`: `main.swift` lists the commands, and
`Commands/` holds one file per command (`Add`, `Config`, `Doctor`, `Events`, `History`, `Init`,
`Link`, `Login`, `Logout`, `MCP`, `Pick`, `Refresh`, `Remove`, `Run`, `ShareSessions`,
`SignInCheck`, `SignInNoted`, `Status`, `Trust`, `Uninstall`, `Unlink`, `Verify`) and
`Shared.swift` for what several share, such as the status rebuild that ends a writing command and
the checks of who gives a consent (5.1). It parses arguments, calls Core and prints. Depends on:
Core and swift-argument-parser. Used by: people, scripts and, through `CLIRunner`, the app. Command
and flag names are a contract (docs/CONTRACT.md).

The menu bar app, `Sources/AgentBalancerBar/`: SwiftUI views over `ViewModels`. `AppModel.swift`
holds the app model and delegate, `StatusMenu.swift` the menu bar item and panel, `PanelView.swift`
and `RowView.swift` the panel, `Manage/` the Manage accounts window, `UsagePage.swift` the one web
address in `Sources/`, and the render and README capture files (`RenderMode.swift`,
`RenderScenes.swift`, `ReadmeScenes.swift`, `ReadmeCapture.swift`) draw views for the docs. Depends
on: `ViewModels` for nearly everything it draws, and `Runner`, `Env`, `Models`, `Paths` and
`Scrub`. Used by: nothing.
It starts no child process of its own; it reaches the tool through `CLIRunner`.

Where a rule lives: the child process type appears only in `Runner`; a token file is opened only in
`Tokens`, and only `LaunchFiles.swift` takes the token's value from there; a write or delete goes
only through `NoFollowWriter`; a file is read only through `Paths`; the environment is read only in
`Env`. `scripts/check-safety.sh` scans for these as text, comments and strings included.

Claude-only facts that stay in generic code, each in one named place: `Scrubber.secretPrefixes`
spells the prefix of a Claude Code token for the scrubber's token pass, which `HookRecord` reads
from there; `Config.defaultSharedSource` spells Claude Code's default config folder, `~/.claude`;
`ToolContext.defaultClaudeFolder` spells it as a folder; `TokenCapture` spells the shape of a
setup-token, `sk-ant-oat`, two digits and a dash; `FolderPaths.innerFolderName` spells the `.claude`
folder inside a folder account; `FolderPaths.mayHoldChats` spells `projects/`, the folder where
Claude Code keeps each project's chats; and `RenderOutput.toolFolders` lists `.claude` among the home
folders a render may not write into. The variable names are in `ProtectedEnv` and the window names
in `WindowName`, and the generic session code takes the config folder variable from
`ProtectedEnv.configDirVariable`.

The two meanings of "protected": `ProtectedEnv` is the group of environment names the tool never
passes to a child. The protected folders of `RenderOutput` and `NoFollowWriter` are the home
folders a render may not write into.

## Providers

An engine is one coding agent the tool can read and launch. Claude Code and Codex are wired in; Codex is read, picked and started by `run`. Antigravity, not verified with a real account yet, waits for a tested agy version; once one is recorded, it is read on a person's click while it is turned on.
The engine table (`EngineTable`) holds every fixed fact about an engine as a constant: its program,
the argument lists the tool starts it with, its home variable, its account kinds, its read policy,
its tested version window and the vendor page its reader relies on. No argument and no folder
comes from config, a vendor file or vendor output.

`ClaudeProvider` is a thin adapter. It wraps `ProbeForm` and `ProbeReader`, which are unchanged, so
a probe's arguments, its reading and its refusals are the same bytes as before the layer existed.
It also names the account's own folder and builds the launch recipe: exactly one `--settings
<launch file>` argument, the account's folder as the only home variable, and the names a launcher
removes. The picker rules (`Picker.decide`), reserves, leases, launch files, tokens, the no-follow
writer and the sessions reader are not part of the adapter and are unchanged.

`ProviderSeam.make` is the one function that builds the runner and the account-kind seam. The
refresher and the pick get their runner and provider from it, the status rebuild gets its provider
from it, and every command gets its runner from it, so a second engine changes one function.
`ProgramCheck` takes a `Program` and finds it only in the folders the table lists for it;
`ChildEnvironment` takes the engine's spec, so a child gets the allowlist plus at most its own
engine's home variable, and never that variable's default folder.

`EngineRegistry` holds the table's entries and the providers of the engines other than `claude`; the
tool uses `EngineRegistry.standard`, and a test hands it a test-only engine. `EnginePick` is the
pick across engines. Each engine is judged by `Picker.decide` over its own accounts, with the
account's reading as the reading store holds it: a reading that is missing, stale, unreadable, past
a reset, without a weekly window, from a program version outside the engine's tested window or
without a recorded window, whose sign-in the provider does not call `ok`, or whose vendor says
ordinary use is closed (`allowed` false, counted as limited) gives no recipe. The best account of
each engine is then ordered: 5-hour use known first, then the soonest weekly expiry to the minute
(a weekly window with no reset time last), then the person's order for the task. A percent never
ranks one engine against another, so a change of one engine's percentages while it stays eligible
never changes which engine wins. A pick of another engine never reads or spends the main account's
reserve and starts no program; a winner of another engine gets a lease and no launch file, and its
recipe passes `EnginePick.checkRecipe`: no `--settings`, no credential, at most its own home
variable. Because no pick reads such an account, the pick accepts a stored reading as old as the
background read interval of the engine's `EngineTable` entry (`readPolicy`, 60 minutes for Codex)
plus `picker.maxReadingAgeMinutes` (`EngineSpec.pickAgeMinutes`, 75 minutes by default), so the
reading does not turn stale while the next read runs. An older reading leaves the account out with
the reason "reading is <n> minutes old; run agent-balancer refresh". An engine read only on a click
keeps `picker.maxReadingAgeMinutes`. This is the one limit for a reading of another engine: the
menu rows and the Expiring soon lines read it from `settings.maxReadingAgeMinutes` of the status.
A window whose reset time has passed is still left out, with the reason "a window reset since
the reading; run agent-balancer refresh".

Only `Runner` starts a child process. `scripts/check-safety.sh` fails when the child process type
appears in a provider file, and `ProviderScanTests` plants one to show it.

### Codex

`CodexProvider` reads the login account of Codex in the vendor's default folder. That folder is the
vendor's: the tool never writes it, opens no sign-in file in it, reads no session, rollout or log
file there and never asks the program to refresh a sign-in. `add <label> --engine codex` makes the
one login account, kind `login`, role `pool`; a second login account is refused, since the default
folder holds one sign-in, while a folder account (below) has a folder of its own. The program is
found only in `~/.local/bin` (the install script), `/opt/homebrew/bin` and
`/usr/local/bin` (the Homebrew cask), after the tests of a binary `claude` gets; a copy from npm or
a loose download lies elsewhere and is refused with an install hint.

`refresh` reads each Codex account with `CodexReader`, one at a time, under the account's probe
lock. It asks `codex --version`, then runs one `codex app-server` exchange (`ChildExchange`, a
Runner file). This exchange sends four constant requests in order and waits for the answer to each
one with an `id` before it sends the next: `initialize` with both capability booleans false, the
`initialized` notification, `account/read` with `refreshToken: false` and `account/rateLimits/read`
with `excludeResetCreditDetails: true`. It never sends `supportsLunaReserve`. It stops at the last
answer, closes the program's input, waits 5 seconds, then terminates it, so no program outlives the
command. A child that outlives even the kill signal, stuck in input or output the kernel cannot break
off, is left running 2 seconds after it and read as a timeout, here and in `ChildProcess`, so it
cannot hang a command or the MCP server. It keeps only the answers to those ids: 1 MiB of output in
all and 256 KiB for one line are the most it reads, and the whole exchange ends at
`probe.timeoutSeconds`.

`CodexContract` is the only door from the program's bytes to a reading. Unknown keys are ignored.
The fields it reads must be present with the right type and range or the read is `unavailable`:
`rateLimits` (an object), `usedPercent` of a window (a number from 0 to 100), `windowDurationMins`
(a whole number of 1 or more, or null), `resetsAt` (Unix seconds, within one window length of the
read, or null), `ordinaryUsageAllowed` (a boolean or null) and `account` (null or an object) with
`requiresOpenaiAuth` (a boolean). Windows match by length: 300 minutes is `five_hour`, 10080 is
`seven_day`, never by place, and a window of another length is dropped. The weekly window is
required. A false `ordinaryUsageAllowed` is kept as `allowed` false, counts as limited, and a later
null does not clear it. The account id, user id, email, plan name and the program's folder in the
answers are dropped before anything is stored. Any failure (not installed, signed out, a timeout, a
reply out of contract, a lock that stays held) is `unavailable`: the stored reading is removed, so
the account has none and cannot be picked, and `refresh` prints which field of the contract failed.
A read that finds the account signed out leaves a second kind of file in the reading's place:
`{"unavailable":"signed_out","at":"<time>"}`, written by the Codex reader at the end of that read.
It is no reading: `load` does not read it. The status rebuild reads it, for the `signed_out` row
and its sign-in command, only while a reading of the engine would still count by its age (6.3); an
older note, or one with no `at`, reads as no reading. Nothing looks into Codex's own files for
this. The next read of the account replaces it with a reading or removes it, and so does a
change that deletes the account's stored reading. Version 1.5.0 reads such a file as no reading,
so its row says `no_reading`, and its first read of the account saves over the file and logs
`replaced the stored reading of <label>, which was not a reading this tool writes`.
A reading keeps the program version from `codex --version`; one outside the tested window (`0.177.0`
to `0.177.999`, the minor line of the release whose schema the fixtures record), or one that prints
no version this tool can read, is kept and never picked, and its status row is `version_untested`.
`doctor` reads the stored reading of such an account, prints its version and the tested one, and
tells you to update agent-balancer, or Codex and then run `agent-balancer refresh` when the version
is below the tested ones, or to run `codex --version`; it does not change its exit code. For a Codex
folder account whose folder a pick would refuse, it prints that reason and exits 1. `doctor` also
looks up the `codex` program, without starting it, and prints its path, or the install hint and exit
code 1 when it is not found. A program that ends with an error before it answers is `unavailable`
with its exit status and the step to run `codex` in your own terminal; none of its output is
repeated. A Codex account whose end date has passed shows `account_ended`.

The Codex recipe of the login account is the program `codex` with no argument, an empty environment
and `unsetNames` of the Codex row of `ChildEnvironment` (6.2): `CLAUDE_CONFIG_DIR`, `CODEX_HOME`,
`OPENAI_API_KEY` and `CODEX_API_KEY`; `EnginePick.checkRecipe` refuses a `--settings`, a
credential or a home variable that is not the engine's own. A pick offers no Codex account while
`codex` is missing from or refused in its fixed folders (`PickService.programRefusal`, which only
looks the program up).
`run` on a Codex account (`prepareCodexRun`) takes a lease and logs the run, writes no launch file,
and refuses any argument after the double dash; `CodexRunner.launchAttached` starts the program in
the person's terminal with `ChildEnvironment.person`, which drops Claude Code's protected group,
both home variables and the Codex keys, so no home variable or Codex key is inherited, while other
vendors' keys pass. `run --print-command` refuses while the shell holds `CODEX_HOME`,
`OPENAI_API_KEY` or `CODEX_API_KEY`. A chat shell gets the line to type, as for Claude Code. When
the session ends `afterCodexRun` reads usage again with `CodexReader` (forced) and `CodexLimit`
records one `limited` event when the vendor says ordinary use is closed or a window has reached
`picker.limitedAtPercent`, and one `limit_cleared` when it is open again. A background read waits
for `picker.maxReadingAgeMinutes`, and a reading with a window whose reset time has passed is read
again at once, the same rules Claude's reading follows. So is a reading whose program version is
outside the tested window and differs from what `codex --version` prints now, so an update of Codex
shows at the next plain refresh. A pick of a Codex account does not read: it
judges the stored reading by the age in section 4A.5.
When a scoped pick lists `claude` and another engine and only Claude is refused (hooks off, a stored
login name, a refused binary), `pickOtherEngines` judges the other engines with each Claude account
a skipped candidate; a Claude-only scope still throws.

A Codex folder account (`add <label> --engine codex --kind folder`, kind `folder`) has a home of its
own. `CodexFolder` (in `Accounts/`) names it `engines/codex/<label>/` under the data folder, and
`CODEX_HOME` names that folder for every child of the account (its read, its launch, `login` and
`logout`), never Codex's default folder and never left unset. Before each start,
`CodexFolder.usableHome` opens the folder through the folder checks from the data folder down (a
link at any level, another user's folder or one wider than 0700 is refused) and checks by `lstat`
alone that the tool's `config.toml` there is a regular file of the user's, and
`CodexRunner.requireOwnHome` refuses a folder whose `CODEX_HOME` would resolve to Codex's default
folder, such as one that `~/.codex` links to. Either refusal starts nothing. `add` makes the folder
at 0700 and writes `config.toml` at 0600 through the no-follow writer, holding only
`cli_auth_credentials_store = "file"`, so Codex keeps the account's sign-in in that folder. It
refuses a folder that is already there and holds anything, which may be an earlier account's
sign-in, and a refused registry save takes back what it made, under the same pick lock. Every other
file in the folder is Codex's own: the tool never opens, reads, copies or deletes one, its sign-in
included. The one exception is a temporary file that a stopped write of `config.toml` left, of the
writer's name shape: upkeep opens it, reads it and deletes it once it is stale, unlocked and holds
only the start of that text (4A.6).
`CodexSignIn.login` starts `codex login` with the terminal attached, and
`CodexSignIn.logout` runs `codex logout` with its output dropped, each with the table's arguments and
`ChildEnvironment.person` (the Codex row of 6.2, with `CODEX_HOME` set to the folder). Each then
deletes the account's stored reading under its probe lock, so a reading of the sign-in before never
stands, and neither starts in a chat shell. `remove` first runs `TokenAccounts.requireRemovable`,
every check `removeFiles` runs before it writes or deletes anything, under the pick lock and with
no step of the remove after them, so a remove those checks refuse never signs the account out. Then
`CodexSignIn.signOutForRemove` runs `codex logout`, while the registry still holds the account, and
deletes the stored reading whatever Codex answered, as `logout` does. When Codex does not sign it
out, `remove` keeps the registry entry and the whole folder and exits 1 with the way to run it
again; a stop after the sign-out says that Codex signed it out. Once Codex has signed it out,
`CodexFolder.removeOwnFiles` deletes `config.toml` through `NoFollowWriter.removeOwnFile`, on one
folder handle: only a regular file of the user's whose `lstat` size is that of `configText`, opened
with `O_NOFOLLOW`, read through the reader with a limit one byte over it and holding exactly
`configText`, and whose name still shows that file, with the same size and change time. Darwin has
no delete by descriptor, so the file then moves (`renameatx_np` with `RENAME_EXCL`) to a new random
name in the same folder, `.config.toml.removing-<16 hex>`, which a program that saves `config.toml`
by name never reaches, and the `unlinkat` takes that name only while it is still the opened file
(device, inode, mode, owner and size) and that file still holds exactly `configText`. Anything else
moves back under `config.toml` and stays, and `remove` says whether it was not the tool's file or
could not be deleted. When the move back finds another file at `config.toml`, the moved file stays
under the random name and `remove` names both; when the move back fails for another reason, such as
a locked file or a volume that refuses writes, it stays under the random name and `remove` names
that path, with no word of another file. What stays open: a rename over the random name itself
between that check and the `unlinkat`, a write through a handle opened before the move, and a
crash between the move and the move back, which leaves what is under the random name there, the
tool's file or one renamed over it, with no `config.toml`, so `pick` leaves the account out. The
`unlinkat` takes no `AT_NODELETEBUSY`: that flag also refuses while a child the same process is
starting still holds a copy of a handle to the file. Then
the folder and each folder above it up to `engines/` go while empty,
under the pick lock before the registry save; `add`'s rollback leaves the folders that were there
before it. Codex's own files or a `config.toml` that is not the tool's keep the folder, and `remove`
prints its path, and that file's. When the folder is refused or lacks `config.toml`, Codex is not
started, the whole folder stays as it was and `remove` says so, with its path. `doctor` then names
each entry of `engines/codex/` whose name can be a label and that no Codex folder account in the
registry uses, by its path: a
folder with the steps the person can take (`codex logout` with `CODEX_HOME` set to it while its
`config.toml` still holds that one line, or deleting it), anything else as one the tool never opens
(`DoctorChecks.foldersWithoutAccount`). It lists only the names in `engines/codex/` and judges each
by `lstat`, never listing, opening or checking anything inside one; only upkeep reaches into one,
for the tool's own stale temporary files (4A.6). The same check lists each entry of `accounts/`
whose name can be a label and that no account of the registry has, as a warning that does not
change the exit code: `remove` leaves such a folder on purpose, and a label changed by hand in
`config.json` leaves one too, so the line says to change the label back. `pick` leaves out a folder account
whose folder a recipe would refuse (`CodexFolder.unusableReason`, judged in
`EnginePick.skipReason`), as it leaves out a Claude Code folder that fails its checks. The recipe
of such an account sets `CODEX_HOME` in `env`, so `unsetNames` leaves it out, and its typed
`launchPrefix` and `run --print-command` start with `CODEX_HOME='<folder>' `
(`EnginePick.homeAssignment`, which holds the folder to the pattern of 5.2). `link`, `unlink`,
`verify` and `config set <label> email` treat it as no Claude Code folder: the first three refuse
it, and no Claude Code sign-in check runs for it.

### Antigravity

Antigravity is not verified with a real account yet: no reply of `agy usage --json` from a real
account is recorded, so its reader is built on Google's documentation of the command
(antigravity.google/docs/cli/commands/usage) and a fake `agy`. It is off unless the person turns it
on with `config set antigravity.enabled true`, a consent command (`AntigravitySettings`, stored only
while on, so a registry that never turned it on keeps its bytes). While it is off, `Config.active`
leaves its accounts and its place in every task out of `status`, `pick`, `doctor`, the menu and the
MCP tools, `add` and `refresh --engine antigravity` refuse with `Messages.antigravityOff`, and
`AntigravityReader` cannot be made, so nothing starts `agy`. A pick for a task that lists only
Antigravity says that the engine is off and names the command that turns it on. `config show` and
`history` read the registry as stored, so they still list its account.

`add <label> --engine antigravity --free-personal` makes the one Antigravity account, kind `login`,
in the vendor's default profile: no variable that moves the profile is documented, so the engine
table gives Antigravity no home variable and an `agy` child gets no profile variable. `add` refuses
it without `--free-personal`, the person's confirmation that it is their own free personal Google
account, which it stores as `freePersonal` and the validator requires, and refuses it in a chat
shell. The program is found only in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin` (the
install script and the Homebrew cask), with the tests of a binary `claude` gets.

No `agy` version is tested yet, so the reader takes the engine table's window, which is nil, and
refuses every read before any child starts, not even `agy --version`, with
`Unavailable.noTestedVersion`: `refresh --engine antigravity` prints `Messages.antigravityWaits` for
the account and exits 1, and the menu's button, which runs it, shows that line. Only the reader's
internal test init, or the debug-build variable `AGENT_BALANCER_TEST_AGY_WINDOW` that a release
build never reads, gives a test a window. Once the table records one, the read runs only on a
person's click: `refresh --engine antigravity`, which the menu's refresh button beside Antigravity
runs (`MenuController.refreshEngine`) and a person may type in their own terminal; in a chat shell
it refuses as a consent command does. `doctor` names that command, or the wait. A plain
`refresh`, the app's timer, the background refresh and `pick` never reach it; the table marks the
engine `personOnly`, `scripts/check-safety.sh` holds the reader (`AntigravityReader`), its runner
(`AgyRunner`) and the usage argument list to the files that may name them, and a spawn-counting test
runs every other command with the fake. One read, under the account's probe lock, runs `agy
--version`, asks only a version inside the window for its usage (one outside it, or none, leaves
no reading), then runs `agy usage --json`, both with the table's arguments and the probe
environment, and
both inside one `ChildDeadline` of 30 seconds (`AntigravityReader.killSeconds`), so the read ends
within it whatever each child asks for; the existing child registry ends them on the terminate
signal. `AntigravityShape` is the only door from the reply to a reading and the one place its shape
lives: a list of at most 16 rows, nested no deeper than a list of objects (checked before the JSON
reader runs), each row exactly `model_group` (a name of 1 to 48 letters, digits, spaces and
`. _ ( ) + / -` with no run of more than 16 letters, digits and underscores, the shape of an
account id), `limit` (`weekly` or `five_hour`), `remaining_percent` (a number from 0 to 100)
and `reset_time` (an ISO 8601 instant within its window's length of the read), every group with
both limits once, at most 8 groups. The names come from the documented columns and the `reset_time`
field of the vendor's status line page; the fixture
`Tests/Fixtures/antigravity/usage_reply_doc_derived.json` says it is derived from the docs and not
recorded. An unknown or missing key, a wrong type, a value out of range or anything else out of
shape is `unavailable`; Google documents no exit status, so any failed run is signed out. Any failure deletes the stored reading. A reading keeps each group's windows in
`Reading.groups` and its `windows` empty; the version comes from `agy --version`.

`AntigravityProvider.judged` puts the windows of one group in `windows` for the status and the
pick: the group the account names (`config set <label> model-group <name>`), matched as written or
in any letter case when one group matches so, or else the most used group, the one with the highest
use in any window, then the higher weekly use, then the name that sorts first. A named group the
reading lacks gives no window, and its status row is `unavailable` with `model_group_missing`.
The engine is picked only for a task that lists it: `pick --engine antigravity` exits 1. No
version is tested yet, so the table holds no tested window for it, the
source registry test lists it as doc-derived (a doc-derived fixture and no window, so the reader
refuses), its status row is `unavailable` with `no_tested_version` and `agent-balancer doctor`
ahead of every other code, and no pick gives a recipe for it; a reply recorded from a real account replaces `AntigravityShape` and the
fixture and gives the window. Its recipe is the program `agy` alone; `run` does not start it.

## Build settings

The toolchain settings every slice builds with:

- `swift-tools-version` 6.2 in `Package.swift`. Version 6.1 rejects the manifest.
- Warnings are errors for this package's own targets only, set per target with
  `swiftSettings: [.treatAllWarnings(as: .error)]`. Dependencies never get the setting. The
  package uses no `unsafeFlags`.
- Tests use Swift Testing (`import Testing`), never XCTest. A Mac with only the Command Line Tools
  ships `Testing.framework` and no `XCTest.framework`. `scripts/check-safety.sh` fails on
  `import XCTest`.
- arm64 only. Release builds come from the CI runner.
- The one dependency is swift-argument-parser, pinned to an exact version.
- CI runs on `macos-26` and prints `swift --version` first, so the runner's Swift is on record.

On a Mac that has only the Command Line Tools, `swift build --build-tests` fails now and then with
`plugin for module 'TestingMacros' not found`. The compiler does not search the folder that holds
the plugin. `scripts/check.sh` therefore passes
`-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`
to every command that builds the tests. It does this only when `xcode-select -p` prints
`/Library/Developer/CommandLineTools`, so CI and an Xcode-selected Mac never get the flag. It then
runs the tests with `swift test --skip-build`, so they are not rebuilt without the flag.

## Binding design rules

These rules hold in every slice. Breaking one is a critical defect.

1. The only credential the code touches is a token account's setup-token. It lives only in
   `tokens/<label>.json` and that label's launch files (mode 0600, with no access list entry
   that lets another user or group in, section 13). Only the `Tokens` and `Launch` modules read
   it. Other modules reach `tokens/` and `launch/` through calls those two offer. The
   token is never printed, logged, passed as an argument or put in an environment the tool builds.
2. No Keychain or Security framework API. No read of `.credentials.json` or `.claude.json`.
3. The settings file of the default folder is read only by `init`, `doctor`, `pick`, `verify` and
   `link --accept-source-change`, through the hook record, and only for hook entries, the
   `disableAllHooks` flag, whether `apiKeyHelper` is present, and the names (never values) of `env`
   keys. `run` and `link <label>` never open it: they use the verdict those readers save (4A.5).
4. No network code: no `URLSession`, no Network framework, no socket API. No child process other
   than `claude` and the tool itself. The only `http` literal in `Sources/` is the usage-page URL
   constant.
5. Tool data lives outside `~/.claude`. The tool writes only under `~/.agent-balancer/` and to
   links the user approved. It never writes inside `~/.claude` and never sets `CLAUDE_CONFIG_DIR`
   to the default path.
6. Every CLI output, log line and written file passes the leak test: a token appears only in its
   token file and that label's launch files; an email only in `config.json`, status output and the
   app; a session name only in status output; no organization id anywhere; nothing personal in
   events, history, logs or `picks.log`.
7. No shell execution. Every child process runs through `Process` with an argument array, and
   `Process` appears only in the `Runner` module.
8. Child processes get one of the two environments of section 6.2. A child never gets an ambient
   account home variable (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`) or its own engine's credentials;
   other vendors' keys pass in a person launch and stay out of a recipe's `unsetEnv`, and a typed
   line is refused only for the engine's own home variable and keys. One table in
   `ChildEnvironment` gives all three lists. A token reaches `claude` only as the path of a
   `--settings` file.
9. No executable path is read from config or any file in the data folder.
10. Every write and delete goes through the no-follow `Paths` writer. The tool never follows a
    symlink it did not make and deletes only files it made. The one folder it moves that it did not
    make is an account's own `sessions/`, aside and back (5.1).
11. Every recipe carries exactly one `--settings <launch file>`. A caller's settings pass the
    allowlist of 4A.2 or the pick exits 1 and writes nothing.
12. `pick` fails closed per kind (4A.5) and applies the ambient rule (4A.3).
13. No personal email address appears in the repository. Tests, fixtures, docs and mocks use
    `example.com`.

`scripts/check-safety.sh` scans `Sources/` for rules 1, 2, 4, 7, 9 and 10 as text, checks that only
the readers rule 3 names open the settings file, and scans every folder and file at the top of the
repository that a commit can carry, dotfiles included, for emails, organization ids and attribution
lines. It also fails when any file but `LaunchFiles.swift` reads a token's value through
`TokenStore.read`, or any but that file and `TokenSecret.swift` names `reveal()`. Rules 3, 5, 6, 8,
11 and 12 are behavior, and tests cover them.

Two more text scans guard what a vendor keeps. The credential-file scan fails on the name of any
vendor sign-in file in `Sources/`: the names of `Sources/Core/Paths/CredentialDenylist.swift`, which
is the one file it exempts and which joins each name from halves. The documented-source scan fails
on `rollout-`, `unified.jsonl`, `transcript`, `cloudcode-pa`, `cli-chat-proxy`, `wham/` and
`oauth_creds` in `Sources/`; the bare `sessions/` fragment is not scanned, since the session reader
uses it. The agy-read scan holds `AntigravityReader` to its own file and the refresh command,
`AgyRunner` to its own file, the reader and the pick's program lookup, the usage argument list
to the engine table, the Antigravity provider and that runner, and the program case `.agy` (and
`Program(rawValue:)`) to the engine table, that runner and the reader, so no timer, scheduler or
pick path can name the read or start `agy` through another runner or a table lookup. Each scan has a planted-violation test built at run time. Behavior has its own
checks: a canary test plants a sign-in file in the home of each engine, runs add, refresh, pick, run and
remove with all of them in place, and fails on any canary byte in an output or a file the tool
wrote, on any change outside `~/.agent-balancer/` and on a followed link. `add` makes Claude Code
accounts only, so the five steps run on a Claude Code account; the test fails when `add` gains an
engine option without a five-step scenario for that engine. The leak matrix runs every command of
the CLI's own list against four fake vendor replies: one that matches the registry, one where only
the plan differs, one where the email, plan and probe differ, and one that adds noise to every call
but a probe. Each reply carries a token, an email, an organization id, an account id, a plan name
and a prompt, and every input channel of the leak test is planted. Both trust answers of the fake
`claude` (5.8) hold all of these as well, on standard output and on standard error. It fails when a
command has no matrix entry, and when a vendor plan name reaches any output or file other than `config.json`, the
status document and the output of `status`. A registry test needs each engine source in the table
to have a documentation URL, a recorded fixture and a version window, and keeps an engine pending
only while no provider of its name exists. An engine read in a shape derived from its vendor's
documentation, Antigravity until a real reply is recorded, has a fixture marked as doc-derived and
no window, so nothing it reads is picked. The runner resolves a program only in its fixed folders;
a program with none resolves nothing, and a test with a fake planted in the temporary home and a
decoy outside it holds that.

## 4. Architecture and module map

One Swift package with three products and no network code of its own:

```
agent-balancer/
  Package.swift
  Sources/
    Core/                    library, no UI
      Models/      Account, Window, Reading, AccountStatus, StatusFile, Config, BoundedJSON
      Config/      load, validate, migrate (schemaVersion), defaults
      Paths/       data folder, account folders, 0700 and 0600 enforcement with the access list check (`AccessList`, libc's access list calls only), no-follow writer (NoFollowWriter.swift, the only file the safety scan lets write or delete, and its extension LogRotation.swift, whose one rename line, which moves a full log to its older copy, the scan lets through on that line only), the vendor sign-in file names (CredentialDenylist.swift, the only file the credential-file scan exempts), the plans of the steps after a `login` sign-in and their checks before it (WritePlan.swift, 4A.4), `FileStamp` (a stat of a path: device, inode, size, modification and change time, never an open)
      Runner/      Process with an argument array (never a shell), timeout, output size cap,
                   scrubber on every captured byte. `ClaudeRunner.runSetupToken` runs
                   `claude setup-token` with the person's environment and hands the raw output
                   once to a callback of the `Tokens` module before it scrubs the remainder.
                   `ClaudeRunner.launchAttached` starts `claude` for `run` with the terminal's own
                   input and output and the person's environment minus the protected group (6.2).
                   `TerminalForeground` gives that start the terminal: when standard input is a
                   terminal and the tool's group is its foreground job, the session's own process
                   group becomes the foreground group right after the start (`tcsetpgrp`, with
                   the terminal-output stop signal ignored around each call) and is continued in
                   case it stopped first. The tool takes the terminal back when the session ends,
                   and before its own interrupt, terminate or hangup signal ends it as before.
                   A failed call leaves the start as it was.
                   With no terminal to hand over, `SessionKeys` sends each Ctrl-C and Ctrl-\
                   that reaches the tool on to the session's group and goes on waiting.
                   `SessionStops` watches the session for a stop (`waitid` with `WSTOPPED` and
                   `WNOHANG`, never `WEXITED`, so the wait still collects the status). On a stop
                   it takes the terminal back and stops the tool's group, so a shell that controls
                   jobs gives its prompt back; when the tool is continued in the foreground the
                   session gets the terminal again and is continued. When the tool's group is
                   its parent's, no shell controls jobs, and the session is continued at once.
                   `CLIRunner` starts the agent-balancer tool for the menu app: found only at
                   `/opt/homebrew/bin` and `/usr/local/bin`, the test of a binary of 6.2
                   (`ProgramCheck`, which `ClaudeRunner` runs too), its access list test
                   included, without its folder tests, the probe environment, never `claude`.
                   `ChildProcess` is the one capture-and-timeout loop both runners share, with
                   `RunOutput`, the result it returns. `ChildExchange` is the one-shot exchange
                   with a child over its standard input and output, which `CodexRunner` and
                   `ClaudeRunner.recordTrust` use. It matches an answer to its request by a
                   numeric `id` (Codex) or by the `request_id` that a `control_response` repeats
                   (Claude Code). `CodexRunner` also starts `codex login` and `codex logout` for
                   a Codex folder account, with `CODEX_HOME` set to its folder
      Readers/     auth status reader, probe reader (stream-json parser), sessions reader
                   (`SessionsReader`: the `sessions/` and `jobs/` records of the default folder
                   and of each folder account, section 8)
      Readings/    reading cache (state/readings/<label>.json), the merge rule of 6.3, and the
                   refresher that runs probes under a lock per account
      Env/         the one shared group of protected environment names (6.2), and the two checks of
                   who gives a consent: `ConsentTerminal` and `ConsentCaller` (5.1)
      Links/       `HookRecord` (`links.json` and the hook fingerprint), `Linker` (the links to the
                   shared settings), `SessionsLink` (the link to the default folder's `sessions/`)
                   and `Verifier` (5.1, 5.7)
      Picker/      pure function: (config, readings, now, model) -> PickDecision; `PickResult.swift` holds
                   the result `PickService.pick` returns; `RunService.swift` adds
                   `PickService.prepareRun`: the checks of `run`, the copy of the folder's trust,
                   the lease and the launch file
      Trust/       `TrustCarry`: `trust ensure`, which copies a folder's trust from one account
                   to another through Claude Code's own report and exchange (5.8)
      Accounts/    AccountKind (login, token, folder): each kind's checks, probe context and
                   recipe parts. Other modules branch on kind too, by `Kind` and its families.
                   `CodexFolder` is a Codex folder account's folder and its one config file, and
                   `CodexSignIn` its `login` and `logout` through `codex`
      Launch/      launch files: caller settings allowlist, merge, lease, upkeep (`Upkeep`, 4A.6)
      Status/      `StatusBuilder`: merges readings, sign-in checks and in-use sessions into the
                   status document and rebuilds `state/status.json` (sections 10.1 and 13);
                   `TerminateGate` makes the terminate signal wait for a probe's rejection that
                   `refresh` is keeping (6.4); `StatusJSON.swift` holds the text `status --json`
                   prints, which the MCP `status` tool answers with, less any email, plan
                   name or session name
      MCP/         the MCP server of `agent-balancer mcp` (section 16, item 14): `MCPServer`
                   (newline-delimited JSON-RPC 2.0 on standard input and output, with
                   `MCPLineReader`, its line reader bounded at 1 MiB), `MCPTool` and `MCPTools`
                   (exactly `status` and `pick`) and `MCPSetup` (the lines `mcp --print-config`
                   prints, which the tool never writes)
      Doctor/      `DoctorChecks`: the launch file count and oldest age, the synced-folder test,
                   and the folders and files whose access list lets others in (section 13), all
                   used by the `doctor` command (the other checks stay in the command)
      Uninstall/   `Uninstall`: the plan `uninstall` lists and the removal after the typed word,
                   built on the uninstall steps of `TokenAccounts`, the listed-link removal of
                   `HookRecord` and `SessionsLink` and the name rules of section 12
                   (`Uninstall.OwnNames`)
      Tokens/      the token file: `TokenStore` (read, save, delete), `TokenCapture` (the capture and
                   the shape check), `TokenAccounts` (install, replace and remove under the pick
                   lock, with the launch files rewritten or deleted through `Launch`), `TokenLogin`
                   (`login`'s steps for a token account, with every later step's checks first)
      History/     append-only readings history (`ReadingHistory`), state-change events
                   (`EventLog`), the rule that turns a change of state into one event
                   (`Transitions`), and the `events` and `history` answers (`EventsQuery` and `HistoryQuery`, in `Queries.swift`)
      Scrub/       token-like string redaction used by Runner and the logger
      ViewModels/  what the menu app shows, with no UI code: `StatusSnapshot` (a lenient reader of
                   `status.json` and `StatusReader`, which reads it and `config.json` through the
                   no-follow reader), `MenuBuilder` (the row, header, banner and empty-state
                   models, the sections by engine and the Expiring soon lines in
                   `MenuEngines.swift`, the tip texts, the time and percent formats), `SetupChecklist` (the
                   one setup step, shown while no account is registered), `RowChange` (which of
                   a row's values a refresh changed), `MenuController`
                   (launch refresh, the refresh timer, the `status --cached` poll, Refresh now)
                   and `OneLineStatus` (the one line `status --line` prints from `status.json`)
    agent-balancer/          CLI (swift-argument-parser)
      Commands/    one file per command: Init, Doctor, Config, Link, Refresh, Pick, Status, Events,
                   SignInCheck, History, Add, Login, Logout, Remove, Run, ShareSessions, Uninstall,
                   MCP, Trust, and the `Shared` helper that ends a writing command with the status
                   rebuild
    AgentBalancerBar/        SwiftUI menu bar app (LSUIElement): its menu bar item and borderless
                             menu panel (`StatusMenu.swift`), the views, the change animations'
                             lengths and the one rule that picks their style
                             (`ChangeMotion.swift`), the
                             palette (design/render.html's tokens: the copper accent and the status colors), the
                             template icon, `Manage/AppSettings.swift` (the App Settings window
                             and the gear that opens it), `UsagePage.swift`
                             (the one http literal), and the render flags of the same binary:
                             `--render <dir>` (each view at 2x, light and dark, on flat stand-ins
                             for the system's menu material and window background, and the tile
                             icon alone at eight sizes) and
                             `--iconset <dir>` (the app icon sizes); both write through the
                             no-follow writer, into a folder under the current folder's
                             `build/` that is written without `..`, has no link on its path,
                             has no folder named `.claude` or `.agent-balancer` (in any case)
                             below the current folder, and is not inside the home's `.claude`
                             or `.agent-balancer`; any other folder exits 1 and writes nothing.
                             A HOME that is set but empty, is not an absolute path, or has a
                             `..` segment stops every render.
                             Each home must be a folder, and its `.claude` and
                             `.agent-balancer` missing or a folder (a link to one included): a
                             link to nothing, a link loop, a link to a file or a file there
                             exits 1 before anything is made, since a run could make the
                             folder such a link names. The folder is
                             opened once, one name at a time with no link followed, and each
                             file is written relative to that handle after a check that every
                             name still names the folder opened and that neither it nor a
                             folder above it is one of the home's tool folders as they
                             resolve at that moment; a folder swapped part way, or a tool
                             folder that comes to name it, stops the run. The render scenes
                             hold made-up data only: `RenderScenes.swift` and
                             `Manage/ManageScenes.swift` draw the frames of design/render.html,
                             and `ReadmeScenes.swift` holds the four status documents of the
                             README's states, which the render tool draws as flat previews (the
                             README pictures come from the running app through
                             scripts/capture-readme.sh). Tests rebuild each row of
                             `Manage/ManageScenes.swift` and of the two documents the Manage window
                             draws through the status writer's own build, and the README test
                             checks the rows of the two menu documents against the writer's
                             rules as it states them. The readme-hero render shows the menu
                             below a strip of menu bar on a plain desktop; the render tool draws
                             that strip and desktop, the app never does, and the panel draws
                             on a flat stand-in for the menu material over that plain desktop
  skill/agent-balancer/SKILL.md   the skill file for a user's Claude (4A.7)
  scripts/check.sh           the test command: typecheck, format lint, tests, the safety scan
                             (`scripts/check-safety.sh`), the README check, the release check
                             and the secret scan
  scripts/build-app.sh       build/AgentBalancerBar.app: release build, hand-made bundle, iconutil
                             icon, ad hoc signature, no Xcode; it refuses a written Info.plist
                             that declares a scripting, URL, service, document or extension key,
                             and a binary whose strings hold README capture code or test code of
                             a debug build (section 15), before that binary first runs
  scripts/package-release.sh the release files in build/release/: the app zip, the CLI archive,
                             SHA256SUMS and the formula filled from packaging/agent-balancer.rb;
                             the programs are stripped, and the archives hold no ._ file and no
                             owner but root; it stops when the strings of the built tool hold the
                             same test code; `--dry-run` publishes nothing and points the formula
                             at the folder
  scripts/check-release.sh   the release check: the README's quick start, docs/RELEASING.md, the
                             release workflow and the formula template agree with what
                             scripts/package-release.sh makes; read as text, the workflow creates
                             the tag and stops on one that names another commit, and installs the
                             formula it built after Package and before Attest; CI keeps its time
                             limits and its concurrency group
  scripts/release-version.sh the release version rules: `current` prints the Version.swift value,
                             and `check <version> <true|false>` takes that value with the switch
                             off, or that value plus -rcN with it on; the release workflow and
                             scripts/package-release.sh both call it
  scripts/release-notes.sh   prints the release notes of a version: its CHANGELOG.md entry, or the
                             base version's entry for a -rcN version
  scripts/install-gitleaks.sh  installs the gitleaks release that CI and the release run pin, by
                             version and SHA-256, and refuses a download that does not match
  packaging/agent-balancer.rb  the formula template: prebuilt CLI, skill folder in the share folder
  .github/workflows/release.yml  the release run started by hand (version input, prerelease switch);
                             it stops before it packages, and again before it publishes, when the
                             tag already exists on origin at another commit, and installs the
                             packaged formula from a local tap before it attests
  docs/RELEASING.md          cutting a release, the install smoke and the draft repository
                             description and topics for the public flip
  docs/GUIDE.md              the user guide the README links: the first open of the app, the
                             first run, how the pick works, what the tool does not do,
                             privacy, where tokens live, its limits and uninstall
  docs/ORCHESTRATORS.md      how a script or orchestrator reads `status --json --cached`, picks
                             an account with `pick --json`, launches on it and installs the
                             skill, start to finish; docs/CONTRACT.md is the full contract
  llms.txt                   the project's overview for AI search tools in the llms.txt format:
                             what the tool is, its main commands and links to the docs, as
                             relative paths; a test keeps each link, command and flag real
  scripts/render-views.sh    builds the app and the CLI, runs the render flag into
                             build/renders/ and runs the README check with that CLI; it never
                             writes docs/media/
  scripts/capture-readme.sh  the README pictures in docs/media/, and seven of them in
                             design/screenshots/ under the design reference's names, from the
                             running app: a capture build (`-DREADME_CAPTURE`, its own build
                             folder; the shipped binary holds none of it) runs once per picture
                             in a fresh made-up home, started with env -i after the home is
                             checked by its real path, opens the menu or Manage accounts by the
                             app's own code over a made-up backdrop window and saves the window
                             server's picture of the app's own windows, which needs no
                             permission; a menu picture fails when its panel would scroll;
                             `--set next` pictures the menu with each Next launch shape
  scripts/readme-fixture.sh  one made-up home for scripts/capture-readme.sh: example.com accounts,
                             fake token files, folder accounts and a fake claude in .local/bin that
                             prints canned usage; it refuses a folder that exists, and one whose
                             real path is the home or inside its .claude or .agent-balancer, before
                             it makes anything
  scripts/capture-guard.sh   the checks the capture script and the fixture tool source: the real
                             home from the user database by its real path, never HOME; a folder
                             refused by the real path of its nearest existing parent when it is the
                             home or inside its .claude or .agent-balancer, in any letter case; and
                             a fixture home that passes only when this run made it, with the run's
                             marker, a fake claude that is a plain file with one link, and no link
                             out in a full list of its links
  scripts/check-readme.sh    the README check. Its rules on characters, code and links read
                             README.md and docs/GUIDE.md, which holds the detail the README links
                             to. Each holds only printable ASCII and tabs. The
                             check reads every inline code span and every line of a
                             fenced code block (three or more backticks or tildes, closed only by
                             a run of the same mark at least as long) except a json block or a
                             text block, with a
                             leading `$ ` or `% ` prompt dropped. A fence closes before the list
                             item that holds it ends: a line that is not blank and is indented
                             less than the opening fence ends it, and a fence that ends there or
                             at the end of the file without closing fails. A json block parses as
                             JSON (read by `osascript` with JavaScript, which ships with macOS),
                             and each key and each string of the parsed value is read as a later
                             part of a chain, so a key that appears twice is read with its last
                             value only. A text block is a status transcript: its first line is
                             a `$ ` prompt and `agent-balancer status`, alone or with `--cached`,
                             read as code, and each later line has the shape of an account row, a
                             limited line or a next line that the status table prints for one of
                             the made-up labels; any other line fails. Each span or line is cut
                             into parts at &&, ||, ;, & and |
                             (a | before a flag is a choice in a usage line), each $(...) or
                             backtick substitution is a part of its own, and quotes, backslashes
                             and parentheses read as spaces. The first part starts with
                             agent-balancer, claude, brew, gh or mkdir, or is one word naming a
                             path, file or key. In every part but a claude, brew, gh or mkdir
                             line, each word agent-balancer, and a path to it that starts the
                             part, begins a command whose subcommand and flags are in its --help.
                             No code span runs across a line break, no code, pre, kbd, samp or tt
                             HTML tag is used, and no flag sits in plain text, where
                             agent-balancer followed by spaces or tabs and a word fails unless
                             that word is on the check's word list. Each local file that an
                             inline link or picture, or a src or srcset attribute, names exists,
                             read from the folder of the file that names it.
                             The pictures under docs/media/ and design/screenshots/ carry no
                             compressed chunk, and their metadata chunks hold no absolute path of
                             two or more parts (also right after a URL's scheme and host), home path
                             (`~/`, `~user/` or `$HOME/`), address outside example.com, org id or
                             token. The scene sources are
                             scripts/readme-fixture.sh, which makes the made-up homes the pictures
                             are taken in, and the Swift files the render tool draws the README
                             states from (`ReadmeScenes.swift`, `ManageScenes.swift`,
                             `RenderScenes.swift`). They hold only printable ASCII and tabs, so a
                             name in another script cannot slip past the label, word and address
                             rules, and name accounts only by the labels main, personal, lab,
                             spare-a and spare-b. The fixture tool's account rows start with those
                             labels, its only addresses are `$label` or a label at example.com, and
                             it names only its own paths. Every word with a letter in the Swift
                             files' strings and comments, lowercased and ISO times aside, is a label
                             or on the check's word list, and they hold only those labels'
                             example.com addresses, each with at most one leading hyphen, and the
                             fixture's paths. When the local banned-string list is present, neither
                             the metadata nor the scene sources may hold a banned string. With no
                             binary given, it builds the CLI when the CLI is missing
  docs/media/                the README pictures, PNG, light and dark, of made-up accounts only,
                             made from the running app by scripts/capture-readme.sh
  CONTRIBUTING.md            tools, build and check, the safety rules the scan enforces, issue
                             first, landing, license
  Tests/
    CoreTests/               picker tables, parsers, scrubber, config validation
    CLITests/                end to end with a fake `claude` under a temporary HOME; leak tests
    Fixtures/                recorded auth and probe outputs (no real tokens)
```

Access rules that follow from the module map: every read and write of a file goes through the
`Paths` module (`NoFollowReader.swift` and `NoFollowWriter.swift`), which `HookRecord`,
`ConfigStore` and the readers call; the environment is read only in `Env/` (`Env.swift` and
`ProtectedEnv.swift`); `Process` appears only in `Runner/`. The Claude Code token variable name in
`ProtectedEnv.swift` is joined from two halves so the text scan, which keeps that name inside the
`Tokens` module, still passes over this one shared list.

Build notes: run `scripts/check-safety.sh` after each module. CLI tests use
`Support.builtBinary()` and a fake `claude` at `.local/bin/claude` under a temporary `HOME`, fail
with a clear message when the binary is missing, and never run the real `claude`. The test command
stays `scripts/check.sh` and the install check stays unchanged. `scripts/check.sh` runs the README
check (`scripts/check-readme.sh`), and `scripts/render-views.sh` runs it again after its renders.

Data flow: readers run `claude` (auth status, probe) and write one reading file per account. Every
command that writes under the data folder ends by rebuilding `state/status.json` atomically.
`status --cached` rebuilds it from saved readings without starting a child process. `status --line`
only reads it, as the menu does, for a person's own status line: no rebuild, lock, write or child
process. `pick` reads the same readings (refreshing stale ones first) and writes a lease and a pick
log line. The picker itself (`Picker/`) is a pure function; `PickService` in the same folder does
the I/O around it: kind checks, the refresh, the pick lock, the launch file, the lease and the log
line.

The rebuild step is the writer of the history, with one other line: a check that refuses a reply
without a 5-hour window notes it under the same lock (6.2). Under one lock, taken before it reads any
reading, lease or config file and held until `status.json` is renamed into place (section 13), it
appends a line to an account's readings history when its numbers changed, and a numbered line to the
events record when an account's state changed. `verify` never reads the history, and `pick` reads it only for the decision of rule 10 in 7.2. `status`
and `refresh` never read the default folder's settings file (rule 3). The commands that read it
(`init`, `doctor`, `pick`, `verify` and `link --accept-source-change`) pass what they saw, the hook
record status, whether keys are present and what switches hooks off (the flag and the hooks-off
`env` names, never a value), to the rebuild: `init` with no issue, since it records the hooks it
read, and `link --accept-source-change` when it records the hooks or finds nothing to accept. `link
<label>` passes what the saved verdict says; the rebuild keeps it in `state/current.json` and
carries it over for every rebuild that did not read the file. In the same way a sign-in check
(`status`, `refresh`, `signin-check` and `login` run `auth status`, and its `--text` form, for each
login and folder account they check) and a probe (`refresh`, `pick`) each pass their result, and a
rebuild that observed nothing carries the last error over unchanged, so `status --cached` never
invents a recovery. A sign-in check carries the second it began, and the rebuild keeps the newest
one it folded in (`authCheckedAt` in `state/current.json`): a check that began before it, such as a
pick's check that is written after the sign-in that came while its probes ran, is skipped, except
that an older check of a new sign-in still ends a probe's `login_rejected` that began no later than
that check and dates the new sign-in. A probe that failed for any reason but `login_rejected`
carries the time it began, and a rebuild that reads a stored reading made after that time ignores
the failure, so a late result does not undo a newer reading. A probe's `wrong_account` or
`login_rejected` is ordered against the checks by the same kind of time: the rebuild keeps the time
of the probe error (`probeErrorAt`) and of the newest check that `login` made for a new sign-in
(`newSignInAt`). A check clears such an error only when the probe began no later than the check, and
a probe error that began before the check that placed the expected account, or before the new
sign-in, is ignored, whichever of the two a rebuild folds in first. A rejection that stands while a
newer probe is also rejected takes the newer probe's start time. A Fable probe's `login_rejected` is
dated like a plain one. An error or check with no time is ordered as before. A stored time more than
60 seconds ahead of now counts as none for all of them. The rebuild that records a probe's
`login_rejected` dates it to the stored reading it reads, or to its own second when it has none it
can read and decode, and never earlier than the latest reading the status had seen; while the
rejection stands, no rebuild moves that time back. A rebuild that sees a stored reading newer than
that time clears the rejection. A probe that works with a newer reading clears it only when its
rebuild has no stored reading it can read and decode: while it reads one, that reading decides,
because a stored reading older than the probe's own puts the order in doubt (a clock set back, or a
file put back). A probe of a later token that works clears it whatever the times: a token account's
rejection keeps the stamp of the token file it was for, and its stored reading the stamp of the
token file its probe ran with, so a rebuild that reads a reading made with the token the label has
now ends a rejection of an earlier one, such as the one a token that `login` saves replaced once its
first check works, also when that check's own rebuild saved no `state/current.json` (4A.5).
`refresh` probes again an account whose sign-in a probe found rejected, as the status records it,
even when its reading is fresh (6.2). The app reads `status.json`. It loads `config.json` with the
schema and value checks of the tool and takes from it whether the file is there, whether it loads,
how many accounts it registers (to choose the setup state), and the refresh interval. It writes no file itself, and calls the CLI for actions.

## 4A. Account kinds and the launch recipe

This section wins where sections 5 to 10 differ from it.

### 4A.1 Three kinds

| Kind | What it is | Where its sessions run | What the tool keeps | Full login |
|---|---|---|---|---|
| `login` | The login Claude Code already stores for the default folder | The default folder | Nothing | Yes |
| `token` | A one-year token the user makes with `claude setup-token` | The default folder, with the token set for that one session | The token, in `tokens/<label>.json` | No |
| `folder` | One Claude Code config folder per account, signed in once by the user | That folder, with its own supervisor, sessions (until it shares them, 5.1), trust list and MCP servers | The links the user approved (section 5) | Yes |

A setup-token can only make model requests. It cannot establish Remote Control sessions or fetch
claude.ai connectors, so a token session has fewer skills and no connectors.

`token` is the default kind for an added account. A token session runs in the user's one config
folder, so hooks, skills, agents, history, trust and the list of background sessions are the same
as for the stored login. A folder has all of that only while every link is made and kept. A
`folder` account exists because only a full login reaches connectors and Remote Control.

Rules:

1. Each account has one kind, and one Claude account is registered once. Two entries for one
   account count its room twice; the duplicate checks in 4A.4 and section 9 look for that.
2. `role` (`main` or `pool`) is separate from `kind`, and any kind can be main.
3. A `login` account is optional. A user whose default folder holds an account they do not want
   in the pool leaves it out.

### 4A.2 The launch recipe

`pick` chooses an account and returns a recipe. A caller applies the recipe and never branches on
the kind. A recipe has two parts:

- `env`: environment entries for the new session. Empty for `login` and `token`. For `folder` it
  holds `CLAUDE_CONFIG_DIR`.
- `args`: arguments added to the `claude` command. Always exactly two: `--settings` and the path
  of a launch file.

The launch file is `~/.agent-balancer/launch/<label>/<leaseId>.json`, mode 0600, written by `pick`
under the pick lock. It is a Claude Code settings file and holds:

- `env.AGENT_BALANCER_ACCOUNT`: the label, for every kind. The in-use reader uses it (4A.6).
- The token variable of Claude Code, for the `token` kind only, copied from the token file.
- The caller's own settings, when it gave some.

When the lease save that follows the write fails, `pick` deletes the launch file again through
the no-follow writer. When that file is still there after the delete, or `lstat` cannot check it,
such as one that took an access list entry from its folder that denies you `readattr`, it may hold
the token, so `pick` never says it is gone: after the lease error, its error names the file and
the commands that let the tool check or delete it (`chmod -h -N` on the label's launch folder and
on the file, or, for a file `lstat` showed is a regular file of yours that could not be deleted,
`chmod -h -N` and `chmod -h 700` on the folder and `chmod -N` on the file, with `chflags -h
nouchg,nouappnd` first on a locked one; where `chmod -h -N` says Permission denied on a file it
cannot check, the text says its mode may deny you read, which `chmod -h 600` clears, and that
otherwise its own access list keeps you out, which plain `chmod -N` clears when `readlink` shows the
file is no link, and that for a link the file must be moved aside), then says to run the person's
own `agent-balancer pick` command again and that upkeep deletes the file later. It exits 1 and
returns no recipe, as for any lease save that fails. Once the tool can check and delete the file,
upkeep deletes it as it deletes the file of any pick that holds no lease (4A.6).

Claude Code takes one `--settings` value, and with two flags only the last counts. A caller
therefore hands its settings to `pick` (`pick --settings '<json>'`), `pick` merges them into the
launch file, and the caller passes no `--settings` of its own. A file path keeps the token out of
the command line, out of the chat that typed it and out of the session's saved flags. Because
every launched session names a launch file, its account is known exactly even though `login` and
`token` sessions share one folder.

What `pick` accepts as caller settings. Anything else exits 1 with the reason, and no lease or
file is written:

- One JSON object of at most 16 KB, with no `__proto__`, `constructor` or `prototype` key at any
  depth and no nesting deeper than 8.
- Top-level keys only from `launch.settingsKeys` in config. The default is `["env"]`. The list
  may hold only `env` and `crossSessionInbound` (a string, such as `"accept"`), so a caller
  cannot switch hooks off, run a command, set a key helper or change permissions through a file
  that is not visible in the typed line, whatever else the config lists.
- Inside `env`: string values only, and every name must be in `launch.envNames` in config and
  match `\A[A-Z][A-Z0-9_]{0,63}\z`. The default is `[]`, so a caller passes no `env` name until
  the user lists some, such as `CLAUDE_ROLE` and `CLAUDE_CLIENT`. These names are never allowed,
  whatever the list says: the protected group with its login locations (6.2), every
  `CLAUDE_CODE_*` name (the chat marker included), `CLAUDE_JOB_DIR` and `CLAUDE_PID`, any
  `AGENT_BALANCER_*`, `PATH`, `HOME`, `NODE_OPTIONS`, `NODE_EXTRA_CA_CERTS`, `SSL_CERT_FILE`, the
  other certificate, shell start-up, language load path, XDG folder, temporary folder, editor
  and pager names that `CallerSettings` lists, `SSLKEYLOGFILE` (it writes TLS session keys to a
  file), `JAVA_TOOL_OPTIONS`, `JDK_JAVA_OPTIONS` and `_JAVA_OPTIONS` (each loads code into a Java
  process), any name that starts with a loader or tool prefix (`DYLD_`, `LD_`, `GIT_`, `NODE_`,
  `BASH_`, `LC_`, `NPM_`, `BUN_`, `DENO_`, `SSH_`, `AWS_`, `GOOGLE_`, `AZURE_`, `OTEL_`, and
  `OPENSSL_`, whose names load a config file, an engine or a module into the TLS library), the
  `CLAUDE_*` names below, and any name ending in `_PROXY` in either case. An `env` entry sits in
  the same file as the token, so a caller-chosen proxy, certificate file, loader or `PATH` could
  read or run with it.
- The `CLAUDE_*` names outside the protected group that are never allowed, from a byte search of
  the installed `claude` (2.1.332), never a run of it: the `CLAUDE_PTY_*`, `CLAUDE_SSH_*`,
  `CLAUDE_PLUGIN_*`, `CLAUDE_REMOTE_WORKFLOW_*`, `CLAUDE_GATEWAY_*`, `CLAUDE_CHROME_*`,
  `CLAUDE_COWORK_*` and `CLAUDE_INTERNAL_*` families, `CLAUDE_DEV_MODS_DIR`, `CLAUDE_PROJECT_DIR`,
  `CLAUDE_SKILL_DIR`, `CLAUDE_TMPDIR`, `CLAUDE_STAGE_FILE_ROOT`, `CLAUDE_CLIENT_PRESENCE_FILE`,
  `CLAUDE_RELAUNCH_SESSION_ADD_DIRS`, `CLAUDE_MEMORY_STORES`, `CLAUDE_ARTIFACT_HOST_GRANT`,
  `CLAUDE_PROJECT_UUID`, `CLAUDE_WORKFLOW_NAME_ONLY`, `CLAUDE_SNIP`,
  `CLAUDE_SERVE_DRAIN_TIMEOUT_MS`, `CLAUDE_AGENTS_AUTO_RELAUNCHED_AT`, `CLAUDE_MOD_MADE` and
  `CLAUDE_SCRIPT_HOOK_ACK`. `claude` uses these to start a program or choose the one it runs
  (`CLAUDE_PTY_HOST_EXEC`, `CLAUDE_SSH_LOCAL_BINARY`, `CLAUDE_REMOTE_WORKFLOW_SCRIPT`), to name
  the folders and files that its hooks, plugins, mods, skills and memory load from or write to,
  or where it writes temporary files (`CLAUDE_TMPDIR`), to change permissions or where requests
  go (the browser and gateway families, `CLAUDE_ARTIFACT_HOST_GRANT`), to override its feature
  flags (`CLAUDE_INTERNAL_FC_OVERRIDES`), to join another session's team or tasks, or to bill a
  project; for the rest the search found no use that settles what they do, so they fail closed.
  Every other `CLAUDE_*` name passes this check and needs only the config's list. The ones
  `claude` reads set a time limit, a threshold such as the percent in
  `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`, an accessibility or display choice, a label or an on and
  off switch that names no file, program or permission. Three of them touch a program and still
  pass: `CLAUDE_AUTO_BACKGROUND_TASKS` and `CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR` change when or
  where the session's own commands run, never which program runs, and `CLAUDE_HELPER_CONTEXT`
  reaches the credential helper, but `claude` sets it itself when it starts the helper, over any
  value the session holds. `CLAUDE_ROLE` and `CLAUDE_CLIENT` are not in the binary at all. A
  `CLAUDE_*` name that a later `claude` adds outside these families passes until a release of this
  tool lists it, so each release checks the names again by a byte search.
- A review of these lists named 23 more names. Each one is either refused or judged and left out,
  with the reason. The review read Claude Code 2.1.355 as bytes and never ran it. It found no host
  that sets any of the names in a chat shell: it looked at one background chat on a folder account,
  which held none of them. The shell of a desktop app, a cloud container or a runner was not
  checked.
  - Refused in a caller's `env`, whatever the list says, because each starts with `CLAUDE_CODE_`:
    `CLAUDE_CODE_FETCH_PERSONAL_CLOUD_CONFIGURATION`, `CLAUDE_CODE_MANAGED_CONFIG_PREFETCH`,
    `CLAUDE_CODE_BRIDGE_SETTINGS_BINDING`, `CLAUDE_CODE_BRIDGE_CHILD_MACHINE_SETTINGS`,
    `CLAUDE_CODE_MCP_SERVE_SETTINGS`, `CLAUDE_CODE_PERSONAL_CONFIG_FIX`,
    `CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`, `CLAUDE_CODE_DISABLE_HOOK_FORWARDING`,
    `CLAUDE_CODE_ORGANIZATION_UUID`, `CLAUDE_CODE_ACCOUNT_UUID`, `CLAUDE_CODE_USER_EMAIL`,
    `CLAUDE_CODE_HOST_HYBRID_ORGANIZATION_UUID` and `CLAUDE_CODE_HFI_BEARER_TOKEN`. They are also
    in the protected group, so no child receives them.
  - Judged and left out of the hooks-off rule: the first eight of those. None holds `SIMPLE`,
    `SAFE`, `RESTRICT` or `HOOKS`, so a typed pick passes them and the settings scan does not name
    them. `CLAUDE_CODE_STOP_HOOK_BLOCK_CAP` is a number, how often in a row a Stop hook may
    block, and hooks stay on. What the other seven do was not checked. A list of names refuses a
    harmless name that a later version adds, and an earlier review of longer lists cut them for
    want of any harm seen. A name that a later version adds with one of the four words is refused
    on the day it ships.
  - Judged and left out of the credential rule: the last five of those. `CLAUDE_CODE_ORGANIZATION_UUID`
    and `CLAUDE_CODE_ACCOUNT_UUID` carry account details that a program which embeds Claude Code
    gives for telemetry (the vendor's changelog for 2.1.51), and the vendor's settings page says
    that identity names of this kind are ignored in every settings file. What `CLAUDE_CODE_USER_EMAIL`
    and `CLAUDE_CODE_HOST_HYBRID_ORGANIZATION_UUID` do was not checked. `CLAUDE_CODE_HFI_BEARER_TOKEN`
    is in the program's own group of sign-in names but on no credential list of this tool, so a
    typed pick that holds it is not marked `backgroundOnly`. Each release checks the lists again.
  - Judged and left out of the never-allowed names: `MAKEFILES`, `GCONV_PATH`, `LESSOPEN`,
    `DOTNET_STARTUP_HOOKS`, `PYTHONHOME`, `GEM_HOME`, `BUNDLE_GEMFILE`, `LUA_PATH`, `BROWSER` and
    `SUDO_ASKPASS`. A caller's `env` takes only names in `launch.envNames`, which is empty by
    default, so only you can list one. The program reads dozens of such names, so ten more do not
    close the list. A name on the never-allowed list makes every command that loads a config that
    lists it fail. `LUA_PATH` does not appear in the program.
- The scan of caller settings reads an `env` name of 64 characters or fewer. A longer name, and a
  name with a lowercase letter, a punctuation mark or a line break, fails the pick as not valid,
  so no such name is skipped. `launch.envNames` cannot list one, because the config check holds it
  to the same pattern. The limit stays because only names that you list by hand reach this scan,
  and the longest name that may switch hooks off in Claude Code 2.1.355 has 50 characters. The
  scan of the default folder's `settings.json` has no limit: it reads every `env` name of
  capitals, digits and underscores, since a typed line judges a name of any length. `doctor`,
  `link`, a refused pick and the hooks-off text of the status print such a name whole up to 128
  characters and cut a longer one with three dots; the texts of the status rows do not scrub that
  text, because the scrubber would hide a long name that looks like a token.
- One check holds both lists to these rules, when the config loads and again at pick time, so a
  config that lists a refused key or name fails every command that loads it, with the list's
  name and never a value.
- A refused pick exits 1, writes nothing, and names the offending key, never its value, so a
  secret in a rejected value cannot reach the chat that typed it.

Two ways to apply a recipe:

- **Typing caller** (a chat or a person types the line). The answer carries two ready strings.
  `launchPrefix` goes in front of `claude`: `CLAUDE_CONFIG_DIR='<folder>' ` for a folder account,
  empty otherwise. `launchArgs` goes after the caller's own flags: `--settings '<launch file>'`.
  Both are literals from one renderer, built only from values that passed the validators. The
  typed line is `<launchPrefix>claude --bg <the caller's own flags> <launchArgs> '<prompt>'`.
  Both strings take only paths that pass the pattern of 5.2: the folder in `launchPrefix` and
  the launch file in `launchArgs`. So a data folder whose path holds any other character, such
  as a space, `$(` or a letter outside ASCII, gets no typed string for any kind:
  `pick --caller typed` and `run --print-command` refuse and exit 1. By then they may have
  written the probe's readings, the status, events and lock files, but never a lease, a launch
  file or a `picks.log` line. `run` without `--print-command` passes the launch file path to
  `claude` as one argument, never through a shell, so it starts there as a launcher pick does.
  `pick` without `--json` prints both strings exactly as the JSON answer holds them.
- **Launcher** (a program that starts `claude` itself): `pick --caller launcher`. The child's
  environment is the launcher's own, minus every name in `unsetEnv` and each name of the protected
  families it holds (4A.3 rule 3), plus `env`. The argument
  array is `claude`, the launcher's own flags, then `args`. `launchPrefix` and `launchArgs` are
  null for a launcher, so no typed line can be built from a launcher pick.

`run` is a launcher of its own kind: its argument array is `--settings <launch file>`, then the
person's arguments, and its printed line, which only `run --print-command` renders, is `claude`,
`launchArgs`, then the person's arguments quoted. The settings pair comes first so nothing the
person typed can take it or turn it into prompt text, and a value-taking option or a second
double dash after it cannot reach it. The printed line holds only plain or single-quoted
arguments outside a chat shell: `run --print-command` refuses an argument that holds a control
or other non-display character, such as a newline or a tab, before it writes anything, and exits
1, while `run` without it still passes such an argument to `claude`. In a chat shell, `run`
prints the `agent-balancer run` line to type in your own terminal instead (section 12). `run`
refuses, before it writes anything, a `--settings` in the person's arguments (`--settings` or
`--settings=...`, because a recipe carries exactly one) and a first argument that is a `claude`
command name such as `auth` or `mcp` (it would act on the default login, not start a session).
`run --print-command` is a typing caller: it applies the ambient rule (4A.3), the rule for an
inherited credential name, and the two refusals of a typed line (a name that may switch hooks
off or that chooses the stored login) through the same predicates as a typed `pick`, and refuses for
that label, writing nothing, when any of them applies.

`pick` never launches and never prints a token. In schema version 1 a recipe is returned only for
an account that passed its kind's checks at pick time (4A.5).

### 4A.3 The ambient rule

A recipe is applied on top of the caller's environment, and that environment can beat it. An
inherited `CLAUDE_CONFIG_DIR` chooses the folder and its supervisor. An inherited token beats a
stored login in a foreground launch and does not reach a background worker. A token in
`--settings` reaches a background worker. Each rule fails closed:

1. `pick --caller typed` (the default) offers a prefix-less candidate (`login` or `token`) only
   where the caller's own folder is shown to be the default one. A `folder` account is always
   offered, because its literal prefix overrides whatever the caller holds. The `login` and
   `token` candidates are skipped when any of these holds, judged from variable and file names,
   and in rule c, once accounts share a `sessions/` folder, also from the session id and the job
   id in the caller's own record (no other value of any file):
   a. `CLAUDE_CONFIG_DIR` is set, empty included: reason `ambient CLAUDE_CONFIG_DIR set`.
   b. `CLAUDE_JOB_DIR` is set and is not exactly `<home>/.claude/jobs/<one segment>`, checked as
      text (absolute, no `.` or `..` segment, no link resolved), in any shell: reason
      `ambient session folder not default`.
   c. The shell is a chat shell (5.1) with neither variable set, unless a file named
      `<CLAUDE_PID>.json` (`CLAUDE_PID` all digits) is found by name in the default folder's
      `sessions/` and in no `sessions/` that a folder account keeps to itself: reason `chat folder
      not confirmed default`. While folder accounts share the default folder's `sessions/`, that
      name shows a chat of any of them, so the tool then reads the session id in that file, and
      the default folder must hold it while no sharing account does (section 8, the rule the
      counts use). A missing or non-numeric `CLAUDE_PID`, an unreadable `sessions/`, two matches,
      a file with no plain session id, a file with a job id (a background session says its folder
      in rule b), an id no account holds and a holder that cannot be checked all skip. The account
      a chat runs on holds it by the chat's first shell command at the latest (section 8), so a
      `pick` typed in a chat of a sharing account skips these candidates.
   With no candidate left, `pick` exits 2. `run --print-command` uses the same predicate, and
   `doctor` prints one line for the session folder (`default`, `folder <label>` or
   `not confirmed`), by label only. It names a folder account only for a `CLAUDE_CONFIG_DIR` that
   is exactly the account's folder, or a `CLAUDE_JOB_DIR` that is exactly
   `<account folder>/jobs/<one segment>`, checked as text like rule b (absolute, no empty, `.` or
   `..` segment, no link resolved). A launcher caller and a shell that is not a chat with neither
   variable set are unchanged. The tool never sets `CLAUDE_CONFIG_DIR` to the default path.
2. `pick --caller typed` with a credential name in its own environment answers with
   `backgroundOnly: true` for every kind, a folder pick included. The caller uses that recipe only
   with `claude --bg`. Otherwise `backgroundOnly` is false. A credential name is one that carries
   a credential or chooses the account a session bills (`ProtectedEnv.carriesCredential`): the
   Claude Code token variable, `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and the other API key
   and token names, `ANTHROPIC_CUSTOM_HEADERS`, every `CLAUDE_CODE_OAUTH_*` name, the token file
   descriptor names (`*_FILE_DESCRIPTOR`), the base URLs (`ANTHROPIC_*_BASE_URL`,
   `CLAUDE_CODE_API_BASE_URL`, `CLAUDE_CODE_CUSTOM_OAUTH_URL`, `ANTHROPIC_UNIX_SOCKET`), the
   profile and federation names (`ANTHROPIC_PROFILE`, `ANTHROPIC_CONFIG_DIR` and the
   organization, workspace, identity and scope names), every `CLAUDE_CODE_USE_*` provider name,
   the host credential names, and the login locations of 6.2. A name that is protected but
   carries no credential, such as `CLAUDE_CODE_SUBAGENT_MODEL` or `ANTHROPIC_MODEL`, which a chat
   shell carries, changes no answer. An unlisted `CLAUDE_CODE_` name outside these names and
   families carries no credential, in your shell and in the default folder's settings `env`
   alike: a chat shell holds unlisted names, such as `CLAUDE_CODE_MESSAGING_TOKEN`, so a word or
   prefix rule here would mark every typed pick from a chat `backgroundOnly`. A name a later
   version adds to choose an account counts once it is listed.
3. `pick --caller launcher` skips nothing and returns `unsetEnv`. The launcher removes from the
   child's environment every name in it and each name of the protected families its own environment
   holds: every `ANTHROPIC_*` name, every `CLAUDE_CODE_*` name but `CLAUDE_CODE_CHILD_SESSION`,
   `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` and, for an editor's chat, `CLAUDE_CODE_ENTRYPOINT`
   with the exact value `claude-vscode`, and every `CLAUDE_BG_*`, `CLAUDE_BRIDGE_*`,
   `CLAUDE_RUNNER_*`, `CCR_*` and `CLAUDE_LOCAL_OAUTH_*` name. An editor sets the last two, and one
   rule leaves them out of `unsetEnv` (`ProtectedEnv.launcherKeeps`). The first of them turns file
   checkpoints on, and without it "Rewind code" fails in the chat the launcher starts. It is an on
   or off switch that holds no account, address, credential or hook setting. The second says that
   the editor starts the chat. Without it, Claude Code records an editor's chat with the entry point
   `sdk-cli`, as if a script had started it. The Claude Code documentation says that the session
   picker and `claude --continue` leave out the chats of `claude -p` and the Agent SDK. On Claude
   Code 2.1.355, in three runs of two chats each, the picker listed exactly the chats that carry the
   exact value and none that lack it. On Claude Code 2.1.354 and one folder account, a chat with the
   exact value used the same sign-in and ran the same start hooks as a chat without it. No other
   value was checked, so a launcher removes the name with any other value. With the kept value, the
   managed settings of an organization may not load, as in a chat that the editor starts by itself.
   Nobody has checked this with managed settings. The launcher's own value decides, since the MCP
   `pick` judges the server's: a launcher that starts an editor's chat keeps the exact value even
   when `unsetEnv` names the variable. A launcher removes the variable from a worker of its own,
   also when `unsetEnv` does not name it. A program that runs in the shell of an editor's chat can
   inherit the value, `pick` cannot tell what its caller starts, and Claude Code would record the
   worker as an editor's chat. Both names stay in the protected group, so `run`, the sign-ins and
   the probes drop them, and no launch file or caller's settings may carry them. The opt-out of file
   checkpoints, `CLAUDE_CODE_DISABLE_FILE_CHECKPOINTING`, is not kept, so in the environment alone
   it does not reach that chat, and an editor's chat takes checkpoints: set the opt-out in the `env`
   of `settings.json` in the account's folder, which the recipe does not change. This combination is
   not tested. Except for the three kept names, no protected name (6.2), `CLAUDE_JOB_DIR`,
   `CLAUDE_PID` or `CLAUDE_CODE_*` name the caller's environment holds reaches the child. `unsetEnv`
   is a fixed list, less `CLAUDE_CONFIG_DIR` when `env` sets it, plus every other protected name and
   `CLAUDE_CODE_*` name, except the marker, the checkpoint switch and the entry point with the exact
   value `claude-vscode`, that the environment the pick runs in holds. The fixed list is
   `CLAUDE_CONFIG_DIR`, the Claude Code token variable, `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`,
   `ANTHROPIC_BASE_URL`, `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX`,
   `CLAUDE_CODE_USE_FOUNDRY`, `CLAUDE_CODE_USE_MANTLE`, the two stored-login names of rule 5, the
   hooks-off names and settings sources of rule 6, `CLAUDE_JOB_DIR`, `CLAUDE_PID`, the home variable
   of every other engine, `CODEX_HOME` (6.2), and every other name the code lists by name and strips
   from a `claude` child: each credential name of rule 2 and each login location of 6.2
   (`ProtectedEnv.credentialNames` and `loginLocationNames`) and `CLAUDE_ENV_FILE`. It never depends
   on an environment, since the MCP server runs in the environment its client gives it, which may
   hold none of the launcher's names. A family name the code does not list reaches `unsetEnv` only
   when the environment the pick runs in holds it, which for the MCP `pick` is the server's, so
   there only the launcher's own removal of the families keeps it from the child. That is an
   accepted limit: a family can gain names no list of the tool's holds.
4. The tool never suggests unsetting a variable in a typed line.
5. `pick --caller typed` refuses, exits 1 and writes nothing when its own environment holds
   `CLAUDE_SECURESTORAGE_CONFIG_DIR` (empty included) or `CLAUDE_CODE_CUSTOM_OAUTH_URL`. Claude
   Code names the Keychain entry of the stored login from these ahead of `CLAUDE_CONFIG_DIR`, so
   a folder prefix does not override them and no kind is safe on that line. The refusal names the
   variable, never its value.
6. `pick --caller typed` refuses, exits 1 and writes nothing when its own environment holds a
   name that may switch hooks off, and the refusal names the variable, never its value. Such a
   name is `CLAUDE_CODE_SIMPLE`, `CLAUDE_CODE_SAFE_MODE`, `CLAUDE_CODE_PERSONAL_HOOKS_OFF`,
   `CLAUDE_CODE_RESTRICTED`, `CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG`, a settings source
   (`CLAUDE_CODE_MANAGED_SETTINGS_PATH`, the policy folder; `CLAUDE_CODE_REMOTE_SETTINGS_PATH`,
   the remote settings override file; `CLAUDE_CODE_MOCK_REMOTE_SETTINGS`), or any other
   `CLAUDE_CODE_*` name that holds `SIMPLE`, `SAFE`, `RESTRICT` or `HOOKS`, except six names that
   the installed `claude` (2.1.332, read from the binary, never run) reads for something that
   leaves hooks on: `CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS` and
   `CLAUDE_CODE_RESUME_SESSIONSTART_HOOKS_WAIT_MS` (how long hooks run or are waited for),
   `CLAUDE_CODE_HOOKS_SAME_THREAD` (where plugin hooks run), `CLAUDE_CODE_ENABLE_FUNCTION_HOOKS`
   (turns a kind of hook on), `CLAUDE_CODE_SIMPLE_SYSTEM_PROMPT` (a shorter system prompt) and
   `CLAUDE_CODE_FLEETVIEW_SIMPLE` (a simpler view). The same rule judges the default folder's
   settings `env` (the scan below). Words, because each restricted mode `claude` names in its own
   list holds one (bare mode, `CLAUDE_CODE_SIMPLE`; safe mode; a restricted session; a session
   that restricts your own Claude Code files), so a hooks-off name a later version adds most
   likely does too and is refused in both places on the day it ships. Both places, because a
   name in the settings `env` reaches every session of every account, where neither a
   launcher's `unsetEnv` nor `run`'s drop reaches it. The limits: a harmless name a later version
   adds with one of the words is refused until a release of this tool lists it, and a hooks-off
   name without them passes in both places until it is listed (2.1.332 already reads
   `CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`, how many times in a row a Stop hook may block, which the
   words miss), so each release checks the lists against the installed `claude` by a byte
   search. The tool judges names, never values, so a time budget set to 0 is judged as a budget.
   Policy settings outrank the launch file, so a settings source can switch hooks off where the
   line cannot be seen. No measurement says a background worker ignores such a name. A launcher
   removes all of them (rule 3), and `run` drops them from the person's environment (6.2).

| Case | `pick --caller typed` | `pick --caller launcher` |
|---|---|---|
| Nothing inherited | Every kind competes; `backgroundOnly` false | Same; `unsetEnv` is still returned |
| `CLAUDE_CONFIG_DIR` inherited | Only `folder` accounts; `login` and `token` skipped with `ambient CLAUDE_CONFIG_DIR set` | Skips nothing; `unsetEnv` lists `CLAUDE_CONFIG_DIR` unless `env` sets it |
| Credential name inherited (rule 2) | Every kind competes; `backgroundOnly` true for every kind | Skips nothing; `unsetEnv` removes the variables from the child |
| Both inherited | Only `folder` accounts; `backgroundOnly` true | Skips nothing; `unsetEnv` removes both |
| A stored-login name inherited (rule 5) | Refused: exit 1, nothing written | Skips nothing; `unsetEnv` lists both names |
| A hooks-off name or settings source inherited (rule 6) | Refused: exit 1, nothing written | Skips nothing; `unsetEnv` removes it |
| `key_in_settings`: the default folder's `settings.json` carries `apiKeyHelper`, or a credential name of rule 2 or `CLAUDE_CONFIG_DIR` (which renames the stored login's Keychain entry) in its `env` | Every account skipped with `settings carry an API key or key helper`: `login` and `token` sessions run in the default folder, and a `folder` account is skipped too, since a linked folder shares that file | Same |
| The default folder's `settings.json` carries a name in its `env` that rule 6 counts as hooks off | Every account that reads that file refused with `settings_changed`, as for `disableAllHooks` (4A.5): every `login` and `token` account, and each linked `folder` account that shares it | Same |

Recorded manual checks behind this rule (2026-11-10):

- An inherited `CLAUDE_CONFIG_DIR` picks the folder, so a `login` or `token` recipe applied under
  it lands in the wrong folder. This is why typed callers keep only `folder` accounts (rule 1).
- A token in `--settings` reaches the worker's own requests: a bad token gave "API Error: 401
  Invalid bearer token". A foreground session passes a settings env variable to its Bash child. A
  `--bg` worker does not.
- `claude setup-token` was run through a pipe; the token shape and capture rule are in 4A.4.
- Not measured: which account a `--bg` worker bills when a valid token is in `--settings`, and how
  an inherited API key changes billing beyond the 401 behavior above. The rule therefore assumes
  the worst case: an inherited key or token marks every answer `backgroundOnly` (rule 2), and a
  launcher removes the variables (rule 3). If the open check shows the default login billed,
  token accounts become foreground-only for launches.

`init` and `doctor` look for the settings case by name only, never by value, with the same parse
as the hook record (5.7), and warn `key_in_settings` (section 9). The `env` scan checks only the
credential names of rule 2, `CLAUDE_CONFIG_DIR` and the names rule 6 counts as hooks off, by the
same predicate as a typed line, never the whole protected group, so a harmless name such as
`CLAUDE_CODE_SUBAGENT_MODEL`, or one of the six names rule 6 found to leave hooks on, skips no
account. It reads every `env` name of the shape `\A[A-Z][A-Z0-9_]*\z`, whatever its length,
since a typed line judges a name of any length. A name of another shape, such as one that ends
in a line break, is not one the scan looks for, because every name it looks for has that shape,
so it skips it; a typed line judges every name in your shell, that shape included.

What the read rule leaves unseen. The settings read takes only hook entries, `disableAllHooks`,
whether `apiKeyHelper` is present and the names of `env` keys (rule 3 of the binding design
rules). So `forceLoginMethod`, `forceLoginOrgUUID`, `awsAuthRefresh`, `awsCredentialExport` and
`gcpAuthRefresh` in the default folder's settings are never seen, and a sign-in method or cloud
credential command they choose is outside every check. The working folder's project and local
settings are never read either (5.1).

### 4A.4 The token kind

Adding: `add <label> [--email <address>] [--ends <date> | --ending-soon]` (kind `token` unless
`--kind` says otherwise), then `login <label>`. `--ends` and `--ending-soon` together are refused
and nothing is written: an account keeps one end marker (7.1).

1. `add` writes the registry entry, and deletes a reading another account left under the label
   (6.3). `--email` is a note for the person. The tool shows the
   note and never checks it against a token. `add` and `config set <label> email` refuse an
   email or a value with white space or a hidden character, and an email that another account
   has, because every pick leaves out an account that shares an email, unless that account is the main one. `add` refuses a label whose `tokens/<label>.json`
   is still there from an earlier account and says to run `remove <label>` first, so a new
   account never takes over a token it did not sign in with. It refuses a label whose token file
   it cannot check the same way, since that file may hold such a token: a token file `lstat`
   cannot check, such as one whose access list denies you `readattr`, or a `tokens/` that cannot
   be listed or searched or that `lstat` cannot check. The text names the file or the folder and
   the commands that let the tool check it, those of `remove`'s texts (Removing, below), then
   `remove <label>` and `add` for a file, or `add <label>` again for the folder.
2. `login <label>` gets the token, in a terminal and never in a chat shell. Before it starts a
   sign-in or reads a pasted token, `TokenLogin` runs the checks of every step after it, from one
   plan per step that the step itself runs under (`NoFollowWriter.Plan`: the checks build it,
   and only a test seam builds it again around the step and compares the step's writes with it),
   after the rules of the
   config save the token save makes, which check every folder account's folders: the token
   save's (`TokenAccounts.savePlan`: the pick lock and the label's probe lock, the writer's
   leftovers in `tokens/`, the launch folder and the label's folder in it, the stored reading it
   deletes, `tokens/` marked as excluded from backups, the token file and `config.json` it writes
   over, and each launch file of the label it rewrites or deletes, with the leftovers there), the
   first check's (`Refresher.checkPlan`: its probe lock, a probe folder made and removed in
   `probe/`, the config and the stored reading it reads, the reading it writes over, and the log,
   which gets a line when the file it replaces was not a reading, 6.3), and the
   status rebuild's (`StatusBuilder.rebuildPlan`: its lock, the config and the state files it
   reads, writes over or adds lines to, each history file there, new files in `state/` and
   `state/history/`, and the log). Each target gets the check of what the step does to it. A
   folder it writes in is made, passes the folder checks (section 13), and takes and loses a file
   of the writer's own shape that the user can then open to read, to add lines and to lock, and
   whose access list reads as closed after the writer's clear, so an inherited entry that denies
   the user reading, writing, adding lines to, deleting or reading the list of a new file stops
   `login` there. The check's own file, when it cannot be deleted, loses its own access list and
   is deleted again before the refusal; one that an entry on the folder still keeps there is
   named in the refusal, empty and with no list, to move out of the way once the folder is fixed.
   One that another command's cleanup deleted first is made again, once; a second deletion is
   refused with a text that says to run the command again. A file it
   replaces or deletes must be a regular file of the user's that the user may delete (`faccessat`
   with `_DELETE_OK`, which asks without deleting) and that carries no `uchg`, `uappnd` or system
   flag; a file `lstat` cannot check is refused too, since a launch file rewrite would pass it by.
   A file it reads must open as the reader opens it; a lock file must open as a lock opens it,
   made when missing; a file it adds lines to must open to write; and a probe folder made
   in `probe/` must be one the user can list, search and add to, with a closed list. A refusal
   names the file or folder and its fix: `chmod -N` for a list entry, or `chmod -h -N` on one
   that can be a link, `chflags nouchg` or
   `nouappnd` for the user's own flag, and for a system flag a text that says only an
   administrator can clear it. A file that the disk has no room for (`ENOSPC` or `EDQUOT`)
   is named as a full disk, a link too; a write that a folder refuses the user (`EACCES` or
   `EPERM`) names the folder and its `chmod`; a folder that the disk has no room for keeps the older text, since the
   folder calls do not keep the error number. A volume that refuses file locks (`ENOTSUP` or
   `EOPNOTSUPP`) is named at the first lock call. So nothing a later step does refuses once a token exists, unless
   something changes while the person signs in or another command holds a lock longer than the
   step waits for it; such a refusal before the save says the new token was not saved and names
   `agent-balancer login <label>` once the fix has run. The checks write nothing but their own probe
   files and probe folders, the folders, lock files and backup mark they make when missing, and
   the removal of probe folders older probes left behind, as each probe removes them:
   `config.json` keeps the label's `tokenCreatedAt` until the token save replaces it, so a `login`
   that ends before a token is saved changes nothing. The
   save checks the label's launch folder again before it deletes the stored reading. It runs
   `claude setup-token` as a child. The browser opens, the person approves, and the tool takes
   the token from the child's output without showing it. `TokenCapture`, inside the `Tokens`
   module, reads the child's raw output first and takes the token. Only then is the rest handed
   to the scrubber, so the scrubber never removes the token before capture and no other module
   holds an unscrubbed buffer. `TokenCapture` returns a length and shape check to its caller,
   never text. The fallback form, `login <label> --paste`, has the person run
   `claude setup-token` themselves and paste the token at a prompt that does not echo. The pipe form
   is the default and `--paste` is the fallback. A pasted or captured token must have
   the shape `sk-ant-oat`, two digits, a dash and letters, digits, dashes or underscores; an API
   key or any other text is refused and nothing is saved. The token
   is never a command argument and never an environment variable of the tool.
3. The tool checks the token's shape, writes `tokens/<label>.json` (mode 0600 and no access list
   entry that lets another user or group in, content
   `{"env":{"<token variable>":"<token>","AGENT_BALANCER_ACCOUNT":"<label>"}}`), records
   `tokenCreatedAt` under the same pick lock in place of the old token's time, which stays when
   that save fails, so the estimated end can come early and never late, rewrites the launch files
   with the token it holds, never read back from the file, and runs one probe under it. A step
   after the token file is saved that does not finish (its time, a launch file's rewrite or one the
   rewrite could not check, rewrite or delete, the cleanup of the writer's leftovers in the launch
   folder, a temporary file of the writer's it could not delete, the first check) says the new
   token is saved, so no new sign-in is needed, and names
   `agent-balancer refresh --label <label>` once its fix has run; the steps after it still run. The
   one exception is a new token the service
   rejects at the first check: its text says to run `agent-balancer refresh --label <label>` once
   and, if the service rejects it again, `agent-balancer login <label>`, since a rejection can
   pass and a token it keeps rejecting needs a new sign-in. A first check that cannot use the
   token file it just saved names `agent-balancer doctor`. The probe is the section 6.2 probe
   with `--settings <token file>` added and no `CLAUDE_CONFIG_DIR`. Before each probe the `Tokens`
   module checks that the token file is private and parses, and only a yes or no leaves it; the
   probe gets the path and never the token value. Private means a regular file of the user's at
   mode 0600 whose access list lets no other user or group in (section 13): a token file with
   such an entry, or one whose list cannot be read, counts as one that is not private, so its
   account is not `ok`, not picked and not run, and shows `token_missing` with a text that says
   the file may be readable by others until `chmod -N` clears the entry or a new `login`
   replaces the token; `doctor` names it, says another user may have read the token and gives
   both for a list that lets others in, and for a file `lstat` cannot check only the commands
   that clear its list, since `login` refuses to replace such a file. A token folder the folder
   checks refuse gives its refusal, which names the folder and
   its fix, as the `token_missing` text in the status row, in `pick` and in `run`. A token folder
   you cannot search, where `lstat` can check no name, gives a text that says the token file
   cannot be checked and names the folder and its fix (`chflags nouchg,nouappnd` if it is locked,
   `chmod -N`, then `chmod 700`) there instead of "No token saved".
   `tokenCreatedAt` is an optional ISO 8601 time on the account's
   config entry (7.1), set by every `login`; the config schema stays at version 1.
4. Duplicate check: if, after that probe, the new account's weekly reset time equals another
   account's, both still ahead, and so does its 5-hour reset time when both accounts have one still
   ahead, `login` warns `possible_duplicate` and names the other label. With no 5-hour reset still
   ahead on one side or both (an idle account has none, an account whose plan has no 5-hour limit
   never has one, and a stored reset that has passed counts as none), the weekly time alone decides:
   the check compares the probed account with the other accounts' stored readings, which can be
   hours old, so one account read in two different 5-hour windows, or once idle and once in use, has
   a 5-hour reset on one side only. Two 5-hour resets still ahead that differ show two accounts; a
   missing one shows nothing. It is a warning, not an error, because two accounts first used in the
   same hour could match, as can two whose weekly windows reset in the same minute while either has
   no 5-hour reset still ahead, which for two accounts whose plans have no 5-hour limit lasts while
   their weekly reset times stay equal. `pick` still treats them as two accounts and skips neither
   for it, the main account included; like threat T16, the check is advisory
   against code that runs as the user. The check runs in the reading cache's
   `afterProbe` hook, so it runs on every probe of a token account, at `login` and after it, and a
   token file swapped for another account's token shows as `possible_duplicate`. The status keeps
   what the last check found until the account's next probe checks again; the warning writes no
   event.

Expiry: a setup-token lasts one year. The tool shows `tokenCreatedAt` plus 365 days (the token
file's last change when the account has no `tokenCreatedAt`) as `loginExpiresAt` with `loginExpiresSource: "estimate"`, and as `signIn.endsAt`
with `signIn.endsSource: "token-estimate"` (10.1). It warns `login_expiring` from 14 days before that end, as a `notice` level, and
from 3 days before, as a `warning` level (section 9), and shows `login_rejected` when a probe gets an auth error.

Replacing: `login <label>` on an account that already has a token. The new token replaces the file
in one rename, every live launch file of that label that carries a token is rewritten with it, and
a `token_replaced` event is written. A token file that `lstat` cannot check at the save, such as
one that took an access list entry that denies you `readattr` while the person signed in, may hold
the old token, so the save replaces it and reports a replace, with the same lines and event. A
tombstone (below) is never revived, and a launch file that
carries no token, such as one that a pick of a renamed `login` account left under its old label
(Renaming, below), never gains one. Each is left only while its bytes are exactly what the tool
wrote: a tombstone's, or a pick's with no name a caller's `env` may not hold. A launch file that
does not parse, holds a zero byte, or reads as a tombstone or as a file with no token but holds
other bytes, such as one with a repeated key or saved in another text encoding, is never left on
the old token unsaid: one a session record names becomes a tombstone, and any other is deleted. The
replace lists the label's launch files again under the pick lock before it finishes, so a file that
a pick wrote during the rewrite is not missed, and the writer's leftover temporary files in
`tokens/` and that label's launch folder are deleted. A launch file or a temporary file that the
checks before the sign-in would refuse can still turn so while the person signs in, such as when
an access list entry that denies you `readattr`, or `read` and `delete`, is added to it, or a lock
and mode 000. The rewrite goes on past each launch file it cannot check, rewrite, turn into a
tombstone or delete, since each may keep the old token: the save names every such file by its
path, the label's launch folder and its name, in one text that prints whole however many there
are, with the commands that clear each cause (`chflags -h nouchg,nouappnd` first on the folder and
on each file that is locked, then `chmod -h -N` and `chmod -h 700` on the folder, and on each file
`chmod -h -N`, then `chmod -h 600`, ending with the sentence that where `chmod -h -N` says
Permission denied the entry's mode may deny you read, which `chmod -h 600` or `chmod -h 700`
clears, or its own access list keeps you out too, which plain `chmod -N` clears when `readlink`
shows the entry is no link, and otherwise no command named there does). It names
each temporary file of the writer's in `tokens/` or the label's launch folder that it could not
delete the same way, by its path, with the same commands but the last, and `login` exits 1 for any
of them, as for any step that does not finish (step 3); the `refresh` that its last line names
runs the upkeep that deletes such a temporary file once the commands have run. A file the rewrite
wrote that then took such an entry from its folder holds the new token and is not named. A running
or sleeping session keeps the token it started with until its process restarts. The tool then
says, every time, that the old token may keep working until its year ends, because no way to
cancel one is documented. Whether a new token ends the old one is not yet known; a manual check at
the token-path checkpoint records the answer, and until then the text holds either way.

Every token save, a first one included, deletes the label's stored reading, under the pick lock and
the label's probe lock and before the token file is written, so the first check (step 3) stores a
reading of the new token's reply alone, with nothing read under another token merged in (6.3). A
first save after `add` finds none, since `add` deletes a reading left under the label. A first save
after the token file went missing while the reading stayed, as after a restore from a backup that
left out `tokens/`, which is excluded from backups (Where a token may be, below), deletes the old
token's reading. A delete that leaves the reading there, as when `state/readings` stops taking
deletes while the person signs in, stops the save before the token file is written: `login` exits 1
with a text that names the readings folder and, when the writer's checks see it, what keeps the
delete, and says that the new token was not saved (6.3). A token file write that fails after the
delete, as when `tokens/` stops taking new files, runs the status rebuild with the reading marked as
dropped before `login` exits 1, so no later rebuild records `limit_cleared` for a limit the deleted
reading showed (6.3). When the first check works, its reading, which carries the stamp of the new
token file, ends a probe's rejection of the token it replaced, whatever the reading times, at the
first status rebuild that saves `state/current.json`, the check's own or a later one (4A.5). Only a
replace writes `token_replaced`.

Removing: `remove <label>` never refuses because a session still names a launch file. Removing
the main account needs a person at a terminal (5.1): with standard input not a terminal, `remove`
of a main account exits 1 and changes nothing. Under the pick lock, before anything is written or
deleted, it reads the config again and checks that rule once more, and stops, writing nothing,
when the label now names another account than the one it read (another `accountKey`). When another
`remove` of the label finished while it waited, it finishes what is left, as a rerun does. Every
command that saves the registry (`init`, `add`, `login`, `refresh`'s plan record, `config set`,
`config set-main`, `config clear-main`) saves under the same lock, so through the tool neither the
role nor the account behind the label can change between that check and the last delete; the
entry is deleted only while it still has the `accountKey` the check saw, and otherwise the remove
stops and keeps it. A process that edits `config.json` directly takes no lock and is outside this
guarantee (section 14, T16). Before it writes or deletes anything, it stops when it cannot check the
token file or a launch file of the label, since such a file may hold the token: when `tokens/` or
the label's launch folder cannot be listed or searched, such as one at 0600 or one whose access list
denies you `list` or `search`, or when `lstat` cannot check `tokens/<label>.json` or a name of a
launch file's shape in the label's launch folder, such as a file whose access list denies you
`readattr`. A folder that `lstat` cannot check, such as one whose access list denies you `readattr`,
stops it too: its list cannot be read either, so it fails the folder checks. Such a stop says that
nothing was deleted, exits 1, and names that folder or the token file and the commands that let it
check again: on a folder that cannot be opened or searched, `chmod -N` and then `chmod 700`, with
`chflags nouchg,nouappnd` first if it is locked; on a folder that `lstat` cannot check, which may be
a link, `chmod -h -N` and then `chmod -h 700`; on the token file, `chmod -h -N`; for launch files it
cannot check, `chmod -h -N` on the label's launch folder and on each file directly in it, which
also clears an entry the folder would pass on to a tombstone written in it, with
`chflags -h nouchg,nouappnd` on the folder first if it is locked. Where `chmod -h -N` says
Permission denied, the entry's mode may deny you read, which `chmod -h 600` or `chmod -h 700`
clears, or its own access list keeps you out too; when `readlink` shows the entry is no link, plain
`chmod -N` clears that list, and otherwise the text says to move the entry aside. A rerun stops on
an entry that stays. The read-back stop starts with the writer's refusal of the file it could not
write, then names these commands. When that refusal is a full disk, the text says that no lock or
permission command helps and that space must be freed first. A
rerun after those commands goes on with the remove: it finishes, stops on the next entry it cannot
check or delete with that entry's text, or, when nothing of the label is left, says that no account
is labelled so. When the folder checks refuse `tokens/`, `launch/` or the label's launch folder for
another reason, such as a link, a file, another user's folder, one wider than 0700 or a `launch/`
that cannot be searched, the remove also stops before it writes or deletes anything, with the
writer's refusal, so a `folder` account keeps its links. So does a lease file that cannot be read.
So does a launch file of another label's open pick in the label's launch folder, such as one that a
renamed `login` account's pick left there (Renaming, below), that may hold a token: one whose bytes
are not exactly what the tool writes for a tombstone of the label or for a pick of a `login` account
under the label, with no top-level key but the caller settings keys and `disableAllHooks` set to
`false` and no name that a caller's `env` may not hold, so that a repeated key, another text
encoding, a zero byte or other spacing stops it; one that holds the label's token in a key or a
string; one that cannot be read; and any such file while the token file is there but cannot be
read. The file's keys and strings are compared with the label's own token, with every other token
file's token, and with the shape of a token (the scrubber's token pass), so another account's
token under an allowed name, or the label's in another form, such as base64 or split across two
values, stops it too while a part of it keeps a token's shape; a token cut so that no part does is
not found. With no account left, a run that removes nothing but leaves another account's open
pick files as written says that nothing of the label was left to remove, and only a run that
removed something says "Removed what was left". `remove` never changes the launch file of another account's open pick, so
that stop names each such file, says that nothing was deleted, and says to run
`agent-balancer remove <label>` again once that pick's lease ends, with the lease length in minutes
from `picker.leaseMinutes`: the file then counts as one of the label's own, and the rerun clears it
as (a) below does. The text gives the lease length counted from the pick, not the time left, so a
pick dated ahead by a clock set back outlasts it.
When the label has leases, a lease file or a `state/` folder in which the writer could not save it,
such as a locked one, stops it before it deletes anything too, with the writer's refusal for it, and
a `folder` account keeps its links there as well. That check makes and deletes an empty file in
`state/`, and where it cannot delete that file, its text names it. So a refusal the check can see
never comes after the token file is deleted; (e) says what a save that fails anyway says. When the
label holds a stored reading, or a file of yours there that cannot be read now, a `state/readings`
folder or a reading file in which the writer could not delete it, such as a folder at 0500 or a
locked file, stops it before it deletes anything too, with the writer's refusal for it and `Nothing
was deleted.`; that check makes and deletes an empty file in `state/readings`, which its text names
where it cannot delete it, and (e) says what a delete that fails anyway says. Each of
the writer's folder refusals that names a `chmod` names `chflags nouchg,nouappnd` first on the
folder that `chmod` changes, if it is locked, since a lock or an append-only flag keeps `chmod` from
changing it (section 13), except one that comes only after the tool made an entry in that folder,
which a lock prevents: the one for a folder whose new entries take an access list that keeps the
tool out, which names `chmod -N` alone. An append-only flag does not prevent that entry, but
deleting it fails there first, with a refusal that names `chflags`, so that refusal never meets an
append-only folder. The refusal for a folder in which a probe folder cannot be locked names
`chflags nouchg,nouappnd` first too, since an append-only folder can meet it. A rerun with
no config entry left also goes ahead while such a file is there, and stops on it. Then it works in
this order: (a) a launch file of another label's open pick is left as its pick wrote it, any other
launch file of the label that a session record names, or whose lease has not ended, or any such
launch file when the records cannot be read cleanly, is overwritten with a tombstone, and every
other launch file of the label is deleted; (b) the launch files are listed again and (a)
is repeated for any file a `pick` wrote meanwhile; (c) every remaining file is read back, and the
remove stops when one still holds a token or when a launch file that (a) could not overwrite is
still there, whatever it holds, where a launch file of the label's own holds none only while its
bytes are exactly a tombstone's and one of another label's open pick is checked again as before (a),
or, with the text of the check before any delete, when a launch file it cannot check is there, such
as a tombstone that took an access list from its folder; a launch
file that (a) could not overwrite or delete, as a lock or an append-only flag on the label's launch
folder or on the file, an access list entry that denies you `delete_child` on the folder or `delete`
on the file, or a folder at 0500 makes it, is still there, and the text of that stop says what it
kept and names `chflags -h nouchg,nouappnd` first on the folder and on each file directly in it that
is locked, then `chmod -h -N` and `chmod -h 700` on the folder and `chmod -h -N` on each file
directly in it, after which a rerun clears the file; where `chmod -h -N` says Permission denied on a
file, the text ends by saying the mode or the file's own list keeps you out and what clears each;
(d) the writer's leftover temporary files in `tokens/` and `tokens/<label>.json` are deleted, and
when the token file is still there, such as a locked one or one whose access list denies you
`delete`, the remove stops, and its text names the token file and says to run `chmod -h -N` and
`chmod -h 700` on `tokens/` and `chmod -N` on the file, which `lstat` showed is a regular
file of yours, with `chflags -h nouchg,nouappnd` first on either of them that is locked; when it
can no longer check the token file or `tokens/` by then, it stops with the text of the check before
any delete; (e) the stored reading is deleted; a stored reading still there after its delete, as
after a change to `state/readings` made since its check, stops it, so it keeps the leases and the
config entry until a rerun deletes the reading, with the readings folder named and
`agent-balancer remove <label>` to run again once the reading can be deleted; (f) the config entry
is deleted, still under the pick lock, and a config save that refuses, such as while another folder
account's folder is wider than 0700, stops the remove with the leases kept, so the account it keeps
still counts its open picks, and with a text that says what it deleted and kept by then, such as the
token file and the account, and to run `agent-balancer remove <label>` again once the registry can
be saved; (g) the label's leases are dropped last, and a lease save that fails after its check
passed, such as on a full disk or after a change to `state/` made since the check, stops the remove
there with a text that says what it deleted by then, such as the token file and the account, that
the label's open picks stay in `~/.agent-balancer/state/leases.json`, where an account labelled
`<label>` counts them until they end on their own within the lease time (`picker.leaseMinutes`),
and that while no account has taken the label, a rerun of `agent-balancer remove <label>` once the
lease file can be saved drops them sooner. An account that takes the label with a reading older than
those leases, as by a rename, counts them until it is read again (7.2 rule 7). The rebuild that
follows writes the `account_removed` event. A stop after the reading's delete, at a config save that
refuses or at the lease save, runs
the status rebuild with that reading marked as dropped before the remove exits 1, so no later
rebuild records `limit_cleared` for the limit it showed (6.3) and the next probe reads the account
anew. A `folder` account that was linked has its links forgotten just before (a) (5.1), so each
stop from (a) to (f) also says that they were forgotten and that `agent-balancer link <label>`
records them again. Stop (g) is the exception: the registry no longer holds the account, so for a
`folder` account it says instead, as a remove that finishes does, that the folder stays, with the
account's chats, and the links in it when some were listed, that its login stays too, and that
deleting the folder deletes those chats, unless `projects` in it is a link, which leads to where the
chats lie. It names no folder that is gone. An account that shares its sessions stops sharing right before its links
are forgotten: the remove takes the sessions link out and puts the account's own folder back (5.1).
A session that `off` waits for (section 8), a session record that cannot be read or a `links.json`
that cannot be read stops it there, before it changes anything. Each stop from (a) to (f) then also
says that the account no longer shares its sessions and that
`agent-balancer share-sessions <label> on` shares them again. Three sessions links stay: one in an
account folder that the folder checks refuse, which it only forgets, one that `links.json` does
not list, and one that took the place of the tool's own link, which it forgets and leaves, so
`links.json` no longer lists it either. The remove, and each stop after that, then says that the
link stays and that chats in that folder still share the sessions it leads to until you end those
chats and delete the link. A remove
that finishes also names
each folder that stays set aside, and says which chats still reach each other while another account
shares. A stop at (c) or (d) keeps the leases, so a rerun still keeps a recent
pick's file as a tombstone, and its text says it kept the token file or the config entry only when
that one is there. The texts name no command that clears a lock a program
set on an entry whose access list denies you `readattr`: `chflags` cannot check that entry, and
`chmod` cannot change it while it is locked, so both fail on it, and the remove stops on it again
until the lock is gone. A crash after any step leaves a state that `remove <label>` finishes on a
rerun, also when the config entry is already gone, and `doctor` lists a token file that has no
account. A tombstone is valid JSON, mode 0600, in the launch file's shape, with the
token variable set to the literal `invalid` and no other secret: a session that reads it fails to
sign in instead of falling back to the stored login. The read-back, a token save and `uninstall`
take a file for a tombstone only while its bytes are exactly what the tool writes for one, so a file
that only reads as one, such as one with another credential name beside the token variable, may
hold a token. This keeps a launch file in place while any
session record names it, live or not, and still leaves no file holding the old token; upkeep deletes
a tombstone once no record names it and it is older than `picker.leaseMinutes`. `remove` says the
same about the token living on. For a label with no token file, a launch file that a record names and
that is exactly a pick's, with no token and no credential name, stays as the pick wrote it, because a
tombstone would stop a restarted session of a folder or login account from signing in on its own
login. A label with a token file changes nothing. `remove` on any kind also deletes that label's launch files, leases
and stored reading, so a label added again never inherits them. `remove` on a `folder` account never
deletes the folder. Every overwrite and delete goes through the no-follow writer and touches only a
regular file owned by the user named `l-<8 hex>.json` directly under `launch/<label>/` (or the token
file directly under `tokens/`). Any other entry, a link included, is skipped, not followed, and
counted in the output; a name of a launch file's shape that `lstat` cannot check is not among them,
since the remove stops on it. The writer's own leftover temporary files in `tokens/` and in that
label's launch folder are deleted and read back; any that could not be deleted are counted in the
output.

Leftover temporary files: the no-follow writer writes each file whole to a `.tmp-<16 hex>` name and
renames it into place, so a process killed between the two leaves that temporary file, which can
hold a whole token. The writer makes that file with its exclusive lock taken in the same call and
holds the lock until after the rename, so a process that ended leaves it unlocked (4A.6).
Every writer of `tokens/` and `launch/` holds the pick lock, so under that lock
such a file belongs to no write in progress. `remove`, a token replace and the launch file upkeep
(on `pick` and `refresh`) delete the ones in `tokens/` and in the launch folders: only names of that
shape that are regular files owned by the user, directly in the folder, through the no-follow
writer. A write that stops, at its write, its rename or the clear of its new file's access list,
deletes its temporary file; when that delete fails too, as an append-only flag or an access list
entry that denies you `delete_child` on the folder, or one the folder passes on to the file that
denies you `delete`, makes it, its error names the file by its path, says that it may hold the
token for a token file or a token account's launch file, names the commands that let the tool
delete it (`chflags -h nouchg,nouappnd` first on the folder and on the file if either is locked,
then `chmod -h -N` and `chmod -h 700` on the folder, and on the file `chmod -h -N`, with the
sentence for where that says Permission denied) and, for such a file, `refresh`,
whose upkeep deletes it once
they have run. The clear comes before the first byte, so the error of a write that stops there says
instead that the file is empty, with the same commands. `pick`, `run` and `login` print that error
whole and exit 1. `refresh` names each one in `tokens/` or a label's launch folder that its upkeep
could not delete and that holds a byte, and each name of that shape there that `lstat` cannot
check, by its path, with the same commands, and still exits 0. When its upkeep does not run, as
when another command holds the pick lock past a 5 second wait, the lock file does not open or the
lease file cannot be read, `refresh` deletes nothing, says so with the cause and its fix, and names
each one that holds a byte as `doctor` reads them, with the commands for one a delete would fail
on, and each name of that shape that `lstat` cannot check, with the same commands. `doctor` names each one that holds a byte and that a delete would fail on, by its path, with
the same commands, and exits 1; it counts the others that hold a byte, which the next upkeep
deletes. A name of that shape that `lstat` cannot check is neither counted nor deleted: `doctor`
names it in the access list line of an entry it cannot check, and exits 1. A token save names
each one it could not delete in `tokens/` or the label's launch folder, and each name of that shape
there that `lstat` cannot check, by its path, and `login` exits 1 (Replacing, above). A `login`
checks, under the pick lock and right before it writes the token file, that the registry still
holds the label as a token account, and writes nothing when it does not, so a `login` that a
`remove` overtook leaves no token behind.

Renaming: `config set <label> label <new>` refuses on a token account, exits 1 and writes nothing,
because its token file and launch files carry the label; remove the account and add it again under
the new label. It refuses on a folder account the same way, because the account's folder is named
for the label: "A folder account cannot be renamed: its folder is named for the label. Nothing was
changed." On a `login` account it changes the label in the registry and, under the pick lock and
both labels' probe locks (6.3), moves what the tool keeps for the account under its label: its
stored reading goes to the new label, where it replaces a reading stored there before (none is left
there when the account has none), and none stays under the old label, so the account is judged by
its own newest reading or by none, a rename back included; and its open leases go to the new label,
so a pick made before the rename counts for the account (7.2 rule 7). It runs in three steps. (1)
Before the registry save, it reads the reading and the leases: a reading file that it cannot read
stops it before it changes anything, and it prints the reader's refusal, such as `Refused to read
main.json: it is not a regular file.` for a folder where `main.json` belongs. Then come the checks
that can refuse a later step: those of `state/` and `state/leases.json` when the account has leases,
and those of `state/readings` and both labels' reading files when either label holds a reading. Then
it saves the reading under the new label, writes each open lease of the account again under the new
label with the same id, the old entries staying, and deletes the old label's reading. A refusal or a
failure at any of these takes back what the rename wrote, as far as it can, and exits 1 with the
text of what refused, which names its folder or file, and `The label was not changed.`: a lease file
that cannot be written, as with `state/` at 0500, or a reading that cannot be deleted, as with
`state/readings` at 0500, changes nothing, and the account and its open leases stay under the old
label. (2) The registry save. A save that refuses, such as while another folder account's folder is
wider than 0700, takes back the copies under the new label and, since the old label's reading is
gone by then, runs the status rebuild with that reading marked as dropped before it exits 1, so no
later rebuild records `limit_cleared` for it (6.3): the account keeps its label and its open leases,
and the next probe reads it anew. When a copy cannot be taken back, its text adds `The label was not
changed.` after the refusal, then names each copy left, as a refusal in (1) does. (3) After the
save, it drops the old label's lease entries. When that fails, as on a full disk, the rename stays
saved and every open lease still counts for the new label: `config set` prints the change, then
exits 1 with the failure and a text that says the label changed and that the old entries in
`~/.agent-balancer/state/leases.json` were not dropped; while those leases count, an account that
takes the old label counts them too, which fails closed for it. What an undo cannot take back is a
reading or a lease entry under the new label, which no account holds, and a refusal in (1) or (2)
names each in its text: `add`, `init` and a rename onto that label delete such a reading before an
account starts on it, the lease entries count for an account that takes that label, which fails
closed for it, for as long as 7.2 rule 7 counts a lease, and `remove <label>`
deletes both. A launch file that a pick made before the
rename stays where it was written while its lease is open, and a session started from it keeps the
old label in its environment. A token saved later under the old label is never written into such
a file, which carries none (Replacing, above). `remove <old label>`, whatever kind of account it
removes, leaves such a file as its pick wrote it, byte for byte and with no token variable added,
while its lease is open, so a session that starts from it still runs on the renamed account; it
clears the label's own launch files as before (Removing, above), and upkeep deletes the file once
its lease has ended and no session record names it (4A.6); a `remove <old label>` after the lease
has ended clears it as one of the label's own. It leaves the file only while its bytes are exactly
the bytes a pick under that label writes, or a tombstone's for that label: a file there that may
hold a token, such as one with a credential name, a repeated key, another text encoding, a zero
byte or the label's token, stops the remove at the first check, before it changes anything, with
the token file, the account and a `folder` account's links kept, and one changed after that check
stops it at the read-back (Removing, (c)). While such a file is there, a `remove <old label>` with
no account left under that label still goes ahead, leaves the file, and says again that it removed
what was left of the label. The account's history lines follow its
`accountKey` (10.4), and an account added later under the old label starts with no reading, no
lease and none of those lines.

Where a token may be: the token file, the launch files of that label, and nowhere else, except a
writer's temporary file that a write killed before its rename leaves in `tokens/` or
`launch/<label>/`, or one that a write that stopped could not delete, which its error names; the
next `remove`, token replace or upkeep pass deletes it under the pick lock once it can (Leftover
temporary files, above). Not in
stdout or stderr, not in `status`, `events`, `history`, `picks.log` or the log, not in an argument
or an environment the tool builds, not in the app. The safety script enforces the source rule: the
Claude Code token variable name and any path under `tokens/` or `launch/` appear only in the
`Tokens` and `Launch` modules. Other modules (`Remove`, `Uninstall`, `Doctor`) reach those folders
only through calls those two modules offer (delete, count, has-lease, and the access list and
temporary file lines `doctor` and `refresh` print, which those two modules write) and build no path
into them.
Both folders are marked as excluded from backups: the Paths writer sets the
`com.apple.metadata:com_apple_backup_excludeItem` attribute on the folder handle before the first
file lands in it. An access list counts as much as a mode here: a token file or a launch file
takes no entry from its folder that lets another user or group in, since the writer clears such
an entry on the new file before the token is written to it, and `tokens/`, `launch/`, a label's
launch folder or the data folder with such an entry, or with a list that cannot be read, is
refused, so no token is saved or written into it, and a token file in a refused folder is not
used (section 13).

### 4A.5 Checks per kind at pick time (fail closed)

| Kind | `pick` returns a recipe only when |
|---|---|
| `login` | `auth status` shows the default folder logged in as the configured email and plan |
| `token` | The token file exists, is a regular file owned by the user with mode 0600 and an access list that lets no other user or group in (section 13), holds a token that parses, and its last probe did not end in an auth error. While its probe's `login_rejected` stands and the status has seen its latest reading (only a probe that works stores a newer one), it is skipped as `login rejected` before any probe, even on a fresh reading. `pick` and `run` read the rejection again under the pick lock right before they decide, `pick` after its sign-in checks there, and `pick` also skips the account when its own probe, still running at its deadline, ends with an auth error before the pick decides (6.4). A rejection whose command has not finished its status rebuild by then is not seen, except a token account's rejection that `refresh` keeps as its probe answers (6.4), nor is the pick's own probe while it still runs. The rejection ends once the status sees a stored reading newer than the time the rejection is dated to (section 4), or, when the rebuild has no stored reading it can read and decode, records a probe that works with a newer reading (a `refresh` probes it again, 6.2, and so does `login` when it saves a new token). A `login` that saves a new token also ends a rejection recorded before the save once its first check of that token works, whatever the reading times: in the status rebuild that records that check, or, when that rebuild is skipped at its 30 second wait for the history lock, saves no `state/current.json` or fails, at the first later rebuild that saves the file. Each rejection a rebuild records, and each one `refresh` keeps, carries the stamp of the token file the label had when its probe ran (the file's number, modification time and change time from one `lstat`, never its content), and each stored reading the stamp of the token file its probe ran with. Every token save writes a new file, so a new token never has the stamp of an earlier one, and a rebuild that reads a stored reading made with the token file the label has now ends a rejection recorded for another stamp, in `state/current.json` and in `state/token-rejections.json`: the probe that stored that reading ran after every probe of an earlier token. A move, like any other change to the file, sets its change time, which no ordinary call puts back, so a token file moved away and back has a new stamp, and a reading made before the move ends no rejection recorded after it. A rejection of the token the label has now, recorded after the first check by any probe, keeps that token's stamp and stands, whatever the clock read. A stamp that is not known ends nothing: a rejection an earlier version recorded, a token file `lstat` cannot check, or a stored reading that cannot be read or was made before its token file last changed. So a rejection dated to a reading stored while the wall clock ran ahead keeps the token out, once the clock is set right, until the clock passes that time, even when the token works again; a `login` with a new token whose first check works brings the account back at the next rebuild that saves `state/current.json`. Otherwise the order of probes is judged by reading times, and no rebuild moves a standing rejection's time back, so neither a reading file put back in an older form nor an older working probe whose rebuild lands late after the wall clock is set back ends it while the stored reading can be read. Two routes remain. With the wall clock set back before a rejection, a reading or a working probe from before the step that no rebuild had seen can look newer than the rejection, when the stored reading cannot be read at the rebuild that records the rejection or at that probe's own late rebuild. And a process that runs as the user can write a reading newer than the rejection, or hide one no rebuild had seen while the rejection is recorded and put it back later (T16). A `state/current.json` that cannot be read, is of another schema version or is unsound counts as no rejection; a `state/token-rejections.json` that is there but cannot be read as one counts as a rejection of every token account, no rebuild writes over it, and `status` (its `banner` in `status --json`, and so the menu) and `doctor` name it with its fix, as `run` does when it refuses a token account (section 13). A rejection that only the durable file keeps, such as one a working probe dated before it, after a clock set back, does not end, shows in the status as `login_rejected` on the account's row, as `pick` and `run` hold it, until a probe stores a reading newer than the rejection or a new token or sign-in comes |
| `folder` | `verify` passes (5.7): every link that `link` recorded is intact and no hook entry in the hook record is gone. A broken sessions link is no failure (5.7). A folder account must be linked, always: a never-linked folder is refused with the reason `not linked`, because a folder without the shared settings runs with no hooks. A user with nothing to share still runs `link` once; it records an empty manifest |

`init` always writes the hook record of the default folder, empty when there are no hooks. A
`login` or `token` account is refused with `settings_changed` when a recorded hook is later gone
or changed, or hooks are switched off: by the `disableAllHooks` flag, or by a name in the file's
`env` that 4A.3 rule 6 counts as hooks off. Recording the hooks again cannot switch them back on, so
while hooks are off the text names the flag or each such name (three at most, then how many more),
the settings file by path and, for a name, its `env` key, says to remove it and then to run
`agent-balancer doctor`, and never names `link --accept-source-change`: "Hooks are off:
`disableAllHooks` is set in `~/.claude/settings.json`. Remove it from that file, then run
`agent-balancer doctor` in Terminal." A cause of `env` names alone opens "Hooks may be off:". That
text comes before the others of this section, a missing record's included. `doctor` passes what it
read to the status rebuild, and so does `link --accept-source-change` when it finds nothing to
accept, so once the setting is gone either one clears the text from the status and the menu with
no `pick` or `verify` between. `doctor` also passes the sign-in check of each `login` and `folder` account, so
an account that is signed out is not recorded as recovered. Until a reader (`pick`, `verify` or `doctor`) runs, two states show
no hooks-off text: the status after `init` with hooks off, since `init` records the hooks it read
and passes no issue, and a `state/current.json` an earlier version wrote, which shows the settings
text that names `link --accept-source-change`. A stored cause that names something the settings
read never gives is dropped, and its issue stays, so the status shows that settings text too.
A settings file that cannot be read as Claude Code reads it is refused the same way, with the kind
`unreadable` and the code `settings_changed`: it does not parse, it has a comma before a closing
brace or bracket, or it repeats a key that the check reads (`hooks`, `env`, `disableAllHooks` or
`apiKeyHelper` at the top level, or any key inside `hooks` or `env`), of which Claude Code keeps the
last value where the parser keeps the first. The text names the file by path, never a piece of it,
says to fix the file and then to run `agent-balancer doctor`, and never names `link
--accept-source-change`, which reads the same file and refuses with the same text.
Every account, a `folder` account included, is refused with `key_in_settings` while the file carries
`apiKeyHelper`, or a credential name of 4A.3 rule 2 or `CLAUDE_CONFIG_DIR` in its `env`. After
`init`, a missing or
unreadable record fails these
accounts too, with `settings_changed` and the text "Hook record missing. Run
`agent-balancer link --accept-source-change` in Terminal." A record that holds a fingerprint or
command hash other than 64 lowercase hex digits counts as unreadable, so no other value of it is
ever printed.

`run` runs the `login` and `token` checks above without the reading check, and it never opens the
default folder's `settings.json`. It takes the settings checks from the verdict a reader saved
(`state/settings-seen.json`): the hook entries, whether hooks are off (the flag or such an `env`
name) and, when they are, which (the flag, and such `env` names, never a value), whether the
settings carry a key, the cause of a file that cannot be read when it is a `hooks` key of the wrong
shape, and the stamp of the file (device, inode, size, modification time and change time, for the
path and for what it resolves to). `init`, `doctor`, `pick`, `verify` and `link
--accept-source-change` save it, only when the stamp is the same before and after their read; they
are the only readers of the file (rule 3). `run` stats the file, never opens it, and compares the
stamp, the number of the disk apart, which can change at a restart, and the live hook record. It
refuses with `settings_changed` and the text "Settings changed since the last check. Run
`agent-balancer doctor` in Terminal." when the verdict is missing, unreadable, malformed or older
than the file's stamp, or when the stamp cannot be taken. A verdict that says hooks are off and does
not name what switches them off, as one an earlier version saved, counts as missing, and so does one
whose cause does not match its flag or names something the settings read never gives; one that names
them refuses with the text above that names them. A verdict of an earlier schema counts as missing,
so after an update that changes what counts as hooks off, `run` and `link <label>` refuse with that
text until a reader saves the verdict again. When the save fails, as with a locked
`state/settings-seen.json`, `pick` and `verify` go on without saying so, and `doctor` exits 1 with
the cause, which names the file, and says that only `run` and `link` are held up. A settings path
that no reader can make usable gets a text that names the fix, since running `doctor` alone cannot
clear it: a link that goes nowhere (a link to nothing, or a loop) refuses with "The default folder's
settings file is a link that goes nowhere. Repair the link or remove it, then run `agent-balancer
doctor` in Terminal.", and a folder or special file there with "The default folder's settings file
is not a file. Replace it with a file or remove it, then run `agent-balancer doctor` in Terminal." A
hook record that is missing or changed gives the texts above. Every account is refused with
`key_in_settings` when the verdict says the settings carry a key. A change time cannot be put back
by an ordinary call, so a same-size edit with the modification time restored still refuses. Every
settings edit therefore makes `run` refuse until a reader records it again.

`pick --full-login` offers only `login` and `folder` accounts, for a session that needs
connectors, Remote Control or the claude.ai skills. Without it every kind competes on the picker
rules of section 7.

### 4A.6 Readings and in-use under each kind

- **Probe:** one probe per account under any kind. `login`: the 6.2 probe as written. `token`:
  the same plus `--settings <token file>`. `folder`: the same with `CLAUDE_CONFIG_DIR` in the
  child's environment.
- **Fable:** a Fable request adds the window `seven_day_overage_included`, which is the Fable
  weekly meter. A Fable probe reads it, and `fable.probe` is true by default. One costs roughly 20
  to 35 cents as the CLI prints it, so it runs once a day per account, before a Fable pick whose
  Fable reading is older than that, or when all-models use has risen by
  `fable.recheckAfterWeeklyRisePercent` (default 5) since the reading, or when the Fable window
  has reset. The age, rise and reset rechecks wait at least 10 minutes after the last Fable probe
  counted as tried, so a failing probe is not repeated on every pick, and a Fable pick asks again
  10 minutes after a failed try when the reading is a day old or none is stored. A try that
  worked and named no Fable window counts as the answer of that day, so no pick asks again before
  the day has passed. A try that failed because it names usage credits or the plan is kept in the
  reading (`fableCheck`), and a Fable pick leaves that account out with the reason that no Fable
  reading came back until a check gives one; it too is asked again only after a day. A Fable reply
  that shows less use is held (7.4), and the next probe after it is due once 5 minutes have
  passed, in `refresh` too, so a reset of the Fable limit alone does not wait for another day. An
  early reset of the week that drops the Fable reading makes one due at once (7.4), without
  waiting for the day or for the 10 minutes. A Fable probe counts as tried only once its command
  takes its result (6.2). One still
  running when its pick
  rebuilds the status, or when its command's process ends, as when the menu ends a `refresh`, is
  not counted, and neither is one whose reading or time a file error keeps from being saved: it
  runs again at the next Fable pick, and at the next `refresh` once a day has passed since the
  last one counted, or once 5 minutes have passed since a held low reply. A pick for another
  model, or for one the tool cannot place (7.2 rule 4), runs
  no Fable probe at all, and a Fable pick runs none for an account that may take no Fable launch,
  because it skips that account whatever its Fable reading says; `refresh` runs one once a day by
  that count, one 5 minutes after a held low reply, and one more after an early reset of the week
  that drops the Fable reading. A Fable
  probe has its own budget and timeout, `fable.probeBudgetUsd` (default 0.50) and
  `fable.probeTimeoutSeconds` (default 20), set from the check recorded in 6.2, because a
  cold Fable probe costs more than the 0.05 cap of the plain probe and a cap below the cold cost
  still spends it and returns no reading. The estimate of 7.4 is the fallback for an account with
  no Fable reading, or with `fable.probe` switched off.
- **In use:** a session counts toward the account named by the launch file in its saved flags. A
  session in the default folder with no launch file counts toward the `login` account. A session
  in an account folder counts toward that folder's account. In a `sessions/` folder that accounts
  share, a session counts once, toward the account that holds it (section 8).
- **Launch file upkeep:** `pick` and `refresh` run it under the pick lock, so it never removes the
  file of a pick in progress. Before it removes any launch file, it rewrites each live launch
  file of a token label that holds a token other than the label's token file, by the rule of a
  token replace, so a `login` that ended after its save leaves no old token behind. It writes
  only a file that holds another token, and a file it cannot rewrite stays as it is and stops no
  pick or refresh.
  The tool reads session records (section 8) and works from one of two cases.
  - Records read cleanly: a launch file is deleted only when no record names it, no open lease
    holds it and it is older than `picker.leaseMinutes`. A launch file that any record names is
    kept for as long as that record exists, whatever the session's state (running, sleeping,
    finished or failed); a background session's launch file is named in its job record
    (`respawnFlags`), a foreground session's record names none. A lease that ended without a
    launch leaves a file no record names, so it goes.
  - A record cannot be opened or read, is not a regular file, or is over 1 MiB: only files older
    than `launch.keepDays` (default 35) are deleted, and `inUse` is `unknown`.

  Clock: both cases judge a file's age, and which leases are open, at the earlier of the clock and
  the newest time the tool recorded before the command began: the latest lease in
  `state/leases.json`, open or not, and the latest stored reading's `readAt`. A time in a file's
  metadata, which the user can set, never counts. So the first pass after a clock moved forward
  ends no lease and ages no file by the move: a launch file whose lease or file time is recent by
  that time stays, past `picker.leaseMinutes` and past `launch.keepDays` alike. Once the tool
  records a time after the move, ages count from that time, and a later pass deletes such a file
  once it is old by it. A clock that moved back is used as it is: a file dated ahead of it stays
  until the clock passes that time, and a lease dated ahead of it stays open while it is within
  `picker.leaseMinutes` (7.2). The tool cannot tell a forward move from time that passed since it
  last recorded one, so every pass, with a steady clock too, judges at the newest time recorded
  before it began, never later than the clock: a launch file whose lease ended after that time
  stays until the tool records a newer time and a later pass judges by it. With nothing recorded
  yet, the clock alone judges.

  A removal touches only a regular file owned by the user, named `l-<8 hex>.json`, directly under
  `launch/<label>/`, through the no-follow writer; a link planted there is neither followed nor
  deleted. In both cases the pass also deletes the writer's leftover temporary files in `tokens/`
  and in each launch folder (Leftover temporary files, 4A.4), and `refresh` runs it even when no
  account is set up. What a respawned background session does when its launch file is gone was
  never measured, so the worst case is assumed (it runs on the stored login with no error), which
  is why a named file is never deleted. Whether a running or sleeping session re-reads a rewritten
  launch file is also unmeasured: a wake did not restart the process, so a session keeps the token
  it started with until its process restarts.
- **Data folder upkeep:** the same pass also deletes the writer's leftover temporary files
  (`.tmp-<16 hex>`) in the other folders a writer of the tool's owns: the data folder itself
  (from a save of `config.json` or `links.json`), `state/`, `state/readings/`, `state/history/`,
  `backups/`, `logs/` and `locks/` (where the check before a `login` sign-in makes one and deletes
  it), and each folder in `engines/codex/` whose name can be a label, `engines/codex/<label>/`
  (from the tool's write of `config.toml`): a Codex folder account's folder, and also one no
  account uses, where the pass takes such a file of the tool's and nothing else. Not every writer
  of those folders holds the pick lock, so the pass tells a file
  of a write in progress by the file's own lock: every write takes an exclusive lock on its
  temporary file in the call that makes it and holds it until after its rename, and the pass
  deletes a file only when it takes that lock without waiting, on a handle opened without
  following a link. A held lock keeps the file at any age, so a write stopped or stalled for any
  length of time keeps its file and then finishes; a process that ended holds no lock, so its
  file goes. A volume that refuses locks keeps every such file, since the pass cannot lock one
  there; the writer makes its file there without the lock. A file also goes only once it was last
  written at least 60 seconds before the time the pass judges ages at (the clock rule above), to
  the full precision of the file's time, which also covers the instant between a file's making
  and its lock; a younger one stays, and one dated ahead of that time stays until that time is
  60 seconds past it. In a folder in `engines/codex/`, which Codex shares, a file goes only
  while its bytes, read on that handle, are the start of the `config.toml` text the tool writes
  there, so another program's file of that name shape stays, even one of the same size. An empty
  one stays too, since no byte shows whose it is, so one that a write of the tool's left before
  its first byte stays for the person to delete; it holds nothing. The pass also keeps the newest 5
  damaged-event copies (`state/events-damaged-*.jsonl`, 10.3) and the newest 5 config backups
  (`backups/config-*.json`) and deletes the rest: newest by the second each was last written, and
  within one second by name, a longer one or at the same length a greater one, which for backups
  is the one its writer numbered later and for damaged-event copies follows their random tag.
  Each of these deletes takes only a regular file owned by the user that no other name links to,
  directly in its folder, with the name shape its writer gives there, through the no-follow
  writer. A symbolic link or a folder of such a name, or a file with another hard link, is
  neither followed, counted nor deleted, a folder of the pass that is a link is not opened, and
  nothing under `accounts/`, `probe/`, a folder inside a folder in `engines/codex/` or a
  vendor's own folder is touched.
- **Trust and messages:** `login` and `token` sessions share the default folder, so a project
  trusted once is trusted for all of them and messages between their sessions work. Each `folder`
  account keeps a trust list of its own, to which 5.8 copies a folder's trust. Its sessions and
  those of another account message each other only while it shares its sessions (5.1); without that
  it needs the file-only reports of 5.2.

### 4A.7 What ships for other people's Claude

1. **A skill file**, `skill/agent-balancer/SKILL.md`, in the repo and in the Homebrew share
   folder. It has front matter with a name and a one-sentence description. It tells a user's
   Claude to read with `status --json --cached`, to run `pick --json` before every launch with the
   same `--model` its launch line carries, or none, to apply `env` and `args` (or the typed strings)
   the same way for every account, to run `trust ensure` before a `claude --bg` launch, to give its own
   settings to `pick --settings` and never to `claude`, never to branch on `kind`, never to open a
   launch file, and to use `--full-login` when a session needs connectors. A test greps for each
   of those commands and rules, and the banned-string check covers the file. The README gives the
   one line that links it into the user's skills folder (slice 11). The tool itself never writes
   inside `~/.claude`.
2. **Versioned JSON output.** `schemaVersion` fields, the golden-output tests and
   `docs/CONTRACT.md`, the public copy of section 16: both kinds of caller, the exit codes,
   `--exclude`, `--full-login`, the fields stable in schema version 1, `events` and `history`, and
   the rule that information is not authority. It says `configDir` is not a contract field and
   names no orchestrator, guard or client.
3. **A deny-rule snippet** in the Limits section of `docs/GUIDE.md`: permission deny rules for
   `~/.agent-balancer/tokens/` and `~/.agent-balancer/launch/`, for the user to paste into their
   own Claude Code settings. The tool never writes it. It narrows threat T26 and is advisory
   against code that runs as the user.

An optional steering hook, JSON Schema files and a Homebrew cask are parked for a later release.

## 5. Account folders, shared config and guarded launch

### 5.1 Folder layout

Root is `~/.agent-balancer/`, outside `~/.claude`. The shared source is the config key
`sharedSource`, default `~/.claude`, which the tool only reads.

| Piece | Shared or per account | How | Who makes it | Consent |
|---|---|---|---|---|
| Account folder `~/.agent-balancer/accounts/<label>/.claude` | per account | empty folder; the inner name `.claude` is deliberate so path rules written for Claude settings apply to its `settings.json` | `agent-balancer add <label> --kind folder` | the user runs `add`; the tool prints the login step and never logs in |
| Login (Keychain entry keyed to the folder) | per account | not touched by the tool | the user | the user's own `/login` |
| `.claude.json`, `daemon/`, `jobs/`, `session-env/`, `backups/`, `projects/`, `plugins/`, `stats-cache.json` | per account, never linked or copied | Claude Code makes them as it runs | Claude Code | none; trust lives in `.claude.json`, which the tool never opens: Claude Code itself reports and records it (5.8) |
| `sessions/` | per account until `share-sessions <label> on`, then shared | one-hop folder symlink to the real path of the default folder's `sessions/`; the account's own folder stays beside it under another name and comes back with `off` (Shared sessions, below) | Claude Code makes the folder, and `agent-balancer share-sessions <label> on` the link | the confirmation in the menu app, or the label typed back at a terminal, each after the sentence that says what sharing allows |
| `settings.json` | shared | one-hop symlink to the real file in `sharedSource`; a source that is itself a link is resolved to its real target first; refused if that target is not owned by the user or the destination exists | `agent-balancer link <label>` | a dry run lists every path, target and `lstat`; applying needs a terminal and the label typed back; no `--yes` flag |
| `CLAUDE.md` | shared | one-hop symlink, same checks | same | same |
| `skills/`, `agents/`, `commands/` | shared | one-hop folder symlinks, same checks | same | same |
| `rules/` | shared as an extra | one-hop folder symlink to the real path of the default folder's `rules/`, made only when that folder exists and the account has no `rules` of its own; listed in `links.json` apart from the five (`rulesLinks`), so an account without it is still linked and never refused for it | same | same: it is a line of the dry run and part of its digest |
| Hook scripts | shared by path | not in any folder; hook commands in settings use absolute paths | existing setup | none |
| Link manifest `~/.agent-balancer/links.json` | tool data | each link, its target, and the hook fingerprint of `settings.json` as `init` or `link --accept-source-change` recorded it (5.7) | `link` on apply, and `share-sessions` for the sessions link | written only on apply, and as `share-sessions` turns sharing on or off; `unlink` removes a listed path only while it is still a symlink inside a configured account folder with the recorded target (section 13), so it is reversible and never deletes a regular file |

A source that does not exist is skipped with a printed note, not refused. A `rules` link that the account keeps its own `rules` in place of counts as skipped in the summary, and a run with nothing to change names the skipped items. Running `link <label>`
again later adds links for sources that exist by then. A source that is itself a symlink is
resolved to its final target, which must be a regular file or folder owned by the user. `link`
refuses, leaving the folder as it was, when a destination exists and is not the exact intended
link, a destination parent is a link, the folder is the default folder, or the folder is not owned
by the user.

`link <label>` lists every link, its resolved target and what `lstat` shows at the destination, then
asks for the label typed back before it changes anything (`--dry-run` stops after the list). It
links whichever of `settings.json`, `CLAUDE.md`, `skills/`, `agents/` and `commands/` exist, and the
extra link to `rules/` (listed and digested like the others, never refused, never a failure when
missing: `verify`, `doctor` and the account's row in `status` and the menu warn instead), and never
anything else. A run again adds links for sources that exist by then and leaves the rest. A source
that `lstat` cannot check, as when its access list denies `readattr`, is refused and never read as
gone, and the rules link is left as it is, as it is when the source exists and cannot be used (a
file, a link that goes nowhere, another owner's). A listed link whose source is gone is no link in
place: `link` says so and exits 1, naming `link --repair`. `link --repair <label>` replaces a link
the tool made whose recorded target has moved and removes every listed one whose source is gone, its
link still standing or not, after the same typed approval. A shared item that is moved away from the
default folder stops every linked folder account until it is back, and a repair drops its link, so
the account needs a second repair when the item returns. `unlink <label>` removes a listed link only
while it is still a symlink with the recorded target, then forgets the account's entries, so the
account counts as not linked. When the record of the links cannot be saved after the links were
taken out, as on a full disk, the text says that the links are already removed and that the same
`unlink` finishes it; the order of the removal stays, because a live session stops the sessions
link. A listed path counts by its last five parts, `<data folder>/accounts/<label>/.claude/<name>`,
whatever stands above them, so a home folder with another name after a move still owns its links,
and `link --repair` replaces them. In this version `sharedSource` must be the default folder,
because the hook record covers that folder's settings; any other value makes `link` refuse. A folder
is also refused when it is a link or is not owned by the user. `remove` on a folder account deletes
the registry entry, the label's launch files and its leases (the file of a recent pick stays, as for
a token account, because a chat that starts from the pick still needs it, and upkeep deletes it once
nothing names it and the lease time has passed), forgets the label's manifest entries, and leaves
the folder as it is, except for the sessions link of an account that shares, which it takes out
(Shared sessions, below). It leaves a launch file of another account's open pick under the label,
such as one that a renamed `login` account's pick left there, as that pick wrote it, and when such a
file may hold a token at the first check it stops before it changes anything, the links included
(4A.4, Renaming); one changed after that check stops it at the read-back (4A.4, Removing (c)), with
the links forgotten as below. It forgets the entries before it deletes anything, so a stop part way
leaves an account that counts as not linked, which fails closed, and when the account was linked,
the stop's text says its links were forgotten and that `agent-balancer link <label>` records them
again. A stop after the registry save removed the account names the folder that stays instead (4A.4,
Removing (g)).

**Shared sessions.** Claude Code finds the other sessions of this Mac, to list them and to message
them, only in the `sessions/` folder of its own configuration folder. The `login` account and every
`token` account run in the default folder, so their chats reach each other. A `folder` account has
its own `sessions/`, so its chats reach only each other, until `share-sessions <label> on` puts a
link to the default folder's `sessions/` in its place. Every new account folder starts with sharing
off. A folder that kept its `sessions` link after `remove` (4A.4) is refused when its label is added
again while it may hold chats, so nobody is asked into sharing. `add --kind folder` over a folder that
a removed account left and that may hold chats checks its sign-in first, for at most 10 seconds: it
refuses another email than the one signed in there, and otherwise adds the account and says in its
first line that the earlier folder and its chats are used again. A check that fails never refuses it. With Claude Code 2.1.353 and 2.1.354, chats on two folder accounts
that shared one `sessions/` through such a link listed each other, and messages went both ways, also
between a chat and a background session.

Sharing one account joins more than two. The link leads to the folder that the `login` account and
every `token` account use, and these have no switch of their own. So a person agrees to this
sentence, here for an account labelled `lab`: "Any chat on lab, on your login account, on a token
account and on any other account that shares can then send instructions to any of the others. This
includes a chat that skips permission prompts." The window's sheet holds it (section 11), and at a
terminal `on` prints it before it asks for the label. Once sharing is on, the command prints it
again with "can now" in place of "can then". `off`, `unlink` and `remove` end the sharing of one
account, and while another still shares they say: "Chats on your login account, your token accounts
and any other account that shares still reach each other."

Which message arrives is Claude Code's own rule, the same within one account, and the tool changes
no setting for it. In checks with 2.1.353 and 2.1.354, a message from a chat that skips permission
prompts to one that asks was held for a person's approval there, and expired when nobody gave it.
Between two chats that both ask, or both skip, it was delivered. From one that asks to one that
skips it was delivered too, although Claude Code's documentation says that it is held there. Auto
mode counts as one that asks. That documentation also says
(`code.claude.com/docs/en/cross-session-messaging`):

- Messages between sessions need 2.1.224 or later. A held one expires after five minutes unless a
  setting says otherwise. In a background session with no terminal attached, that time starts only
  when a person attaches.
- A message never answers a permission question, and the chat that gets it keeps its own rules.
- `crossSessionInbound` in the settings of the chat that gets the message comes before the rule:
  `accept` takes every message, `hold` shows a notice only, and `refuse` keeps every message out.
- An app built on the Agent SDK that sets `CLAUDE_CONFIG_DIR` and leaves out the user settings can
  refuse messages from another configuration folder, from 2.1.349 on, unless that setting is
  `accept`.

`on` and `off` take the label of a Claude Code folder account. In the cases below they refuse and
change nothing. They check before `on` asks and again under their locks, and `on` looks for a
running session once more right before the account's folder moves:

- A session runs on the account or may run on it (`LiveSession.mayRun`, section 8), a background
  session whose job has ended there still has its process, or a session record cannot be read. For
  `on`, each live session listed in the account's own folder counts too, since that folder is about
  to move. Claude Code keeps a session's record by its path, so a folder that changes under a
  running session loses that record. The text names each session by its kind and the first 8
  characters of its id, never by its name. When one of them is not a background session, it adds
  that a usage check may be running and to try again in a moment, because the check runs as a
  session for a few seconds.
- `links.json` cannot be read. The readers show such a file as one that lists nothing, so `off`
  never takes that for an answer.
- For `off`: the account's `sessions` is a link that `links.json` does not list, also one that took
  the place of the tool's link. The text names it and says to end the account's chats and delete the
  link, because the account shares the sessions it leads to until then. While `links.json` still has
  an entry for the account, the text also says to run `off` again, which then puts the account's own
  folder back.
- For `on`: the default folder has no `sessions/`, which the tool never makes, or one that is not a
  folder of the user's own or that leads into this account's folder; or the account's `sessions` is
  neither a folder nor the link the tool listed. When it is a link that no list names, the text
  names it, as `off` does, and says to delete it.
- The account's folder is missing or the folder checks refuse it. `remove` still works there (4A.4).

On disk, `on` renames the account's own `sessions/` to `sessions-before-sharing` beside it and makes
the link in its place. With a folder of that name there already, the new one gets the next number,
from `sessions-before-sharing-2` on, so the newest always has the highest. `off` removes the link
while it is still the one `links.json` lists, and renames the newest folder set aside back. Neither
merges or deletes a folder or renames over another entry. A folder or a file that took the place of
the link stays as it is, and `off` says so. It also names each folder that stays set aside.

`links.json` lists the link before the account's own folder moves and before the link is made, and
forgets it after everything there is back, so no stop leaves a link that no list names. After a stop
part way the account's own folder is whole under one of its two names, and the status calls the
sharing broken (section 9). `on` then finishes the change, and `off` puts the folder back. When
Claude Code made a new `sessions/` in between, `on` sets that one aside too, and `off` leaves it in
place; the first folder then stays set aside. `on` takes `locks/pick.lock` and then
`locks/links.lock`, because `remove` and `uninstall` hold the first while they drop an account.
`off` takes `locks/links.lock`.

An account folder that stays would still lead into the default folder's sessions, so `unlink`,
`remove` and `uninstall` take the link out too and put the account's own folder back. Each refuses
for the same sessions as `off` (section 8), `uninstall` also for an account whose link is gone but
whose own folder goes back. A session record that cannot be read stops `unlink`
and `remove` too, but not `uninstall`, so nobody is kept from uninstalling. `unlink` lists the
sessions link with the others, takes it out first, and refuses when it changed since the list was
shown. `remove` takes it out before it forgets the account's links (4A.4, Removing). Taking
the other links out changes a running chat too, which loses the shared settings, hooks and
instructions, so `unlink` prints one line before it asks when a chat runs on the account, and
`uninstall` prints one in its listing, without a label, when a chat runs on an account that has
links. Neither refuses for it. The line says that a chat may run when a session record cannot be
read.

Consent commands (`link`, `unlink`, `link --repair`, `link --accept-source-change`,
`share-sessions`, `uninstall`, `config set-main`, `config clear-main`, `config set`, `remove`)
refuse to run in a chat shell, which stops a Claude Code chat that keeps its environment, also one
that types the label through a pseudo terminal (T13). They also refuse below a chat program that
the tool recognizes (5.1). `run` and `login` never start `claude` in a
chat shell either, and `login` and `logout` never start `codex` there for a Codex folder account.
`run` there prints the command to type in your own terminal,
`agent-balancer run <label> -- <arguments>`, and writes nothing. The Manage accounts window
(section 11) runs `add`, `remove` (of a pool account),
`config set <label> ends|ending-soon`, `config set-main <label>` (Add main role),
`share-sessions <label> on|off` (of a folder account, after one confirmation) and `login` for a
person who clicks, and App Settings runs `config set menu.showFable`. Of the commands that change a
role or a protection it runs only
`config set-main`, which adds the main role and its reserve to an account and never moves the role,
so other main accounts keep theirs and no account loses protection; `config clear-main`, `link`,
`unlink`, the removal of a main account and `no-limit` on one, which lifts its 5-hour guard (7.2
rule 10), stay typed in a terminal. A pool account keeps `no-limit` when it gets the main role, so
two clicks can still leave a main account without that guard, and the panel says so under Add main
role while the setting is on. While the tool has only detected the missing limit, the panel says
under Add main role that the main role brings the guard back and leaves the account out of picks
(section 11). The window makes one link, the sessions link, and only
through `share-sessions`: the tool makes it, and the window makes none itself. `remove` takes that
link out with the account. The window turns itself off when the app's own environment carries the
chat-shell variable. That check is the only one on this route, because the app starts the tool
without the variable. For `share-sessions` the tool also looks at the programs that started the app,
and refuses a chat it can recognize (Who may share sessions, below). An app opened from a chat
without the variable, or a chat that controls the screen, is not detected.

Applying a change also needs a person at a terminal, except for the plan digest (below).
`link <label>` and `link --repair <label>`
(after the list), `link --accept-source-change [--all]` (after the printed hook entries) and `unlink
<label>` check that standard input is a terminal before they ask for the typed label (or the word
`accept`), and refuse before the prompt, writing nothing, when it is not: "Applying needs an
interactive terminal. Run this command in your own terminal and type or paste what it asks for: the
label (or `accept`), the word `uninstall` or the token. Nothing was changed." Piping the label in
does not count. The check is one closure (`isatty` on standard input) with no variable, flag or file
that turns it off. `remove <label>` of a main account uses the same check: typing the command in a
terminal is its consent, so with no terminal it refuses before it changes anything and says to run
`agent-balancer remove <label>` in Terminal (4A.4). The menu app runs the tool with a pipe as
standard input, so the window cannot
remove a main account through the tool, including a role or label change saved at the same moment
(4A.4); only a process that edits `config.json` directly is outside that. A pool account's
`remove` needs no interactive terminal, and `--dry-run` changes nothing and needs none either, but
both still refuse in a chat shell, since `remove` and `link` check for one before they act on a
flag or read a file. An editor's integrated terminal (only `CLAUDECODE` set) passes. `init` and
`uninstall` ask through the same prompt helper and are unchanged: `init`
checks for a terminal itself when it must ask for a label, and `uninstall` keeps its typed word
without this check.

A plan digest lets the menu app apply a plan with no terminal, after the Manage accounts window has
shown the person the list and the person has confirmed it. With `--dry-run`, `link <label>`,
`link <label> --repair` and `link --accept-source-change [--all]` print their list and, as the last
line of a plan that has something to apply, `Plan digest: ` and the 64 lowercase hexadecimal digits
of a SHA-256 over sorted JSON. The JSON holds the operation, the label, the key of the account
behind the label, every item with its action, target and destination, the account's recorded links
and linked mark, the hooks the saved settings check holds and the recorded hooks (for accept: the
hooks as read, `disableAllHooks`, the env names that may switch hooks off, the record it replaces
and the linked folder accounts it reaches). The time stamp of the settings file is no part of it. `link <label>` lists those hooks too, each by
event, matcher and a short hash. `--plan-digest <digest>` takes the digest. It goes through `Shared.requirePerson`: it refuses a
chat variable, a chat program above the tool and an unknown caller, and it counts only when the
menu app is the direct parent of the tool. Then nothing is asked and nothing but the result is
printed. Under a terminal it still asks for the typed answer, and `--dry-run` with the option is
refused. Right before the change, under `locks/links.lock`, the tool works out the plan again and
compares its digest. `link --accept-source-change` reads the settings again for that. `link <label>`
uses the saved settings verdict like every other `link <label>` and never opens the file, so a
verdict that is missing or older than the file gives the same refusal; the window runs
`link --accept-source-change` right before the digest, as it does before the list. Every
difference, an unreadable file included,
changes nothing and gives the one text "The list changed after you saw it, so nothing was changed.
Open it again." The digest is no proof that a person read the list. It shows that the plan did not
change, and the person is the one who confirmed it in the window. `config set <label> plan <plan>`
needs no digest and refuses under a chat program like the other consent commands.

While the person reads the list, nothing is locked. After the typed answer, `link`, `link
--repair` and `unlink` take `locks/links.lock`, read the account's entries and its linked mark
again (`unlink` the sessions link it listed too) and write only if they equal what the list was
built from; otherwise they refuse, writing
nothing, and say to run the command again (the approval was for that list). `link` and `link
--repair` also check the default folder's settings verdict again under that lock (5.7).
`link --accept-source-change` does the same with the default folder's hook record, and reads the
settings again to check they are still the ones it showed. `remove` and `uninstall` check nothing
against a list. They clear entries, and take out the sessions link of an account that shares only
after they looked for a running session under their locks; `uninstall` reads the session records,
the lease window and every file again once it holds the pick lock (section 12).

The chat-shell test is `CLAUDE_CODE_CHILD_SESSION` present with any value, empty included. Claude
Code sets it in the subprocesses of its shell tools, hook commands and status line commands, and
IDE extensions do not set it, so it tells a nested session from a top-level `claude` in an
IDE-integrated terminal. `CLAUDECODE` alone is the wrong test, because IDE extensions set it in
their integrated terminals. The refusal message is "Run this in your own terminal, outside a
Claude Code session." Neither the tool nor its README ever suggests unsetting a variable.

**Who may share sessions.** The chat-shell variable says nothing of a chat of another engine, or of
a helper that drops it. `share-sessions` widens what one chat can reach, so it also asks which
programs started it (`Shared.requirePerson`). The other consent commands look at the programs too
and refuse a chat they recognize (`Shared.requireOwnTerminal`), but let a caller through when the
kernel gives no whole answer, since a shell started below a program that was replaced while it ran
would otherwise stay locked out. For `on` and for `off`, the checks run in this order:

1. The chat-shell variable is set: refused, like every consent command.
2. The programs above the tool, from its parent up to the first process, as the kernel names them
   (`ConsentCaller`). With a program of Claude Code, Codex or Antigravity among them: refused, "A
   chat program started this command or the app that ran it. Run it in your own terminal, or quit
   the app and open it from Finder. Nothing was changed." With no whole answer in three passes, as
   when the file of one of them is gone: refused, "The tool could not see which program started it.
   Quit and reopen the app, or use a new Terminal window outside tmux or screen. Nothing was
   changed."
3. The program that started the tool, with nothing between them, is the menu app: let through, since
   its window has asked (section 11).
4. Anything else needs a terminal on standard input. Without one: refused, "This needs a person: run
   it in your own terminal, or use Manage accounts in the menu app. Nothing was changed." There `on`
   says what sharing allows and asks for the label, and `off` asks nothing.

A program counts by the path of its file, never by its title or its arguments: a file named
`claude`, `claude.exe`, `codex`, `agy` or `antigravity`, one whose name starts with `codex-`, one
below `claude/versions/`, and any file in `claude.app`, `codex.app` or `antigravity.app`. The names
for Codex and Antigravity have not been checked on a Mac that has these programs. The tool knows no
other chat program, such as an editor's own agent. The menu app is a file at
`Contents/MacOS/AgentBalancerBar`, whatever its bundle is called.

This stops a chat that it can recognize and that runs the command in the ordinary way, also through
a hook, an MCP server or a background job that is still below the chat's program. It is advisory
against code that runs as the user, and a chat that works around it on purpose is not stopped. Known
ways past it, of which the first two were tried with a probe in place of the tool and the others
follow from the checks:

- It detaches the command, drops the variable, gives it a terminal of its own and types the label.
- It starts the tool, detached, from a program of its own whose path ends like the app's.
- It types into a terminal that the person has open, or leaves a line in a start file of the
  person's shell. The typed label stops only the simple form of both.
- It opens the app without the variable and clicks by controlling the screen.
- It runs no command: it makes the link itself, and can list it in `links.json` too. While
  `links.json` lists no sessions link for the account, `verify` and `doctor` name one that is there,
  and `unlink` and `uninstall` say nothing of it. `share-sessions <label> off` and `remove` name
  such a link and leave it.

The checks also refuse some callers who are a person: one in a terminal inside the Claude, Codex or
Antigravity app, one whose shell or app lost its program file to an update, and a script or an `ssh`
command with no terminal. A new Terminal window, or the app opened again, passes. So does the
integrated terminal of an editor, where a chat runs beside the shell and not above it.

**Accepted residuals of the launch file.** A token account's setup-token sits in the launch
file's `env`, so the launched session holds it and exports it to the subprocesses of its shell
tools, hooks and status line commands (threat T26). A misbehaving session can print it into its
own transcript, outside the tool's two homes. Whether Claude Code removes that variable from
subprocess environments is not measured. The tool also writes `disableAllHooks: false` into every
launch file, so a project or local settings file cannot switch hooks off for that session, but it
does not read the working folder's settings (the sacred read rule), so a project `apiKeyHelper`
or `env` entry there is out of scope. A person who works in a folder with project settings
reviews them in `claude` itself. The same read rule leaves `forceLoginMethod`,
`forceLoginOrgUUID`, `awsAuthRefresh`, `awsCredentialExport` and `gcpAuthRefresh` in the default
folder's settings unseen (4A.3), and the profile base folders `HOME` and `XDG_CONFIG_HOME` stay
in a person launch and a typed line (6.2).

### 5.2 The orchestrator launch line

The contract serves two kinds of caller. A **typing caller** runs `pick` and then types the launch
line itself. A **launcher** is a program that starts `claude` itself, as a child process whose
environment it builds, and takes only `label` and `env` from `pick`. Section 16 promises both.

The orchestrator first runs `agent-balancer pick --json`, which returns the recipe (4A.2). It then
types its own launch command with `launchPrefix` in front, as one literal command, so any gate
that reads typed commands sees and judges it. There is no launch template in config: the tool
prints only the prefix, from a folder path that passed the config validator. A typed line reads:

```
CLAUDE_CONFIG_DIR='<configDir>' claude --bg --name "<name>" --model <model> --settings '<launch file>' '<prompt>'
```

For the default folder the prefix is empty. The tool never puts the literal default path in the
prefix. Because a prefix-less line inherits the caller's environment, `pick` skips the
default-folder candidate with reason `ambient CLAUDE_CONFIG_DIR set` when that variable is set in
its own environment (4A.3), and keeps ranking the rest. The folder in the prefix must match
`\A/([A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+\z` with no `.` or `..` segment, and a label must match
`\A[a-z0-9][a-z0-9-]{0,31}\z`. The config validator rejects anything else at load time, so a bad
value fails everywhere (for a folder account it also rejects, at every save, a folder that is a
link, is wider than 0700, has an access list that lets another user or group in (section 13) or
is not owned by the user, and a data folder path that is not
absolute, has a `.` or `..` segment or fails the folder pattern; a folder that does not exist
yet passes; the save is the only place the validator runs this rule, and every use of the folder (`link`, `verify`, `pick`, `run`, `login`, `refresh`, the status row and `doctor`) opens it without following a link and refuses a folder that is a link, not owned by the user, wider than 0700 or with such an access list, with the same text). A save that finds such a folder refuses for every account until it is fixed, and its error names the account, the first folder from `accounts/` down that fails (from `engines/` down for a Codex folder account, whose own folder the save checks instead), and the fix for what is there: `chmod 700` for a mode, `chmod -N` for an access list, a move for a link (never a `chmod`, which would act on what it points to), a file or another user's folder, or `agent-balancer remove <label>` to drop the account. Every printed command goes through one renderer. `--model` only
chooses the Fable rules (7.2 rule 4) and must match `\A[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,63}\z`.
It is never printed into a command. A literal path in the prefix is required, never a
substitution, so the account stays visible to a reader.

Conditions:

1. After launch, the caller confirms the folder with
   `CLAUDE_CONFIG_DIR='<configDir>' claude agents --json --all` (Claude Code 2.1.169 or later), in
   the environment the session started in. A `claude --bg` session missing there means the
   launch did not land in that folder, so the caller stops launching onto that account and reports
   it. A `claude -p` session is on no list once it has ended, so a missing one says nothing about
   the account. A `claude --bg` launch that ended for lack of trust is no such case: step 7 of the
   launcher in this section says what to do. While the account shares its sessions (5.1), the list may hold
   sessions of the other accounts too. Once, with Claude Code 2.1.355, two accounts shared their
   sessions, and `claude agents --json` in the environment of the first account listed an
   interactive session of the second but not a background session that ran on the second.
   `claude logs` and `claude stop` with that session's id worked in the environment of the second
   account, and messages between the two arrived. So a session listed there does not prove the
   folder, and the list of another account leaves out its background sessions.
2. A worker in another account folder than its orchestrator reports through a receipt file, because
   Claude Code finds other sessions only in its own `sessions/` folder. While the folder accounts of
   both share their sessions (5.1), the two can message each other as well; a `login` or `token`
   session needs no switch. Claude Code holds some of these messages for a person (5.1), so the
   receipt file stays the way that works each time.
3. A session in an account folder has only the MCP servers added in that folder (5.1), and shares
   the plugin switches of the one settings file,
   and the project folder must be trusted on that account first. Where it cannot ask a person, Claude
   Code 2.1.281 or later refuses a `--bg` launch in an untrusted folder, and an older version starts
   there and runs the project's hooks. A `claude -p` launch never asks and runs them too. So the
   caller runs `agent-balancer trust ensure <label>` there before it (5.8).

**The launcher.** A launcher never hands a command line to a shell or a chat. A program that
reserves or prints a line that a chat or shell then runs is a typing caller. What the tool asks of
a launcher:

1. Call `agent-balancer pick --json --caller launcher --model <model>` once per launch and use
   `label`, `env`, `args` and `unsetEnv`.
2. Start `claude` with the launcher's own environment minus every name in `unsetEnv` and each name
   of the protected families it holds (4A.3 rule 3), plus every entry of `env`, as an environment
   beside an argument array, never pasted into a shell string. When that environment has no `USER`,
   or an empty one, it sets `USER` to the user's own name: without it, Claude Code calls a signed-in
   account signed out. It never sets the default folder path by hand. Its own arguments carry the same
   `--model <model>` as step 1, or none when step 1 named none.
3. Never build an account folder path, never read `config.json` or any file under
   `~/.agent-balancer/`, and never keep a folder for a label from an earlier pick. One pick is
   good for one launch, within `leaseMinutes`.
4. Record `label` as the account in its own launch record.
5. Confirm the launch with the environment of step 2, never an inherited value.
6. Exit 2: launch nothing and park the item with `reason`. Exit 1: no pick; retry a `pick busy:`
   error by the retry rule of `docs/CONTRACT.md` and report any other error.
7. Between the pick and the start, run `agent-balancer trust ensure <label>` in the folder the
   session starts in (5.8), and skip this command only when the answer's `engine` is present and is not `claude`. For a start with `claude --add-dir <folder>`, run it in each added folder
   too. When it exits 1, the next step depends on the session:
   - An interactive session: start it anyway, since Claude Code asks the person when it needs to.
   - `claude --bg` with Claude Code 2.1.281 or later: start it anyway. Claude Code checks trust
     itself: it asks for it first, or ends with `Workspace not trusted` where nobody can answer. Try
     another account only when it ends that way or refuses an added folder.
   - `claude --bg` with an older version, or `claude -p`: start only after an exit 0, so try another
     account first. By Claude Code's change list and its page on permissions, neither asks, and both
     run the project's hooks in a folder that nobody trusted.
   - A session that a program starts with `--input-format stream-json`, such as an editor chat: it
     asks nothing itself, and the project's hooks run. Start it anyway when the program asked the
     person first, as Claude Code's own editor extension does. Otherwise start it only after an
     exit 0.

   To try another account, pick again with `--exclude <label>`, repeated for each refused label, and
   run the command for the new account too. When that pick exits 2, start nothing more and show the
   person the last line of `trust ensure`. With Claude Code older than 2.1.353, no account gets an
   exit 0, so try no other one for a start that needs it: start nothing and show the line. For more
   sessions in the same folder, keep the refused labels: every pick takes a lease on its account,
   started or not.

### 5.7 Drift checks that fail closed

`verify <label>` runs before `pick` returns any account and before `run`. Each check is a refusal
that removes the account from `pick`:

1. every link is still a symlink to the recorded target, and the default folder's item, while it
   exists, still resolves to that target;
2. each target still exists, is owned by the user, and is a regular file (`settings.json`,
   `CLAUDE.md`) or a folder (`skills/`, `agents/`, `commands/`). The tool never walks or reads
   inside the folders and compares no inode and no whole-file hash, so an ordinary edit of the
   shared files does not drop every account;
3. `settings.json` parses as Claude Code reads it (no comma before a closing brace or bracket, and no
   repeated `hooks`, `env`, `disableAllHooks` or `apiKeyHelper` key at the top level or repeated key
   inside `hooks` or `env`), has no `disableAllHooks`, and its hook fingerprint (the set of event,
   matcher and SHA-256 of each command string) still contains every entry in the hook record
   (taken by `init` or `link --accept-source-change`, never by `link` alone), so adding a hook
   passes and removing or changing one fails. A hook added after the record is not guarded until
   `link --accept-source-change` records it, and `doctor` says so;
4. `claude auth status --json` shows the folder's own `configDirectory` and the expected login;
5. for `pick` only, a reading is fresh enough.

The link that shares an account's sessions (5.1) is none of these checks: an account without it, or
with a broken one, passes them and stays in every pick, since its settings and hooks do not depend
on it. `verify` and `doctor` print one line for it: `sessions: shared with the default folder`, or
the warning `sessions_link_broken` with its text (section 9) when the listed link is gone or
changed, or the default folder's `sessions/` no longer resolves to its target. When the account's
`sessions` is a link that no list names, they print a note, not an error: where the link is and
that the chats of the account share the sessions it leads to. They print none for an account that
does not share, nor for one whose folder the folder checks refuse, which gets that error. An account folder holds Claude Code's sign-in files too. So when the tool looks for a folder
set aside there, it reads the names alone and runs `lstat` only on `sessions` and on names of the
form `sessions-before-sharing` and `sessions-before-sharing-<n>`.

`verify <label>` prints each failure with its code and exits 1 when any check fails, or while the
settings carry a key (`key_in_settings`) (a login or token label is refused: it verifies folder
accounts only). Check 4 compares the folder that `auth status` reports with the account's own folder
after links are resolved; a reported value with a `.` or `..` segment never matches. The runner
redacts long random-looking runs in what it captures, so a `[redacted]` marker stands only for text
inside one path segment and never matches a `/`. Every segment without a marker must match
literally. The reported value must be an absolute path with as many segments as the folder, a last
segment with no marker, and at least one other segment with no marker. In any other segment a marker
stands for at least one character, two markers side by side for at least one each, and the text
between markers must appear in that order, so a marker never matches an empty run. The label segment
(the one before the last) tells two account folders apart, so a marker there matches only when the
scrubber turns the account's own label into exactly that segment: a label of 32 or more characters
that the entropy rule redacts, or one that holds the token prefix (`sk-ant-`, the shortest run the
redaction replaces). A label the scrubber leaves as it is never matches a marker. A
`configDirectory` that is missing, empty, not a string, not absolute, only markers or short of
segments counts as a failed check 4 for a folder account ("Check failed: the folder of this sign-in
could not be confirmed. If your Claude Code is too old, run `claude update`..." or "...the sign-in
is not in this account's own folder."), so `pick`, `run`, `login` and `verify` all refuse.

The expected login of check 4, and of the `login` kind's check in 4A.5, is the account's expected
email. The installed client's `claude auth status --json` (read as text in version 2.1.325, never
run) always prints `loggedIn`, `authMethod`, `apiProvider`, `analyticsDisabled`,
`projectsDirectory`, `configDirectory` and `loginExpiresAt`; for a stored claude.ai sign-in
(`authMethod` `claude.ai`, which a `login` or `folder` account has) it adds `email`, `orgId`,
`orgName`, `subscriptionType`, `storedClaudeAiLogin` and `planTier`, with `email` null when the
client holds no account record. The email names the account, so an account with an expected email
fails the check when the report carries a different email (`wrong_account`) or none at all
(`check_failed`, "Check failed: the sign-in reported no email, so it could not be confirmed as this
account."). The tool reads no other identity field: `orgId` is an organization id, which never
leaves `auth status` (binding rule 6), and `loginExpiresAt` is the stored sign-in's end, not the
account. For an account with no expected email, only the plan tier (`plan_changed`) can mark a wrong
account. Check 1 resolves the default folder's item of each listed link, following its links as
`link` does, by path and metadata only, and opens no shared file. When that item now resolves to
another target than the one recorded, as after you point the default folder's `settings.json` link
at another file, the account fails: `verify` and `status` give the broken-link text, and `pick` and
`run` say "The link of <name> points to an older target. Run `agent-balancer link --repair <label>`
in Terminal." Without the check the account would read the old file while check 3 reads the new one
through the default folder. An item that was a plain file when `link` ran, so its own path is the
recorded target, and that you later replace with a link to the same file moved into a dotfiles
folder, does not fail the account: the account's link, followed to its end, leads to the same real
file or folder as the item does now, and nothing else is compared. Only an item that now leads
elsewhere than the account's link counts as resolving elsewhere. This rule leaves the hook record
and its stamp as strict as before. When the item is there but no longer resolves (a link to nothing,
or an item that is not yours or not a plain file or folder), the account fails with "The default
folder's <name> no longer resolves. Fix it there first, then run `agent-balancer link --repair
<label>` in Terminal.", since repair refuses such an item. When `lstat` cannot check the item, as
when its access list denies you `readattr`, the account fails with "The default folder's <name>
cannot be checked, so the tool cannot tell where it resolves." and the `chmod -h -N` command that
lets the tool check it. It names no `chflags`, because `chflags` runs `lstat` first and fails on the
same item. That text names no `link --repair`, because `link` reads such an item as gone and the
repair would drop its link. Only an item gone from the default folder (`lstat` finds no such name)
fails nothing here, and `link --repair` drops its link. Check 2 also fails a shared source
(`settings.json`, `CLAUDE.md`, `skills/`, `agents/`, `commands/`) that exists in the default folder,
by `lstat` with no read, while the manifest lists no link for it; the failure is the broken-link
text, and `link --repair <label>` (or `link <label>`) adds the link after the same typed approval.
Repair still refuses, writing nothing, when the source is a link that goes nowhere, is not owned by
you or is not a plain file or folder, or when the destination in the account folder is in the way;
each refusal names the item to fix (in the default folder or in the account folder) and says to run
the same command again, and the broken-link text says so too. A folder whose manifest has no
`settings.json` link is not hit by a hook change, because it loads none of those hooks. Failures map
to these texts: never linked, `not_linked` ("Settings not shared. Press Share settings in Manage
accounts, or run `agent-balancer link <label>` in Terminal."); a broken link or target, a link to an
older target included, `settings_changed` ("A shared link is broken. Press Repair in Manage
accounts, or run `agent-balancer link --repair <label>` in Terminal. If repair refuses, fix the item
it names, in the default folder or in the account folder, then run it again."); a default folder
item that no longer resolves, `settings_changed` with its own text above; one that cannot be
checked, `check_failed` with its own text above; a changed hook set, `settings_changed` with the
`--all` text of section 9.

`run` uses `verify --no-reading` (checks 1 to 4), so a new account can be started before its first
reading. `login` makes checks 1 and 2 and the sign-in check, and prints one warning line before it
starts Claude Code when the saved verdict shows hooks off: a refusal would keep a signed-out
account out until the hooks are mended. For the default folder, `run` takes check 3 from the saved
verdict of
4A.5 and does not read `settings.json`; that verdict is a file. Missing, stale or unreadable counts
as failed. `link --repair` re-links
only after the same typed approval. `link <label>` and `link --repair <label>` take the settings
verdict when they build the plan and refuse to ask while it fails; after the typed label, under
the links lock and before any link changes, they check it again and refuse, changing nothing,
when it now fails or is no longer the verdict the plan was built with (another stamp included;
a plan digest changes nothing here, and a file written again since the list stops it until a
reader saves a new verdict),
as they refuse when the account's links or its linked mark changed. A changed hook set is
re-accepted only with `link --accept-source-change`, which prints the hook entries added and
removed (event, the whole matcher and a short hash of both with the hook, never the command text, which can hold secrets) and
whether `disableAllHooks` is present before asking for the typed word `accept`. With `--dry-run` it writes only the saved settings check, never the status. While hooks are
off, it refuses after those lines with the text of 4A.5 that names the setting to remove, exits 1
and records nothing, since a record taken then keeps hooks off and the status changed. After the
typed word it reads the settings again and records nothing when they differ from what it showed, or
when the hook record changed meanwhile. `unlink` removes nothing when the links it listed, or the
linked mark, changed before the typed label. `unlink` checks no settings verdict: it only removes
links, so no settings reach a folder through it, and the folder then counts as not linked. With
no label it re-accepts the default
folder's record; `--all` adds every linked folder. `status` and the menu show one banner,
"Settings changed" (section 9), instead of one error row per account, and the events record still
holds one `settings_changed` event per affected account. `verify` reads `settings.json` only to
parse the hook entries and that flag; it never logs or stores the file's content.

The default folder is never linked (5.1) and never counts as `not linked`. It still has hooks to
lose, and every `login` and `token` session runs in it. So `init` and
`link --accept-source-change` record the hook fingerprint of the default folder's `settings.json`
in `links.json`, and check 3 runs on it as on every linked folder. `init` always writes the
record, an empty one when the user has no hooks. After `init`, a missing or unreadable record
fails these accounts with `settings_changed` and the text in 4A.5. The check compares command
strings only, so editing the script a command points to is not seen.

### 5.8 Folder trust

Claude Code asks a person once whether they trust a project folder, and keeps the answer in the
account's own list: for the main checkout of a repository, worktrees included, or for the folder
itself outside one. The default folder has one list, which the `login` account and every `token`
account share, and each `folder` account has its own. From version 2.1.281 on, `claude --bg` checks
trust before it starts: it asks for it, or refuses where it cannot ask a person. By Claude Code's
change list, an older version started a background session in a folder that nobody trusted and ran the
project's hooks.

An answer covers more than the tool counts. Outside a repository it also covers every folder below
it, except a repository in it. The hooks, `env` values and helper commands of such a folder run, and a
terminal session asks there only for what needs an answer for that very folder, such as allow rules
(`code.claude.com/docs/en/permissions`, "Project allow rules and workspace trust"). The report that
the tool reads (6.2) counts a folder by its own entry alone. Seen with 2.1.354 in a plain folder below
a trusted one: the report said not trusted, and `claude` on a terminal asked nothing. So the command
can exit 1 in a folder where Claude Code asks nothing. No page says whether trust in a folder above is
enough for `claude --bg`, and it was not seen, so no text here claims it either way. The guide advises
a person to accept the project's own folder. For a caller, exit 1 does not always end the launch: step
7 of the launcher in 5.2 says what comes next.

`agent-balancer trust ensure <label>` makes an account trust the current folder when another Claude
Code account of the registry trusts it (`TrustCarry`). Claude Code reports and records the trust
itself, through the two calls its own editor extension uses (6.2), so the tool never opens Claude
Code's configuration file. The command takes no path. It is none of the consent commands of 5.1: the
consent is the answer the person gave Claude Code on the other account, so the rule is the same in a
chat and outside one. Its steps, in this order:

1. Before it starts any program, it refuses a folder that is gone, the home folder, every folder
   above it, and the data folder with everything in it. Trust for a folder that holds the home
   folder would cover all of the user's files. Folders are compared by device and inode, because a
   firmlink spells one folder in two ways. The mount point of the home folder's volume, such as
   `/System/Volumes/Data`, and the folders above that count as above the home folder too.
2. It asks `claude --version`. It copies trust only with 2.1.353 and later 2.1 versions, because
   Claude Code documents neither call. With an older version, or one it cannot read, it asks nothing
   more and exits 1, and the line says to update Claude Code or to look at `claude --version`. A newer
   version goes as far as step 3, whose report only reads: Claude Code updates itself, and that must
   not stop every launch in a folder that the account trusts.
3. It asks for the account's report. When the account trusts the folder, the command exits 0 and
   nothing else runs. When it does not, a newer version ends the command here with exit 1. Otherwise
   the command refuses a main checkout that step 1 would refuse: with the home folder in a
   repository, trust for any folder of it would cover everything there. A home folder that is a linked
   worktree of another repository is not recognized there: the main checkout lies elsewhere, so trust
   for it is copied, and that covers the home folder too.
4. It takes the lock `locks/trust-<64 hex>.lock` and asks for the report again, since the call that
   held the lock may have recorded the trust. The name is a hash of the account's label and the main
   checkout, or the folder outside a repository, so it holds no path; the accounts of the default
   folder share one. Two calls for the same list and folder run one after the other, and calls for
   different ones never wait for each other.
5. It asks the other accounts in the order of the registry, each list once, until one reports that
   it trusts the same folder. With no such report it records nothing and exits 1. The line says that
   no other account trusts the folder only when each of them answered. Otherwise it names one that did
   not: an account whose folder the checks refuse, with the fix, or one with no usable report. An
   account whose folder is missing has no list to ask, and a folder account that is not linked or
   whose links are broken is not asked, because Claude Code would run there with its own defaults.
6. With at least 5 seconds left, it has Claude Code record the trust in the account's list, then asks
   for the account's report once more. Only that report decides, whatever the answer to the request
   said: exit 0 when it says trusted, exit 1 otherwise.

`ClaudeRunner.recordTrust` takes only a report that `ClaudeRunner.trustReport` made in the same run,
that says trusted and that comes from another account. Only that file can build the request, so no
other code can record trust; `ChildExchangeScanTests` holds this. A report belongs to the folder it
was about, not to its path alone: the tool notes the folder's real path, device and file number
before each report, compares them after it, and compares them again right before it records. A folder
that a link or another folder replaced by then gives no report or gets no trust. A swap that is
undone while a report runs, or one in the moment after the last comparison, stays unseen; either
needs a program that can change the folder's parent.

One gap can leave more trust than a person gave. The request names the folder, and Claude Code finds
its repository when it starts. When a `.git` appears in a folder above between the report of the
other account and that moment, less than a second later as a rule, Claude Code records that whole
repository, as it does for any subfolder of one. This needs a program that can write in a folder
above, and it was not tried. The account's last report then names another main checkout, so the
command exits 1. It and `run` say that the account may trust that repository now, and that the guide
says how to take the trust back. The command says first to start nothing there yet. `run` says to end
its session, because that starts right after the line. Later calls do not see the gap: every report
names the wider repository from then on, so a call for another account takes that trust for the
person's answer and copies it, and one for the same account exits 0. The person has to take it back on
every account. When such a change, or a swap of the folder, is undone before the last report, the
command and `run` say only that Claude Code did not confirm the trust, although it was recorded for
another folder.

Seen with Claude Code 2.1.354, for the folder the two calls run in: `.env` files and a `bunfig.toml`
file changed nothing in the report. A folder whose `.git` names another repository, as a file, as a
link or through its `commondir`, counted as itself and could not borrow the trust of that repository;
only a worktree that the repository itself knows counted through its main checkout. A `git` placed
first on the search path noted the git commands of both calls. The report, the one call that runs in
a folder which no account trusts, started none. The exchange that recorded the trust of a plain
folder started none either. In a repository only an exchange that carried no trust was watched: it
started one, with hooks and the file monitor switched off by Claude Code. The git commands of an
exchange that records trust in a repository were not seen. A program that Claude Code starts by its
full path would not show there.

Every step together, the wait for the lock included, ends 20 seconds after the start, and a program
cut off there gets at most 8 more to end. A failure prints one line that says what to do and does not
name the folder. The terminate signal ends the program the command started before the command itself,
as for `refresh` (6.4). The lock file is all the command writes, so it rebuilds no status.

Claude Code can still be renewing the account's sign-in when it has answered the exchange, and a slow
renewal may keep the answer itself back, which was not seen. A program that is ended before it saved
the new sign-in can leave the account signed out. Claude Code's change list says that 2.1.352 fixed
such a case, but after a kill signal no program can save anything. So Claude Code gets all the time
that is left to end by itself, with or without an answer (6.2). Two ends can still cut a renewal off:
the 20 seconds, which a renewal on a slow connection can outlast, and a caller that ends the command
early. After the terminate signal the program then has 2 seconds before the kill signal, or 1.5 when
a caller ended the command.

`run` makes the same copy after its first checks and before it waits for the pick lock. Its sign-in
check of a `login` or `folder` account follows the copy and also comes before the lock, since a
check that hangs would hold every other launch up. Under the lock `run` checks again that the
registry still holds the account it checked. A `run` that is stopped during the copy leaves no launch
file and no lease. It sends the program it had started no signal: a report ends once it is
printed, and the exchange once its input closes. No failure of the copy stops the start.

`run` shows at most one line, what it copied or why it could not, and only when standard output is a
terminal, since the session shares that output. After most failures the line says that Claude Code asks
if it needs to, and never that it asks now, because with `-p` or below a trusted plain folder it does
not. The line leaves those words out for trust that landed on another repository, for a folder that is
gone or was replaced right before the record, and for any other error, which shows in its own words. It
names a step where no session settles the matter, as in the first two cases and for a refused account
folder. When a check after the copy refuses the run, no session follows. Then the error ends with what
the copy changed, in the words of `trust ensure`, on a terminal or not. `run` starts no trust program
with `--print-command`, for a Codex account, in a folder that step 1 refuses, or when no other account
has a list that can be asked. `pick` never asks for trust, so a recipe says nothing about the folder.

Trust is copied and never taken back. A person who removes it on one account gets it again from
another that still has it, so they remove it on every account (`docs/GUIDE.md`).

## 6. Usage readings

### 6.1 Sources, cheapest first

| Source | Gives | Cost | When |
|---|---|---|---|
| `claude auth status --json` | Logged in or not, email, `planTier`, `subscriptionType`, `loginExpiresAt`, `configDirectory` | Free (no model call) | Every refresh, every login and folder account |
| `claude auth status --text` | The "Sign-in ends: between <date> and <date>" line, whose first date is the earliest end of the sign-in (`signIn.endsAt`, 10.1) | Free (no model call) | Right after a `--json` answer that is logged in and holds `loginExpiresAt`, for the same account and folder; `refresh`, `status`, `signin-check` and `login` all read it through the same reader |
| One-turn probe | `rate_limit_event.rate_limit_info`: `unifiedWindows.five_hour` and `seven_day` utilization (0 to 1 on the wire, or above 1 once use runs past a window's cap, which counts as 1; a negative or non-number value, minus infinity included, in any window with a valid name, is `check_failed`, and a number too large to read leaves its line unread, 6.2) and `resetsAt` | About $0.008 API-equivalent | When the stored reading is older than `picker.maxReadingAgeMinutes`, or for `pick` would be before it decides or misses the launch of a lease that has ended (6.3), or a stored five-hour or weekly reset time has passed (`pick` and `refresh` alike); on `refresh --force` and a token account's `login` (its first check); and on `refresh` for an account whose sign-in a probe found rejected, as the status records it |

The probe reports utilization as a fraction from 0 to 1, or above 1 once use runs past a window's
cap. The reader converts it once, at parse time, to percent from 0 to 100 with one decimal (0.456
becomes 45.6, and any value above 1 becomes 100). Every stored reading, every room figure and
every output uses percent.

### 6.2 The probe

Exact form, run by the tool as its own child process (argument array, no shell):

```
cwd: a fresh mkdtemp folder under ~/.agent-balancer/probe/, mode 0700, removed after the probe
     (so no project CLAUDE.md, .mcp.json or hooks load; several probes may run at once, so the
     probe refuses to run only if probe/ holds something that is not a probe folder, `p-` and 16
     of the ASCII characters 0-9a-f, and says which entry it is, and it first removes a probe
     folder older than the probe timeout whose lock no running probe holds. The one entry it
     passes over is a regular file of the user's named exactly `.DS_Store`, which Finder leaves
     in a folder the user opens. It is never opened or removed, and the probe runs in its own
     folder inside probe/, so `claude` never lists it. Any other hidden name, a folder or a link
     of that name still refuses, since project files such as `.mcp.json` and `.claude` stay away
     from a probe)
env: CLAUDE_CONFIG_DIR=<account folder>  (left unset for the default folder)
claude -p "Reply with the single word OK." --model haiku --tools "" --disallowedTools "mcp__*"
       --strict-mcp-config --max-turns 1 --no-session-persistence --max-budget-usd 0.05
       --output-format stream-json --verbose [--safe-mode]
```

- Before the tool starts `claude` for a check of its own, `ClaudeRunner` walks up the parent
  processes with the walk of `ConsentCaller` (5.1) and counts the programs whose path ends in
  `agent-balancer`. At 8 or more the check fails with `check_failed` and starts nothing, because a
  `claude` that starts the tool again would otherwise nest without end. A parent that cannot be
  read ends the walk and counts what it saw. The chat that `run` starts never passes this check.
- Each probe holds an exclusive `flock` on its folder's own handle, opened without following a
  link, from right after it makes the folder until it has removed it. The handle is closed on
  exec, so `claude` and what it starts never hold the lock: the probe waits for `claude` to end, or
  ends it at the timeout, so its own lock covers the whole run, and a lock a child kept could
  outlive the probe with no bound. A probe that cannot take its lock removes the folder and fails
  with `check_failed`.
- The probe folder cleanup, before each probe makes its folder and in the check before a `login`
  sign-in, takes a folder's lock without waiting before it removes the folder, and keeps any folder
  whose lock it cannot take, whatever the clock did: no command removes the folder of a running
  probe. A folder whose probe ended without removing it, as when the tool was stopped, holds no
  lock, and neither does one an older version made, so such a folder ages out. Its age is judged
  at the earlier of the clock and the newest time the tool recorded before the command began, by
  the clock rule of launch file upkeep (4A.6): a clock that moved forward does not by itself make
  it look older than the probe timeout, and once the tool records a time past the move, a later
  command judges by that time. A clock that moved back is used as it is: a folder dated ahead of
  it stays until the clock passes that time. With nothing recorded yet, the clock alone judges.
- A Fable probe (4A.6) is this form with `--model` set to a Fable model, using
  `fable.probeBudgetUsd` and `fable.probeTimeoutSeconds` in place of the 0.05 cap and the 60
  second timeout. It runs after the plain step. The status records its auth error as the
  probe's `login_rejected`, and its working, where no plain probe ran, as a probe that works; any
  other failure of it records nothing. One still running at a pick's deadline records nothing
  either, unless it ends with an auth error before that pick's status rebuild (6.4). It counts as
  tried for the once-a-day limit and the 10-minute wait of the rechecks (6.3, 4A.6) only once its
  command takes its result: one still running when its pick rebuilds the status, or when its
  command's process ends, is not counted, so it stays due for the next Fable pick, and for the
  next `refresh` once a day has passed since the last one counted, or once 5 minutes have passed
  since a held low reply.
- The tool reads only `type == "rate_limit_event"` lines and the final `result` line's error
  fields. From a `rate_limit_event` it reads the two windows' use and reset times; the reply's own
  `status` is not read, so only use marks an account as limited. Everything else is discarded unread, a line that does not parse as JSON included, such
  as one with a number too large to read. Captured stderr goes through the scrubber before any
  log line. A `result` line that ends in error is `login_rejected` when its status is 401, or when
  it has no status and its text holds a phrase of an ended sign-in; any other status or text is
  `check_failed` with fixed words, never the result text. A text that says the plan has ended, a
  payment is past due or the plan has no Claude Code gives the tool's own words about the plan,
  whatever the status but 401. The status alone never gives them, because a proxy answers 403 too,
  and no lasting state follows from them.
- `--safe-mode` keeps login and model selection working and stops CLAUDE.md, skills, plugins,
  hooks and MCP servers from loading. It is on only when `probe.safeMode` is true. If Claude Code
  does not know the flag, the row shows `check_failed` with fixed words and no part of the error
  text; the probe never falls back to normal mode silently. With `safeMode`
  off, each probe runs the folder's hooks once, and `doctor` and the privacy list of `docs/GUIDE.md` say so.
- A probe reply counts as a reading only when it carries a `seven_day` usage value, and also a
  `five_hour` usage value when it names `five_hour` (an entry with or without a value) or the
  stored reading holds one. Otherwise it gives `check_failed` (the reply carried no weekly, or
  no 5-hour, usage) and no reading is stored; only the time of the failed check is kept beside
  the stored one, as for any failed probe, so the next pick passes the account over for a while.
  The reason: the merge would keep the stored copy of the
  missing window under the new reading's `readAt`, and `pick` would judge the account, the main
  account included, on old use as if it were current. A window entry with no `utilization` key
  adds no value, and a reply with no usage value at all gives `check_failed`, never an empty
  reading. The reading cache checks the weekly part and the stored 5-hour part again where every
  probe reading is saved, so no path records a probe reading without them. "The stored reading"
  is the one under the account's current label, as the cache reads it (6.3). While it holds a
  5-hour window, a reply without one is refused, so if the service stops sending `five_hour` for
  an account, every probe of that account gives `check_failed`. The refusal names
  `config set <label> no-limit five_hour`, with the placeholder as it stands because a rename can
  follow, since the status gives its own advice for a main account (10.1) only once no window is
  stored. The menu's row for that refusal carries the command with the account's own label and the
  step "If the plan has no 5-hour limit, run the command below.". There are two exceptions. The
  first is an account whose `noLimit` lists `five_hour` (7.1): the reply is stored, and the stored
  5-hour window goes. The second is a pool account that the tool decides (no `noLimit` list, `detectNoLimit` not false) and whose readings
  show that its plan has no 5-hour limit (7.2 rule 10), while another Claude account still shows a
  window at its last check: the reply is stored and the window goes. Every refused reply of such an account is first
  noted as a line of its history (13) with its weekly window and no 5-hour window, a full reading,
  so the evidence builds up while the replies stay refused; the note is skipped when the history
  lock stays held for 2 seconds. When Claude Code changes its output, every account loses the
  window together, no account has a witness, and each stays refused with its text. A main account,
  an account set to `no-limit none` and an account with no other Claude account stay refused. A
  plain and a Fable reply follow the same rule. When the stored reading
  holds none, whatever the cause (for example none was ever stored, an email or plan change or a
  token save deleted the reading, a `login` account that had none was renamed, or the stored file
  does not decode as a reading or holds a 5-hour use outside 0 to 100, 6.3), a reply without one is
  stored. A stored file that cannot be read at all fails every refresh of the account instead (6.3).
- Fable probe check, recorded on 2026-11-10 with the exact probe form above and a Fable model. A
  first, cold run with a 0.05 USD cap spent 0.099 USD in about 4 seconds and was cut off
  (`error_max_budget_usd`, no `rate_limit_event`, so no reading). A second run with a 1.00 USD cap
  succeeded in 3.2 seconds for 0.0067 USD, most likely from a warm prompt cache (inferred, not
  verified). Two earlier cold samples cost 0.19 and 0.33 USD. The defaults come from this check:
  `fable.probeBudgetUsd` is 0.50 USD, above every cold cost seen, and `fable.probeTimeoutSeconds`
  is 20, five times the longest run seen (about 4 seconds), which leaves 25 of the 45 second pick
  deadline.
- Manual smoke status, still open: the probe cost with and without `--safe-mode`, and the check
  that the two MCP flags start no server, are not yet recorded. The `probe.safeMode` default stays
  as it is until they are.
- A reset time from the probe must lie within the window it belongs to, measured from the time of
  the probe: no more than 300 seconds before it, and no more than one window length plus 300
  seconds after it. It is stored rounded to the minute, and both the time the probe gave and the
  rounded time must lie in that range, so rounding never widens it: a time even 1 second outside
  is refused, never rounded back in. The window length is 5 hours for `five_hour`; 7 days for
  `seven_day`, the Fable window and any other name that starts with `seven_day`; and 31 days for
  any other name. A reset time that is outside that range, is not a number or a date, or is a
  boolean gives `check_failed`, like a negative usage value, and nothing is stored. A
  missing or null reset time is stored as unknown. Numbers above 100 billion are read as
  milliseconds. The same range of years, 2000 to 2200, applies to dates read from `auth status`.
- These checks apply to every window entry with a `utilization` key, whatever its name and
  whether or not the cap below keeps it: a usage value that is null, not a number, negative or
  not finite, or a reset time that is malformed or outside its window's range, gives
  `check_failed` for the whole reply, and nothing is stored. An entry whose name fails the window
  name pattern, `\A[a-z0-9_]{1,40}\z`, is dropped once its values pass. The reason: the parser fails
  closed, and a reply that carries a value the tool cannot trust does not vouch for its other
  values. The cost: if the service starts sending such a value in any window, every account's probe
  gives `check_failed` until the parser changes, and no account is picked on a guess meanwhile.
- A finite usage value above 1 counts as full use of its window, 100 percent, and acts as a full
  window does. In `five_hour` or `seven_day` the account shows as `limited`, with `until` at the
  reset time of the window that frees it, the later one when both are full (10.1). In the Fable
  window, read while `fable.probe` is on, it gives the `fable_limited` warning, so only Fable
  picks skip the account (section 9). In any other window it changes no state and no pick. The
  reason: the client the probe runs reports values above 1 as normal, for use that runs past a
  window's cap, so the value says the window is spent; failing the whole reply for it would show
  `check_failed` instead and leave the account's other windows unread until the next probe.
- A reply keeps `five_hour`, `seven_day` and the Fable window, which never count toward a cap, and
  at most 14 other window names: the first in name order across the whole reply, so the choice
  never depends on the order the reply lists them in. Every entry is checked as above before the
  cap applies, so a bad value in a name past the cap still gives `check_failed`.
- A lock file per account folder stops two probes of one account at once. A caller that finds the
  lock held waits up to its deadline and then uses the stored reading. It looks at the stored
  reading about once a second, and takes a fresh one that the holder saved, when no Fable probe is
  due for it and the registry still holds the account. `refresh` and `pick` skip a
  plain probe when the stored reading is younger than `picker.maxReadingAgeMinutes`, except in
  the cases 6.1 lists. `refresh` also probes again an account whose sign-in a probe found
  rejected, even when its reading is fresh, because only a probe that works or a new sign-in by
  `login` clears that `login_rejected` (10.1); a reading newer than the time the rejection is
  dated to (section 4), which only a probe that worked can store, puts the account back under the
  age rule, and the next status rebuild, such as the menu's `status --cached` each minute, ends
  the rejection. A 60 second timeout marks the row `check_failed`.
- The protected group of environment names, named once here: `CLAUDE_CONFIG_DIR`,
  `CLAUDE_ENV_FILE`, every `ANTHROPIC_*`, every `CLAUDE_CODE_*` except the chat marker
  `CLAUDE_CODE_CHILD_SESSION` (the Claude Code token variable, the `CLAUDE_CODE_USE_*` provider
  names and the `CLAUDE_CODE_OAUTH_*` names among them), and the login locations. The login
  locations are the names outside those prefixes that the installed `claude` (2.1.325, read from
  the binary, never run) reads to find a stored login, a credential store, a token file or a
  sign-in endpoint, or that hold one of its own credentials: `CLAUDE_SECURESTORAGE_CONFIG_DIR`
  (it names the Keychain entry of the stored login, ahead of `CLAUDE_CONFIG_DIR`),
  `CLAUDE_SESSION_INGRESS_TOKEN_FILE`, `CLAUDE_TRUSTED_DEVICE_TOKEN`,
  `CLAUDE_REMOTE_TOOLS_BRIDGE_URL`, `USE_LOCAL_OAUTH`, `USE_STAGING_OAUTH` and
  `AGENT_PROXY_AUTH_TOKEN`, with the families of its background, bridge, runner, remote and local
  sign-in plumbing: every `CLAUDE_BG_*`, `CLAUDE_BRIDGE_*`, `CLAUDE_RUNNER_*`, `CCR_*` and
  `CLAUDE_LOCAL_OAUTH_*` name. Code holds the group once (`Sources/Core/Env/ProtectedEnv.swift`);
  every other site refers to it and adds only its own extras. The sites are the person and probe
  environments below, `unsetEnv` (4A.3 rule 3), the never-allowed list of 4A.2, `doctor`'s
  warning, and the typed checks of 4A.3, which use three subsets: the credential names of rule 2,
  the stored-login names of rule 5 and the hooks-off names of rule 6. Two base folders stay out
  of the group: `HOME` and
  `XDG_CONFIG_HOME`. When no `ANTHROPIC_CONFIG_DIR` is set, `claude` looks for a profile's
  credentials under `$XDG_CONFIG_HOME/anthropic`, else `~/.config/anthropic`, but the person's own
  tools need both names, so a person launch and a typed line keep them, while the probe gets
  `HOME` as the tool sees it and no `XDG_CONFIG_HOME`. This is an accepted limit.
- Two child environments. Probe and `auth status` children get an allowlist: `PATH` set to the
  folder that holds `claude` plus `/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin`
  (a Finder-started app or a LaunchAgent has only a short `PATH`; the system folders come before
  the two that Homebrew uses, which a group of users can write, and the folder of `claude` stays
  first, so a `claude` from Homebrew or the Command Line Tools still runs), `HOME`, `USER`, `LOGNAME`,
  `LANG`, `LC_*`, `TMPDIR`, plus `CLAUDE_CONFIG_DIR` only for a non-default folder. Everything
  else is dropped, including the protected group and an ambient `CLAUDE_CONFIG_DIR`, so a stray
  key or token can never bill the wrong account or fool a check. Proxy variables (`HTTPS_PROXY`,
  `HTTP_PROXY`, `NO_PROXY`, `NODE_EXTRA_CA_CERTS`, `SSL_CERT_FILE`) pass only when
  `probe.passProxyEnv` is true (default false), and only to the probe, never to the `auth status`
  sign-in check, which never gets them. Both environments take `USER` and `LOGNAME` from
  the system's user record (`Env.userRecord()`), whatever the caller has, because
  `claude auth status` calls a signed-in account signed out when `USER` is missing. When the system
  returns no record, the caller's own two values pass as they are, and a missing `USER` stays
  missing. In that state a signed-out answer of `auth status` reads as `check_failed` and tells the
  person to set `USER`, because it may only mean that Claude Code could not find the sign-in. Person launches (`login`, `run`) are interactive
  sessions, so they get the user's own environment minus the protected group (an ambient
  `CLAUDE_CONFIG_DIR` and `CLAUDE_SECURESTORAGE_CONFIG_DIR` included), `CLAUDE_JOB_DIR` and
  `CLAUDE_PID`, with the terminal attached. The same launch also drops every engine's home
  variable (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`) and the credential names of its own engine, then
  sets its own home variable only for a folder that is not the engine's default. Per child: a
  `claude` child loses the protected group and both home variables, and keeps `OPENAI_API_KEY`,
  `CODEX_API_KEY`, `GEMINI_API_KEY`, `GOOGLE_API_KEY` and `XAI_API_KEY`; a `codex` child also
  loses `OPENAI_API_KEY` and `CODEX_API_KEY` and keeps the other three; an Antigravity child loses
  `GEMINI_API_KEY` and `GOOGLE_API_KEY`. The probe allowlist above is stricter and drops all of
  them. A launcher's `unsetEnv` follows the same rows (4A.3 rule 3): a `claude` recipe names the
  home variable of every other engine (`CODEX_HOME`) and every credential and sign-in name the code
  lists by name, whatever any environment holds, and never names the five keys, and a `codex`
  recipe names `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `OPENAI_API_KEY` and `CODEX_API_KEY`, less a home
  variable it sets. A typed line for an engine other than `claude`
  cannot remove a variable, so it is not given while the shell holds that engine's own home
  variable or keys (for `codex`: `CODEX_HOME`, `OPENAI_API_KEY` and `CODEX_API_KEY`). One table in
  code (`ChildEnvironment`) holds these lists, and one switch makes each of them all seven names (a
  typed line all but `CLAUDE_CONFIG_DIR`) for every child. Every child of a Codex folder account
  (its read, its launch, `login` and `logout`) gets `CODEX_HOME` set to the account's own folder,
  `engines/codex/<label>/`, which is never Codex's default folder; `logout` gets the person launch's
  environment with no terminal input. `doctor` warns, by name only and never by value, when
  protected variables exist in the user's shell. In a chat shell it names only a credential name
  or a name that may switch hooks off, and counts the rest in one line.
- `--tools` does not cover MCP tools, so the probe also denies `mcp__*` tools and passes
  `--strict-mcp-config` with no `--mcp-config`.
- The two trust calls (5.8) use the probe environment above and run in the project folder itself:

  ```
  claude --setting-sources user workspace-trust --json --trust-only
  claude -p --output-format stream-json --input-format stream-json --verbose
         --setting-sources user --strict-mcp-config --no-session-persistence --safe-mode
  ```

  The first is the report. The tool reads its `trusted` value and its `root`, the main checkout, and
  waits at most 5 seconds. The second is the exchange (`ChildExchange`), whose limits are its own and
  not those of a Codex read: one `initialize` request, which names the folder and holds no prompt, so
  no model is called; 1 MiB for the line of the answer and for all output; 10 seconds for the answer;
  and then, with or without one, what is left of the 20 seconds of the whole copy, but at least 2, for
  Claude Code to end by itself. It can still be saving a renewed sign-in then (5.8), so no exchange
  starts with less than 5 seconds left. The answer also describes the account. The tool reads only
  whether the trust was recorded and keeps nothing of the rest. User settings alone, no MCP server and
  safe mode keep the project's hooks, `env` values, key helper and MCP servers from running. The whole
  copy, the version check, every report and the wait for its lock included, ends after 20 seconds.
- The runner finds `claude` only in a fixed list (`~/.local/bin`, `/opt/homebrew/bin`,
  `/usr/local/bin`), uses the path found there (not a versioned real target, so a Claude Code
  update does not break it), and refuses a file whose real target is not owned by the user or
  root, is writable by group or others, or has an access list that lets another user or group
  change it. The parent folder gets the same tests only for `~/.local/bin`, because Homebrew's own
  bin folders are group-writable on a standard install and testing them would reject every
  Homebrew binary, the tool's own CLI included. The folder that holds the real target gets them
  too, since whoever can change that folder can put another program in the real target's place,
  unless it is one of those bin folders: the folder of an entry of the list other than
  `~/.local/bin`, by its path as written or resolved. So the folders judged are `~/.local/bin`
  when the binary sits there, and the real target's folder, such as
  `~/.local/share/claude/versions` for the native installer's link, a cask's version folder under
  `/opt/homebrew/Caskroom`, or `~/.local/bin` itself for a file there; a file in
  `/opt/homebrew/bin` or `/usr/local/bin` has no folder judged. No executable path is read from
  config or any file in the data folder; a user with `claude` somewhere else links it into
  `~/.local/bin`.
- The access list test reads the list through the reader of section 13. An allow entry, inherited
  or not, also one that only passes on, for another user, a group or a qualifier that does not
  resolve to the user, refuses the file or the folder when it gives any right other than reading,
  running, listing, searching and reading its attributes or list: every bit counts but `read`
  (`list`), `execute` (`search`), `readattr`, `readextattr`, `readsecurity` and `synchronize`,
  which macOS keeps for Windows file sharing, so the generic rights of `sys/kauth.h` and any bit
  libc does not name count too. The rights are read whole from libc's external form of the list
  (`acl_size`, then `acl_copy_ext_native`, laid out as `kauth_filesec`), because `acl_get_perm_np`
  refuses the generic bits and `ls -le` does not show them, while the kernel still grants what
  they stand for. An entry for the user alone changes nothing, and so does a deny entry while the
  user can read the list. A list that cannot be read is refused.
- A lookup that stops, of the binary, of `~/.local/bin` or of the folder that holds the real target,
  is refused, not skipped: `realpath` or `stat` fails for a reason other than a missing entry, a
  path through a file or a loop of links, which leave nothing that can run there. The refusal says
  it cannot be checked and names where the lookup stops, found one name at a time with `lstat`, and
  with `readlink` for a link, which needs no right on its target: the first folder the user cannot
  search, or the first entry whose attributes the user cannot read, a link named as one. Only EACCES
  is a denial by an access list or a mode. An EPERM comes from a system policy, such as a sandbox
  profile or privacy protection, and so does an EACCES on a folder of the user's that has no access
  list and whose mode lets its owner search it; the refusal says a system policy keeps the user from
  that entry and that no chmod clears it, and names no command. It names a command where running it
  as printed lets the lookup through, after the `chflags` that clears a `uchg` or `uappnd` lock,
  which neither `chmod` can pass:
  - `chmod u+x` on a folder of the user's whose mode keeps its owner out;
  - `chmod -N` on a folder of the user's whose mode lets its owner search it and that has an access
    list, since nothing else there can deny that;
  - `chmod -N` on an entry that is not a link, which an events-only open (`O_EVTONLY` with
    `O_NOFOLLOW`, which reads nothing in it) shows to be the user's or root's (`sudo` first) and
    unlocked;
  - "If you own it", the user's own `chmod -N`, or `chmod -h -N` for a link whose target can still
    be read, on an entry the events-only open cannot reach, whose owner and flags the tool cannot
    read: when another user or root owns it, or a flag locks it, that command fails and the refusal
    stays.
  Every `chmod -N` it names says that it drops every entry of its access list, deny entries kept on
  purpose included. It never names a `chmod -N` for your home folder, which would also drop the
  entry macOS keeps on a home folder: it says to check the home's list with `ls -led ~` instead, or,
  when you cannot read the home's attributes, that reading its list needs that right too, so
  `ls -led ~` fails and `chmod -a` fails, and empties the list when you own it. It tells the home
  from another entry by device and inode, read through an events-only open of the home as written,
  which follows its links, and of the entry, or the entry's own `stat`, so a path that spells the
  home another way, through a link, in other letter case or through `/System/Volumes/Data`, is
  known too. A link counts as the folder it leads to, and one that leads to your home folder gets
  no command at all, since a shell can make a command on it follow the link there. When it cannot
  read them, it names no command for that entry unless it knows the entry is not a folder: a file,
  or a link that leads to one, keeps its own. It names none, and says why, for a link whose own
  list denies the user `read`, since `chmod -h -N` cannot open such a link; for an entry with a
  flag whose attributes the user cannot read, since the `chflags` command cannot read it either;
  for a folder of root's or of another user's, or an entry of another user's, which only its owner
  or an administrator can change; and for a system flag, which only an administrator can clear.
- Every command that would start `claude` refuses with one text that names the binary and the
  command that clears the list: `chmod -N` on the real target's path for the file and on the real
  folder's for `~/.local/bin`, with `sudo` first when root owns it, after the `chflags` that clears
  a `uchg` or `uappnd` lock, which `chmod -N` cannot pass; a system flag gets no command, since only
  an administrator can clear it. For the folder that holds the real target the text also names that
  folder, with `chmod -N` for its list and `chmod go-w` for its mode, after such a `chflags`:
  `chmod go-w` when the user owns it, and `sudo chmod go-w` for a folder of root's that others can
  write whose sticky bit is off, such as a global npm folder after `sudo chmod -R 777`, which leaves
  the file writable too, so the file is refused first, and `sudo chmod -R go-w` on that folder
  clears both; none for one of root's whose sticky bit is on, such as `/tmp`, which is shared on
  purpose, or for another user's. `pick` and `run --print-command` start no `claude` but return a
  line that does, so they refuse with the same whole text before their sign-in checks and probes, a
  dry run included, for every kind of account, and `pick` checks again before it writes a launch
  file; when no binary is found they go on, since none is refused. `run` itself finds the binary
  before it writes anything. `doctor` prints the text and exits 1.
- These checks leave four things unjudged, stated here and not checked:
  1. The runner starts the path it found, not the real target it checked, and the menu app starts
     the command line tool the same way (section 11), so the start follows the links again: a link
     swapped between the check and the start runs another program. Swapping one takes the right to
     change a folder on the way, such as the folder that holds a link or a folder above it. At the
     default modes of the standard layouts that is you and root, and for a cask or an npm install
     also the group that owns Homebrew's folders (`admin` on a standard install), whose bin folders
     are not judged. Starting the real target instead would leave the same window wherever a folder
     above it is not judged (item 2).
  2. The folder of a link the lookup follows, other than `~/.local/bin`, and the folders above the
     real target's folder, up to the first folder that root owns and others cannot write, are not
     judged: for the native installer's link `~/.local/share/claude`, `~/.local/share`, `~/.local`
     and your home folder; for a cask or an npm install folders such as `/opt/homebrew/Caskroom` and
     `/opt/homebrew/lib`, which a standard Homebrew install leaves writable by its group, as it does
     its bin folders, so judging them would refuse every cask and npm install. Whoever can change
     one of these folders can swap what the path resolves to between the check and the start, or,
     before the check, point it at another file that passes these tests, such as a program that root
     owns, whose folder is then the one judged.
  3. A program that `claude` starts by name is found on the child's `PATH` with none of these
     checks: for a probe and `auth status`, in the folder that holds the `claude` found, then in
     Homebrew's bin folders, which are not judged, then in the system's; for `run` and `login`, on
     your own `PATH`. Examples are the `node` that an npm install runs through `#!/usr/bin/env node`
     and the `security` tool that Claude Code runs to read the Keychain. Whoever can write a folder
     on that `PATH` ahead of the program's own can run a program in its place as you. The tool
     starts each child of its own by a full path.
  4. The line that `pick` and `run --print-command` hand out starts `claude` by name, so it runs the
     `claude` your shell or your launcher finds on its own `PATH`, which the tool does not check:
     another binary of the list earlier on that `PATH`, a `claude` outside the list, an alias or a
     shell function. Their check judges only the binary the runner would start, the first of the
     list that exists, and none when none exists.

### 6.3 Cache and age

Each reading carries `source`, a `readAt` (when the last probe that fed it finished, which the age
rule reads) and one entry per window with its own `readAt` (when a reading last showed the stored
value). A reading that shows the stored value again in the same window moves that window's `readAt`
to its own time, so a refresh that finds no new use still shows when it ran. One lower value changes
neither the stored value nor its `readAt` (the early reset rule below). The Fable reading follows
the same rule, and the Fable age rule counts from its `readAt` (7.4). When the clock stands more
than a minute ahead of the time the Mac was awake during a probe, as after sleep, the reading is
dated at the probe's start plus that awake time and not at the wake.
`state/readings/<label>.json` is a fixed set of keys that a golden test pins, apart from the note
of a signed-out Codex read (Providers, Codex): `schemaVersion`,
`source`, `readAt`, `windows`, `fable` and `fableProbedAt`, and for a token account `tokenStamp`,
the stamp of the token file the probe that fed it ran with (4A.5). `fable` has `source` `probe`
(with `usedPercent` as a share of the Fable cap, `resetsAt`, `readAt`, `weeklyUsedPercentAtRead`)
or `estimate` (with `upToPercentOfWeekly` and `guaranteedRoomPercentOfCap`, section 7.4). A window,
or a `probe` Fable reading, whose last reading showed less use also holds `lowerSince` (the early
reset rule below, and 7.4). Version 1.4.0 and earlier ignore that key.
`fableProbedAt` is the time read once the account's plain step ended, before the last Fable probe
counted as tried began; in `refresh` the status rebuild that records the plain step comes between
(6.4). It is noted once the command takes that probe's result (6.2), so the once-a-day limit of
`refresh` holds when one fails, and a probe that is not counted leaves it as it was. An early
reset of the week
that drops the Fable reading takes it out (7.4). `refresh` takes a result that
holds a probe's rejection only once a status rebuild has saved it in `state/current.json`, so a
Fable probe whose rejection the status could not record is not counted, and the next `refresh`
runs it again (6.4). `refresh --force` does not lift that limit.

None of those keys names an account: readings are kept by label. `state/readings/<label>.json`
holds the reading last saved under that label, and everything that reads one for an account (the
checks of 6.2, the merge and the age rule below, `pick` and `status`) reads the one under the
account's current label. So each command that changes which account or sign-in a label stands
for moves or deletes that reading under the locks it saves the change under. A rename (`config set
<label> label <new>`, a `login` account only, 4A.4) moves the account's reading to its new label
just before it saves the registry, where it replaces a reading stored there before (or deletes
that one when the account has none), and leaves none under the old label, so the account is judged
by its own newest reading or by none, a rename back included; a rename that the registry save
refuses takes back the copy under the new label and keeps the account under its old label with no
reading, as an email change that the save refuses does (below). `add` and `init` delete a reading
another account left under the label they
give a new account, so its own replies set its reset times. `config set <label> email <new>` on a
`login` or `folder` account deletes the label's reading when the new email differs from the
stored one, compared without letter case as the sign-in check compares them, just before it saves
the new email (12); the same email again, in any letter case, keeps the reading.
`config set <label> plan <plan>` deletes it the same way, just before it saves an accepted plan
(7.1). Every token save of a token account's `login`, a first one included, deletes the label's
reading before it writes the token file (4A.4), so a reading that stayed while the token file went
missing, as after a restore from a backup that left out `tokens/`, never judges the new token.
`remove` deletes the
reading with the account, and `uninstall` deletes every reading (4A.4, 12). Nothing else moves or
deletes a reading: an email or label changed by a hand edit of `config.json`, or a token file put
in place by hand, keeps the reading stored under the label, which then counts like any stored one
(section 14, T16).

A delete counts as done when no file is left at the reading's name that `load` would read: a missing
file counts as deleted, and so does an entry that is not a regular file of yours, such as a link,
which `load` never reads as a reading and which the delete leaves alone. A reading that the delete
leaves, such as in a `state/readings` folder at mode 0500, which still opens and reads, on a reading
file with the `uchg` flag (Finder's Locked) or under an access list entry that denies delete, or a
file of yours there that `load` cannot read now, stops the command before it saves its change, and
its text names `~/.agent-balancer/state/readings` and, when the writer's checks see it, what keeps
the delete, with its fix. The email or plan change, `add` and `init` then save nothing and say `Nothing
was changed.`, the token save writes no token file and says the new token was not saved, and the rename
changes nothing and says `The label was not changed.` (4A.4); each exits 1, so no reading taken for
another sign-in, token or account judges the new email, token, label or account. `remove` checks
first, before it deletes anything, and a readings folder or reading file that check refuses stops it
there with `Nothing was deleted.`; a reading still there after its delete stops it once it deleted
the token file and before the label's leases and the registry entry go, with a text that says what
it deleted and kept, and a rerun once the reading can be deleted finishes it (4A.4).

The email or plan change, the token save, the rename, `add` and `init` each hold the pick lock and, for
each label whose reading they move or delete, that label's probe lock
(`locks/probe-<label>.lock`), and let neither go until they have saved the change and moved or
deleted the reading. A `refresh` holds a label's probe lock from a registry check it makes once
it has the lock until it has saved its reading and run the status rebuild that records it (6.4), and
goes ahead only while the saved registry still
holds the account it was given under that label, with the same `accountKey`, kind and email (the
email compared without letter case), or while no registry is saved. So a probe already under way
when one of those commands starts saves its reading first, and the command then moves or deletes
that one too. After an email change, a rename, an `add` or an `init`, a probe that waited for the
lock, or that a `pick` or `refresh` began from a registry read before the change, runs no probe and
saves nothing (`refresh` prints
`not checked: the account or the data folder changed meanwhile`). A token
save leaves the registry holding the same account, so a probe that waited for its lock goes ahead
and reads the token file as the save left it, with the new token. A plan change leaves it too, and
such a probe goes ahead with no reading of the old plan to merge with. No reading taken for the old
account, sign-in or token is saved under the label after the change: the next probe there starts
from the moved reading or from none, at `pick` or `refresh` after a rename or an email change, and
at the first check of a token save. `pick` and `run` read the registry again once they hold the
pick lock, and neither judges nor starts an account that it no longer holds under its label
(7.2 rule 7). `remove` and `uninstall` take only the pick lock, so a check of any engine looks again
once its program has answered: when the setup went, or the saved registry no longer holds the
account, it saves nothing and `refresh` prints the same line. A check that looked in the instant
before `remove` saved the registry can still leave a reading under the removed label; `add`, `init`
and a rename onto that label delete it before an account starts on it, and so does a rerun of
`remove <label>`. A command waits for a probe lock, while it holds the pick lock, up to the probe
timeout plus the Fable probe timeout plus 60 seconds, 140 seconds with the defaults, so a `pick` or
`run` that starts meanwhile can stop at the pick lock (7.2 rule 7). The locks are always taken in
one order: the pick lock, then a probe lock. The one exception to the long wait is
`config set <label> plan`, which the menu's Accept new plan button runs under a time limit of 120
seconds: under the pick lock it waits 1 second for the probe lock, and when a check holds it, it
lets the pick lock go, waits up to 20 seconds in all for the probe lock with no other lock held, and
starts again from the pick lock. When the command cannot have the probe lock, it changes nothing and
says `A check of '<label>' is still running, so nothing was changed. Try again in a moment.` A probe
lock is also held through status rebuilds: a refresh records each account's result before it lets
that account's probe lock go, after the plain step and again after a Fable probe, and `login`
records its first check the same way (4A.5). Each such rebuild waits up to 30 seconds for the
history lock (section 13), so while other rebuilds hold that lock, a probe lock can stay held past
that wait, and the command refuses as above.

The rebuild that an email or plan change or a token save runs records no `limit_cleared` for the
label whose reading it deleted, as a removed account's records none (10.3): that limit belonged to
the old sign-in or token and did not clear. A limit that the account's entry kept through an error
goes in the same rebuild, so a limit of the new sign-in is a new one, with its own start. Another
rebuild that runs while one of these commands works, such as one during the email change's own
sign-in check or the token save's first check, does not know of the delete and can record one. A
command that stops once it has deleted the reading runs its own status rebuild with that reading
marked as dropped before it exits 1: an email or plan change or a rename that the registry save
refuses (4A.4, 12), a token save whose token file write fails after the delete (4A.4), and a
`remove` whose lease save or registry save fails after it (4A.4). Each keeps the account in the
registry, with its email, plan, `noLimit` and label, and its token file unless `remove` deleted it,
but with no stored reading, so the next probe reads the account anew, and no later rebuild records
`limit_cleared` for the limit that reading showed. Only a command killed between its delete and
that rebuild, or a rebuild of its own that does not run, as when the history lock stays held past
its 30-second wait (section 13), leaves the next rebuild to record one. A rename that the save
accepts moves the reading, so the account's state stays as it was.

`status` shows the age; the menu greys a Claude row whose reading is older than twice the refresh
interval, all but the main badge, to keep its contrast. A row of another engine goes grey at the
age a pick of that engine refuses (section 4A.5), so no row
reads as fresh that a pick leaves out. `pick` refreshes any candidate whose reading is older
than `picker.maxReadingAgeMinutes` (default 15) and skips the probe when the reading is younger
(unless `refresh --force`). This holds for Claude accounts only; an account of another engine is
never refreshed by a pick (section 4A.5). If that refresh fails, the candidate is skipped with
reason `stale reading, refresh failed`. For the protected account a stale reading is treated as
worst case (not eligible), never as zero use.

Readings merge by one rule: within one window (the same `resetsAt`, to the minute) one reading never
lowers the stored use, so each new reading is merged as the maximum for that window. A reading that
claims a later `resetsAt` before the stored reset time has passed is discarded, except that a reply
with the stored use or more moves the reset time of a window a pick reads (below). Only a second
low reading in a row ends the hold sooner (the early reset rule below). Whether a stored
reset time has passed is judged at the new reading's own time (its `readAt`, the clock read when
its probe ended), never at a later read of the clock. So a reset time
decides how long a stored use holds at most, and a fake one that passes the range of 6.2 holds its
window the same way: the merge keeps the stored use, and discards every reading with another reset
time, until that reset time has passed or a second low reading in a row replaces the window. For
`five_hour`, `seven_day` and the Fable window, the windows a pick reads, a held window never shows
less use than the newest reply gives: a discarded reading with the stored use or a higher one still
gives the window its use and its `readAt`, so a hold never shows less use than the reply says, and
a reply with the same use keeps the window fresh. Such a reply also gives the window its reset time
when that time is still ahead and the reply was read after the stored reading, because a use that
does not fall cannot free a full account. A reply with no reset time keeps the stored one. A reply
whose reset time had passed when it was read changes nothing in a stored window with a later reset
time, because its use belongs to the window that ended. A single wrong reply can show a wrong reset
day until the next reading, and a main account's reserve line (7.2 rule 2), which reads the days to
the weekly reset, follows it. When one reply names one
of these windows more than once, its entries merge by the same rule, and because they were read
at one moment the highest use among them stands, in any order, with one exception, also in any
order: an entry whose reset time had passed when the reply was read is left out when another
entry's reset time is later or unknown, because its window had ended, so its use never counts
toward the window after it. The range caps the hold at
one window length plus 300 seconds after the probe that reported it: 5 hours 5 minutes for
`five_hour`, 7 days 5 minutes for `seven_day`, the Fable window and any other name that starts
with `seven_day`, and 31 days 5 minutes for any other name. From that time on,
the next reading with a later reset time replaces it. A stored `resetsAt` more than its window
length plus 600 seconds after the new reading's time (a file from before the bounds of 6.2, an
edited one, or a reading taken while the clock ran ahead) is not trusted, so the next valid
reading replaces it at once. A stored file that does not decode as a whole, or whose `source` is
not one a reader writes (`probe`, `app_server` or `usage_command`), reads as no reading, and the
next good probe writes a new one; `estimate` is only ever a Fable reading's `source` (7.4), so a
whole reading that names it reads as no reading for every account, and `pick` probes a Claude Code
account before it judges it. When a reader saves over a stored file that was there and did not read
as a reading, the log gets one line, `replaced the stored reading of <label>, which was not a
reading this tool writes`; reading such a file logs nothing. A stored reset time that does not
decode reads as unknown, and a stored use outside 0 to 100 is dropped. A
stored file that cannot be read at all (for example a link, a file that is not regular, or one
over 1 MiB) is neither read nor replaced: every refresh of that account fails until the file can
be read, and `pick` skips the account as `no weekly reading`. A reading whose
`resetsAt` has passed, that has no weekly value, or that is dated more than 60 seconds in the
future counts as stale: it is refreshed first, and the account is skipped with
`window reset, refresh failed` or `no weekly reading` if that refresh fails. The two
`refresh failed` reasons end with why the check of that pick failed, in the tool's own short
words and never the vendor's text, when the tool has words for it. When a check failed and no
account was refused for its use, the answer begins `No account could be checked.` and not
`No account has room.`. When the cause was a reply with no 5-hour usage, it ends with the step: run
`agent-balancer status` if the plan has no 5-hour limit. A reset time in a reason, and in the text of a `limited` event,
reads as its date, as in `status`, when it is exactly seven days after today. A plain check that failed is noted beside the stored reading, and for a
minute after it a pick passes over that account, an early probe included, while the picker would
hand out an account that has a fresh reading, the open picks counted, and the passed-over account's
reason says its last check failed and was not asked again; `refresh` and Refresh now check as
before. `pick` and `refresh` probe an account whose stored five-hour or weekly reset time has
passed, even when the
reading is younger than `picker.maxReadingAgeMinutes`. Each judges the reading before it waits for
the account's probe lock and again once it holds it, so when several wait for one account after a
reset, the first one probes and the others use the reading it stored. `pick` decides only after its
probes and its wait for the pick lock, so it also probes an account whose reading would pass
`picker.maxReadingAgeMinutes` by then: within what is left of `picker.deadlineSeconds` plus the 30
seconds of the lock wait, and never more than half the age limit. It also probes an account with a
lease that is no longer open but still counts (7.2 rule 7), since a new reading shows what that
launch used. A reset time that passes in the wait is handled under the lock: once `pick` holds it,
it reads again each account that this pick read or found fresh, and whose reading is now too old
or past a reset time. That read ends with the sign-in checks under the lock (6.3), so the two
together take 10 seconds, and an account whose probe failed in this pick is not read again. A pick whose only probes are these early ones, all
of them for readings that are still young, waits for them at most 10 seconds, since its caller gives
up after 30; a probe that is not done by then leaves the stored reading in use.
For a `main` account a launch is allowed only on a probe reading from the current window no older
than `picker.maxReadingAgeMinutes`. The pre-pick refreshes run in parallel (at most 8 probes at once,
6.4) and end after `picker.deadlineSeconds` (default 45), counted from the start of the pick in
running time, so a sleep of the Mac uses none of it; a candidate whose refresh
fails with `check_failed`, or whose plain probe is still running at the deadline, is recorded as
`check_failed` and skipped as stale, unless its stored reading is still young enough when `pick`
decides, as after an early probe, and is then judged on that reading; one whose probe had not begun
by then is judged on its stored reading, with nothing recorded for it, and one whose Fable probe
alone is still running is recorded by its plain step (6.4). `pick` does not wait for a probe left
running past the deadline, and its process ends with its answer, so what that probe reads is saved
only if the probe ends before that process does; an auth error it gets before the pick's status
rebuild is recorded all the same (6.4).

**The early reset rule.** The service can put a window's use back before its reset time. The merge
rule alone would then hold the old use until that time, up to 7 days. But one reading with less use
can also be a mistake of the service, and it must not make a full account look free. So it takes two
in a row. The first low reading changes no use, no `resetsAt` and no `readAt` of the window. Only
its own time stays, in the window's `lowerSince`, which no pick, status, event or history line
reads. The next reading of the window decides:

- Less use than the stored value, at least 300 seconds after `lowerSince`: the reading replaces the
  window as a whole, with its use, its `resetsAt` (the old one, another one or none) and its
  `readAt`.
- Less use, but sooner: `lowerSince` keeps the time of the first one, so refreshes close together do
  not put the moment off.
- The stored use or more: `lowerSince` goes, and the merge rule applies. Two low readings with this
  one between them change nothing.

The two low readings need not show the same use, only less than the stored one. So a small dip and
then one mistaken reading of 0 percent do show a full account as free, until the next reading with
its real use. When the new use reaches the stored use before two readings have shown less, the tool
does not see the reset: a window a pick reads takes the reply's reset time when that is still
ahead, and the Fable reading follows its usual rules (7.4).

The rule is the same for every window, and `refresh --force` follows it too. Neither this rule nor
the merge rule holds for a Codex or Antigravity account: a new reading there replaces the stored
windows at once. The rule counts from the readings' own times. A `lowerSince` ahead of the new
reading's time, as after a clock that ran ahead
is set right, counts as none, and the new reading's time takes its place. The entries of one reply
were read at one moment, so they never count as two readings. A stored window with no reset time
holds nothing against a reading that names one, so one low reading replaces it. Apart from
`--force` and the cases 6.1 lists, a probe runs only once the stored reading is
`picker.maxReadingAgeMinutes` old, so with the defaults the next one is late enough: the background
refresh (6.4) shows the new use within about two hours of the reset, and a pick can find it sooner.
The account stops being `limited` with one `limit_cleared` event (10.3). The `notBefore` of that
event is the time of the reading before, which was a low one too, so the reset itself can lie before
`notBefore` and not between the two times.

Stored window names that no reading reports are evicted, and the rule is the same for every name.
When a probe reading is merged before it is saved, each stored window that the reading does not
carry is dropped when its `readAt` is more than 32 days before the new reading's time, or more
than 60 seconds after it (a clock that moved back). A window's `readAt` is never later than the
last reading that carried it, so a name that no reading has reported for more than 32 days goes
at the next saved reading; and 32 days is longer than any window a reset time may span (31 days
plus 300 seconds), so a window whose reset time may still be ahead stays. A dropped name that a
later reading reports again starts over. Then at most 14 stored names other than `five_hour` and
`seven_day` stay: those the new reading carries first, then the newest `readAt`, then name order.
Every recorded probe reading carries `seven_day`, and carries `five_hour` whenever the stored
reading holds one (6.2), so neither is ever a name the reading leaves out, and eviction never
removes them; the merge also keeps them itself, so a later change to the probe rule cannot turn a
picker refusal into a pick. For an account whose `noLimit` lists `five_hour`, the store takes the
stored 5-hour window out before the merge when a reply comes without it. Nothing is evicted when a
file is loaded, after a failed probe, or when only the Fable probe time is saved, and eviction never
touches the Fable reading, the reading's own `readAt` or the file format.

### 6.4 Refresh cadence and daily cost

A probe costs about $0.008 API-equivalent. A plain probe is skipped while the stored reading is
younger than `picker.maxReadingAgeMinutes`, except in the cases 6.1 lists, so real cost can be
lower than the table. The table leaves out the Fable probe, which runs even on a fresh reading, as
4A.6 says.

| Background cadence (5 idle accounts) | Probes per day | API-equivalent per day |
|---|---|---|
| Every 15 minutes | 480 | $3.84 |
| Every 30 minutes | 240 | $1.92 |
| Every 60 minutes, background only | 120 | $0.96 |
| Every 60 minutes plus the pre-pick refresh at about 20 picks a day (default) | about 180 | about $1.44 |
| On demand only (about 20 launches a day) | about 20 | about $0.16 |

The default is 60 minutes in the background plus the on-demand refresh before `pick`.

One refresh runs at most 8 probes at once (`Refresher.maxProbesAtOnce`). Each probe is its own
`claude` process, so a long account list would otherwise start that many processes together; 8
is above the 5 accounts this table assumes, so a usual refresh or pick never waits. With more
accounts, the rest wait for a free slot and each is probed as soon as one frees, so every account
is still read. Each refresh starts at a randomly chosen account and takes the rest in list order,
going back to the top after the last, so when more accounts are slow than there are slots, the
accounts left waiting change from one refresh to the next instead of always being the last ones
in the config. When a pick's deadline passes, no probe begins after it, plain or Fable. An account
whose probe has not begun, still waiting for a slot or for its lock, is not probed, and nothing
is recorded for it: only a probe that ran changes an account's status, so its status, events and
history keep what they showed, and the pick judges it on its stored reading (a stale one is
skipped with `stale reading, refresh failed`). An account whose plain probe is still running at
the deadline is recorded as `check_failed`. An account whose Fable probe is still running is
recorded by its plain step alone, a fresh stored reading or a plain probe that finished. `pick`
does not wait for that Fable probe, and its process ends with its answer, so what the Fable probe
reads is saved by the usual rules only if the probe ends before that process does. A probe still
running at the deadline that ends with an auth error before the pick's status rebuild is
recorded as the account's `login_rejected` in place of the above, also when the pick ends with
the `pick busy:` refusal (7.2 rule 7), and when it ends so before the pick decides, while the
pick waits for the pick lock or checks sign-ins again under it, the pick skips the account as
`login rejected`. A Fable probe
still running when the pick rebuilds the status is not
counted as tried (6.3), so it stays due instead of waiting a day.

A `refresh` runs no probe, plain or Fable, for a Claude Code account whose last day (`endsAt`, 7.1)
is over, with `--force` too, because no pick takes that account. It prints `<label>: not read: the
account has ended`, and still makes the free sign-in check of 6.1, whose error counts as for any
other account. `refresh --label <label>` probes the ended account that you name. A Codex account
whose last day is over is not read either and prints the same line, unless you name it with
`--label`, which reads it and lets a failed read make the command exit 1. A `refresh` also starts no
probe in a folder account that is not linked or whose links are broken, with `--force` too, because
Claude Code would run there with its own defaults, and by the vendor's pages a start can delete
chats older than 30 days. It keeps the stored reading, prints `<label>: not checked: its settings
are not shared` and `link <label>` for an account that is not linked, or `<label>: not checked: its
shared settings are broken` and `link --repair <label>` for a broken link, counts no failure, and
still makes the sign-in check. For each account whose sign-in check finds an error, `refresh` prints
`<label>: Error <code>: <text>`, in the words of the account's row. It exits 1 for a check that
failed or a sign-in that the service refused, but not for `plan_changed` or the missing recorded
email of a login or folder account, which wait for your decision in the row and leave the exit
status at 0 when every reading worked. A usage check that fails for another reason still exits 1.
It prints no such line when the account's probe failed, which has its own line, when the
account changed while the refresh waited, or when the row reads as ended instead.

The menu app runs `agent-balancer refresh` at launch when `status.json` is missing or older than
`refresh.backgroundMinutes`, or when the reading of an account that has not ended is. Then it asks
at least once a minute whether a refresh is due: when the interval that `config.json` holds at that
moment has passed since the last one, twice after a failed one (5 and 10 minutes later, or the
interval when that is shorter), and when an account can be read but shows no weekly use that the
last refresh did not already leave unread. A full refresh that runs when one falls due, such as one
a click started, counts as that one, while a click on one engine's refresh button does not, and a
click on an engine's refresh button during a refresh waits for it and runs once. After `init` with
the app open, the account row reads "Reading accounts" for at most a minute, until the loop finds
the new row unread. A `config.json` that loads with no status file starts no refresh, so the panel
says "Reading accounts. The first reading takes a minute." until the next timed refresh or a click
on Refresh now. It runs `agent-balancer status --cached` every 60 seconds so new readings show up.
While `config.json` cannot be read and that poll fails, the menu keeps its rows and shows the first
line of the poll's error as its red banner, without a Copy button and without Next launch. Every
`refresh` rebuilds `status.json` (section 4) as each account's probes end, before it lets that
account's probe lock go, and once more at its end with the sign-in checks and each result whose own
rebuild did not finish with `state/current.json` saved (section 13), so a refresh that the menu ends
after its 300 second timeout keeps what its finished probes found, unless such a rebuild was skipped
at its 30 second wait for the history lock, saved no `state/current.json` or failed, or the menu
ended the refresh after a probe finished but before that probe's own rebuild did. A token account's
rejection it keeps in those cases too: as the probe answers, before that rebuild, `refresh` writes
the rejection to `state/token-rejections.json` (section 13), dated as the rebuild would date it, and
the terminate signal the menu sends waits until that write is done, then ends the process. The
menu's end stops the process, so the last rebuild does not run, and those results are lost from the
status: a reading that a working probe stored shows at the next rebuild, a token account's rejection
still keeps the token out, since `refresh` wrote it apart from `state/current.json`, and any other
error is lost until the account's next probe. A failed plain probe leaves the reading as old as it
was, so the next refresh probes the account again; a Fable probe whose own rebuild had not finished
is not counted as tried (6.3), nor is one whose rejection its own rebuild did not save in
`state/current.json`, so the next refresh runs it again, while any other whose own rebuild was
skipped or saved no `state/current.json` was counted and runs again once a day has passed. Until
then `pick` and `run` judge the account as they did before that probe, except that a token account's
kept rejection keeps the token out. Such a rejection is still lost when the signal comes in the
moment between the probe's answer and the start of that write, or when the write still waits for
`locks/token-records.lock` as the menu kills the process 2 seconds after the signal; a write that
cannot take that lock within 30 seconds is left to the probe's own rebuild, which saves no
`state/current.json` either while that lock stays held (section 13). It is lost too while a file
that cannot be opened as a lock (a folder, a link or another user's file) is at
`locks/token-records.lock`: that write gives up, and every rebuild fails, as it does with such a
file at `locks/history.lock`; `status` names the file in its refusal. This version has no command
that schedules `refresh` for people who use only the CLI: `schedule install` and `schedule remove`,
which would manage a user LaunchAgent, are parked for a later release.

`agent-balancer signin-check` checks the sign-in ends again with no usage probe: it runs `claude
auth status` for each `login` and `folder` account (6.1), works out each `token` account's estimated
end from its token file's dates (4A.4, no `claude` process), rebuilds the status and prints one line
for each account: the label, its `signIn.level`, its end (`yyyy-MM-dd`, on the person's own day as
`status` shows it, except the day that Claude Code's text line states, which is UTC; the later end
after "to", when there is one, is always on the person's own day) and the command to run when the
level is not `ok`. A row with no known end prints "no sign-in end known". An account that `claude
auth status` reports as signed out is a finished check with a bad result: the line says it is signed
out, its `signIn.level` is `error`, and the command still exits 0. An account whose check could not
be made (`claude` is missing, exits non-zero without a status, times out or prints output that does
not parse) prints a line that says the check failed and why, and that what is stored comes from an
earlier check; the stored state is kept, the other accounts are still checked and printed, and the
command exits 1. It costs one `claude auth status` call for each `login` and `folder` account (two
while the text line is read, 6.1) and no model call. The checks share a window of 55 seconds, and
the menu app ends the command at 120. A `claude` that a check ends at the window's end can be
renewing the sign-in and saving it only at the end, so it gets 20 seconds between the terminate
signal and the kill signal, where any other program gets 2. No check starts with less than 30
seconds of the window left; it is printed as failed with "the check was not finished", and the
stored state is kept. The longest way through is 55 + 20 + 2 + 2 (the kill wait and the wait for the
output) + 30 (the status rebuild's wait for its lock) = 109 seconds. The terminate signal from the
app ends a running check after 1.5 seconds, as before.

`agent-balancer signin-noted <label> --ends-at <instant>` keeps the record of the sign-in the menu
app has already given a notice for, so the app writes no file (sacred constraints 4 and 9).
`--ends-at` is required and takes an ISO 8601 instant in the form `status.json` writes (for example
`2027-01-07T02:29:01Z`): the notice key the app's notice was for, not the row's current one. The
command records that instant for the label, or keeps a later one already stored and never lowers it,
unless the instant is the notice key of the sign-in the account has now, which replaces a later one
stored for an earlier sign-in, so a sign-in that changed between the notice and the record is never
marked as noticed. It runs no `claude` process, no sign-in check and reads no credential. Under
`locks/pick.lock`, like every registry writer, it saves the instant for the label in
`state/signin-notices.json` through the no-follow writer, which also drops the entries of labels the
registry no longer holds. It rebuilds the status and prints `<label>: sign-in notice recorded for
<yyyy-MM-dd>.` (UTC) with exit 0. A label no account holds prints a plain line and exits 1 with
nothing written, and a missing or unreadable `--ends-at` prints the command's usage line and exits 1
with nothing written. It has no chat-shell refusal: like `refresh` and `signin-check` it changes no
consent or setting, and the menu app may run it from a session started in a chat.

A sign-in's notice key is its `latestEndsAt`, or its `endsAt` when `latestEndsAt` is null: the
date both of Claude Code's sources agree on, so a failed `--text` read (which moves `endsAt` from
the earlier date to the later one) does not repeat a notice, and a new sign-in, which has a new
end, does. A sign-in with no known end has no notice key and no notice. Every status rebuild reads
the file and sets `signIn.notifiedEndsAt` of each row to the label's entry, the notice key of the
sign-in the last notice was given for, or null (10.1). The app posts a notice when the row's level
is `warning` or `error` and `notifiedEndsAt` differs from the row's notice key, but never for a row
whose state is `ended`, because signing in does not make that account usable. When the end date
moves or goes, the notice that is still due comes. A notice that macOS does not take (the
person has not allowed notices, or the post fails) is not recorded, so the next start of the app
tries it again; a status row that names no end leaves a notice that waits for its record alone. A notice for an ended sign-in gives the day it
ended only once the time has reached the notice key; a sign-in rejected earlier gets the title and
the command alone. A file that is
missing, of another schema version or cannot be read as one counts as no entry, so a notice may
repeat but is never lost to it, and the next write replaces it. A rename of an account moves its
entry to the new label after the registry is saved, a change of its sign-in drops it, and `remove`
drops it once the registry is saved; a drop or move that fails leaves a stale entry, which only
repeats a notice and which the next `signin-noted` removes.

The menu app runs `agent-balancer signin-check` once a day. A check that fails (the command exits
1, or does not answer in time) is tried again after an hour; after a good one the next waits a day.
The check never runs at the same time as the app's own refresh: a refresh asked while a check runs
starts when the check ends, and a check due while a refresh runs waits for it.

## 7. The picker

### 7.1 Config

```json
{
  "schemaVersion": 1,
  "accounts": [
    { "label": "main", "kind": "login", "role": "main", "email": "main@example.com",
      "accountKey": "00000000000000000000000000000001", "expectedPlanTier": "max_20x",
      "reserve": { "points": [ { "daysLeft": 5, "maxUsedPercent": 50 },
                               { "daysLeft": 2, "maxUsedPercent": 90 } ],
                   "marginPercent": 5 },
      "fable": { "allowLaunches": false } },
    { "label": "pool-a", "kind": "folder", "role": "pool", "email": "pool-a@example.com",
      "accountKey": "00000000000000000000000000000002" },
    { "label": "pool-b", "kind": "folder", "role": "pool", "email": "pool-b@example.com",
      "accountKey": "00000000000000000000000000000003", "endsAt": null, "endingSoon": true }
  ],
  "picker": { "limitedAtPercent": 95, "minRoomPercent": 5, "maxReadingAgeMinutes": 15,
              "deadlineSeconds": 45, "leaseMinutes": 10, "expectedRunPercent": 5,
              "endingSoonAssumeDays": 2 },
  "fable": { "capPercentOfWeekly": 50, "probe": true, "probeBudgetUsd": 0.50,
             "probeTimeoutSeconds": 20, "minRoomPercentOfCap": 10,
             "recheckAfterWeeklyRisePercent": 5 },
  "launch": { "settingsKeys": ["env"], "envNames": [], "keepDays": 35 },
  "probe": { "safeMode": true, "timeoutSeconds": 60, "passProxyEnv": false },
  "refresh": { "backgroundMinutes": 60 },
  "history": { "retentionDays": 35 },
  "menu": { "showFable": false }
}
```

The tool cannot learn a
subscription's end date, because none of its sources carries one. An account that ends soon is
marked `endingSoon: true` (`config set <label> ending-soon true`): the picker spends such an
account first within its 5-hour group (rule 5 in 7.2), and the tool notices the end itself on the
day the plan tier drops (section 9, `account_ended`). `config set <label> ends <date>` sets a date
that is known.

An account keeps one end marker: `config set <label> ends <date>` also clears `endingSoon`,
`config set <label> ending-soon true` also clears `endsAt`, `config set <label> ends none` clears
both, and `ending-soon false` clears only the flag. Each is one save, so one change never leaves
both markers or neither. `add` refuses `--ends` with `--ending-soon`. A config saved earlier with
both keeps working, the date first as the picker and the window read it, until the next change
clears one. `config set` saves under the pick lock, like every command that saves the registry
(4A.4).

A token account also carries `tokenCreatedAt`, an ISO 8601 time that `login` sets each time it
saves a token (4A.4). It is optional, so a config from before it stays valid at schema version 1.

Every account also carries `expectedPlanTier` and `accountKey`. `init` refuses a sign-in that
reports no email, and records the tier `auth status` shows, or says that it recorded none; for an
added account the first `refresh`, or folder `login`, whose sign-in check placed the expected
account's sign-in in its own folder, for the email the account has when the plan is saved, records
it (10.1). `config set <label> email <new>` on a `login` or `folder` account forgets the tier and
clears `noLimit` (below) in the same write that saves a new email, and records the new sign-in's
tier when its own check places it; otherwise the next such `refresh` or folder `login` does, so the
first check that places the new sign-in reports no `plan_changed` and ends no account marked
`endingSoon` by plan. An ending-soon plan drop that a check of the old email marked (10.1) ends with
that email: the first status rebuild after the email changes, the email change's own included,
clears it, so `status` and `pick` agree on such an account.

`config set <label> plan <plan>` accepts a changed plan: it records the plan the last sign-in check
saw as `expectedPlanTier`, deletes the label's stored reading, and no check replaces a recorded plan
by itself. `<plan>` is the plan the person was shown, by the row's `planTier` (10.1) or by `config
show --emails`, which prints the seen plan under the recorded one while the person can accept it.
The command starts no check to find the plan. It reads what the last checks recorded in
`state/current.json`, not the row, because the row hides the plan after a probe that gives
`check_failed`, as every probe does while the stored reading has a 5-hour window, the new plan has
none and `noLimit` does not say so (6.2). It exits 1 and changes nothing when `<plan>` is not the
seen plan, when no plan was seen for the account's current email, when the last check or probe found
another account signed in or the sign-in rejected, when the seen plan is the recorded one or none is
recorded, for an account marked `endingSoon`, whose plan change ends it (section 9), and for a token
account or another engine's account. The reading goes because one reading never lowers a stored use
(6.3), so a reading of the old plan would judge the new one until a second lower reading or the
reset. Once the plan is saved, the command runs the sign-in check that `config set <label> email`
runs, so the row loses `plan_changed` at once, or shows and prints what that check found, such as a
plan that changed again. A failed probe's error stays until the next probe. The setting `noLimit`
(below) stays, and the command says so.
`config set <label> plan none` forgets the recorded plan, and only while the last check stored
`plan_changed` and read no plan: a check that timed out leaves no plan either, and a missing plan
never passes by itself. It deletes the stored reading like `plan <plan>`, and the next check that
reads a plan records it (10.1). It refuses for the same accounts as `plan <plan>`.

`config show` prints one line for each setting that the saved file holds in the sections `probe`,
`refresh`, `fable`, `picker`, `launch`, `history` and `menu`, with its default, read from the encoded
registry so that a key added later is never left out.

A plan name is vendor data, shown where an email may be: `config show` prints `expectedPlanTier` and
the seen plan only with `--emails`, `status` shows the plan in its own field, and `doctor`, `pick`,
`config set`, the event log and an issue text name no plan; `plan_changed` says only that the plan
differs from the expected tier, and names the two commands that show and accept it while a person
can accept it (section 9).

`accountKey` is a random id that `init` and `add` make. It is no secret, and it goes on every
history and events line and into `status`, so a label removed and added again for another account
is never mixed with the old one. `config set` finds the account it changed again by that key, so on
an account whose `accountKey` another account shares, it changes nothing and exits 1 with a text
that names those accounts by label.

An account may also carry `"fable": { "allowLaunches": false }` or `true` (7.2 rule 4; absent
means off on the main account and allowed on a pool account).
`config set <label> fable-launches true|false` writes it on a Claude Code account, `config show`
prints it under each Claude Code account with ` (default)` while the key is absent, and `init` and
`config set-main` write no key. An account's `endsAt` date is its last day: the account counts as
ended once that local day is over. The validator refuses every number outside its range, with a
message that names the field and the range, so a hand-edited value never reaches arithmetic that
cannot hold it:

| Field | Range |
|---|---|
| `refresh.backgroundMinutes`, `picker.maxReadingAgeMinutes`, `picker.leaseMinutes` | 1 to 10080 |
| `probe.timeoutSeconds`, `fable.probeTimeoutSeconds`, `picker.deadlineSeconds` | 1 to 604800 |
| `picker.endingSoonAssumeDays`, `history.retentionDays`, a reserve point's `daysLeft` | 0 to 36500 |
| `launch.keepDays` | 1 to 36500 |
| `picker.limitedAtPercent`, `fable.capPercentOfWeekly` | 1 to 100 |
| `picker.minRoomPercent`, `picker.expectedRunPercent`, `fable.minRoomPercentOfCap`, `fable.recheckAfterWeeklyRisePercent`, a reserve point's `maxUsedPercent`, the reserve's `marginPercent` | 0 to 100 |
| `fable.probeBudgetUsd` | more than 0, at most 100 |
| `schemaVersion` | 1 |

A span is at most one week (10080 minutes, 604800 seconds), the range `config set` takes for the
refresh interval, and a count of days at most a hundred years. The validator also refuses a
`launch.envNames` entry that does not match `\A[A-Z][A-Z0-9_]{0,63}\z`, a `launch.settingsKeys`
entry that is not a plain name, and an entry of either list that 4A.2 never allows. A config may
add `crossSessionInbound` to `settingsKeys` and names of its own, such as `CLAUDE_ROLE` and
`CLAUDE_CLIENT`, to `envNames`. A key missing from a section takes the default shown above.

An account may also carry the user's word on its plan, which the tool cannot tell from a reading
that lacks the window. `"noLimit": ["five_hour"]` says the plan has no 5-hour limit, and
`"detectNoLimit": false` says it has one, so the tool does not guess. The second is a key of its own
because the released 1.5.0 refuses an empty `noLimit` list and keeps keys it does not know, so the
way back needs no step. With neither key, the default of every account, the tool decides a pool
account from its stored readings (7.2 rule 10). The validator accepts only `["five_hour"]` for
`noLimit`, and a file that holds an empty list reads it as no key. When a file holds both keys, the
list wins. `config set <label> no-limit five_hour` stores the list and removes the flag, `no-limit
none` removes the list and stores the flag, `no-limit auto` removes both, and a new email clears
both, because the new sign-in has its own readings. `config show` says which of the three holds
and, for `auto`, what the tool detected. No command writes it from a reading. It changes a pick
only while the stored reading holds no 5-hour window (7.2 rules 5, 9 and 10). A stored window
counts until a reply comes without it, and that reply then takes it away (6.2).
For a main account, whose guard is never lifted by a guess, when its readings span at least 7
days and none carried a 5-hour window, its status row and `status --json` suggest the command
(10.1, `fiveHourSuggestion`); only a person runs it, in a terminal.

`menu.showFable` is `true` or `false` (default `false`) and says whether the menu shows the Fable
meter. `config set menu.showFable true|false` changes it, and `config show` lists it.
`status --json` reports it as `settings.showFable`; no picker rule and no `pick` answer reads it.

`minRoomPercent` and every room figure are in percent of the weekly limit, except a Fable room
read from a Fable reading, which `fable.minRoomPercentOfCap` compares in percent of the Fable cap
(7.4). `sharedSource` (default `~/.claude`, section 5.1) is one more top-level key. There is no
launch template and no executable path in config. The 90 percent cap in the last reserve point is
the last point at which a launch may start. A validator refuses any point above 90 percent for a
`main` account unless `allowAbove90` is set.

### 7.2 Rules, in order

1. Candidates: every account not `ended`, logged in as the configured email, on the expected plan
   tier, not `limited`, with a fresh or refreshable reading.
2. Line for a protected account: with `d` = days to its weekly reset, the line is the configured
   point value, linear between points, flat beyond the ends. Eligible only if
   `weekly used + marginPercent <= line`.
3. Pool account: eligible only if `limitedAtPercent - weekly used >= minRoomPercent` and the
   5-hour window (when present) is under `limitedAtPercent`. With no 5-hour window, rule 10
   applies.
4. Model-aware: `--model` places the launch's model. A name with `fable` in it, in any letter case,
   is a Fable launch; a name with `opus`, `sonnet` or `haiku` in it is another model's launch; no
   `--model`, `default`, `best` and every other name are a model the tool cannot place. For a Fable
   launch, also require Fable room (7.4): with a Fable reading,
   `100 - usedPercent >= fable.minRoomPercentOfCap`, both in percent of the Fable cap; with no
   reading, the guaranteed room of the fallback `>= minRoomPercent`. Skip any account whose Fable
   launches are off: `fable.allowLaunches: false`, or no `fable` key on the main account (7.1).
   For a model the tool cannot place, also skip any account whose Fable launches are off
   (`Model unknown, and Fable launches not allowed on the main account.`, or `on this account.`),
   check no Fable room and start no Fable probe; a pick then carries
   `Model unknown, so Fable room not checked.` where a Fable note goes. The reason: such a session
   starts on a model the tool does not read, which can be a Fable model, and an account's Fable
   setting is the user's own rule, so it holds when the tool cannot tell, as rule 10 holds the main
   account to the worst case. Fable room only decides whether one run has room, needs a Fable reading that a
   paid probe keeps fresh (4A.6, 7.4), and would refuse accounts for runs that may never use Fable,
   so the pick says it did not check it. The tool trusts the name it is given: a caller starts
   `claude` with the model it named to `pick`, or names none to either. It reads no model setting
   and nothing that maps one model name to another (binding design rule 3), so a model the session
   reaches through its environment, its settings, its agents or a command is outside this rule.
5. Rank first the eligible that have a 5-hour window, whose `noLimit` lists `five_hour` (7.1) or
   that are detected (rule 10),
   then the rest (rule 10); within each group, by effective expiry `min(weekly reset, endsAt)`,
   soonest first. An account marked `endingSoon` with no `endsAt` ranks as if its `endsAt` were
   `picker.endingSoonAssumeDays` (default 2) from now; a known `endsAt` sooner than that still
   ranks ahead of it. Ties go to the most room (`line - marginPercent - used` for a protected
   account, `limitedAtPercent - used` for a pool account), then to config order, so the answer
   never flips between runs.
6. Nothing eligible: return `label: null` with one reason per account; exit code 2. Never fall
   back past the line.
7. Lease: `pick` runs its refreshes first, then holds an exclusive lock on `locks/pick.lock` (wait
   up to 30 seconds, else exit 1 with
   `pick busy: another command is picking or changing accounts. Try again in a moment.`, the one
   text every command gives that exits 1 because the lock is held) while it reads
   `state/leases.json`, decides and
   writes its lease (an internal id for the pick log, label, model, time). A caller that did not
   launch does nothing: the lease ends by itself, and the next pick reads the account again. A
   lease is open for `picker.leaseMinutes`
   (default 10), and one dated further ahead of the clock than that is dropped. Each open lease adds
   `picker.expectedRunPercent` (default 5) to that account's weekly used and 5-hour used before
   rules 2 to 4, so an account near its limit is not handed out again seconds later. A lease that is
   no longer open still adds it until its account has a reading newer than the lease: the stored
   reading, which counts for `picker.maxReadingAgeMinutes` (default 15), cannot show what that
   launch used. A pick probes such a `claude` account again before it decides (6.3), so there the
   lease counts on only while no probe succeeds, unless the pick ignores leases (below), and a probe
   that failed is not repeated by the picks of the next minute, including the picks that waited for
   the account's lock while it failed: they take that failure and start no probe of their own.
   `refresh` and the menu's refresh still probe. `state/leases.json` keeps a lease that is no longer
   open for as long as a stored reading of any non-Claude engine in the registry may serve a pick
   (that engine's reading age plus the 60 minutes between its background reads), and for
   `picker.maxReadingAgeMinutes` when the registry holds none. One span covers every ended lease,
   whatever its engine. Everything else that asks for open leases, such as launch
   file upkeep (4A.6), `remove` and `uninstall`, goes by `picker.leaseMinutes` alone. When
   `--exclude` leaves out at least one of the accounts a `--caller launcher` pick judges and exactly
   one stays, open leases add nothing to that one: there is no other account to spread to, and the
   launcher's own earlier picks would get it refused, as when an editor reloads a window with
   several chats. The account's own limits still apply, and the pick writes its lease, which
   other picks count. With `--task`, the accounts of every engine the task lists are judged. A pick
   that judges no `claude` account, such as `--engine codex`, follows both rules for the accounts
   of the engines it judges. It reads no account, so there an ended lease counts until `refresh`
   reads that account again. Rule 5 still ranks the soonest expiry first within each group, so two callers picking
   seconds apart can land on the same account. `pick --dry-run` takes the lock but writes no lease.
   Once it holds the lock, `pick` reads the registry again and decides on it as saved then, not as
   it read it before its probes: each account it checked is judged with its role, reserve, `endsAt`,
   `endingSoon` and every other field as saved, under the saved `picker` and `fable` settings, so a
   `config set-main`, `config clear-main` or `config set` saved while its probes ran or while it
   waited for the lock counts. The skips the registry alone gives, such as `duplicate login` and
   `account ended`, are taken again from it, and a skip found before the probes stands, since the
   checks after it never ran. It skips, as `the account changed while the pick waited`, every
   account that the saved registry no longer holds under its label with the same `accountKey`, kind
   and email (the email compared without letter case), so a rename and an `add` under the old label
   made while its probes ran never get the renamed account judged by the new account's reading. An
   account added meanwhile is neither probed nor judged in that pick; the next pick checks it.
   `run <label>` refuses a changed account the same way and starts nothing. Once it holds the lock,
   `pick` also reads the default folder's settings verdict and each folder account's links again,
   just before it decides, and leaves out any account they now refuse, with the reason it would
   get before its probes. The probes take up to `picker.deadlineSeconds` (45 by default) and the
   lock wait up to 30 seconds. Before the probes, as part of their time, and again under the lock,
   `pick` checks the sign-in of each `login` and `folder` account still in the running. These checks
   run at the same time, at most 8 at once. The pick waits for each one 10 seconds, so a slow one keeps
   only its own account out, as `check_failed`. Under the lock, it waits for all of them, and for the read of an account that went out of date in
   the wait (6.3), 10 seconds together, well inside the 30 seconds another pick waits. It does not end the program of a check it
   stopped waiting for, since `claude auth status` can be saving a renewed sign-in then; that program
   ends on its own. The status keeps the first end of the sign-in it holds while the last end is the
   same. The second read reads the settings file once and
   saves its verdict for `run`, as every read of that file does, then reads the link record again
   for each folder account not yet left out and checks that account's links as checks 1 and 2 of 5.7
   do, by path and metadata only; it starts no child process. An edit made after `pick` answers and
   before the caller launches is not seen; `run` refuses on its stamped verdict instead. `run` checks that
   verdict, and a folder account's links, again once it holds the lock. It takes the lock after it
   copied the folder's trust (5.8), so these checks follow that wait too. With no registry
   saved when `pick` takes the lock, as after an `uninstall` that ran meanwhile, it decides
   nothing: it exits 1 with "Setup has not run. Run `agent-balancer init`." and writes no launch
   file, lease or `picks.log` line. A registry it cannot read stops it the same way, with the text
   any command gives for that registry at its start. A command that
   changes which sign-in a label stands for, other than an accepted plan, can hold the lock while
   it waits for that label's probe lock, up to 140 seconds with the default timeouts (6.3), so a
   `pick` or `run` that starts then can exit 1 with that `pick busy:` text after its 30 seconds.
8. Units: the probe's `utilization` (0 to 1, a value above 1 counting as 1) is stored as percent
   0 to 100 with one decimal before any rule runs.
9. A protected account also needs a 5-hour window and
   `fiveHour used + expectedRunPercent < limitedAtPercent`, so a worker cannot lock the user out
   of the main account until the 5-hour reset. The run room covers one worker. When a launcher's
   exclusions leave only the main account, open leases do not count (rule 7), so several workers
   started on one reading can still fill that window. A window with a use and no reset time is
   present. Without one it is not eligible: `No 5-hour reading, which the main account needs.` A
   protected account whose `noLimit` lists `five_hour` needs no 5-hour window (rule 10); a window
   its reading holds still needs the run room.
10. No 5-hour reading. A protected account whose stored reading, the one under its current label
    (6.3), holds no 5-hour window and whose `noLimit` does not list `five_hour` is never picked
    (rule 9), and with nothing else eligible the pick returns `label: null` (rule 6);
    `config clear-main` makes it a pool account, without its reserve line. A pool account that
    has no 5-hour window, whose `noLimit` does not list `five_hour` and that is not detected
    (below) is judged on its weekly use (rules 3, 4 and 7) and ranks after every eligible account
    that has one, that setting or a detection (rule 5). When it is eligible, its candidate reason ends with `5-hour use unknown.`, and so
    does the pick's reason when it is picked, after any Fable note. A pick of an account that has
    a 5-hour window, that setting or a detection, made while an account with neither is eligible, ends with
    `Accounts with no 5-hour reading go last.` Whether
    an account has a 5-hour reading follows the reading stored under its current label, as the
    cache reads it (6.2, 6.3). While that reading holds a 5-hour window, a reply without one is
    refused (6.2) unless the account's `noLimit` lists `five_hour` (below), so once the
    reading is stale or its window has reset, the account is skipped as
    `stale reading, refresh failed` or `window reset, refresh failed` until a reply carries the
    window or the stored reading no longer holds one. When the stored reading holds no 5-hour
    window, whatever the cause (for example the service never reported one, an email change or a
    token save deleted the reading, a `login` account that had none was renamed, or the stored
    file does not decode as a reading or holds a 5-hour use outside 0 to 100, 6.3), the next reply
    without the window is stored, and the account is judged as one with no 5-hour reading, or on
    its weekly use while its `noLimit` lists `five_hour` or it is detected (below). A
    stored file that cannot be read at all fails every refresh instead, so the account is skipped
    as `no weekly reading` until it can be read (6.3). So when the service never reports a 5-hour
    window for an account, no reply adds one, and the account is judged as one with no 5-hour
    reading, or on its weekly use while its `noLimit` lists `five_hour` or it is detected, unless the reading stored
    under its label holds one, which only a hand edit under
    `~/.agent-balancer/` (of `config.json` or a token file, section 14, T16) or an earlier version
    of the tool can have left there (6.3). In that case the
    account is judged by that reading, its 5-hour window included, while the reading is fresh
    (younger than `picker.maxReadingAgeMinutes`, 15 minutes by default), so a main account can be
    picked on it, and, unless its `noLimit` lists `five_hour`, is skipped once the reading is stale
    or its window has reset. A reply that names `five_hour` with no value fails the probe. `init`
    and `add` make pool accounts; of the commands, only `config set-main` makes a main one. The
    reason: with no 5-hour reading the tool cannot show that a run leaves the user room on the main
    account, and a lockout until the reset cannot be undone, so there the unknown is the worst case.
    On a pool account an unread limit costs worker runs, so it stays usable but never ahead of an
    account known to have room.
    `config set-main` refuses an account of another engine, as `config set <label> email` and
    `add --email` do (`Messages.appliesOnlyToClaude`): only a Claude Code account has either.

    An account whose `noLimit` lists `five_hour` (7.1) and whose stored reading holds no 5-hour
    window is judged on its weekly use: a protected one by rules 2, 4 and 7 with no 5-hour check,
    a pool one by rules 3, 4 and 7. It ranks with the accounts that have a window, and none of its
    reasons says `5-hour use unknown.` So is a pool account of Claude Code whose `noLimit` has no
    key, whose `detectNoLimit` is not false, whose stored reading holds no 5-hour window and whose stored history shows that its plan
    has no 5-hour limit (detected). The tool works that out from the history file
    `state/history/<label>.jsonl` (13) each time and writes nothing to `config.json`. For a login
    account it also reads the lines of the account's key in the files of other labels, since a
    rename leaves them there. It takes the
    full readings (a probe line with a weekly window) of the account's current key and sign-in
    that are newer than its last line with a 5-hour window and not dated after now, and the plan
    has no limit when the first of them is at least 3 days old, there are at least 12, and the
    weekly use rose by at least 10 points over them (the sum of the rises from one reading to the
    next; a fall, as at a weekly reset, takes nothing off). A window object with an empty percent
    is a window. A line with a window that is dated after now holds the detection back until its
    time has passed. While replies are refused, the rebuild can write the old window line again after a
    note, dated at its old read time; such a copy does not end the count, and an older line with a
    window does. A refused sign-in also writes that window dated when it was found; the count goes back to the old window's own time, so that copy does not start it over. An idle account proves nothing. Once detected, it stays so without new use,
    until a window shows or the readings that prove it leave `history.retentionDays`. A history that keeps fewer than 3 days (`history.retentionDays` below 3)
    can never hold the rule, so detection is off then, and with 0 a refused reply writes no note.
    The first reading with a 5-hour window, a new sign-in, another account
    key and a changed plan end it at once, as they end the stored reading. A person's word wins in
    both directions: `no-limit five_hour` sets it and `no-limit none` (`detectNoLimit` false) says
    the plan has the limit, so the tool never guesses; `no-limit auto` hands the decision back. A
    main account is never lifted by a guess: rule 9's guard stays, with the advice of 10.1 after 7 days, unless its
    person said `no-limit none`, which silences the advice too. `pick` and the
    status `next` call one function. A pick reads the history only for a pool account whose stored
    reading has no window and whose key is not set, from the end of the file backwards, and
    stops at a line with a window, a line before the account's last new sign-in or the 100,000th
    line; a line of another key is passed over without being decoded, and a missing or unreadable
    file is not detected. `status` reads the same way, so the two never disagree. A wrong guess costs one chat, which meets the limit, and the next
    reading with a window ends the guess. An account that had a window and stops reporting it is
    detected only when another Claude account of the config still shows a window at its last check,
    in a full reading of the last 3 days that is newer than the first reading counted (an account
    whose own last check failed shows nothing, and a main account counts as one), checked at the moment the
    stored window is taken off (6.2), and after that the account stays detected on the readings
    alone. When Claude Code changes its output, every account loses the window in the same pass, and no account is detected on that
    account's word alone. An account that never showed a window needs no such witness, and nor does one whose stored
    reading a new sign-in or an accepted plan dropped while such a change lasts longer than 3
    days: the owner accepts that one chat can meet the limit. While its
    stored reading holds a 5-hour window, that window counts as for any account, until a reply
    comes without it: that reply is stored and the window goes (6.2). A reply that names
    `five_hour` with no value still fails the probe (6.2). Only `config set` sets `noLimit`, in the
    user's own terminal (5.1). On a protected account the setting gives up rule 9's guard, so
    workers can use up a 5-hour limit the service does not report.

The line applies only to `pick`. The user's own chats on the main account never call `pick` and
are never gated.

### 7.3 Worked table: the reserve line on the main account

Line = most weekly use at which a launch may still go to the main account. The example uses the
points of 7.1 (50 percent at 5 days left or more, 90 percent at 2 days left or fewer) and a margin
of 5 points.

| Days left to the weekly reset | Line (max weekly used) | Launch only if used is at most | Reserve kept for the user |
|---|---|---|---|
| 7 | 50.0% | 45.0% | 50.0% |
| 6 | 50.0% | 45.0% | 50.0% |
| 5 | 50.0% | 45.0% | 50.0% |
| 4.5 | 56.7% | 51.7% | 43.3% |
| 4 | 63.3% | 58.3% | 36.7% |
| 3.5 | 70.0% | 65.0% | 30.0% |
| 3 | 76.7% | 71.7% | 23.3% |
| 2.5 | 83.3% | 78.3% | 16.7% |
| 2 | 90.0% | 85.0% | 10.0% |
| 1 | 90.0% | 85.0% | 10.0% |
| 0.5 | 90.0% | 85.0% | 10.0% |
| 0 (reset) | a new week starts: used falls to about 0 and days left return to 7 | | |

Between 5 and 2 days the line rises 13.3 points per day (40 points over 3 days).

### 7.4 Two budgets per account: the Fable reading and its fallback

Each account has an all-models weekly meter and a Fable sub-cap of 50 percent of that same week.
Fable use counts in both. A Fable launch needs room in both; any other model needs room only in
all-models. Some plans have a limit for Opus or Sonnet alone, and `pick` cannot see it. When a
worker stops with `You've hit your Opus limit`, leave that label out for this model until the reset
time in the message.

**The reading.** A Fable probe reads the window `seven_day_overage_included` (4A.6), which is the
Fable weekly meter as a share of the Fable cap. The row says `source: probe`, `usedPercent` is
that reading, and Fable room is `100 - usedPercent` percent of the Fable cap. The pick needs
`100 - usedPercent >= fable.minRoomPercentOfCap` (default 10), in percent of the Fable cap on both
sides. `fable.capPercentOfWeekly` is used only by the fallback, so the unconfirmed 50 percent
ratio never decides a pick that has a reading. A Fable reading is stale for a Fable pick when its
`readAt` is older than a day or all-models use has risen by `fable.recheckAfterWeeklyRisePercent`
since its `weeklyUsedPercentAtRead`. Both count from the last Fable probe whose reply showed the
stored use or a higher one. That reply gives the reading its own `readAt` and
`weeklyUsedPercentAtRead`, also when it names another reset time while the stored one holds (6.3),
so a probe that confirms the use keeps the reading fresh. One reply with a lower use changes neither
the use nor its time. A second lower Fable reply in a row replaces the reading (the early reset rule
of 6.3). The probe after
the first lower reply is due 5 minutes later, in `refresh` too and once for each lower reply, so
a reset of the Fable limit alone takes about one day.

**After an early reset of the week.** Fable use counts in the week, so an early reset of the week
ends the Fable window with it. When the second low reading replaces the weekly window (6.3), the
tool drops a stored Fable reading of the old week, so neither the status nor a pick counts its use
again:

- A Fable reading with a `readAt` before the `lowerSince` of the weekly window is one of the old
  week when the low reading shows at least 5 points less than the stored weekly use, or less than
  half of it, or does not name the stored weekly reset time. How much of the week was used when that
  Fable reading was taken does not matter.
- A Fable reading taken since then can already be one of the new week. It is one of the old week
  only when the low reading shows that much less than its `weeklyUsedPercentAtRead`.

The fallback below takes its place, counted from the use of the new week. `fableProbedAt` goes too,
so the next Fable probe waits neither for the day nor for the 10 minutes of 4A.6: the `refresh` or
the Fable pick that takes the new week runs it as well, and after a pick for another model the next
`refresh` does. Its reply stands, whatever its use. When that probe fails, a Fable pick has the
guaranteed room of the fallback, as before an account's first Fable reading. The rule assumes that
the service resets the week and the Fable limit together. When it resets only the week and that
probe fails, the guaranteed room can be too high until the next Fable probe, which a Fable pick
runs 10 minutes later.

A smaller fall with the same reset time can also be a correction of the weekly use, so the Fable
reading stays and no extra probe runs. The low readings of the week do not count for it: two lower
Fable replies in a row replace it, as they replace any other Fable reading. If one were enough, a
small dip of the week and then one mistaken Fable reply could free an account that is at its Fable
limit. A real reset seldom shows so small a fall unless little of the week was used. After one that
does, a Fable pick finds the reading stale and skips the account from the first lower Fable reply to
the second.

**The fallback.** It applies only to an account with no Fable reading, because none was taken yet or
an early reset of the week dropped it, or with `fable.probe` switched off. The tool then knows only
that Fable used `F` sits between 0 and `min(T, 50)` percent of the week, where `T` is all-models
used. So:

- Guaranteed Fable room = `max(0, 50 - T)` percent of the week, which is `max(0, 100 - 2T)`
  percent of the Fable cap.
- Possible Fable room = up to the full cap, `min(50, 100 - T)` percent of the week.
- The picker uses only the guaranteed room. With `T = 41` the guaranteed room is 9 percent of the
  week (18 percent of the Fable cap). With `T = 55` it is 0, so the account is skipped for Fable
  with reason `Fable room not readable and not guaranteed above 50% weekly use`.
- As soon as a Fable reading exists, the exact value replaces the bound and the row says
  `source: probe`.

The menu shows the Fable meter only while `menu.showFable` is true (7.1); the picker, `pick` and the
`fable` field of the status do not read that setting.

The menu shows a solid Fable meter when there is a reading. Only while the fallback applies does it
draw the possibly-used span hatched and label the row "Fable: up to 82% used (est.)". It never shows
a single made-up number.

## 8. In-use detection

A session counts toward an account by the launch file its records name (4A.6). Each `sessions/`
folder, the default folder's and each folder account's, is read in one pass, and accounts that share
one are read together. A session whose record sits in an account's own folder counts toward that
account, whatever launch file it names, and the launch files its records name are protected like any
other.

Accounts whose `sessions/` is one and the same folder (by device and inode, whether or not the tool
made the link) share it. The tool reads a shared folder once and counts each session in it once:

- The account that holds a session is the one whose own `session-env/` has a folder named by the
  whole session id. Claude Code makes that folder in the configuration folder a session runs from.
  With Claude Code 2.1.354 it was there from the chat's first start hook, before the chat's own
  record, and with no start hook from its first shell command. A chat with neither had none.
  The tool checks the name by `lstat` and reads nothing in it (`SessionFolder.holds`).
- One rule places the session (`SessionFolder.holder`), for the counts, for rule 1c of 4A.3 and for
  the session folder line of `doctor`. A session a folder account holds counts toward that
  account. One the default folder holds counts by the launch file rule above. A session that no
  account holds is unplaced (`LiveSession.unplaced`) and counts the same way, so toward the `login`
  account when it names no launch file. `doctor` lists each of these by its kind and short id.
- A background session is on the one account whose `jobs/` has its job in a state that is not ended,
  whatever `session-env/` says. A session that moves keeps its id, which names its job too, and
  leaves the old job behind. So the tool looks for the job in the `jobs/` of every account that
  shares the folder, and the session counts for no account only when every job it finds has ended.
  When the job runs on several accounts, or on none that the tool finds, the account that holds the
  session decides, as for a chat. A job in the state `blocked` has not ended, also when its process
  is gone. So a background session that left such a job behind and has finished on its new account
  counts for the account it left, until its process ends.
- A chat that moved from one account to another is held by both, and nothing the tool reads shows
  which of them has it now. It counts once, toward a folder account before the default folder, and
  toward the first label of several folder accounts. So the count can name the account a chat left.
  The tool never judges by the time of a `session-env/` folder. The folder of an account that
  `config.json` no longer lists, such as one that `remove` left with its sessions link, holds no
  chat, so a chat that it and the default folder both hold counts for the default folder. Its
  `jobs/` is still read for the launch files it names. When the config cannot be read, every
  folder counts as listed.
- A chat takes its name, and the launch files of a job that has not ended, from a job of the same
  `sessionId` in its holder's `jobs/`, or in any of them when no account holds the chat.
- A `session-env/` that cannot be checked makes the pass unclean, except for a session whose job
  runs on one account, where the tool does not look at it.
- A change to an account's `sessions/` (`share-sessions`, `unlink`, `remove` and `uninstall`, 5.1)
  is refused while a live session may run on that account (`LiveSession.mayRun`). A background
  session whose job runs on one account may run only there. Any other session may run on each
  account that holds it or cannot be checked, on each that has a running job of it, and, while none
  holds it, on every account that shares the folder. So a chat that only another account holds stops
  nothing, except for `on` as said below. The change also waits for a background session whose job
  has ended while its process still runs (`SessionsSnapshot.ended`), on each account whose `jobs/`
  has that job, because a new message goes on in that same process. Such a session still counts for
  no account, so a refusal can name a session while the status shows none in use.
- One limit follows: a chat that moved between two sharing accounts is seen on the new one from its
  first start hook or shell command there. Until then it counts for the account it left, and does
  not stop a change to the new one.
- `share-sessions <label> on` looks once more right before it moves the account's own `sessions/`
  aside. A chat that starts after that look is not seen, and its record moves aside with the folder.
  Each time `on` looks, it also reads that folder on its own. Every live session listed there stops
  it, whichever account holds it, and so does a record there that cannot be read: another account
  can lead into the folder by a link made by hand. `off` moves no record of a running session, so
  only the rule above applies to it.

`session-env/` decides nothing for a folder only one account lists. Claude Code's documentation of
its folders names it, and does not say when a session's folder is made there. If Claude Code stops
making it, the chats of accounts that share count toward the `login` account, each of them stops a
change to every account that shares, a typed pick from a chat offers folder accounts only, and other
picks do not change.

- Records are `sessions/*.json` (one per running session) and `jobs/*/state.json` in the default
  folder and in the folder of each folder account. The tool reads ids, names, state, launch file
  names and the start time `procStart` from them and drops every other value as it reads. Other files there, such as `.key` files,
  are ignored. A missing `sessions/` or `jobs/` folder is an empty, clean read. A record that cannot
  be opened or read, is not a regular file (a link included), or is over 1 MiB makes the pass
  unclean. A record that is gone between the listing and the read does not. `doctor` then names each record, or each folder it could not list or check, once and with
  its account: "sessions: these records could not be read, so in-use is unknown: `jobs/1a2b3c4d` of
  'work'." A record of the default folder reads "of the default folder". The names pass the scrub,
  and the line is cut at 1,200 characters. The unclean pass is one flag for the launch file
  upkeep. For the rest, a record only concerns the accounts that read its folder: the accounts
  that share one `sessions` folder, or the one account that has it alone, and the default folder
  with the `login` and `token` accounts. One such record stops `share-sessions`, `unlink` and
  `remove` for those accounts and for the default folder, since `on` joins it, and makes the
  in-use count of those accounts unknown. The accounts of every other folder keep their counts.
  A folder or a place whose accounts are not known concerns all of them.
- A `sessionId`, `resumeSessionId` or `jobId` is read only when it has the shape of a job folder
  name, which is the job id: 1 to 128 letters, digits, dots, underscores or hyphens, starting with
  a letter or digit. A record with any other id is treated as unreadable: the id is never printed
  or stored, the record's launch file names still count as named, and the pass is unclean. An
  entry of `jobs/` whose name has another shape, such as a hidden file, is not a job record, and
  skipping it is safe when a session names it: a session that names a job by its `jobId` of
  another shape makes the pass unclean. A job record with no `jobId` that names a launch file is a
  known limit: the pass does not read it through such a folder. A folder whose name has those
  characters but more than 128 of them is read all the same, and its name alone does not make the
  pass unclean: its launch file names count as named, and a damaged record or another id in it
  makes the pass unclean as in any folder. The name of such a folder is the one id of another
  shape that the tool prints: `doctor` names the folder, cut at 120 characters.
- A session is live when its `sessions/<pid>.json` entry names a process that is alive, unless
  another process has the number now: that holds only when both signs say so. The `procStart` of
  the record differs by more than 2 seconds from the time the kernel started that process, and
  that process started after the record was last written. With one sign alone, a `procStart`
  that is missing or cannot be read as a date (ISO 8601, or the text a record writes, such as
  `Mon Dec 21 13:45:02 2026`, in UTC) or a count of seconds or milliseconds, or a process
  the kernel cannot be asked about, the session stays live, so a chat that runs is never taken
  for gone. A `pid`
  that is a boolean or not a whole number names no process: the record counts as one without a
  pid, which never makes a session live and still names its launch files. The same holds for a
  record with no usable `sessionId`. The pass stays clean, but when the file is named for a process
  that runs (`<pid>.json`), a change to a `sessions` folder cannot tell whether it is a chat, so
  `share-sessions`, `unlink` and `remove` refuse as for a record that cannot be read. A live background
  session links to its job record by the entry's `jobId` (the `jobs/<jobId>/` folder), and only that
  job says where the session runs and whether it ended. Without one, the session takes its name and
  launch files as a chat does. A background session, one whose entry has a `jobId`, never counts
  once its job is finished, stopped, failed or similar on every account that has it. A chat you open
  again from a finished background session has no `jobId`, so it counts like any other chat while
  the old job's record is still there. It does not run with the launch file that job names, so that
  file decides nothing for it and is still protected.
  Sessions are told apart by `sessionId`, so two sessions that share one launch file count twice.
- A record names a launch file when any string in it, after `\/` is unescaped, contains
  `launch/<label>/l-<8 hex>.json`, whatever the JSON shape. The label comes from that path, never
  from a field of the record or an environment variable. A live session whose records name no
  launch file counts toward the `login` account. One that names a label not in the config counts
  toward no account, unless every file it names is exactly what a pick of a `login` account writes
  (no token): a chat that started before a rename of that account counts toward it.
- The result is `inUse.count` and `inUse.sessions` (the first 8 characters of the session id and
  the scrubbed name, at most 80 characters), never prompts or paths. When the pass was unclean the
  row of an account that the unread record concerns shows
  `inUse: { "count": null, "sessions": [], "unknown": true }` instead of guessing.
- When a live session's records name a launch file that does not exist, the label's row carries the
  warning `launch_file_missing` with a count (section 9). `doctor` lists those sessions by the
  first 8 characters of their ids. A launch file that `lstat` cannot check, such as one whose
  access list denies you `readattr`, one in a label's launch folder you cannot search, or one in a
  folder the folder checks refuse, may be there and hold a token, so it never counts as missing:
  the row carries `launch_file_unchecked` with its own count instead, and `doctor` lists those
  sessions the same way and exits 1. Its `launch files` line counts, from one listing of each
  folder, every launch file it can check and every one it cannot
  (`launch files: 2, oldest 5 minutes old, 1 cannot be checked`), and names each label's launch
  folder it cannot check: one the folder checks refuse, such as one at 0755, which it lists as
  `doctor` reads such a folder, so each launch file in it counts as one that cannot be checked; and
  one it cannot list at all, such as one whose access list denies you `list`, or that `lstat`
  cannot check, where a launch file counts only when a session record names it, so the line never
  reads as the whole for that folder.
- Not used: `claude agents --json` (it may start a supervisor), and reading other processes'
  environments (fragile, and close to snooping).

## 9. Errors and states

Row `state` is one of `ok`, `limited`, `error`, `ended`. Errors and warnings carry a code and a
short scrubbed text the menu shows as is.

| Code | Detected by | State | Menu text (example) |
|---|---|---|---|
| `login_rejected` | `auth status` says logged out, or the probe returns an auth error | error | "Login rejected. Run `agent-balancer login pool-b` in Terminal." |
| `wrong_account` | `auth status` email differs from config | error | "Folder is logged in as another account. Run `agent-balancer login pool-b --browser` in Terminal; it says what to do next." A login account is told to run `claude auth login` instead. `login` itself prints only the first sentence, and then its own steps, so it never sends the person back to `login`. |
| `duplicate_login` | two configured Claude Code accounts report one email, and the account is not a main account | error | "'pool-b' has the same email as 'pool-a', so both are left out of every pick. Run `agent-balancer remove pool-b` to keep 'pool-a', or `agent-balancer config set pool-a email <address>` to give it its own." |
| `settings_changed` | a link of a folder account is broken or points to an older target than the default folder's item, or that item no longer resolves (5.7), or a hook entry in the hook record is gone or changed (5.7); or, after `init`, the hook record is missing or unreadable (4A.5); or, for `run`, the saved verdict is missing or older than the file, or the settings path is a link that goes nowhere or is not a file; or the file cannot be read as Claude Code reads it (`unreadable`, below) | error on every affected account, shown as one banner | "Settings changed. Run `agent-balancer link --accept-source-change` in Terminal." While hooks are off, the text of 4A.5 that names the setting to remove, such as "Hooks are off: `disableAllHooks` is set in `~/.claude/settings.json`. Remove it from that file." For `run`, with no verdict that matches the file's stamp: "Settings changed since the last check. Run `agent-balancer doctor` in Terminal." For a settings file that cannot be read, such as one that does not parse, has a comma before a closing brace or bracket, or repeats a key that the check reads: "`~/.claude/settings.json` cannot be read: it is not valid JSON, or it repeats a key that Claude Code reads differently. Its hooks may not be in effect. Fix that file, then run `agent-balancer doctor` in Terminal." It names no accept command. For a file that exists and cannot be opened, such as one with mode 000, `verify`, `pick`, `doctor` and `status` say instead that it cannot be opened and name `chmod u+r` with the file. For a default folder that cannot be searched they name the folder and `chmod u+rx`, for a file over 1 MiB they say so, and for a `hooks` key that is not an object of event lists `verify`, `pick`, `doctor`, `run` and `status` say that, because the saved verdict keeps that cause. For a settings path that no reader can fix, the texts of 4A.5 that name the repair |
| `plan_changed` | `planTier` differs from `expectedPlanTier` | error | "Plan differs from the expected tier. If the new plan is right, run in your own terminal, outside a chat: `agent-balancer config show --emails`, then `agent-balancer config set <label> plan <plan>`." The text holds both placeholders as they stand and names no plan. When the check read no plan, the text is "Plan differs from the expected tier. The last check read no plan. If the account still has its plan, run in your own terminal, outside a chat: `agent-balancer config set <label> plan none`." For an account marked `endingSoon`, `doctor`, `verify` and `pick` show only its first sentence, because the change ends the account. |
| `account_ended` | `endsAt` passed; or, for an account marked `endingSoon`, the first sign-in check that placed the expected account's sign-in, for its current email (10.1), where `planTier` differs from `expectedPlanTier` or is missing. Once ended that way it stays ended until the flag is cleared (`config set <label> ending-soon false`, `ends <date>` or `ends none`) or the account's email changes (7.1) | ended | "Account ended." |
| `check_failed` | a sign-in that reports no email for an account with an expected email (5.7), a default folder item of a folder account's link that cannot be checked (5.7), probe timeout, no `rate_limit_event`, unparsable output, `claude` missing, a reply with no weekly use (or no 5-hour use when one is named, or when one is stored and `noLimit` does not list it, 6.2), a bad value in any window with a valid name | error | "Check failed: probe timed out after 60 s." |
| `limited` | weekly or 5-hour use at or above `limitedAtPercent`; a full Fable sub-cap alone is the warning below | limited | "Limited until Wed 4:00 PM." |
| `fable_limited` (warning) | Fable use is readable and at or above `limitedAtPercent` of the Fable cap, and the window's reset is ahead or unknown; only Fable picks skip the account | ok | "Fable limited until Thu 9:00 AM." |
| `login_expiring` (warning) | the row's earliest sign-in end, `signIn.endsAt` (10.1), within 14 days, for a `login`, `folder` or `token` account alike (4A.4 for a token account's estimated end). The row's `signIn.level` is `notice` from 14 days before that end and `warning` from 3 days before (`SignIn.noticeDays` and `SignIn.warningDays`) | ok | "Login expires Dec 7." Once the later end has passed: "Login ended Dec 7." |
| `token_missing` | a token account whose token file is absent, is not a regular 0600 file owned by the user, or does not parse; also one whose token file has an access list that lets another user or group in, cannot be read or cannot be checked, or sits in a token folder the folder checks refuse or that you cannot search, which the text then names with its fix (4A.4) | error | "No token saved. Run `agent-balancer login pool-a` in Terminal." |
| `not_linked` | a folder account that was never linked (4A.5) | error | "Settings not shared. Press Share settings in Manage accounts, or run `agent-balancer link spare` in Terminal." |
| `possible_duplicate` (warning) | a token account whose weekly reset time equals another account's, both still ahead, and whose 5-hour reset time does too when both have one still ahead; with none ahead on a side, the weekly time alone decides (4A.4) | ok | "Same reset times as pool-a. If this is the same account, remove one." |
| `key_in_settings` (warning, no event) | the default folder's `settings.json` carries `apiKeyHelper`, or a credential name of 4A.3 rule 2 or `CLAUDE_CONFIG_DIR` in its `env`, read by name only (4A.3) | ok | "The default folder's settings choose the sign-in or the address, so every account is skipped. Run `agent-balancer doctor` in Terminal to see which setting to remove." |
| `stale` (warning) | reading older than twice the refresh interval (Claude accounts only; section 4A.5 sets the limit for another engine) | ok | "Last read 2 h ago." |
| `launch_file_missing` (warning, no event) | a live session's records name a launch file that does not exist (section 8); the text carries a count only, never a session name or a path | unchanged | "1 live session names a launch file that is gone." |
| `launch_file_unchecked` (warning, no event) | a live session's records name a launch file that `lstat` cannot check, which may hold a token (section 8); the text carries a count only, never a session name or a path, and names `doctor` | unchanged | "1 live session names a launch file that cannot be checked. Run `agent-balancer doctor` in Terminal." |
| `sessions_link_broken` (warning, no event) | a folder account's listed sessions link is gone or changed, or the default folder's `sessions` no longer resolves to its target; an account whose folder the folder checks refuse shows that error alone | unchanged | "Session sharing is broken. To share again, press Share sessions in Manage accounts, or run `agent-balancer share-sessions spare on` in Terminal. To stop sharing and put the account's own sessions folder back, press Stop sharing, or run `agent-balancer share-sessions spare off`." |
| `rules_not_shared` (warning, no event) | a linked folder account has no `rules` of its own while the default folder has a `rules` folder, or has a link to it that `links.json` does not list and says `link <label>` lists it (5.1); an account whose default folder has none, one with its own `rules` folder that is no link into the default folder, and one whose folder the folder checks refuse show nothing | unchanged | "Your rules in the default folder do not load on 'spare', because it has no `rules` folder of its own. Run `agent-balancer link spare` to link them. The account works without them." |

A rejected login on an account marked `endingSoon` stays `login_rejected`, because the tool cannot
tell an ended subscription from an expired login, but its text says both: "Login rejected. Sign in
again in Terminal; if it will not sign in, the plan has ended." When several errors apply to one
account, the row shows the first of: `login_rejected`, `settings_changed`, `token_missing`,
`wrong_account`, `duplicate_login`, `plan_changed`, `check_failed`. An `endsAt` that has passed
beats all of them. `duplicate_login` compares the emails of all Claude Code accounts, a token
account's note included, and names a main account before another one. An account in `error` or
`ended` is not the `next` choice (one whose only error is a failed probe check that a young stored
reading outlasts is, see `next` below), and the state of an account in `error` takes precedence over
`limited`.

A stored `plan_changed` counts only while a plan is recorded and the plan that check saw differs from
it. A
check that began before a person accepted the plan can store the error after the change, and a busy
status can skip the rebuild that follows the change. Neither one keeps the account out of a pick.

Every change of `state`, every error code that appears or clears (one `settings_changed` error
event per affected account, though the menu shows one banner), and the first sight of a
`login_expiring` warning, once for each earliest end day, is also appended to the events record (sections 10.3 and 13). Event types
are eight (10.3); every error code of this table travels as an `error` event carrying that `code`.

## 10. JSON schemas

All four JSON outputs (`status`, `pick`, `events`, `history`) carry `schemaVersion`. Additive
changes keep the version; removals or renames bump it. Times are ISO 8601 UTC. Percentages are
numbers 0 to 100 with one decimal.

### 10.1 `agent-balancer status --json`

```json
{
  "schemaVersion": 1,
  "generatedAt": "2026-11-09T21:10:00Z",
  "banner": null,
  "accounts": [
    {
      "label": "pool-a",
      "email": "pool-a@example.com",
      "role": "pool",
      "kind": "token",
      "fullLogin": false,
      "configDir": null,
      "accountKey": "key-pool-a",
      "endingSoon": false,
      "linked": null,
      "sessionsShared": null,
      "state": "ok",
      "stateSince": "2026-11-05T02:03:10Z",
      "limited": null,
      "error": null,
      "warnings": [],
      "planTier": "max_20x",
      "weekly":   { "usedPercent": 22.0, "resetsAt": "2026-11-12T02:00:00Z", "source": "probe", "readAt": "2026-11-09T21:06:12Z" },
      "fable":    { "usedPercent": null, "guaranteedLeftPercentOfCap": 56.0, "possibleLeftPercentOfCap": 100.0,
                    "resetsAt": null, "source": "estimate" },
      "fiveHour": { "usedPercent": 9.0, "resetsAt": "2026-11-09T23:40:00Z", "source": "probe", "readAt": "2026-11-09T21:06:12Z" },
      "readingsAge": 228,
      "inUse":    { "count": 1, "sessions": [ { "id": "1a2b3c4d", "name": "build-worker-1" } ] },
      "endsAt": null,
      "loginExpiresAt": "2026-12-07T10:08:56Z",
      "loginExpiresSource": "estimate",
      "signIn": { "endsAt": "2026-12-07T10:08:56Z", "latestEndsAt": null, "endsSource": "token-estimate",
                  "level": "ok", "command": null,
                  "notifiedEndsAt": null },
      "windows": [
        { "name": "five_hour", "usedPercent": 9.0, "resetsAt": "2026-11-09T23:40:00Z", "readAt": "2026-11-09T21:06:12Z", "source": "probe" },
        { "name": "seven_day", "usedPercent": 22.0, "resetsAt": "2026-11-12T02:00:00Z", "readAt": "2026-11-09T21:06:12Z", "source": "probe" }
      ],
      "fiveHourSuggestion": null,
      "reserve": null
    }
  ],
  "next": {
    "all":   { "label": "pool-a", "reason": "Soonest weekly reset: resets Wed 6:00 PM." },
    "fable": { "label": "pool-a", "reason": "Soonest weekly reset: resets Wed 6:00 PM. Fable room guaranteed at 56% of cap." }
  },
  "settings": { "limitedAtPercent": 95, "maxReadingAgeMinutes": 15, "showFable": false }
}
```

Field rules:

- `role` is `main | pool`. `kind` is `login | token | folder` (4A.1). `fullLogin` is true for
  `login` and `folder`. `configDir` is the account folder for `folder` and null otherwise.
- For a token account `email` is the note typed at `add` (never checked against a token, and `add` refuses one that another
  account has), `planTier` is null, and
  `loginExpiresAt` is an estimate with `loginExpiresSource: "estimate"` (4A.4). No field ever
  holds a token or the path of a token or launch file.
- `banner` is null, or `{ "code", "text" }` for a problem of the whole setup. This version sets it
  for `settings_changed`, with the text "Settings changed. Run `agent-balancer link
  --accept-source-change` in Terminal.", or the "Hook record missing" text of 4A.5, or, while hooks
  are off, the text of 4A.5 that names the setting to remove. While the settings carry a key
  (`key_in_settings`, section 9) and no other banner applies, it is `key_in_settings` with the text
  that tells you to run `agent-balancer doctor`, and `next` names no account.
- `readingsAge` is the age of the account's reading in seconds, or null with no reading.
  `loginExpiresSource` is `estimate` for a token account, `auth` for a `login` or `folder` account
  (from the last sign-in check that placed the expected sign-in, for the current email), and null
  when no expiry is known.
  `inUse` is `{ "count", "sessions" }`, or with
  an unreadable record `{ "count": null, "sessions": [], "unknown": true }` (section 8).
- `state` is one of `ok | limited | error | ended`. `error` is null or
  `{ "code": ..., "text": ... }`. A usage window's `source` (`weekly`, `fiveHour` and each entry
  of `windows`) is one of `probe | app_server | usage_command | none`, and `fable.source` is one of
  `probe | estimate | none`. A probe's result,
  like a sign-in check (`planTier` below), counts only for the account it was made for: it carries
  that account's `accountKey`, and a rebuild that finds the label holding another account, as
  after a rename, or a `remove` and an `add`, while a `pick` or `refresh` probed, takes nothing
  from it for the account there now, neither its error nor its working nor its duplicate check.
- `reserve` is present only on `main` accounts:
  `{ "linePercent": 63.3, "marginPercent": 5, "launchAllowed": true, "daysLeft": 4.0 }`.
  `launchAllowed` is the reserve line's answer alone (7.2 rule 2), and an empty points list never
  allows a launch; `pick` also applies rules 7
  (open leases), 9 and 10, and `next` rules 9 and 10, so either can refuse a main account whose
  `launchAllowed` is true. The window's Reserve row speaks of the line alone for that reason.
- `fiveHour` is null when the stored reading holds no 5-hour window, whether or not the plan has
  one (7.2).
- `noLimit` is on a row only while its account's entry in `config.json` carries it (7.1), as the
  same list; other rows have no such key. The menu app reads it for the words it shows in place of
  the 5-hour meter and for the setting's row in Manage accounts (11).
- `windows` is every usage window of the account's stored reading (6.3), one entry per name,
  each `{ "name", "usedPercent", "resetsAt", "readAt", "source" }`, in this order: `five_hour`,
  `seven_day`, the Fable window `seven_day_overage_included`, then the other names sorted. The
  reading keeps `five_hour`, `seven_day`, the Fable window and at most 14 other names (6.2).
  `usedPercent` is rounded to one decimal; `resetsAt` is null when the reading holds none;
  `readAt` is when a reading last showed that window's value (6.3); `source` is the reading's
  `probe`, `app_server` or `usage_command`. The Fable window is listed only from a Fable probe
  reading, with `readAt` of that reading and `usedPercent` as a share of the Fable cap (7.4), and
  the estimate is not a window.
  A row with no reading has an empty list. `weekly`, `fable` and `fiveHour` keep their rules.
- `signIn` is null when no end is known and the sign-in is not rejected or signed out, and
  otherwise `{ "endsAt", "latestEndsAt", "endsSource", "level", "command", "notifiedEndsAt" }`.
  `notifiedEndsAt` is the notice key (`latestEndsAt`, or `endsAt` when that is null) of the
  sign-in the menu app last gave a notice for, from `state/signin-notices.json` (6.4), or null;
  it is always encoded. A rejected or
  signed-out sign-in with no known end has `level` `error`, its `command`, and null `endsAt`,
  `latestEndsAt` and `endsSource`. `endsAt` is the earliest end
  that Claude Code documents. For a `login` or `folder` account it is the first date of the line
  "Sign-in ends: between <date> and <date>" of `claude auth status --text` (6.1), as 00:00 UTC of
  that day, and `latestEndsAt` is `loginExpiresAt`, with `endsSource` `auth-text`. The row's
  warning, the menu app's notice and Manage accounts show that first date as the day Claude Code
  prints, in every time zone; every other end is an instant and shows its local day. The tool takes
  the text's date only when the line is the only one of its kind, has exactly that shape, holds
  two real dates in order, and ends no later than the JSON end, and, when it names an instant in
  brackets, names the JSON end. When the text gives nothing, `endsAt` is `loginExpiresAt`,
  `latestEndsAt` is null and `endsSource` is `auth-json`. For a `token` account `endsAt` is the
  estimate of 4A.4, `latestEndsAt` is null and `endsSource` is `token-estimate`. `level` is
  `error` once `now` reaches `latestEndsAt` (`endsAt` when that is null), or when the account's
  sign-in check reports a rejected login or its last probe found the sign-in rejected; else
  `warning` when `endsAt` is 3 days or less away, `notice` when it is 14 days or less away, and
  `ok`. The two day counts are `SignIn.warningDays` and `SignIn.noticeDays`, in one place. The level
  is `ok`, whatever the dates and the checks say, when the account's own end (`endsAt` of the
  account, at the end of that day) is not after `endsAt`: the account is gone first, so no one needs
  to renew the sign-in. This holds only when the sign-in is neither ended (an auth error) nor
  rejected (a probe error): an ended or rejected sign-in keeps level `error` and its command.
  `command` is null at `ok`, and otherwise `claude auth login` for a `login` account and
  `agent-balancer login <label>` for a `folder` or `token` account. `loginExpiresAt` and
  `loginExpiresSource` keep their rules above. The `login_expiring` warning follows `endsAt` and
  the level (section 9). The level is worked out at every rebuild from the stored ends and the
  clock, so `status --cached` moves it without a new check. `signin-check` is the command that
  makes the check again without a usage probe (6.4).
- `fiveHourSuggestion` is null, or `{ "since", "command" }` for a main account whose stored
  readings span at least 7 days, none of which carried a 5-hour window, and whose `noLimit` does
  not list `five_hour` and whose person did not run `no-limit none` (a row has no key for that, so a
  null field can mean it). A pool account never has it: the tool decides its setting (7.2 rule 10). `since` is the time of the first full reading (a probe reading with a
  weekly window) of the account's current key in `state/history/<label>.jsonl` (13), and
  `command` is `agent-balancer config set <label> no-limit five_hour`. A history line with a
  5-hour window at any time ends the case, and so does a current reading that holds one. Only lines
  from the time the account's reading was last dropped for a new sign-in count (`adviceFrom` in
  `state/current.json`, which follows the account key through a rename), so the old sign-in's weeks start nothing and end nothing; an account with
  no such time counts its whole history. The
  status rebuild reads one history file for each main account that has no 5-hour window in its
  reading and no no-limit word (neither `noLimit` nor `no-limit none`); a missing or unreadable
  file gives null. Nothing sets `noLimit`
  from it: only `config set` does (7.1). `status` prints one line under the row with the advice.
- `noLimitDetected` and `noLimitDetectedSince` are on a row only while the tool has detected that
  a pool account's plan has no 5-hour limit (7.2 rule 10): the list `["five_hour"]` and the ISO
  8601 time of the first reading the decision counts. `noLimit` stays the person's word and never
  shows a detection. `status` prints one line under the row that says so and names the command
  `agent-balancer config set <label> no-limit none` to correct it. The status rebuild reads one
  history file for each pool account with no `noLimit` key and no 5-hour window in its reading.
- `settings` is `{ "limitedAtPercent": <number>, "maxReadingAgeMinutes": <number>,
  "showFable": <boolean> }`: the `picker.limitedAtPercent` key of `config.json` (7.1), 95 when the
  key is missing, the `picker.maxReadingAgeMinutes` key, 15 when the key is missing, and the
  `menu.showFable` key, false when the key is missing. The app reads `maxReadingAgeMinutes` to
  judge a row of another engine as a pick does (section 4A.5).
- `stateSince` is when the tool first saw the current `state` with its error code. It is null for
  an `ok` account until a rebuild has read a reading of it or dated a probe's rejection of it
  (section 4), so an account whose rejection was recorded before its first reading, such as a
  `folder` account that `login` then signs in again, shows it with no reading.
  `limited` is null unless `state` is `limited`; then it is
  `{ "window": "weekly" | "fiveHour", "since": ..., "until": ... }`, where `since` is
  when the tool first saw the account limited and `until` is that window's `resetsAt`. The sample
  row shows the Fable fallback; with a Fable reading `fable.usedPercent` is a number, `source` is
  `"probe"` and the two bound fields are null. The rebuild keeps state, error code and since times
  in `state/current.json`, written under the history lock with the events line, so neither depends
  on retention. `limited.window` is the window whose reset frees the account: of the windows at or
  over `limitedAtPercent`, the one with the latest `resetsAt`. When `until` has passed and no new reading exists, the row stays `limited` until the
  next reading; `limit_cleared` comes from a reading, never from the clock alone. The menu, Manage
  accounts and `status` word such a row "Limit reset Mon 12:43 PM, not read since" and not "Limited
  until", and the menu draws it as a plain note and not in the limit's red. A full Fable
  sub-cap is the `fable_limited` warning, never a `limited` window (section 9).
- `planTier` is the plan tier `auth status` reports when it is 1 to 64 letters, digits, dots,
  underscores or hyphens, starting with a letter or digit. Any other value reads as unknown, the
  same as a missing one, so it is never stored or printed. It comes from the last sign-in check,
  kept only when that check placed the expected account's sign-in (a folder account in its own
  folder); a check that found another account (`wrong_account`), could not confirm the folder,
  saw the account logged out or could not run keeps none. A check also counts only for the
  account and email it was made for: `state/current.json` keeps, with each check's result, the
  digest of the account key and lowercased email it was made for (section 13), and while the
  account's own digest differs, after `config set <label> email`, an edit of `config.json`, or
  `remove` and `add` of the same label, the row has no `planTier`, no `loginExpiresAt` from a
  check and no `signed_in` until a check of the new email. An entry with no digest, as an
  earlier version wrote it, reads the same way. A check made for the email the account had
  before, whose command saves its result after the email changed, whether or not it read a
  status, records nothing at all, so it never clears what a check of the new email found, such as
  `wrong_account`. These commands record a check: `status` (not
  `--cached`), `pick`, `run` (once it has written its launch file), `verify`, `refresh` (for each
  `login` and `folder` account whose reading did not fail, every time it runs), `init`,
  `login` for a folder account (the check of a folder it refuses as signed in already, and the
  one after its sign-in), `link <label>` (once its links are made), `signin-check`,
  `config set <label> email` and `config set <label> plan`. Only a check that placed the expected
  sign-in, for the current email, feeds `expectedPlanTier` (7.1), `loginExpiresAt` and the
  ending-soon plan drop
  (section 9). The row leaves it null while the account's last check or probe says
  `login_rejected`, `check_failed` or `wrong_account`. A plan drop marked for an earlier email
  goes with that email, as its tier does (7.1).
- `signInCheck` is on `folder` rows only (login and token rows have no such key): the result of
  the last sign-in check of the folder that read an answer from `auth status`. `signed_in` is the
  expected account signed in in the account's own folder (a folder account with no email is never
  confirmed, so the Add sheet asks for the email);
  `signed_out` is no account signed in; `other_account` is another account signed in in that
  folder; `not_confirmed` is an account signed in that the check could not place in that folder,
  or could not confirm as the expected account because the sign-in reported no email.
  It is null before the first such check. A check that could not run or whose answer could not
  be read leaves it as it was. A `signed_in` from a check made for another account or email
  reads null (`planTier` above). A status written before this field has no key; its writer kept
  the plan tier through a doubt, so the window reads such a linked folder row by its tier only
  while the row shows no code that can hide one and is not `check_failed` (section 11). The
  window reads a `signInCheck` that is not a string as no key, and still loads the rest of the
  status.
- Each account also carries `accountKey` (7.1), `endingSoon` and `linked` (true or false for a
  `folder` account; null for `login` and `token` accounts).
- `sessionsShared` is true for a `folder` account whose `sessions` folder is the recorded link to the
  default folder's (section 13, `sessionsLinks`), and false for any other `folder` account. It is
  null for `login` and `token` accounts, and when the tool cannot say: for an account whose folder
  the folder checks refuse while `links.json` still lists its sessions link, and for one with no
  listed sessions link whose `sessions` is a link all the same. The system may still follow the
  first link, and the chats of the second account share the sessions its link leads to until the
  person deletes it. Neither adds a warning. A refused folder has its own error. In a folder that
  passes the checks, a link that took the place of the listed one reads false, with the warning
  `sessions_link_broken` (section 9), as any other broken link does. The field says nothing about
  `linked`: an account that shares no sessions, or whose sessions link is broken, is still linked. A
  status written before this field has no key.
- The document carries a top-level `next` object (`label` is null when nothing fits),
  `{ "all": { "label", "reason" }, "fable": { "label", "reason" } }`, computed with the picker rules
  and the open leases, as `pick` counts them, but without the age rule of
  `picker.maxReadingAgeMinutes`, the main account's included, so the menu header can show the next
  launch without running `pick`. The main account's probe-source rule stays: a main account whose
  reading is not a probe reading is not picked for `next`. A 5-hour or weekly window whose reset
  time has passed counts as empty there, because `pick` reads again before it decides; the account's
  own row keeps the old use and reset time until the next reading. A Fable reading from a probe is
  treated the same way: the daily age and the week's rise since the read do not leave the account
  out, and a Fable window whose reset has passed counts as empty. While the `claude` program is
  refused, every account is left out of `next`, with the refusal as its reason, because `pick`
  refuses every account then; the status looks at the file as `pick` does and starts nothing.
  An account whose only error is a failed probe check stays in `next` while its stored reading is
  younger than `picker.maxReadingAgeMinutes` and no reset has passed, because `pick` runs no check
  for it then; a refused sign-in or a failed sign-in check leaves it out.
  `pick` confirms, and its answer can differ while a lease counts (7.2 rule 7) or a reading is old.
  `all` is the answer for a model placed as not Fable, so a pick that names no model, or one `pick`
  cannot place, can also differ on an account whose Fable launches are off
  (`fable.allowLaunches: false`, or the main account with no `fable` key; 7.2 rule 4).
- Top-level `engines` and `tasks` exist only while an account of an engine other than `claude`
  exists; with `claude` alone the document keeps the bytes it has. `engines.<engine>.accounts[]`
  rows carry `label`, `kind`, `signIn` (`ok`, `signed_out` or `unknown`), `windows[]` in the shape
  of `accounts[].windows`, `allowed`, `plan`, `vendorVersion` (shown only when it reads as a
  version), `unavailable` (null, or a `code` and a `command`) and, only on a Codex row with a
  window at or past `picker.limitedAtPercent`, `limited` (`window`, `weekly` or `fiveHour`, and
  `resetsAt`; the menu row does not show it). An Antigravity row also carries
  `modelGroup` (the group whose windows `windows` holds, or null) and `modelGroups` (each group of
  the reading with its `windows`); no other row has either key. While the table holds no tested
  window for Antigravity, its row is `unavailable` with `no_tested_version`. While Antigravity is off its
  accounts and its place in each task are left out. `tasks` maps each task name to its engines.
  `accounts[]` stays the accounts of `claude` only. The rebuild reads no program for
  them, so `--cached` starts no child process.
- Error and warning texts are scrubbed of token-like strings, email addresses and ids before they
  are stored.

### 10.2 `agent-balancer pick --json`

Full form: `pick --json [--model <name>] [--settings <json>] [--full-login] [--caller typed|launcher] [--exclude <label>] [--dry-run] [--engine <engine>] [--task <name>]`.
A token account's answer:

```json
{
  "schemaVersion": 1,
  "pickedAt": "2026-11-09T21:10:03Z",
  "model": "fable",
  "label": "pool-a",
  "env": {},
  "args": ["--settings", "/Users/<user>/.agent-balancer/launch/pool-a/l-7f3a9c01.json"],
  "launchPrefix": "",
  "launchArgs": "--settings '/Users/<user>/.agent-balancer/launch/pool-a/l-7f3a9c01.json'",
  "unsetEnv": null,
  "backgroundOnly": false,
  "reason": "Soonest weekly reset: resets Wed 6:00 PM. Fable room guaranteed at 56% of cap.",
  "candidates": [
    { "label": "main",   "eligible": false, "reason": "Fable launches not allowed on the main account." },
    { "label": "pool-a", "eligible": true,  "reason": "Resets Wed 6:00 PM." },
    { "label": "pool-b", "eligible": false, "reason": "login rejected" }
  ]
}
```

The same pick landing on a folder account differs in two fields:

```json
  "env": { "CLAUDE_CONFIG_DIR": "/Users/<user>/.agent-balancer/accounts/spare/.claude" },
  "launchPrefix": "CLAUDE_CONFIG_DIR='/Users/<user>/.agent-balancer/accounts/spare/.claude' ",
```

`model` echoes `--model`, or is `default` when the flag is absent. Reasons that callers may see in
`candidates` include `excluded by caller`, `ambient CLAUDE_CONFIG_DIR set`,
`settings carry an API key or key helper`, `token sessions have no connectors`, `No token saved` (followed by the `login` command that fixes it),
`login rejected`, `no weekly reading`, `window reset, refresh failed`,
`stale reading, refresh failed` and `Fable reading is stale, refresh failed`; their text is
informational and not stable. Every refused flag or caller settings exit 1 with a message on
stderr and write nothing. The `pick busy` refusal (lock not taken within 30 seconds) exits 1 with
`Error: pick busy: another command is picking or changing accounts. Try again in a moment.` on
stderr and writes no lease, launch file or pick log line; the status records what its probes
found.

`label: null` with `reason` when nothing fits (exit 2); then `env`, `args`, `launchPrefix`,
`launchArgs` and `unsetEnv` are null, `backgroundOnly` is false and no launch file is written.
`--model` names the model the session starts with, and only 7.2 rule 4 reads it: a name with `fable`
in it gets the Fable rules, one with `opus`, `sonnet` or `haiku` in it gets none, and with no
`--model`, or with `default`, `best` or any other name, the session may run a Fable model, so the
pick skips every account whose Fable launches are off (`fable.allowLaunches: false`, or the main
account with no `fable` key), checks no Fable room, starts no Fable probe and says
`Model unknown, so Fable room not checked.` in `reason`. The answer does not carry
the kind, whether it is a full login, the readings age, the account key or any organization
grouping; `status --json` carries them per account (10.1). A caller applies `env` and `args` (or the
two typed strings) the same way for every kind and never branches on the kind (4A.2).

Stable in schema version 1, promised to both callers (section 16): `label` (a string, or null when
nothing fits); `reason` (a string in every answer); `env` (on exit 0 an object of strings,
possibly empty; null on exit 2); `args` (a list of strings on exit 0, null on exit 2);
`launchPrefix` and `launchArgs` (the typed forms of the same two, each a literal string, possibly
empty, and both null under `--caller launcher`); `unsetEnv` (a list of names under
`--caller launcher`, null otherwise); `backgroundOnly`; the exit codes 0, 2 and 1; and the rule
that a recipe is returned only for an account that passed its kind's checks at pick time (4A.5).
`candidates` is required in every answer and is informational. A folder account is always linked
and every hook entry recorded for it is still present (5.7), so a caller can count on the shared
hooks.

Flags:

- `--settings <json>`: the caller's own settings for the session, merged into the launch file
  under the allowlist of 4A.2. A caller never passes `--settings` to `claude` itself.
- `--full-login`: offer only `login` and `folder` accounts (4A.5); a token candidate then shows
  the reason `token sessions have no connectors`.
- `--caller typed|launcher` (default `typed`): `launcher` turns off the ambient skips, fills
  `unsetEnv` and makes `launchPrefix` and `launchArgs` null (4A.3). Any other value exits 1.
- `--exclude <label>` (repeatable): leaves those labels out of this pick with the reason
  `excluded by caller`, for a caller whose own check refused a folder or whose worker just hit a
  limit there. A label that no account holds exits 1 with "No account is labelled '<label>'", as
  `events` and `history` do, since it would leave nothing out. When they leave a launcher exactly
  one of the accounts the pick judges, open leases
  do not count against it (7.2 rule 7). There is no `release` command and no lease id in the
  answer: a caller that did not launch does nothing, and the lease ends by itself (7.2 rule 7).
- `--dry-run`: writes no lease, no launch file and no pick log line, and returns `candidates` with
  `label` and `eligible` for every account. The answer has `dryRun: true`, the chosen `label`
  when one fits (exit 0, or exit 2 when none), and `env`, `args`, `launchPrefix`, `launchArgs` and
  `unsetEnv` all null, because no launch file exists to name. It still refreshes stale readings
  and takes the pick lock, and it refuses a `claude` the runner refuses as a pick does, with the
  whole text and exit 1, before any of that (6.2).

`--engine <engine>` and `--task <name>` (not together) answer in schema version 2: every field above
plus `engine` and `program` (null with no pick, and `program` null with `--dry-run`) and
`candidates[].engine`. An unknown engine or task exits 1; an engine with no account exits 2 with a
`reason` that says it is off. For an engine other than `claude`, `launchPrefix` and `launchArgs`
are the engine table's own literals (empty when the table has none), `backgroundOnly` is false,
and under `--caller launcher` the first two are null and `unsetEnv` lists the names that engine's
child loses (6.2) the recipe does not set: for `codex`, `CLAUDE_CONFIG_DIR`, `CODEX_HOME`,
`OPENAI_API_KEY` and `CODEX_API_KEY`. `status --json` gains `engines` and
`tasks` only while an account of another engine exists (10.1). The ranking is in Providers.

### 10.3 `agent-balancer events --json`

Full form: `events --json [--after <seq>] [--since <time>] [--label <label>] [--type <type>]
[--limit <n>]`. The record of state changes. It answers "what changed since I last looked": the
caller keeps the `cursor` from its last call and passes it back as `--after`. A `--type` outside the
eight types, and a `--label` that no account holds and no event names, exit 1 with the next step;
the old events of a removed account stay readable by its label. Before `init` the command exits 1
with the setup text.

```json
{
  "schemaVersion": 1,
  "generatedAt": "2026-11-09T21:10:00Z",
  "recordId": "r-4c1e9a",
  "cursor": 42,
  "oldestSeq": 3,
  "gap": false,
  "more": false,
  "events": [
    { "seq": 41, "at": "2026-11-09T19:02:11Z", "notBefore": "2026-11-09T18:01:40Z",
      "label": "pool-a", "type": "limited", "window": "weekly",
      "resetsAt": "2026-11-12T02:00:00Z", "text": "Limited until Wed 6:00 PM." },
    { "seq": 42, "at": "2026-11-09T20:15:03Z", "notBefore": "2026-11-09T19:14:55Z",
      "label": "pool-b", "type": "error", "code": "login_rejected", "window": null,
      "resetsAt": null, "text": "Login rejected. Run `agent-balancer login pool-b` in Terminal." }
  ]
}
```

- `type` is one of eight: `limited`, `limit_cleared`, `error` (carries `code`, one of the section
  9 codes), `recovered` (an error cleared; `text` names which), `login_expiring`,
  `account_added`, `account_removed`, `token_replaced`. `possible_duplicate` and `key_in_settings`
  stay warnings with no event. A `settings_changed` error event is written once per affected
  account, though `status` and the menu show one banner. `launch_file_missing` and
  `launch_file_unchecked` write no event, nor does `rules_not_shared`.
  New types may appear; a caller skips types it does not know. A state change writes at most one
  event per account in one rebuild, chosen in this order: a new error code (`error`), a cleared
  error (`recovered`), `limited`, `limit_cleared`, then `login_expiring`. A `recovered` is
  followed, in the same rebuild, by the `limited` or `limit_cleared` the error hid, so the label's
  last limit event says whether it is limited. It is the one case of two state events for one
  account in one rebuild. A limit that moves to another window or reset time, with or without an
  error between, writes no event and keeps its start time: `status --json` names the limit it has
  now. A limit that version 1.4.0 or earlier hid behind an error can end with `recovered` alone:
  after an upgrade, read `status --json` once the error is over. All this holds for Claude Code
  accounts. A Codex account gets a limit event only when an `agent-balancer run` of it ends, so its
  last one can be old: read `engines.codex.accounts[]` in `status --json` instead. `account_added`
  and `account_removed` come from comparing `accountKey`s with `state/current.json`, so a renamed
  label writes none and a label removed and added again for another account writes both. The rebuild
  that an email change or a token save runs writes no `limit_cleared` for the reading it deleted, as
  a removed account's writes none, and when it finds the account in error, the recovery from that
  error writes none either; another rebuild that runs during the command, such as during the email
  change's own sign-in check or the token save's first check, can write one, and so can the next
  rebuild after a command that was killed between its delete and its own rebuild, or whose own
  rebuild did not run, as when the history lock stayed held past its wait (6.3). A registry save
  that refuses an email change, a rename or a `remove` keeps the account but not its reading, so the
  next probe that finds the same limit writes a second `limited` for it, with no `limit_cleared`
  between.
- `seq` rises by one per event. A damaged record (a line in the middle that does not parse, a
  `seq` that does not rise, or a missing header) is set aside as `events-damaged-<time>.jsonl`,
  starts a new `recordId`, and `seq` restarts at 1; there is no counter file. Upkeep keeps the
  newest 5 such copies and deletes the rest (4A.6). A line with a value
  the tool never writes (a label that does not match the label pattern of 5.2,
  `\A[a-z0-9][a-z0-9-]{0,31}\z`; a type, code or window outside its list; or a `seq` below 1 or
  at or above 10^12) counts as a line that does not parse, and a header whose `recordId` is not
  `r-` and six lowercase hex digits counts as a missing header; neither value is ever returned. Pruning
  (section 13) keeps each label's newest line, so `seq` can have gaps in the middle. Before the
  first rebuild
  `recordId` is null and `cursor` is 0. `cursor` is the `seq` of the last event this answer covers: when
  `--limit` cut the answer short it is the `seq` of the last event returned and `more` is true,
  and the caller calls again at once; otherwise it is the highest `seq` in the record, also when
  `events` is empty, and `more` is false. `oldestSeq` is the oldest event still kept (null for an
  empty record). `gap` is true when `--after` is below `oldestSeq - 1` (an event after the
  caller's cursor was pruned) or above `cursor`; the caller then reads `status --json` once and
  carries on from the new `cursor`. `--after 0` on a record that still holds seq 1 is not a gap.
- An event is written at least once for a change the next rebuild can still see, such as one in
  the config or a stored reading. If `state/current.json` cannot be saved after the events were
  (section 13), the next rebuild compares with the old file, finds those changes again and writes
  them again with new `seq` numbers. A repeat has a higher `seq`, the `at` of the rebuild that
  wrote it, and the same `label`, `type`, `code`, `window`, `resetsAt` and `notBefore` as the
  first copy; only its `text` can read differently. A caller reads each event as the state it
  reports for its label (limited until a time, an error code, recovered, added, removed), never
  as a count, so a repeat restates what the first copy reported and applying it again changes
  nothing. A change only a probe or a sign-in check saw (a probe error, a rejected login, or a
  recovery from one) is kept only in `current.json`, so after that file failed to save, or the
  events step failed, it is seen again only when a later probe or sign-in check of that account
  sees it, and until then `status --json` holds the state of the last rebuild that saved
  `current.json`. If the state has gone back to what the old file holds by the time a rebuild
  could see a change again, that rebuild finds no change and writes nothing: the record keeps a
  change the state no longer shows (a `recovered` for an account that is in error again, or an
  `error` for one that recovered) until the label's next event, and when the events step itself
  failed, the change gets no event at all. So after a failed save a label's last event and
  `status --json` can disagree, and either can be behind until the label's next event; `pick`
  decides from live checks and, for a token account, from the probe rejection that
  `state/current.json` or `state/token-rejections.json` records.
- Each answer carries `recordId`, a random id made when `events.jsonl` is created: `r-` and six
  lowercase hex digits. A caller that sees a `recordId` it does not know treats that as a gap too:
  the record was started over.
- `--label` must match the label pattern of 5.2 and is never used to build a path otherwise;
  `--limit` is 1 to 1000. The same holds for `history` (10.4).
- `at` is when the tool first saw the change. `notBefore` is the time of the last reading that
  still showed the old state (or, after a probe's rejection, the time that rejection is dated to,
  section 4), or null. The real change lies between the two, so "limited since" is only as exact
  as the readings are frequent. But a change can lie before `notBefore` when readings go on without
  showing it. That holds for a change that an error hides, such as the `limited` or `limit_cleared`
  right after a `recovered`, for a `limit_cleared` after an early reset (6.3), and for a change that
  only a check of the sign-in or the settings finds, such as a `plan_changed` or `settings_changed`
  error or the `recovered` that ends it. `refresh` looks at the plan only after it records its new
  reading, so a plan change that it finds can lie before the reading of that same refresh.
- `window` and `resetsAt` are set on `limited` and `limit_cleared` only. `login_expiring` is
  written once for each earliest end day (`signIn.endsAt`, 10.1), with the text of the row's
  warning.
- Events come oldest first, at most `--limit` (default 200). `text` is scrubbed like every status
  text; an event never holds an email, an organization id, a session name or a path. An empty
  answer is exit 0.

### 10.4 `agent-balancer history --json`

Full form: `history --json [--label <label>] [--since <time>] [--limit <n>]`. The readings over
time, for a chart or a burn-rate estimate. A `--label` that no account holds and no history file
names exits 1 with the next step, and before `init` the command exits 1 with the setup text.

```json
{
  "schemaVersion": 1,
  "generatedAt": "2026-11-09T21:10:00Z",
  "accounts": [
    { "label": "pool-a",
      "readings": [
        { "at": "2026-11-09T20:06:12Z", "source": "probe", "state": "ok",
          "weekly":   { "usedPercent": 20.5, "resetsAt": "2026-11-12T02:00:00Z" },
          "fiveHour": { "usedPercent": 6.0,  "resetsAt": "2026-11-09T23:40:00Z" },
          "fable":    { "usedPercent": null, "resetsAt": null } }
      ] }
  ]
}
```

The rebuild step appends one line for an account when a number, a reset time or the state differs
from that account's last line, at most one line per 15 minutes unless the state changed or the
reading has a 5-hour window and the readings before it had none (7.2 rule 10), so a gap means
nothing was read. An append also compares the line with the last line in the account's
file and writes nothing when the account, the numbers, the reset times, the state and the source
are the same, so appends are idempotent: a rebuild that runs again after a failed step (section
13) never writes a reading twice. Lines are written under the account's label at the time, each
with its `accountKey`, and a configured account lists its own lines from every label's file, by
that key, oldest first: after a rename it keeps the lines from before it, and it never lists
another account's lines, such as those of an account removed from its label or the one that held
its old label; a label no account holds lists its file as it is. A history file that the reader
refuses, such as a link, stops only the listings whose lines it may hold: that of the account under
its label and that of the `login` account, the one kind a rename moves. `history --json` then
exits 1 when such a listing is asked for, and a listing of any other account, such as `--label
<label>` for a token account, goes on without that file. `--since` defaults to 24 hours back and
`--limit` to 500 readings per account (the newest ones, listed oldest first). `--since` takes an ISO
8601 time or a span such as `30m`, `24h` or `7d`. A rejected sign-in is dated when the status found
it, and the reading it follows keeps its own line in the state it showed. Lines older than
`history.retentionDays` (default 35, five weekly windows) are dropped (section 13). Retention counts
back from the earlier of the clock and the newest stored reading of a configured account that has a
`five_hour` or `seven_day` reset time at most 270 seconds before the reading's own time (section
13). Unless retention is 0 (below), nothing is pruned while no configured account has such a
reading, so a clock moved forward prunes nothing by
itself. A reading taken while the clock runs ahead is dated ahead too and moves the cutoff ahead
by as much as the clock was ahead, at most 5 hours 5 minutes when its `five_hour` reset time is at
most 270 seconds before its own time and at most 7 days 5 minutes otherwise (section 13). So a
line younger than `history.retentionDays` minus 7 days 5 minutes always stays, whether this
version or an earlier one saved the reading file: with the default 35 days, every line from the
last 27 days 23 hours 55 minutes. The cost: while the newest reading of every configured account
has no such reset time, no line ages out, and a reading whose such reset times are all more than
270 seconds before its own time does not count, though the range of 6.2 allows one up to 300
seconds before it. With 0 no history line is written, and the next prune drops every one without
waiting for such a reading, because it counts back from no time; `history` then answers with
empty lists, and the events record keeps only each label's newest line.

## 11. Menu bar

- **Icon:** the splitter tile in copper: a tile from #EE9A62 to #B4572B with a soft top highlight,
  the face #F5F5F7, the eyes and chevrons #2A2A2E. Below 64 points the app draws each
  eye at least 2 points across and each chevron at least 1.25 points thick, so they stay visible
  in the menu header and the window title. The app and README use
  `design/icons/splitter-tile-color.svg`; the
  menu bar uses `design/icons/splitter-tile-menu.svg`, a template image (black plus alpha, 18
  points) with the same silhouette and two lamps and without the chevrons, which blur at that
  size.
- **Next launch:** a section under the title, from the status document's `next`, laid out as
  system menus lay out theirs: the "Next launch" header, then one row per pick with the model
  ("All models", "Fable") and, 7 points after it, the word "Account:" in regular weight and the
  account in semibold, then the empty rest of the row. The model and the word are never cut and a
  long account is cut at its end. VoiceOver reads the model, "Account:", then the account. The
  header and every row take the primary label color, so the picks read as strongly as the accounts
  below. One account next for both is one row, "All models and Fable". A pick with no account has
  no "Account:" word: it reads the model and then "No account has room", and when neither pick has
  one the section holds that one line with no model. The picker's reason stays out of the menu,
  and `pick` and `status` print it as before. The menu shows nothing about the main account's
  reserve line. The numbers stay in `status --json` as `reserve` (10.1) for a caller.
- **Engines:** while the status lists an account of an engine other than Claude (`engines`,
  10.1), the accounts stand in one section per engine, Claude's first, then Codex and
  Antigravity. Each section's header holds the engine's name and, at the trailing edge, "Read"
  with the age of the oldest reading behind its meters: the age when the status was written plus
  the file's own age, so a clock set back can make it younger, but never younger than the age the
  file gives. Another engine's row shows its label, its 5 hours and Weekly meters with their
  reset line, and no email or role badge; "Limited: the vendor says ordinary use is closed." when
  `allowed` is false, else "Limited until <time>." while the row's `limited` key names a reset
  that is ahead (or none); and the dimming and "Last read" note of a Claude row once its reading is
  older than two refresh intervals, or once it is older than a pick of that engine accepts
  (`EngineSpec.pickAgeMinutes`, section 4A.5) for a row of another engine, which also decides the
  Expiring soon lines. An account that cannot be read (`unavailable`) shows its
  reason as an error row, with the command that mends it under Show steps when that command is
  `agent-balancer refresh`, `agent-balancer refresh --engine antigravity`, `agent-balancer doctor`,
  `codex login`, `agy login`, or `agent-balancer login` or `agent-balancer config set <label>
  model-group none` with the row's own label. The Antigravity section's header also holds its own
  refresh button, the only thing in the app that reads it: it
  runs `agent-balancer refresh --engine antigravity` on the click, and its rows name the model group
  their meters show and end their steps at that button. Until a version of `agy` is tested, that
  call refuses and the menu shows its line, and a `no_tested_version` row, titled "Not tested yet",
  ends its steps before the button. An `account_ended` row is titled "Account ended" and has no
  refresh step, because a refresh never reads an ended account. Above Next launch,
  "Expiring soon" names at most two accounts whose weekly window resets after now and within 24
  hours with at least 20% of it left, soonest reset first and ties in menu order, each in its own
  terms, such as "Codex work: 60% of this week resets in 5 h". Only an account with no error,
  limit, stale reading or unreadable reason counts, and only when the age of its reading is
  known. No percent is summed, averaged or compared, across engines or within one. Next launch
  names Claude's picks, so a menu with no Claude account leaves it out. With Claude alone the
  menu is unchanged: no section header and no Expiring soon.
- **Opening and closing:** the menu is the app's own item in the menu bar and a borderless panel
  under it. A press on the item opens the panel and a second press closes it, and the item shows
  its pressed state while the panel is open. The panel also closes on a click anywhere outside
  it, on Escape, when another app or another Space becomes active, when another window of the
  app takes the keyboard, and when Manage accounts opens from it. It opens at the item's leading
  edge, 2 points below the menu bar, inside the visible frame of the screen whose menu bar was
  pressed, and sits at the menu level over full-screen apps and on every Space, out of the window
  cycle. The panel takes the keyboard without making the app active, so Command-R, Command-N,
  Command-comma and Command-Q work while it is open, and it never puts the app in the Dock or the
  app switcher.
- **Empty and first-run states:** no account registered: the setup alone (the next item); config
  but no readings: rows say "Reading accounts" until the first probe finishes; CLI not found: an
  error card with the guide's three install commands behind one Copy button and the lookup paths
  tried; a CLI the lookup refuses: an error card with the refusal and its fix, which the Manage
  accounts window shows as its reason too; a status file with a newer `schemaVersion`: "Update
  agent-balancer", whose text says the tool is newer than the app and the app needs its new zip; a
  CLI at an older interface than the app: one notice under the title, over whatever else shows, with
  the rows as the status file has them. When the status file lists accounts, a missing or refused
  CLI keeps the rows and puts the same words in the red banner instead of a card. Never an empty
  window.
- **Changed hooks:** a red banner whose text names `agent-balancer link --accept-source-change`
  has a Review hooks button under its Copy button. The tool never names that command while a
  setting switches hooks off, so the button never shows then. The button closes the menu, opens
  Manage accounts and lists what accepting the hooks as they are now would record, in a sheet
  that asks (Accept hooks). It starts nothing while Remove or sharing asks or a command
  runs. Once the hooks are accepted, or match the record again, the banner goes and the next pick
  offers the accounts again.
- **Setup:** while no account is registered the menu shows, in place of the accounts, a section
  headed "Set up agent-balancer" with one step, "Register the signed-in account", and
  `agent-balancer init` with a Copy button. The app counts accounts from the files it reads. A
  `config.json` that reads as a valid config decides by the accounts it registers, whatever the
  status file lists, since the tool registers accounts there: none shows the setup, in place of
  any rows an older status file still lists, and one or more hides it, with "Reading accounts"
  until the status file lists them. Without a `config.json` that reads, the status file decides:
  one that loads lists the accounts, since the tool writes it from `config.json`; when it is
  missing or cannot be read, a `config.json` that is there counts as holding accounts, so a failed
  read never shows the setup to someone set up; and a status file too new to read counts as
  holding them, since only a set-up tool writes one. So the setup shows before `init`, and again
  as soon as the last account is removed; from the first account on it never shows, whatever the
  accounts' kinds, roles, readings or sign-ins, and with `config.json` deleted it stays away while
  the status file still lists accounts. Adding more accounts is Add account...'s job and choosing
  the main role Add main role's in Manage accounts (or `agent-balancer config set-main <label>`),
  so neither is a setup step. A missing or refused tool keeps its card, and so does a status file
  too new to read, unless a `config.json` that reads registers no account. An account not yet
  registered is no error: the setup draws no
  status mark and no warning or error color, and VoiceOver reads its header, its step, the
  command and the Copy button each on its own. While the setup shows, a refresh that fails
  because setup has not run (the tool's "Setup has not run" error) shows no error line under the
  title, and VoiceOver says the setup's title in place of "Refresh failed". The app runs none of it and stores
  nothing. The Manage accounts window decides by the same rule over the same files, so it shows
  the same setup, drawn by the same view, as the one titled group of its detail pane, with any
  notice of a status that could not be read under it and no account listed beside it; it is
  never above an account. Both show it in the same file states, but where the menu has a card
  of its own first they differ: with the tool missing or refused and no account registered, the
  menu shows its tool card while Manage accounts shows the setup under its off line. The "No
  accounts yet" notice gives way to it, and while a `config.json` that reads registers an account
  the status file does not list yet, Manage accounts says "Reading accounts. The first reading
  takes a minute." Until `config.json` exists the
  plus button is off and the Add sheet does not open, since `add` fails until `init` has made it,
  so Add account... in the menu leaves Manage accounts on the setup.
- **Finding the CLI:** the app looks only at `/opt/homebrew/bin/agent-balancer`, then
  `/usr/local/bin/agent-balancer`, after the test the runner applies to the `claude` binary (6.2):
  the owner and mode test and the access list test of its real target, and a lookup that stops is
  refused, not skipped, with the runner's texts. It judges no folder: the runner's tests of
  `~/.local/bin` and of the folder that holds the real target do not apply to it. The runner keeps
  its test of that folder for every layout, since a `claude` can be linked in from anywhere. The
  tool has one install, Homebrew's formula (section 12), whose real target sits in a keg under
  `/opt/homebrew/Cellar`, reached through `/opt/homebrew/bin`; a standard install leaves both
  writable by Homebrew's group and unjudged (6.2), so judging the keg's folder would stop no one
  they do not already let in, and would refuse the tool after each upgrade under a group-writable
  umask, which Homebrew keeps for an administrator. Like the runner, the app starts the path found,
  so a link swapped between the check and the start runs another program (6.2). No executable path
  comes from config.
- **Checking the CLI:** at launch, and before each command, the runner checks the tool it found
  by asking it for `--version`, once while the same file is at the path, and reads the release
  and the `interface` line (docs/CONTRACT.md, Version
  and interface), in any case, with or without a colon and with spaces or tabs before the number.
  It waits 2 seconds for the answer. A tool that does not stop when told to takes up to 2 seconds
  more to end, and output held open by a process it left behind up to 2 more, so one check takes
  up to 6 seconds; no check runs on the main thread, so the menu and the window stay responsive.
  An answer that judges nothing (none in time, a failed run, no release on its first line, or a
  line that starts with `interface` and cannot be read as the word and a number, such as
  `interfaces 2`) is not kept, so the next command or check asks again, and its calls run. An
  answer that judged something stands while the same file, by device, inode, size and
  modification time, is at the path; a replaced file is asked at the next command or check. A
  call that needs a later interface than the tool speaks is not run and fails with one line, "The
  command line tool is out of date. Update it to use every feature: brew upgrade agent-balancer".
  The menu and App Settings show one notice, drawn by one view: those words beside a
  warning triangle, then `brew upgrade agent-balancer` with a Copy button, then a small line with
  both versions, such as "Tool 1.4.0 (interface 3), app 1.5.0 (interface 4).", left out when the
  tool named no release. The menu shows it under the title; App Settings shows it under the Show
  Fable meter checkbox, which it turns off only for a tool that prints no interface number (older
  than 1.3.0). Nothing else turns off: Share sessions and Stop sharing, which need interface 4,
  and Share settings, Review hooks, Accept hooks and Accept new plan, which need interface 5, then
  fail with that one line in the Manage accounts bar, the other calls
  of an out-of-date tool run as before, and a tool at the app's interface or a later one is never
  shown the notice. A failed command whose answer is the tool's own usage text (a line that is its
  parser's `Usage: agent-balancer` line, or that starts `Error: Usage:`) fails with the same one
  line when the tool is out of date or unjudged. When the last check found the tool at the app's
  interface or later, which lacks no call, it fails as a rejection instead: one view draws "The
  command line tool did not accept this command.", then "Run agent-balancer doctor in Terminal for
  details." with a Copy button for `agent-balancer doctor`, then the same small line with both
  versions, where that text would have shown: in the menu's refresh error, in the Manage accounts
  bar, and under the Show Fable meter checkbox in App Settings in place of the line under it, as the
  notice sits there, so App Settings keeps its width with both. No screen shows the usage text, and
  none tells a current tool to update. The rule reads these forms wherever a line came from:
  `claude`'s own `Usage: claude` line never counts, and neither does the exit status alone; any
  other error shows as the tool printed it. The menu and the window share one runner, so the window
  shows what the menu's last check found, and a sentence under the setting that a mismatch caused
  goes once a check finds the tool current. A rejection's lines beside the setting stay until the
  next change of the setting, a command that works, a reading at the asked value, or the next time
  App Settings opens.
- **Size:** the panel is 425 points wide, so the longest reset line the app formats, which names
  the five-hour and the weekly reset (such as "5 hours resets Wed 10:44 AM" beside "All models
  resets Wed 10:44 AM"), fits on one line with 4 points to spare. It is as tall as its content
  while that fits within 75% of the visible height (no menu bar, no Dock) of the screen its window
  is on, and it neither scrolls nor shows a scroll bar then. Taller content stops at 75% and
  scrolls inside. The height comes from the content's own geometry, and the cap is read again when
  the window moves to another screen, when the displays change, when the window is shown and just
  before the panel opens on a screen; before the window exists, the screen under the pointer
  stands in. The panel takes each new height with its top edge in place and stays clear until it
  has the height for the screen it opens on, so it never shows at another size. Every command
  shown has a Copy button. The refresh interval is changed with
  `agent-balancer config set refresh.backgroundMinutes <n>` in a terminal; the app writes no file.
- **Rows:** one per account: label and email, role badge (main or pool), up to three thin meters
  (5 hours, All models, Fable), reset times, an in-use marker with a count. A meter is one line:
  its name in a 64-point column, an 8-point gap, the bar, which takes the room left, an 8-point
  gap, then a 127-point percentage column that holds the value, and the mark before it,
  right-aligned. The column is as wide as the widest value text, "up to 99.9% used (est.)", with
  2 points to spare, so every bar in the panel ends at the same x, however short its value. The
  reset line under the meters starts 72 points in, under the bars. The 5-hour meter shows
  only while the account's reading holds a five-hour window, whatever its `noLimit` says, since the
  tool counts such a window (7.2 rule 10). In its place a Claude account's row says "No 5-hour use
  reported", or "No 5-hour limit" while its `noLimit` lists the window or the tool detected the
  missing limit (`noLimitDetected`, 10.1). The Fable meter is hidden
  unless `menu.showFable` is true (`settings.showFable` in the status, 10.1), and the setting
  changes nothing else about the row. When the status carries a `fiveHourSuggestion` for a main
  account, the words have no button, and their help tag says since when and where to set it, such as
  "No 5-hour limit seen since Nov 20. If the plan has none, set that in Manage accounts." For a
  detected plan the help tag says in two sentences that the tool detected it, since when, and the
  command that corrects it, such as "The tool detected this from the readings since Nov 1. If the
  plan has the limit, run in Terminal: agent-balancer config set lab no-limit none." Error
  rows show the error text and a fix action; an ending account shows "ends Nov 16". The row does not
  show the account's kind; the Manage accounts window does.
- **Text rule for every screen:** short labels. A ? icon beside a label shows one or two sentences,
  and only where the label does not explain itself: as the system's help tag on hover, and in a
  small popover on a click, or on Space when keyboard navigation reaches it, and Escape closes the
  popover while it shows, through a key monitor of the app's own that keeps that key from going on
  (the popover takes no key status, so the key goes to the window under it), but only for an
  Escape with no Command, Option or Control, typed in the window the popover opened from or in
  its sheet. Every other key passes.
  VoiceOver reads it as a "More info" button with the sentences as its hint.
- **Fable meter:** shown only while `menu.showFable` is true (false by default; the Show Fable
  meter checkbox in App Settings, or `config set menu.showFable`): a solid meter from
  the Fable reading. The picker's Fable choice and the menu's Next launch Fable row work whatever
  the setting is. With no Fable reading (7.4): a hatched span for "possibly used" and the label
  "up to N% used (est.)".
- **Actions:** one section at the bottom of the menu, as system menus end theirs, each row with its
  shortcut: Refresh now (Command-R; runs `agent-balancer refresh`, shows progress, then the
  rebuilt status or the first line of the CLI's error text (with none, the first account line that
  says what failed), with tokens scrubbed and through the display-safe pass, cut at 240
  characters, as the Manage accounts bar shows it), Add account...
  (Command-N; opens Manage accounts, then its Add sheet unless another sheet is up or a command
  is running), Manage accounts... (Command-comma) and Quit agent-balancer (Command-Q). The menu
  has no Open at login or Open usage page item: Open at login is in App Settings, and Open usage
  page in each account's heading in Manage accounts.
- **After a refresh:** while the menu is on screen, a row shows what a refresh changed. A row
  counts as changed when it draws meters before and after the refresh and a meter drawn on both
  sides has a new fill or new words, or its reset line names a new time, comes or goes. A reset
  line whose words change only because the day turned counts as unchanged. Its label,
  email, badges, notes, sign-in line, in-use count, dimming and the title's "Updated" time never
  count, and a row that appears, goes, or switches between meters and an error or a note draws at
  once. Each changed bar slides to its new length over 0.6 seconds, each changed percentage and
  reset time rolls to its new words over 0.5 seconds (a percentage rolls up or down with its
  number), and the changed row sharpens from a 6-point blur at 60% opacity over 0.55 seconds,
  without changing its size, inside the row's one VoiceOver element. With Reduce Motion on, each
  changed bar and value cross-fades in place over 0.25 seconds instead, with no movement or blur:
  a bar and a percentage keep their old and new drawings in two layers whose opacity swaps, so
  neither shifts and each bar stays one VoiceOver element throughout, and the mark before a
  percentage moves to its new place at once. Refresh now and a timed refresh animate alike, and a
  change that arrives while the menu is closed draws at once and does not move when the menu
  opens. Rows and values that did not change stay still, and the change adds nothing to what
  VoiceOver says.
- **Manage accounts window:** one ordinary window. While it is open the app shows the tool's icon in
  the Dock. Left: the account list with sign-in state and plus and minus buttons. Right: the panel
  for the selected account's kind, one column that scrolls, in titled groups on the window
  background: the system's controls and the window's own background, with no grouped form, box or
  fill of the app's own except the copper selection fill of the list. The account's heading ends
  its name line with an Open usage page button (a tip says whose usage it shows, and VoiceOver
  reads "Open usage page" with the tip as its hint). It opens the one usage address through the SwiftUI
  `openURL` action, the same for every account, so the browser shows the account signed in to it.
  Under the heading the panel shows what the status file and the window's own reads say of the
  account, in five titled groups, each row its name in one column and its value beside it, never
  blank (a value the status lacks reads as "Not known", "Not set", "No reading yet", "Not checked
  yet" or "Not documented"): **Account** (label; kind, as login, token or folder with what that is;
  role, main or pool, a pool account's row ending with Add main role, and a main account's followed
  by "To remove the main role, run this in Terminal." and `agent-balancer config clear-main <label>`
  with its Copy button; under a pool account's row, while its `noLimit` lists `five_hour`, that the
  main role would have no guard for 5-hour use the tool cannot read, and `agent-balancer config set
  <label> no-limit none` with its Copy button; for a main account its reserve: whether
  its weekly use is under the line ("Weekly use under the line" or "Weekly use not under the line by
  the margin, held for you"), the line and margin of weekly use, and the days to the weekly reset; email; plan, the plan tier a check reported, which a
  token never reports); **Usage** (one row per window: 5 hours, Weekly all models and Fable,
  whatever the menu's Fable setting, then every other window the status's `windows` list holds, by
  its own words through the display-safe pass, each with the menu's bar, tone and mark at one width,
  so every bar ends at the same point, its percentage used and its reset, or, for 5 hours with no
  window, "No limit, by your setting" while the account's `noLimit` lists the window, "No limit, detected" while the tool detected it, and otherwise,
  with a weekly reading, the menu's "No 5-hour use reported"; then "Limited", the window whose limit
  holds the
  account and until when, or "No" (a row in error has no `limited` object, so its own weekly or
  5-hour use at the limit with the reset still ahead counts, and a passed reset or an ended account
  does not); "In use", the live sessions, each by its name and the start of
  its id; and "Last checked" with the time of the newest reading); **Sign-in** (the state with its ?
  and Sign in button or Terminal command, the state wrapping whole rather than cut at the window's
  smallest width; "Expires", the earliest end Claude Code documents, from the status's `signIn`, a
  token's marked estimated; "Latest end", the later end when Claude Code documents a range; "Warning
  level", none, notice, warning or error with the row's `login_expiring` words and the menu's mark,
  a row signed out or with no token an error whatever its `signIn` says, and an ended account whose
  sign-in has no level "Account ended" with the error mark, never none, and a row that shows a
  problem while its sign-in has no level the words of its state with the error mark; "Fix", the
  status's command
  with a Copy button while the sign-in has a level and no other line shows it; a folder's shared
  settings; "Shared sessions" on a folder account, by its `sessionsShared` (10.1): Off with a Share
  sessions button, On with Stop sharing, "Broken" with both under the `sessions_link_broken`
  warning, where Share sessions is the repair, and "Not known" with Share sessions while that value
  is null or missing; and the problem the row names); **Warnings** (every warning the row
  carries, such as
  `possible_duplicate`, `stale`, `fable_limited`, `key_in_settings`, `login_expiring` and the two
  launch file warnings, each named by its code and read in its own words, or "None"); and
  **Details** (the end choices and date, which a login account's panel shows in words, since the
  window changes no login account's end; "No 5-hour limit", On, Detected or Off, and under it, while
  the status suggests the setting for a main account, since when no window was seen, with the
  command and a Copy button; and a folder's path with its Copy button). Every word from the status passes the token pass and the display-safe pass. Remove ends
  the panel. VoiceOver reads each group's title as a header and each row as one element, its name
  first, such as "Weekly all models, 42 percent used,
  resets Monday 9 AM"; a row's ?, button and Copy follow it on their own, and the end choices and
  the fix are groups named "Ends" and "Fix". A weekly reset exactly seven days after today reads
  as its date, "Resets Dec 29" or "resets December 29", in the menu, here and in `status`. A
  reset time that has passed with no newer reading reads "Reset at 8:00 AM", with the day when it
  is not today, and the percent stays what the last reading said. A sign-in
  rejected or signed out before its end was read keeps its `signIn`, an error with its command and
  no end, which reads as such, and a signed-out row from a status written before `signIn` reads as
  an error with the command the status gives such a row. When the menu's fix (Open Manage accounts,
  on a token or folder account signed
  out, with no token or not linked) opens the window, the panel scrolls its Sign-in group to the top
  of the column, as far as the column scrolls, and moves VoiceOver to the group's title, once; any
  other way in opens the panel at its heading. The details scroll, and their length never sets the
  window's size. The setup never sits above an account (Setup, above). The
  panel's row and Command-comma open it, or bring it to the
  front, restoring it if it is minimized. It is an AppKit window the app makes the first time it is
  asked for (never at launch) and keeps, with the Manage content in a hosting controller, so SwiftUI
  has no scene that shows a window: the app's one scene is an empty Settings scene with its menu
  item removed. Opening marks the model open (Dock icon), activates the app and makes the window
  key; the window shows help tags even when the system leaves the app inactive; the window's close
  marks it closed, and a close that arrives after a newer open is ignored. A refresh speaks its
  start and end through VoiceOver only while the menu is shown.
  - **App Settings:** a gear at the trailing end of the window's title bar (`gearshape`, named and
    tipped "App settings"), or Command-comma while Manage accounts is key (the window takes that
    key itself, since a shortcut on the gear is not heard in the title bar), opens one small window, "App Settings", over the center of Manage
    accounts, or brings it forward when it is open. It is titled and closable only, neither
    resizable nor minimized, keeps no saved frame, takes its size from its content (320 points
    wide), and closes when Manage accounts closes. It holds two system checkboxes, each applied at
    once: Show Fable meter (`config set menu.showFable`, as the status file holds it) and Open at
    login (`SMAppService`, read again each time the window opens). Under each sits the line that
    says why its last change failed, which VoiceOver reads as the checkbox's hint; under Show
    Fable meter, the out-of-date tool notice or the rejection lines (Checking the CLI, below)
    stand in that place. Show Fable meter is off while management is off, a command runs or the
    tool is too old for it; Open at login does not run the tool, so it stays on when management
    is off. Opening App Settings makes it key, so Manage stops being key and the end date edit it
    was in is saved as for any window taking key status.
  - *Token panel:* sign-in state and "Sign in again" (runs `agent-balancer login <label>`, or
    shows that command on its own line with a Copy button), the estimated token expiry with a tip
    that says the token sits in a file under `~/.agent-balancer` and is used only while no other
    user can read that file, Ends, Remove.
  - *Folder panel:* sign-in state and "Sign in again" (runs `login <label> --browser`, which runs
    the documented `claude auth login --email <expected email>` in that folder and then checks the
    email with `auth status`; a folder `auth status` finds signed in already is refused, and that
    answer is recorded as a sign-in check before the command exits, except in the cases of
    section 12, "One account per folder"), the folder path with Copy,
    shared-settings state, shared-sessions state with Share sessions or Stop sharing, Ends, Remove.
  - The `login` account shows its sign-in state and role and its end in words; while it is a
    pool account its Role row offers Add main role; nothing else changes here.
  - **Consent:** the window runs thirteen command shapes only: `add`, `add --kind folder`, `remove`,
    `config set <label> ends|ending-soon`, `login <label>` (a token account),
    `login <label> --browser` (a folder account), `config set menu.showFable` (App Settings),
    `config set-main <label>` (Add main role), `config set <label> plan <plan>` (Accept new plan, below),
    `share-sessions <label> on|off` (Share sessions and Stop sharing, a folder
    account) and three forms of `link`, described below. Remove asks for the label typed into its sheet. The window may run
    `config set-main`, with no sheet, because it takes protection from no account: it adds the main
    role and its reserve, which also turns off Fable launches on an account with no `fable` key (7.2
    rule 4), and it never moves the role, so a second Add main role on another account leaves two
    main accounts. The button's tip says all of it ("Gives this account the main role and its
    reserve, and turns its Fable launches off unless you allowed them. Other main accounts keep
    theirs."). It reads the status again first and runs nothing for an
    account that is gone or main already. Taking the role off stays in Terminal: a main account's
    Role row shows "To remove the main role, run this in Terminal." and `agent-balancer config
    clear-main <label>` with a Copy button, and the window never runs it. Anything that shares
    hooks or moves protection keeps its typed consent in a terminal (5.1): `config clear-main`,
    `unlink`, a change of email or label, removing a main account and the rest are not in
    the window, which shows the command with a Copy button where it names one, such as
    `clear-main` and `remove` of a main account.
    The window makes the links of a folder account and records changed hooks only after a
    question that lists what the tool will do (5.1). Share settings in the Add sheet and on the
    panel, and Review hooks in the menu, run the tool up to three times. Share settings first runs
    `link --accept-source-change`, which only reads the settings file and saves its check. Both
    then run the `link` form with `--dry-run` (`link <label> --repair` or `link
    --accept-source-change --all`), which changes nothing and prints a list that ends with
    `Plan digest: ` and 64 characters. Review hooks runs the read only when that list holds
    nothing to accept. The window shows every line of that list but the digest, whole, and asks. Only
    its yes runs the form with `--plan-digest` and that digest, which the tool applies only while
    the plan, worked out again under its lock, still has it, and only when the app itself
    started the tool with no chat program above it. A list that comes after the window closed, or
    while Remove or sharing asks, asks nothing. A list with no digest, such as "Nothing to change",
    shows in the bar. A refusal of the list that names `link --accept-source-change` goes on to the
    hook list. Each is under the same two minutes as `share-sessions`. When the yes runs out of
    time, the bar says that some of it may have been done.
    The window accepts a changed plan through `config set <label> plan <plan>`, after one
    question. It reads the plan the account was recorded with from `config.json` and the plan the
    last sign-in check saw from `state/current.json`, and not from the row, which loses the plan
    after a failed probe. Only an account the tool would take that plan for gets the Accept new
    plan button, beside its Plan row, which then reads "max_20x, now max_5x". A click opens a sheet
    that names both plans and runs nothing. Its yes runs the one command with the plan shown, and
    the tool compares that plan with its own check under its lock, so a third plan seen since
    changes nothing. A yes for an account that is not listed with the same kind and email changes
    nothing. The sheet adds a sentence while the no-limit setting is on, and for a main account
    with it off, because the tool leaves that setting as it is. The menu's row for that text
    leads to the window, for an account of any kind.
    The window makes the sessions link by `share-sessions`, after one confirmation. The tool makes
    that link, which shares no hooks, and the window makes none itself. Stop sharing takes the link
    out again, and so does Remove, whose sheet says so while the account shares its sessions. A
    click on Share sessions or Stop sharing opens a sheet and runs nothing. For Share sessions the
    sheet says "Any chat on <label>, on your login account, on a token account and on any other
    account that shares can then send instructions to any of the others. This includes a chat that
    skips permission prompts."; for Stop sharing it says that the account's chats then list and
    message only each other, and, while another account shares, that chats on your login account,
    your token accounts and any other account that shares still reach each other. Both name the
    account's live sessions from the status, each by its name and the start of its id, and ask you
    to close them first. That list can be a minute old, so it never holds your answer back: the tool
    reads the sessions again and decides, and the bar shows its refusal whole. `share-sessions` and
    `remove` get two minutes, because each can wait 30 seconds for each of three locks, the last one
    after the change. When `remove` takes longer, the bar says "The command timed out, so a part of
    the account may be gone already. Wait for the next check. If the account is still there, remove
    it again, or run `agent-balancer link <label>` in Terminal to keep it." The part on `link` is
    for a folder account only, since no other kind has links.
    When `share-sessions` takes longer, the bar says "The command timed out, so
    sharing may have changed. Wait for the next check, then look at the Shared sessions row." The
    tool lets this
    run through because the app itself started it, so the app starts the tool with no shell or
    helper between them. The tool refuses a chat that it can recognize (5.1). An app opened from a
    chat without the chat-shell variable, or a chat that controls the screen, is not detected.
    No button sets no-limit: the tool decides it for a pool account from its readings (7.2 rule 10),
    and the panel's row says Detected while it does. On a main account the setting lifts the guard
    that keeps workers out of a 5-hour limit the tool cannot read, so its panel shows the command
    with a Copy button, only where the status carries the account's `fiveHourSuggestion` (10.1) and
    its week is read, because the history it comes from can be an earlier sign-in's, and the window
    never runs it. `no-limit none` stays in Terminal too. The setting is the user's word on the plan,
    so an account that gets the main role later keeps it, as it keeps one typed in Terminal, and its
    panel shows "No 5-hour limit" On. That account has no 5-hour guard, so while the setting is on,
    a pool account's Role row says under Add main role: "While No 5-hour limit is on, the main role
    has no guard for 5-hour use the tool cannot read. To put the guard back, run this in Terminal.",
    with the `no-limit none` command and its Copy button. For an account the tool detected, the row
    says under Add main role: "The readings show no 5-hour limit. With the main role it gets its
    5-hour guard back and is left out of picks until a reading shows a 5-hour window. To keep it in
    picks without the guard, run this in Terminal.", with the `no-limit five_hour` command and
    its Copy button. The app has no scripting surface, and it
    turns management off, with a one-line reason, when its own environment carries the chat-shell
    variable (5.1).
  - **Checked again when it runs:** the role can change while a sheet is open (`config set-main`
    in Terminal, or a rewritten status file), so Remove reads `status.json` again when it is
    confirmed and runs `remove <label>` only when the account is still listed, its role is
    exactly `pool`, its kind is `token` or `folder`, and its kind and email are the ones the
    sheet was opened for (its consent text names what that kind loses). Otherwise it runs nothing,
    closes the sheet, and shows the Terminal command with a Copy button for a main account, or
    says the account is no longer listed or is another account now. A `remove` that runs and
    fails, such as one another `remove` got to first, also closes the sheet, and the bar shows
    the CLI's text whole. Every other change reads the
    status again before it runs: the
    end choice runs only for an account still listed whose kind is not `login`, Share sessions and Stop
    sharing only while the label still names a folder account with the email the sheet was opened
    for (when it does not, the bar says so), Sign in and the Add sheet's
    step buttons check the kind, the link and the sign-in state, and `add` and `login`
    leave the label and kind checks to the CLI. The CLI is the enforcement point: `remove` of a main
    account refuses with no terminal (5.1), which is how the app runs it.
  - **No file writes:** every change is one CLI command, run with an argument array; a bar at the
    bottom of the window shows the last command and its result or error text: the first line of
    its error output (of its output when it failed with none, or when it worked), with tokens
    scrubbed and through the display-safe pass, cut at 240 characters, except a failed
    `remove`'s, which the bar shows whole and wrapped. It shows a failed `share-sessions`'s the same
    way, since that names each session to end. When one of these two worked, the bar shows every
    line of its answer, because the later lines say what stays, such as the chats that still reach
    each other or a link in the account's folder. After any other command that worked it draws a
    check mark and the command, and the line is in its tip. For `login <label> --browser`, which
    prints its one-account-per-folder advice first, the bar shows the first line that starts with
    "Error " when the command failed, or the "Signed in." line when it worked, and the first line
    when there is no such line. For a token account's `login <label>`, which prints its opening
    line first, the bar shows the line that says the token was saved and the last first-check
    line, or, when it failed before those, the first line of its error output, then of its
    output, that starts with "Error", and the first line when there is no such line.
  - **The same account, never another:** "Sign in again" appears only on a folder that is logged
    out, names the expected email and passes it as the pre-fill; the window has no field that
    changes an account's email.
  - **End date:** no end date (`ends none`); "Ending soon, date unknown" (`ending-soon true`); or
    "Ends on" with a date field whose saved day is today or later (`ends <date>`), with a ? tip to set
    only a date you know, because launches stop after that day. The field has arrows and opens no
    calendar, so no calendar holds key status when Escape is pressed; the old calendar did, and
    the window then stopped answering clicks. The system's date field gives the arrows, in a small
    view of the app's own. The window
    reads the time zone each time it opens, and never while it is open. Each change runs one command from
    any state: the tool keeps one end marker per account, so that one save sets the new marker and
    clears the other (7.1). A failed change leaves the markers as they were; the window reads the
    status again and the bar names the command that failed. The steps the field reports
    while its date is edited run nothing, and the panel shows the date being edited. When the edit
    ends, by any route (the close button, Command-W or any other close, focus leaving the field,
    another account clicked in the list, an end choice clicked, a command that starts and turns the
    field off, or the window no longer key: the ? beside the field, another app, a sheet or the
    menu bar panel taking key status, or the app quitting, which waits for the save for ten seconds
    at most and goes on at once when no edit is open), the field hands on any digits still being
    typed first, so the date reaches the account it was typed for, and one
    `config set <label> ends <date>` saves the date the field shows once the edit ends: a part cut
    short by Delete keeps the digits left, and an edit that ends with a part emptied saves nothing,
    because the field would fill the part back in from its own date: the stored date returns,
    until a digit or an arrow step fills the part again. A step with no focus in the field takes
    the focus first, so it is saved by each of these routes too. The date is written as a Gregorian `YYYY-MM-DD` in the field's time zone,
    whichever calendar the field shows. The field has no earliest day: today, picked or typed,
    saves like any later day, and a whole date typed in field order saves as typed even when a part
    of it lies before today on the way. A date before today, such as a part-typed year, saves
    nothing, the panel says "Pick today or a later day." while it stands in the field, and the
    stored date returns once the edit ends. Only a step to today or later moves the date that
    "On" offers, so a click on On never saves a day that nobody typed. A date equal to the stored
    one runs nothing. An edit that ends while another command runs is saved when that command
    ends, and an end choice clicked during an edit replaces it. The window does not give the field
    the keyboard when it opens.
  - **Sign-in state:** a folder account counts as signed in only with evidence: it is linked, and
    its status row carries the plan tier. The tool records the tier only from a sign-in check
    (`auth status`) that placed the expected account's sign-in in the folder itself, and a check
    counts only for the account and email it was made for: after `config set <label> email`, an
    edit of `config.json`, or `remove` and `add` of the same label, the row has no tier and no
    `signed_in` until a check of the new email (10.1), so the window shows no "Signed in" and no
    finished Add step 3 for such a folder, which `run <label>` refuses until a check of the new
    email places it. These commands record a check: `status` (not `--cached`), `pick`, `run`
    (once it has written its launch file), `verify`, `refresh` (for each `login` and `folder`
    account whose reading did not fail, every time it runs), `init`, `login <label>` and
    `login <label> --browser` for a folder (after the sign-in, or when they find the folder
    already signed in), `link <label>` (once its links are made, so
    the window reads what the folder holds before it offers Sign in) and
    `config set <label> email`. Any other result of a check (another account, logged out, signed
    in from another folder, no folder reported, or no answer) clears the tier, so another
    account's plan tier never shows on this account's line. The row leaves the tier out while the
    account's last check or probe says `login_rejected`, `check_failed` or `wrong_account`, so a
    doubt that the row's own code hides (under `account_ended`, or under a code ranked above it)
    still counts. A probe's `login_rejected` stays until the status sees a stored reading newer
    than the time the rejection is dated to (section 4) or, with no stored reading it can read,
    records a probe that works with a newer reading, which `refresh` keeps trying even while the
    reading is fresh (6.2), or, for a token account, until `login` saves a new token whose first
    check works and a rebuild then saves `state/current.json` (4A.5), or until `login`
    completes a new sign-in (the folder was signed out before the run, `claude auth login`
    exited 0, or the sign-in's end moved more than a day later); a check that sees only the old sign-in, such as the one a refused
    `login <label> --browser` records, leaves it, so the folder does not read "Signed in" in
    between, and while it stands `login <label>` and `login <label> --browser` sign the folder in
    again instead of refusing it as signed in already. The row's one code can also hide what the
    last check saw, so the window reads a folder row's `signInCheck` (10.1) first:
    `other_account` shows "Signed in as another account" with a red dot in the list and the panel
    alike, whatever code the row shows, with the `wrong_account` problem and its step ("Sign the
    expected account back in to this folder. Do not relabel the folder.", with `agent-balancer login
    <label> --browser` to copy, here and in the menu row) instead of Sign in;
    `not_confirmed`, or a value the window does not know, shows "Sign-in not confirmed" with no
    Sign in, since `auth status` lists a sign-in there and `login --browser` would refuse it
    unless a probe's `login_rejected` stands.
    Otherwise the window counts the tier only on a row that is `ok`, `limited` or `ended`, or an
    error that says nothing against the sign-in (`settings_changed`, `duplicate_login`,
    `plan_changed`), and never when `signInCheck` is `signed_out`. A linked folder with no tier
    counts too when its `signInCheck` is `signed_in`, because a check that placed the sign-in
    proves it whatever plan Claude Code reports. A linked folder the last check
    placed whose tier a probe or check has doubted since (a visible `login_rejected` aside) shows
    "Sign-in not confirmed" with no Sign in, for the same reason, except an ended folder, whose
    hidden doubt may be a probe's rejection (below). A folder with no evidence (a new
    folder after `add --kind folder` or `link`, one the last check saw logged out, or one whose
    checks could not run) shows "Not signed in", or "Signed out" while its row shows
    `login_rejected`, with a red dot, and offers Sign in once it is linked, unless it has no
    expected email, which no check can confirm, or its expected email fails the plain-email rule
    `login --browser` applies (one rule, in `ConfigValidator.isPlainEmail`): then the panel shows
    the reason in the button's place, with the command that changes the email,
    `agent-balancer config set <label> email <address>`, and a Copy button. A row whose
    `signInCheck` is null (a folder no check has read yet) reads by the tier rule alone. A linked
    row with no `signInCheck` key (the window reads a value that is not a string the same way)
    comes from a writer that kept the tier through a doubt, so it reads by the tier rule only
    while it shows no code that can hide one: with `check_failed`, or with `account_ended`,
    `settings_changed`, `not_linked`, `duplicate_login` or `plan_changed` (each can stand over
    `check_failed`), it reads "Sign-in not confirmed" with no Sign in. Such a row that is not
    linked reads "Not signed in" with its link step and Sign in off. A plan tier that is not the
    plain shape counts as none. An ended folder keeps its sign-in line, and its list row says it
    has ended ("Signed in · ended Nov 1" once its end date has passed, "ended" with no date
    before then, as for a plan that dropped, and ", ended" for VoiceOver). A token account has no
    such evidence (its row carries no tier), and any code on its row could hide one that says it
    is signed out or unconfirmed: `account_ended` hides every other code, and every other code
    the tool writes ranks above `check_failed`. A token account therefore counts as signed in
    only while its row is `ok` or `limited` with no code. A login account counts only by its
    plan tier, as a folder row does, while its row is `ok` or `limited` with no code or shows
    `plan_changed` or `duplicate_login`, which say nothing against the sign-in; that tier follows
    the email rule above, so after its email changes, by `config set` or by a hand edit of
    `config.json`, a login row never reads as signed in until a check places the new email's
    sign-in. Such a login row with no tier reads "Sign-in not confirmed" in the list and the
    panel, and its panel shows no problem when the row has no code. A row that reads as signed in
    and is in error shows that error as its problem, with no steps: `plan_changed`,
    `duplicate_login` and `settings_changed` are the ones a signed-in row can show. Otherwise the panel reads
    "Account ended" for an ended row, whose list row reads
    "Ended Nov 1" once its end date has passed and "Ended" before then, and the list and the
    panel read "Signed out" for `login_rejected` or `token_missing`, "Signed in as another
    account" for `wrong_account`, and "Sign-in not confirmed" for any other code, `check_failed`
    and any code the window does not know included, each with a red dot. A signed-in token with
    no end set reads "N days left", "1 day left" or "Less than a day left" in the list until its
    estimated end, and "Signed in" after it, never "Expired": a token whose probe still works is
    signed in whatever the estimate says. On every "Sign-in not confirmed" and "Account ended"
    panel, the row's own error, through the display-safe pass, is the problem that says why,
    with no steps, except an ended folder its last check placed (below) and a folder whose
    `signInCheck` is `not_confirmed`: the latter's problem is "Check failed" with "The last
    sign-in check could not confirm the sign-in in this folder.", whatever
    code the row shows, or the row's own error when that is the one for a sign-in that reported
    no email. An ended folder that reads as signed in or not signed in shows its own
    `account_ended` error as the problem; one that reads as another account's, or as not
    confirmed because its last check could not place the sign-in, shows that problem followed by
    its own `account_ended` text, and its list row still says it has ended. An ended folder its
    last check placed, with a doubt since that the end hides, gives its own `account_ended` text
    followed by "Its sign-in has not been confirmed since the last check and may have been
    rejected. If so, sign in again.", with the steps "Open Terminal." and "Run the command below
    and sign in." and `agent-balancer login <label> --browser`. The `wrong_account` problem lists
    the menu's steps for that code less "Choose Refresh now.", which only the menu has. A login
    account signs in in the default folder, and `agent-balancer login` refuses it, and a bare
    `claude` goes through the launcher, which picks an account, so the steps of its `wrong_account`
    row in the menu and the window are "Open Terminal." and "Run the command below and sign the
    expected account back in.", those of its `login_rejected` row in the menu are "Open Terminal.",
    "Run the command below and sign in." and "Choose Refresh now.", each with the command
    `claude auth login`, and its menu row has no Open Manage accounts action. The token panel offers Sign in again in
    every state, and the Add sheet's token sign-in step reads done only while the account counts
    as signed in.
  - **Add sheet:** a folder account needs its email before Add turns on, since a folder with
    none is never confirmed. The folder steps follow the status: Share settings reads done once the folder
    is linked, and Sign in stays off until then, while the folder reads as another account's or
    as not confirmed, and while its expected email is missing or fails the plain-email rule, when
    the step gives the panel's reason, and reads done only while the window counts the folder as signed in. Sign
    in is the last step: once the folder is linked and counts as signed in, every step reads done,
    so the sheet shows the setup as complete. It shows why Add is off once management is off, in
    place of an earlier run's error, as when the CLI goes missing while the sheet is open.
    Cancel and Esc are off on both sheets while their command runs, and the view model refuses to
    close a sheet then; a sheet replaced while a command runs keeps the new form and starts no
    sign-in. The third sheet, which asks about sharing sessions, follows the same rule: its Cancel
    and Esc are off while `share-sessions` runs. While its command runs, this sheet and the Remove
    sheet say "Working. This can take up to two minutes." above the buttons, in room kept for that
    line. The sheet then closes, and VoiceOver is told what the bar says.
  - **Renders and the design frame:** the render scenes draw the system's menu material,
    window background, bordered buttons and text fields as flat stand-ins, since
    the render tool cannot draw them, and otherwise draw the window as design/render.html does,
    with these forms kept. The login account's list row reads "Your login" in every frame,
    as the token frame has it, where the folder frame reads "Signed in". Once an account is
    added, the Add sheet dims its Kind and Ends choices and draws its Label and Email fields off,
    as the live sheet disables all four, where the frame draws them on. Every scene row is one
    the status writer can produce, so the folder frame's signed-out folder reads "Not known" in
    its Plan row, where the frame shows "Ultra" beside its email: the writer keeps no tier while a
    check or probe says the sign-in is gone. Only the email-note frame's folder row
    carries `sessionsShared`, as true, so its Shared sessions row reads "On"; the other folder
    rows leave it out, as one written before that field does, so theirs read "Not known". The
    shared-settings tip reads as the frame's.
  - **Display-safe text:** every string from `status.json` that the menu or the window shows
    (labels, emails, end dates, error and warning codes and texts, the banner, the next-launch
    labels) passes the display-safe pass, so a control or bidi character shows as an
    escape and an over-long value is cut, and so does the tool's output in the bar, cut at 240
    characters except a failed `remove`'s, which the bar shows whole and wrapped. A failed
    `share-sessions`'s shows whole too, and so does the answer of either one that worked. The window
    lists only accounts whose label is a plain label, shows a plan tier only in the plain tier
    shape, and shows and copies a folder path it makes from the label and the data folder, never
    the status file's `configDir`. A signed-out account shows when the tool first saw it signed
    out (`stateSince`), as "Signed out at 12:40 PM" or "Signed out since today, 12:40 PM".
- **Look:** system font, the spacing of macOS menus, light and dark from the system, full keyboard
  navigation, VoiceOver labels on meters. The menu panel is clear and borderless, and its one
  surface is the system's Liquid Glass on macOS 26 and later and the system's menu material on macOS
  14 and 15, clipped to one rounded shape whose corner is 15 points on macOS 26 and later, as
  measured on the system's Battery and Wi-Fi menus, and the system's own menu corner on macOS 14 and
  15. The window server draws the panel's shadow from that shape. The Manage accounts window draws
  on the standard window background. Both use the system's label colors for text and its separator
  color for the thin lines between sections, so the app draws no background, border, shadow or
  gradient of its own. A menu section is set off by a separator, with its header in the primary
  label color, bold; the rows are 22 points tall and the text and separators sit 14 points from each
  side, as in the system's Battery and Wi-Fi menus. The spacing has names in `MenuMetrics`: a
  section of rows has 6 points of room above and below, so a row's text sits about 17 points from
  a separator, and a section of free text (the accounts, a notice, a banner, a card, the end of
  the setup) has 9, so its first and last lines of text sit 16 to 18 points from one,
  as the system menus' text does, and a last line that holds a Copy button about 19.5, within
  the 21.5 of the system's rows that hold a control; within the accounts, 6 points part an
  account's name line from its first meter and each meter from the next, 5 points the last meter
  from the reset line, and 14 points one account from the next. The account settings in the
  window sit in titled groups on the window background, and its checkboxes and fields are the
  system's own, as are its buttons, apart from the outlined Remove, Copy, Open usage page, Add main
  role, Share sessions and Stop sharing buttons, the copper primary buttons and
  the radio choices. The accent is the
  icon's copper, flat: the usage bars, the main mark, the radio controls and the pointer's row take
  it, and the copper under white text (the selected row and the primary button) keeps that text at
  4.5:1; the bars and marks are a lighter copper in dark mode and a darker one in light mode. A bar
  and a mark keep 3:1, with 3 percent to spare, against the menu panel measured over a real backdrop
  (a macOS 14 VM, light and dark) and the window; over a see-through material a floor holds only on
  the backdrops it was measured on, so the contrast tests name the source of each reference. The
  normal, warning and critical bars stay apart by color, and a warning or critical bar shows its
  mark beside its percentage, so the three never differ by hue alone. A usage bar turns critical
  at the lower of 95 percent and `picker.limitedAtPercent`, which the app reads from the status's
  `settings.limitedAtPercent` (95 when the field is missing or outside 1 to 100), so a bar is
  critical wherever `status` counts its window as limited, and warning from 80 percent below that;
  with the setting at 80 or less no bar shows a warning. This holds for the 5-hour, weekly and
  other engines' bars in the menu and the bars in Manage accounts; the Fable bar stays normal.
  MAIN, POOL and the end date
  are text alone (`BadgeStyle` switches them to a fill). The end date shows its year once it is a
  year or more from today, before or after. The badge warns from 3 days before its end date
  (calendar days before the date it shows, from local midnight) and once the end has passed; ending
  soon has no date, so its badge warns only once the account has ended. Unlike sign-in warnings,
  which count time to their end instant, the badge counts calendar days, because a person who reads
  "ENDS DEC 12" expects the warning 3 days before Dec 12. A status shows as a mark in the system's
  convention (an amber filled triangle for a warning, a red filled octagon for a limit near or
  reached or an error, a green or red dot) beside words in the system's label colors, so it never
  rests on color alone; the dark green dot is the system's green. VoiceOver reads a mark as
  "warning", "near limit" (a critical bar below 100 percent), "limit reached" or "error", and skips
  it where the words beside it already say so. A stale row dims its text only; its bars, dots and
  marks keep full strength.
- **Data:** reads `~/.agent-balancer/state/status.json`, and takes from `config.json` only what
  section 4 names. A percent in `status.json` that is not a finite number from 0 to 100 reads as
  missing: a missing weekly share draws no meter, a missing Fable share no solid Fable meter, and an
  estimate whose guaranteed share is missing shows its worst case, "up to 100% used (est.)".
  The menu reads `status.json` every 5 seconds. While the Manage accounts window is open it reads
  the file on the same beat, when the window or one of its sheets becomes key, and after every
  command it runs, so a sheet follows a `link` run in Terminal. The timed reads stand in for a file
  watcher because the safety scan lets no source outside `Paths/` open a file. It writes
  no file and never runs `claude` itself. Open usage page goes through the SwiftUI `openURL`
  action, and Open at login, in App Settings, through `SMAppService`; the app keeps no preference
  store. The panel
  reads what it shows in its own view body: on macOS 14 the panel stayed stale while the app's
  scene body read that state, and it redraws with the read in a view body. A refresh that failed
  because setup had not run, where the tool exited with its "Setup has not run" error and
  `config.json` was missing when the refresh began, shows nothing while the setup shows
  (Setup, above), and that failure ends at the first read that finds a
  valid `config.json`, with or without a status file, with no refresh or probe run for it. Any
  other failed refresh, such as one whose tool is not found or is refused, one that
  timed out or one with another error, shows its error until the next refresh, and the title says
  `Refresh failed <time> ago` in place of `Updated <time> ago` until then.
  With no failed refresh and no engine but Claude, the title reads `Read <time> ago` of the oldest
  reading behind a row with meters once that reading is 15 minutes old, since the status poll
  rewrites the file every minute and reads no account.

## 12. Install, update, uninstall

- **Install:** the CLI with Homebrew from the project's tap. The formula installs the prebuilt CLI
  from the release (`agent-balancer-<version>-arm64.tar.gz`) and never builds from source, because
  building needs Swift tools 6.2 and the Command Line Tools of macOS 14 lack it. Its only
  `depends_on` lines are `arch: :arm64` and `macos: :sonoma`, and the binary links only system
  libraries, so a Mac with no developer tools installs it; `scripts/package-release.sh` fails on
  any other linked library. The app ships as a zip attached to the GitHub release; the README
  gives the download, check, unzip and drag to Applications steps, and `docs/GUIDE.md` the Open
  Anyway steps. `docs/RELEASING.md` holds the release and install smoke steps.
- **Skill file:** the formula installs the skill folder, `skill/agent-balancer/` with its
  `SKILL.md`, at `$(brew --prefix)/share/agent-balancer/skill/agent-balancer`. The README gives
  the one line the user runs to link that folder into `~/.claude/skills/`; the tool never writes
  inside `~/.claude`.
- **First run, in this order:**
  1. `agent-balancer init [--label <label>]` creates `~/.agent-balancer/` (0700), reads the
     default folder with `auth status`, asks for that account's label (`--label` is required when
     not interactive), records the email `auth status` shows as its expected email, and writes
     `config.json` with that account as a `login` account with role `pool`, deleting a reading
     another account left under that label (6.3). It also always writes the hook record (5.7).
  2. `agent-balancer refresh`, then open the app: the first account shows at once, and no setup
     shows. Opened before step 1, the app shows the setup alone (section 11).
  3. `agent-balancer add <label> [--email <address>] [--ends <date> | --ending-soon]` writes the
     registry entry of a `token` account, deletes a reading another account left under the
     label and creates no folder (4A.4).
  4. `agent-balancer login <label>`, in Terminal: it runs `claude setup-token`, the browser opens,
     the person approves once, and the tool keeps the token and runs one probe under it.
     `login <label> --paste` is the fallback form.
  5. `agent-balancer status` shows the new account with its first reading.

  A token account shares the default folder, so its hooks, skills and trust are the ones the user
  already has. No account is protected until the user names one (`config set-main <label>`, or
  Add main role in Manage accounts).

  A `folder` account is the later, optional path, for sessions that need the full login:
  `agent-balancer add <label> --kind folder --email <address>` creates an account folder and
  records the email that folder must log in as (`add` without it still adds the account, and
  prints `agent-balancer config set <label> email <address>` as the first next step); `agent-balancer link <label>` (dry run, then
  apply) shares the config; `agent-balancer login <label>` starts `claude` in the new folder so
  the first `/login` and that project's trust prompt happen together. It runs while the
  folder is logged out and in the cases below ("One account per folder"), refuses when the folder is not linked, checks before it starts `claude`
  the registry save that records the plan after the sign-in (its pick lock, `config.json` and
  every folder account's folders among its checks, through the plan that save runs under) and
  the status rebuild that records the sign-in (`StatusBuilder.rebuildPlan`), and
  afterwards runs `auth status` and says whether the folder holds the
  expected email. A plan save that still fails after the sign-in says the sign-in is kept and
  that `refresh --label <label>` records the plan.
  `config set <label> email|ends|ending-soon|label|no-limit <value>` changes one field with a
  dated backup. On a `login` or `folder` account, an email that differs from the stored one,
  compared without letter case as the sign-in check compares them, also forgets the recorded plan
  (`expectedPlanTier`, 7.1) and clears `noLimit` (7.1) in the same write that saves the new email,
  printing `Also cleared no-limit: it was set for the old sign-in.` when it was set, followed by
  `The tool decides it again from the readings of the new one.` for a pool account or `The main
  account keeps its 5-hour guard.` for a main one, and deletes
  the label's stored reading just before that write (6.3), under the pick lock and the label's
  probe lock. A change refused before that delete, such as one whose value is not an email address
  or one that cannot have the probe lock, and the same email again keep the plan, `noLimit` and
  the reading. A delete that leaves the reading there, such as in a `state/readings` folder at
  0500, saves nothing: the change exits 1 with a text that names `~/.agent-balancer/state/readings`
  and its fix, and says `Nothing was changed.` (6.3). A change that the registry save refuses,
  such as while another folder account's folder is wider than 0700, keeps the email, the plan and
  `noLimit` but has deleted the reading, so it runs its status rebuild with that reading marked as
  dropped before it exits 1: the next probe reads the account anew, and no later rebuild records
  `limit_cleared` for it (6.3).
  Once the new email is saved, the
  old reading and plan are gone whatever the sign-in check that follows reports, and when that
  check places the new sign-in it records the new plan. An error the check finds is printed after
  the `Updated` line, with the exit status still 0, and for `wrong_account` the command that sets
  the email again follows, with no address in either. A rename of a `login` account moves its
  reading and its open leases to the new label before the registry save and drops the old label's
  lease entries after it, so a rename that the save refuses saves no new label and keeps the
  account's open leases counted for it, and one whose drop fails after the save says that the
  label changed (4A.4). The tool never logs in for the user.
  `config set <label> plan <plan>` accepts a plan that changed in place and deletes the label's
  stored reading under the same two locks (6.3, 7.1).
- **One account per folder, for good.** A folder is signed into one account and stays on it,
  because saved thinking from a model works only in the account that produced it, and a chat that
  meets a second sign-in loses it. `login <label>` checks the email afterwards, and runs only in
  these cases:
  - The folder is logged out, or a probe's `login_rejected` stands.
  - The expected account is signed in in this folder and its `signIn.level` is not `ok` (10.1).
    Using Claude Code never moves the end of a sign-in, so this is how to renew one before it ends.
  - With `--browser`, another account is signed in in this folder, and no chat is there yet: the
    folder's `projects/` is missing, or is a real folder with no name in it. The tool lists the
    names, opens nothing in it and prints none. A link, a file or a folder it cannot list counts as
    holding chats. Claude Code's page https://code.claude.com/docs/en/sessions ("Where transcripts
    are stored") says that it keeps the transcripts in this folder, by project, and that
    `CLAUDE_CONFIG_DIR` moves it. The page does not promise that this stays so. An unknown layout in
    `projects/` is refused, because every name there counts as a chat. The tool cannot see chats
    that a later version keeps outside `projects/`. A recorded `expectedPlanTier` is no proof of whose the chats are, because an
    email edited by hand in `config.json` leaves it. A plain `login <label>` is refused with the
    `--browser` command, since `claude` would open on the other account.

  Any other signed-in folder is refused. When another account is signed in and the folder may hold
  chats, only a person can tell whose they are, so the refusal, and a run that ended on another
  account, name the documented `claude auth logout` for that folder, to run when the chats are the
  expected account's; the tool never runs it. Both also name the command that corrects a wrong
  expected email, but not once a plan is recorded or the run began on the expected account, since a
  check has confirmed the email then. A check that places the expected account, for the email it has now, also ends a
  `wrong_account` that a probe recorded, so the row does not wait for the next probe. `login` exits 1,
  and says so, when `auth status` cannot be read after the sign-in (it records that check, so the
  row shows `check_failed` and no plan), when the folder is not signed in (after a `--browser`
  run whose `claude auth login` ended with an error, over a folder that was signed out before,
  it says that the sign-in did not finish as `check_failed`, and names no command, while the
  row goes on recording the signed-out check), when the
  check fails at error level (`check_failed`, such as when the folder cannot be confirmed as its
  own or the sign-in reports no email for an account with an expected one), when the folder
  holds a different account (`wrong_account`, a wrong email), or, over a sign-in that the probe
  found rejected or that nears its end, when the run cannot show a new sign-in: the end did not
  move more than a day later, and the run had no `--browser` or its `claude auth login` did not
  exit 0. The probe's `login_rejected`, or the old end, then stands. A plan
  other than the expected one is reported as `plan_changed` and leaves the exit status at 0.
  `add` and `login` print, and `docs/GUIDE.md` says, "Never sign a different account
  into a folder that already has chats. Add a new folder for the new account instead." A folder
  found on another account shows `wrong_account`, drops out of `pick`, and its fix text says to
  sign the expected account back in, not to relabel the folder.
- **Ad hoc signed app:** the app carries an ad hoc signature and is not notarized. The README
  shows the unzip and drag steps, and `docs/GUIDE.md` the System Settings, Privacy & Security,
  Open Anyway steps. The app needs
  Open Anyway after the first install and again after each upgrade until it is notarized.
- **Update:** `brew upgrade` for the CLI; the app is replaced from the new zip. Config carries
  `schemaVersion`; the CLI migrates forward and keeps a dated backup.
- **Run:** `agent-balancer run <label> [--print-command] [-- <claude arguments>]` starts Claude Code
  on the named account, for a person. It runs the kind's checks of 4A.5 without the reading check (a
  new account starts before its first reading), refuses when they fail even for an explicit label
  (`token_missing` for a missing or widened token file, one whose access list may let others in, or
  a refused token folder, `login_rejected` for a logged-out login or a token whose probe's
  `login_rejected` stands), copies the folder's trust to the account (5.8), takes a lease and writes
  one launch file under the pick lock as `pick` does, and starts `claude` with the terminal attached
  and the environment of 6.2 for a person: the user's own minus the protected group. The settings
  checks come from the verdict a reader saved, and `run` refuses when it is missing or older than
  the file (4A.5); it opens no settings file. The argument array is `--settings <launch file>`, then
  the person's arguments (4A.2), which refuses a `--settings` of their own and a first argument that
  is a `claude` command name. It writes one `state/picks.log` line, and drops the launch file and
  lease when `claude` cannot be started. When that launch file, or the one of a lease save that
  failed, is still there after its delete or `lstat` cannot check it, the start or lease error comes
  first, and then the text of 4A.2 names the file and the commands that let the tool check or delete
  it, then the person's own `agent-balancer run` command to run again, `--print-command` included
  when it was given; `run` exits 1. Once `claude` has started, `run` deletes nothing, and the exit
  status of `claude` is the exit status of `run`, except with `--report-limit`: when `claude` has
  ended, `run` reads the account once (the forced plain probe without the Fable probe, or the Codex
  read), keeps the reading, event and status as any read does, judges a limit by the status's own
  rule (`CodexLimit.judge`, which the Codex read uses too), prints one `limit:` line on standard
  error and exits 75 on a hit, else with the status of `claude`. The read has a deadline of the
  probe timeout plus 5 seconds, Ctrl-C ends it, and with `--report-limit`, a terminate or hangup
  signal ends `claude` and what it started before it ends the tool (`LimitReport.swift`); plain
  `run` leaves `claude` to the terminal's own hangup. `--print-command` is a typing caller (4A.2):
  it applies the ambient rule, the inherited credential rule and the two typed refusals (4A.3 rules
  5 and 6), refuses a `claude` binary the runner refuses (6.2) before it writes the launch file, as
  `pick` does, refuses an argument that holds a control or other non-display character (4A.2),
  prints the literal line (`claude`, `launchArgs`, then the person's arguments, plain or
  single-quoted) and starts nothing; the line names the launch file and never holds a token. In a
  chat shell `run`, with or without `--print-command`, prints the line to type in your own terminal,
  `agent-balancer run <label> -- <arguments>` (arguments display-safe and shell quoted), on standard
  output and the refusal on standard error, writes nothing (no launch file, no lease, no token
  read), never starts `claude` and exits 1 (5.1). `run` never picks an account, and an orchestrator
  uses it only with `--report-limit`, from its own terminal.
- **Uninstall, in this order:** quit the menu bar app, then run `agent-balancer uninstall`, then
  delete the app from Applications, then `brew uninstall agent-balancer`. When the run keeps launch
  files, its last line puts a wait and a rerun of `uninstall` before those two steps. The app runs
  `refresh` and `status` on timers, and one that saves in the instant `uninstall` ends can still
  make the data folder again. `agent-balancer uninstall` lists what the tool created as counts, never
  names or paths: the launch files and how many of them a session record still names ("N or more"
  when the session records cannot all be read), the token files, the writer's temporary
  files that may hold a token, state (`state/events.jsonl` and `state/history/` included), logs,
  backups, probe files, the links and `links.json`, the config, the writer's temporary files of the
  config and `links.json`, and the lock files (and the LaunchAgent with its `launchctl bootout` line
  once one exists). The state, log, backup, probe and lock counts are of the files the removal
  deletes, by the name rules of step 4; the removal also deletes the pick lock it takes and the
  links lock that clearing `links.json` or deleting a temporary file of it takes, each of which it
  makes when it is missing, so it can delete one or two more files than it listed, and a temporary
  file in `state/` that turned a minute old while the list was on screen (step 4). It says so when
  the session records or the lease file cannot be read, since every launch file is then kept. It
  says how many accounts get their own `sessions/` folder back, also where the link is gone already
  (step 5), and says when `links.json`
  cannot be read in full, since a link it lists may then stay in an account folder. It
  says how many temporary files in `state/` a save may still be using (step 4), so a data folder
  that holds only such a file is not reported as having nothing to remove. It also says how many
  entries in `tokens/` or `launch/` have the name of a token file or of a label's folder only in
  other letter case, such as `Pool-a.json`: on a volume that ignores case a save writes into such
  an entry and keeps its spelling, so each may hold a token. A name that differs only by
  characters Unicode marks as default ignorable, such as a zero-width joiner, counts too, since a
  Mac OS Extended volume ignores some of them in a name. `uninstall` never opens or deletes one;
  the closing text gives the count again and says to rename each to the tool's spelling or move it
  out of the data folder, then run `agent-balancer uninstall` again.
  It also says how many entries in `launch/` sit where a label's folder belongs but are a link, a
  file or another user's folder: a launch file with a token may be behind one, such as a label's
  folder moved elsewhere and linked back. `uninstall` skips and counts each and never follows it;
  the closing text gives the count again and says to move the folder each link points to back in
  place of the link, delete a link that points nowhere and move any other entry out of the data
  folder, then run `agent-balancer uninstall` again.
  On a line of its own it says how many entries in `launch/` where a label's folder belongs `lstat`
  cannot check, such as a label's folder whose access list denies its owner `readattr`: the run
  cannot tell what such an entry is, so it does not refuse it, and a launch file with a token may
  be in it. `uninstall` counts each with the entries it does not follow and never opens it; the
  closing text gives that count on its own and says to run `chmod -h -N` on each entry there,
  then run `agent-balancer uninstall` again. Such an entry may be a link with an access list of
  its own, and `-h` makes `chmod` act on the link itself, not on the folder it points to.
  `chmod -h -N` opens the entry, so it says Permission denied where the access list also denies
  its owner `read` (`list` on a folder), or its mode denies its owner `read`; the text then names
  `chmod -h 600` or `chmod -h 700` for the mode, and plain `chmod -N` for a list only where
  `readlink` shows the entry is no link, since plain `chmod -N` would act on what a link points to.
  Before it lists anything, and again before the removal starts, it refuses, removes nothing,
  follows nothing and exits 1 when the data folder, `tokens/` or `launch/` is there but is not a
  real folder of the user's that passes the folder checks (a link, a file, another user's folder,
  an entry `lstat` cannot check, or a folder wider than 0700 or one the user cannot open or search,
  such as one at 0600 or one whose access list denies its owner `list` or `search`), or when a
  label's folder in `launch/` is a folder of the user's that is wider than 0700 or cannot be
  opened or searched, since a token file in it could be neither counted nor deleted. A folder of
  the user's among those whose access list lets another user or group in is refused the same way
  (section 13), and its message says to run `chmod -N` on it, a real folder `lstat` showed, which
  removes the list; one whose list keeps `lstat` out gets the cannot-check text below. It refuses
  the same way, with the same texts and the subject "The folder", when another folder of the
  tool's that the run empties or enters is a real folder of the user's that fails the folder
  checks: `state/`, `state/readings/`,
  `state/history/`, `logs/`, `locks/`, `probe/` and each probe's folder, `backups/`, and, where a
  listed link sits, `accounts/` and that folder account's two folders. Without that, the run would
  leave the tool's files in such a folder, those with an email included, and report success. The
  message
  names the folder, the problem and what to do, such as moving the folder a link points to back in
  place of the link, `chmod 700` on a folder wider than 0700, `chmod -N` and then `chmod 700` on
  one that cannot be opened or searched, each after `chflags nouchg,nouappnd` on the folder if it
  is locked, since a lock or an append-only flag keeps `chmod` from changing it, or, on an entry
  `lstat` cannot check, such as one whose access list denies its owner `readattr`, `chmod -h -N`
  and then `chmod -h 700`. `chmod -N` removes an access list, which `chmod 700` leaves in place.
  `doctor` names the `chflags` first for a wide or shared folder only when a flag is set on it, so a
  folder that is only wide keeps the short text. For a folder it cannot open or check, whose flags
  it cannot read, it always names `chflags nouchg,nouappnd` first, with `-h` for the one it cannot
  check, if it is locked. A folder wider than 0700 or one that cannot be opened or searched is one
  `lstat` showed as a real folder, never a link, so its commands need no `-h`, and plain `chmod -N`
  clears its list without opening it. An entry `lstat` cannot check may be a link, so `-h` makes
  each command act on the link itself; `-N` comes first because `chmod -h 700` fails as long as
  `lstat` cannot check the entry. `chmod -h -N` opens the entry, so where the entry's own access
  list also
  denies its owner `read`, or its mode does, it says Permission denied. The text names
  `chmod -h 600` or `chmod -h 700` for the mode, and the only `chmod` that clears such a list
  without opening the entry is plain `chmod -N`, which acts on what a link points to, so the
  text names it only where `readlink` shows the entry is no link. A link whose own list denies
  its owner `read` stays refused until whoever set that list clears it, or it is moved aside;
  each rerun stops with the same text. Only a
  `chmod -h +a` on the link
  itself makes such a link, since a new link takes no entry from its folder. Two more cases stay
  refused after the named commands run, and each rerun stops with the same text. An append-only
  flag (`chflags uappnd`) on a token, temporary or launch file, or on `tokens/` or a label's
  folder that holds one, keeps the file from being deleted, and the `chflags -h nouchg` that the
  closing texts of steps 1 to 3 name does not clear it: run `chflags -h nouappnd` on that file or
  folder, then run `agent-balancer uninstall` again. An entry of another user's that `lstat`
  cannot check gets the same commands, which only that user or an administrator can run on it:
  have that user or an administrator run them, or move the entry out of `~/.agent-balancer`, then
  run `agent-balancer uninstall` again.
  It refuses in the same two places while a session runs on an account whose sessions link is in
  place, or may run on it (section 8), because step 5 changes the folder that holds that session's
  record. The text names each such session by its kind and the first 8 characters of its id. A
  session record that it cannot read does not stop it.
  When it cannot take the pick lock after the typed word, it removes nothing and exits 1. When
  another command holds the lock for more than 30 seconds, it says "pick busy: another command
  is picking or changing accounts. Try again in a moment." When `locks/` fails the folder checks,
  the run is refused before the typed word with that folder's text above. When the lock file is missing and cannot be made in
  `locks/`, as a lock, an access list or a mode on `locks/` makes it, the text names the lock file
  and `locks/` and says to run `chflags nouchg,nouappnd`, then `chmod -N`, then `chmod 700` on
  `locks/`. When a flag locks the lock file, the text names it and the `chflags` that clears the
  flag; when it does not open for another reason, `chmod -N` and then `chmod 600` on it, a regular
  file of the user's that `lstat` showed; and when `lstat` cannot check it, `chmod -h -N` on it,
  with the sentence above for where that says Permission denied. A data folder in a
  home the user cannot search cannot be checked either, and no command on the data folder reaches
  it until the home can be searched again. A missing data folder has nothing to remove. It then
  removes its own files only after the typed word
  `uninstall` in the user's own terminal (refused in a chat shell, 5.1). Once it holds the pick
  lock, the removal reads the session records and the config's `picker.leaseMinutes` again, so a
  session that started while the list was on screen keeps its launch file; the list may still show
  the earlier count, and the lease window is never shorter than the one the list named. Account
  folders, with their chats, and their logins belong to the user and are never deleted. `uninstall` says the tokens
  themselves may keep working until their year ends, because no way to cancel one is documented, and
  that kept launch files hold no token and go on a rerun once nothing names them and the lease
  window a rerun starts from has passed since that run. A rerun reads `picker.leaseMinutes` from the
  config as the first run does; a run that finishes has deleted the config, so a rerun starts from
  the default of 10 minutes, and the closing text names the minutes a rerun will use (each run
  overwrites a kept file again, so a rerun inside the window keeps it). `uninstall` exits 0 once the
  removal is done or when there is nothing to remove, and 1 when it refuses (in a chat shell, on a
  folder it cannot check, or while a session runs on an account that shares its sessions), when the
  typed word is not `uninstall`, when it stops before the token
  files (such as at the read-back of step 1, or on a pick lock it cannot take), or when a token file
  or a temporary file that may hold a token could not be checked or deleted, or it left an entry
  that may hold one unopened (one named like a token file or a label's folder in other letter case,
  or a link, a file, another user's folder or an entry `lstat` cannot check where a label's folder
  belongs in `launch/`), after the closing text says so. Entries it did not make, kept
  tombstones, temporary files in `state/` it keeps (step 4) and other files it could not delete
  do not change the exit status; a `state/` link does not either, since no token is ever written
  there. The steps, in this order:
  1. Under the pick lock, every launch file of every label is deleted, except a file that a
     session record still names, that an open lease holds, or that is younger than
     `picker.leaseMinutes`, and except every file when the session records cannot be read
     cleanly or the lease file is there and cannot be read or decoded. Each such file is
     overwritten with a token-free tombstone and kept, with its folders, exactly as `remove`
     keeps one (4A.4). A read-back then proves that no launch file holds a token. When one does,
     or a launch file cannot be overwritten with a tombstone, `uninstall` stops with exit 1 and
     deletes no token file and nothing after it, and its text says, on each label's folder in
     `launch/` that is not a link, to run `chmod -h -N` and `chmod -h 700`, and `chmod -h -N` on
     each file directly in it, with `chflags -h nouchg` first on any of them that is locked. That
     clears a folder that is not writable, a lock, and an access list that denies the owner, set
     on a file or a folder or inherited from the folder, unless that list also denies the owner
     `read` (above), so a rerun gets past this step; a temporary file that a failed
     tombstone write could not delete is counted in step 3 with its own text, and a label's
     folder that cannot be searched is refused on the rerun with its own text, as above. Those
     label folders passed the folder checks, so `chmod -h -N` opens them, and a link where a
     label's folder belongs is counted on its own, so no command the text names acts on the folder a
     link points to or on the files in it. A shell glob such as `launch/*/*` goes through such a
     link, and `-h` keeps a command only on the last part of its path, so run the commands on each
     folder the text names, not through such a glob. A launch file's name that `lstat` cannot
     check, such as a file whose access list denies its owner `readattr` or one in a label's
     folder that stopped being searchable after the check, counts as one that does. A link, a
     file, another user's folder or an entry `lstat` cannot check where a label's folder belongs,
     and a folder named like a label only in other letter case, are never followed or opened:
     each is counted on its own, the run goes on, and it exits 1 at the end.
  2. Every token file goes: a regular file owned by the user named `<label>.json` directly in
     `tokens/`. A token file that cannot be deleted, such as in a `tokens/` folder that is not
     writable or whose access list denies its owner `delete_child`, or one that is locked, still
     holds its token, and a token file's name that `lstat` cannot check, such as a file whose
     access list denies its owner `readattr`, may hold one: each is counted on its own, the
     closing text says to run `chmod -h -N` and `chmod -h 700` on `tokens/`, and `chmod -h -N` on
     each token file in it, with `chflags -h nouchg` first on any of them that is locked, then
     run `agent-balancer uninstall`
     again, the run exits 1, and the rerun lists it. An entry named
     like one only in other letter case, and a folder in `launch/`
     named like a label only in other letter case (step 1), stay unopened and are counted on
     their own.
  3. The writer's leftover temporary files (`.tmp-<16 hex>`) in `tokens/`, in the launch folders
     and directly in the data folder go, then each token or launch folder that is left empty. One
     in `tokens/` or a launch folder may hold a token: when it cannot be deleted, such as in a
     folder whose access list denies its owner `delete_child`, or `lstat` cannot check it, such
     as one whose access list denies its owner `readattr`, it is counted on its own, the closing
     text names each such file by its path, in `tokens/` or a label's folder in `launch/` that is
     not a link, and says to run `chmod -h -N` and `chmod -h 700` on each folder that holds one, and
     `chmod -h -N` on each of these files, with `chflags -h nouchg` first on any of them that is
     locked, the run exits 1, and a rerun lists it. One directly in the data
     folder comes from a save of `config.json`, which holds the pick lock, or of `links.json`,
     which holds the links lock, so those go only while the links lock is held too; when it
     cannot be had within 30 seconds they stay and are counted.
  4. State, logs, backups and probe leftovers go, by these name rules, each taken from the code
     that writes the file:
     - `state/`: `status.json`, `current.json` and `token-rejections.json` (the status
       rebuild; `refresh` also writes `token-rejections.json`), `signin-notices.json`
       (`signin-noted`), `events.jsonl` and the damaged
       records it sets aside, `events-damaged-<seconds>-<4 hex>.jsonl`, `leases.json`,
       `picks.log` and its copy `picks.log.1`, `settings-seen.json`, `readings/<label>.json` and
       `history/<label>.jsonl`, and
       the writer's temporary files in `state/`, `readings/` and `history/` once they are a minute
       old. Their writers (the status rebuild, a reading save, the settings verdict save) hold
       another lock than the pick lock, or none, so a younger one, or one dated ahead of the
       clock, may belong to a save that is still running. It stays, the listing and the closing
       text count it on their own, and a run once it is a minute old deletes it: for one dated
       ahead of the clock, a run a minute or more after that date. While such files are all that
       is left, `uninstall` lists them and does not say there is nothing to remove; the closing
       text says to quit the menu bar app and run `agent-balancer uninstall` again in a minute.
     - `logs/`: `agent-balancer.log` and its copy `agent-balancer.log.1`, and the writer's
       temporary files, which only a write
       check before a `login` sign-in that could not delete its own file leaves there.
     - `backups/`: `config-<yyyy-MM-dd>.json` and `config-<yyyy-MM-dd>-<n>.json`, and the writer's
       temporary files.
     - `probe/`: each `p-<16 hex>` folder a probe made, with every regular file in it and in its
       folders.
     - `locks/`, in step 7: `pick.lock`, `links.lock`, `history.lock`, `token-records.lock`,
       `probe-<label>.lock` and `trust-<64 hex>.lock`,
       and the writer's temporary files, as in `logs/`.

     `<label>` is a label the tool accepts (5.2), and `<64 hex>`, `<16 hex>` and `<4 hex>` are 64, 16
     and 4 of the ASCII characters `0-9a-f`. `<yyyy-MM-dd>` is a real date of the Gregorian calendar with a
     four-digit year, `<n>` a number from 2 up and `<seconds>` a whole number, each written the
     way its writer writes it, with no leading zero, no `+` and no `-0`. Those two rules take a
     name apart and build it again with the writer's own code, and only the same name passes, so
     `config-2026-11-13-1.json`, `config-2026-11-13-02.json`, `config-2026-02-31.json` and
     `events-damaged-007-abcd.jsonl` are not the tool's. Every name is matched against the ASCII
     characters its writer uses, so a name spelled with a look-alike character, such as a
     fullwidth digit, or in other letter case, is not the tool's. In these
     folders only a regular file owned by the user with one of these names goes, and only a folder
     named here is opened. Every other entry, a file you put there included, stays where it is and
     is counted.
  5. Each link listed in `links.json` goes only while `lstat` shows a symlink directly inside
     `accounts/<label>/.claude/` with the recorded target. A path that is now a regular file, a
     folder or a link to somewhere else stays. The sessions link of an account that shares goes the
     same way, before the others, and the account's own `sessions/` goes back to its place (5.1). A
     folder that cannot go back stays set aside, and the closing text names it by its path. So does
     it name each sessions link that could not be taken out, as in a locked account folder, because
     that link leads into the default folder's sessions until you end the account's chats and then
     delete it. The links and linked
     labels in `links.json` are then cleared, so a file that stays lists none, except a sessions
     link that could not be taken out; a `links.json` that cannot be saved, such as one of another
     schema version, is not cleared and does not stop the run. When `links.json` cannot be read in
     full, the closing text says that a link it lists may stay, and that a `sessions` link that
     stays leads into the default folder's sessions until you end the account's chats and then
     delete it.
  6. `links.json` goes, then `config.json`, the last file deleted under the pick lock.
  7. The pick lock is let go, and the lock files go.
  8. The data folder goes when nothing is left in it, through one `rmdir` that never follows a
     link and never removes a folder that holds anything. `accounts/`, a kept tombstone or any
     entry the tool did not make keeps it, and each entry directly in it whose name the tool
     never writes there is counted. `engines/`, which holds the Codex folder accounts' folders,
     is one such entry: it is never opened, so each folder stays as it is, with the account's
     sign-in and the tool's `config.toml`, as a Claude Code account folder does. One the volume takes for one of the tool's names, such as a
     file `Logs` where `logs/` belongs on a volume that ignores case, is counted once, by the
     step for that name.

  Only the steps before the token files can stop `uninstall`; once it deletes them it never
  stops. Nothing is followed: a link, a file or another user's folder where `tokens/` or
  `launch/` belongs is refused before the listing, as above; one where a label's folder in
  `launch/`, `state/`, `logs/`, `backups/` or `probe/` belongs, and any entry inside the tool's
  folders that the tool did not make, stays where it is and is counted. One where a label's
  folder belongs also makes the run exit 1 once every step is done, since a launch file with a
  token may be behind it. A folder of the tool's that is not private (wider than 0700, or with an
  access list that lets another user or group in or cannot be read) is never opened either:
  `tokens/`, `launch/` or a label's folder in it that is one, or that cannot be opened or searched,
  is refused before the listing and again before the removal starts, as above, since it may hold a
  token that cannot be checked, and so is each other folder named above, empty or not, so a
  rerun after its command removes what the tool made in it. A folder inside a probe's folder that
  is one stays and is counted. A folder nested more than eight levels deep is counted and not
  opened. A `locks/` folder that is a link stops `uninstall` before
  anything goes, because the pick lock cannot be taken.

  Why a named file is kept as a tombstone and not deleted: a session record that names a
  launch file may belong to a session that still reads the file, so the record keeps naming a path
  that must stay in place, as for `remove` (4A.4). A tombstone holds the token variable set to
  `invalid` and the account label, so a session of a token account that reads it fails to sign in
  instead of falling back to the stored login of the default folder, which is another account.
  After `uninstall` no
  launch file it can reach holds a token, whether or not a session record names it. It never
  follows a link, opens a file, enters another user's folder or opens an entry `lstat` cannot
  check where a label's folder belongs in `launch/`, and never opens a folder there named like a
  label only in other letter case; a launch file with a token may be behind any of them, so it
  counts each, says what to do and exits 1. Only `agent-balancer uninstall` and `remove` delete
  token files in bulk, after the typed word.

## 13. Data folder layout and permissions

```
~/.agent-balancer/                 0700
  config.json                      0600   user config (labels, kinds, emails, rules); never a token
  tokens/                          0700   token accounts only; excluded from backups
  tokens/<label>.json              0600   one setup-token as a settings file with env only (4A.4)
  launch/<label>/                  0700   launch files; excluded from backups
  launch/<label>/<leaseId>.json    0600   one per pick: label, the caller's allowlisted settings,
                                          and for a token account the token (4A.2); removed by the
                                          upkeep rule in 4A.6
  accounts/<label>/.claude/        0700   folder accounts only (section 5.1); the tool makes only
                                          the links listed in links.json there, and moves only the
                                          account's own `sessions/`: to `sessions-before-sharing`
                                          or `sessions-before-sharing-<n>` while the account
                                          shares its sessions, and back
  engines/codex/<label>/           0700   Codex folder accounts only (Providers, Codex): the
                                          account's CODEX_HOME. Codex keeps its own files here,
                                          its sign-in included, which the tool never opens,
                                          reads, copies or deletes; upkeep deletes only a stale,
                                          unlocked temporary file of the tool's own write of
                                          config.toml whose bytes are the start of that file
                                          (4A.6)
  engines/codex/<label>/config.toml 0600  the one file the tool writes there, holding only
                                          cli_auth_credentials_store = "file"; never a credential
  links.json                       0600   link manifest: `links` (each a `path` and the `target` it
                                          points to), `linkedLabels` (the folder accounts a `link`
                                          run finished for, an empty list of links included),
                                          `sessionsLinks` (the link of each folder account that
                                          shares its sessions, saved before the link is made and
                                          dropped after it is out; apart from `links`, so it never
                                          decides whether an account is linked; a list that does
                                          not decode reads as none; 1.4.0 and earlier save the
                                          file without this list and leave the link) and
                                          the hook fingerprint as `init` or `link
                                          --accept-source-change` recorded it. Every change takes
                                          `locks/links.lock` for the whole read and write, and a
                                          change refuses, writing nothing, when the schema
                                          version is not 1 or a link list or the linked labels
                                          do not decode (and, for a links change, when the hook
                                          record does not decode or holds a hash that is not 64
                                          lowercase hex digits). `link --accept-source-change`
                                          replaces a damaged hook record and keeps the links.
                                          A `link`, `link --repair` or `unlink` also writes
                                          only while the account's entries are still the ones
                                          the person was shown
  state/status.json                0600   last merged status (what the menu reads)
  state/readings/<label>.json      0600   last reading saved under the label, with source and time,
                                          and for a token account the stamp of the token file its
                                          probe ran with (4A.5); for a Codex account that read
                                          signed out, the note `unavailable` and `at` instead
  state/picks.log                  0600   one line per pick: time, model, label or none, lease id
                                          or `-`, scrubbed reason; no line for a dry run; at 1 MiB
                                          it moves to `state/picks.log.1`, replacing the copy there
  state/history/<label>.jsonl      0600   readings history, one JSON line per changed reading (10.4)
  state/events.jsonl               0600   a header line with the record id, then state changes, one
                                          numbered JSON line each (10.3)
  state/current.json               0600   each label's current state, error code and since times and
                                          the limit it held while in error or ended, the last
                                          sign-in and probe errors, what the last sign-in check
                                          saw and the digest of the account and email it was made
                                          for (SHA-256 of the account key, a NUL and the lowercased
                                          email; never the email), the label the last duplicate
                                          check matched (4A.4), the stamp of the token file a
                                          standing probe rejection was for (4A.5), and what the
                                          settings file last showed (10.1; labels, codes, times,
                                          stamps, scrubbed text, that digest and the hooks-off
                                          `env` names, 4A.5, only; never a value)
  state/token-rejections.json      0600   each token account's probe rejection that stands: its
                                          label, random account key, time and the stamp of the
                                          token file it was for (4A.5); never a token
  state/signin-notices.json        0600   each account label and the notice key of the
                                          sign-in a notice was last given for
                                          (`signin-noted`, 6.4); labels and dates only
  state/settings-seen.json         0600   the verdict a reader saved for `run`: hook entries,
                                          `disableAllHooks`, a key flag, the hooks-off `env` names
                                          (never a value) and the settings file's stamp (4A.5)
  state/leases.json                0600   leases a pick counts (internal id, label, model, time),
                                          pruned at each save (7.2 rule 7)
  probe/                           0700   one fresh temporary folder per probe, removed afterwards
  locks/probe-<label>.lock        0600   one probe at a time per label, also held while an email
                                          change, a token save, a rename, `add` or `init` moves
                                          or deletes the label's reading (6.3)
  locks/pick.lock                  0600   one pick decision at a time (section 7.2 rule 7)
  locks/history.lock               0600   one writer at a time for the history and events files
  locks/token-records.lock         0600   one writer at a time for token-rejections.json, taken
                                          after the history lock and inside any probe lock held,
                                          never the other way
  locks/links.lock                 0600   one writer at a time for links.json
  locks/trust-<64 hex>.lock        0600   one trust copy at a time for a trust list and a folder
                                          (5.8). The name is a hash of the two and holds no path;
                                          each stays, empty, until `uninstall`. Taken while no
                                          other lock is held
  logs/agent-balancer.log          0600   scrubbed lines from the status rebuild; at 1 MiB it moves
                                          to `logs/agent-balancer.log.1`, replacing the copy there;
                                          lines written without the history lock, such as a skipped
                                          or failed rebuild's, can take it past 1 MiB until the next
                                          rebuild that loads the config moves it. It also gets one
                                          line from a reader's save that replaced a stored file that
                                          was not a reading (6.3)
  backups/config-<date>.json       0600   before every migration; upkeep keeps the newest 5 (4A.6)

Every mode above also means no access list entry that lets another user or group in.
```

`~` above is HOME. Every command and the menu app read HOME before they read or write anything.
An unset or empty HOME falls back to the home folder the user database names, which no variable
moves, `CFFIXED_USER_HOME` included. A HOME, or that fallback, that is not an absolute path or
has a `..` segment stops the command, or the app, with a message that names HOME, and so does a
user database that names no home folder. A relative HOME would move the data folder, and the
default Claude Code folder the checks read, with the folder you run the command from. The app's
render flags (section 4) check HOME by the same rule, in the same code, and also stop on a HOME
that is set but empty. HOME need not name the home folder the user database names, so tests and
other tools can set their own.

The tool sets `umask 077` at start and keeps the mask the person had. A session that `run` or
`login` starts gets that mask back (`PersonsMask`), so the files it makes are as they would be
without the tool. The `Paths` module opens the data root and each subfolder with
`O_DIRECTORY | O_NOFOLLOW`, refuses one that is a link, not owned by the user, wider than 0700, or
whose access list lets another user or group in or cannot be read, and does every create, append,
rename, lock and mode change relative to those folder handles (`openat`, `renameat`, `fchmod`), with
`O_NOFOLLOW` on the final name and `O_EXCL` on temporary names chosen at random, so a planted
symlink can never redirect a write. A refusal is logged and the write is skipped. `unlink`,
`uninstall`, `remove` and `share-sessions` remove a link only when `lstat` shows a symlink whose
parent is a configured account folder under the data root and whose target equals the recorded
target; they never remove a regular file there or anything outside the data root. Nothing is written
under `~/.claude` or any account folder except what the user approves in section 5. One call moves a
folder, `NoFollowWriter.moveFolder`: an account's own `sessions/`, aside and back, in the account
folder. It moves only a real folder of the user's that `lstat` shows, never over an entry that has
the new name (`renameatx_np` with `RENAME_EXCL`), and opens and lists nothing in it.

Every lock the tool takes, on a lock file in `locks/`, a probe folder or a write's temporary file,
is let go by unlocking its handle before closing it. A child that another thread is starting holds
a copy of every open handle until its program starts, so it cannot keep a lock the tool let go.

Access lists count as much as modes. On macOS an access list can let in a user or group that the
mode leaves out, and a new file or folder takes the inheritable entries of its folder whatever its
mode. So an entry that lets another user or group in counts as a mode wider than 0700 or 0600: an
allow entry, inherited or not, for any user but the owner, for any group, or for a qualifier that
does not resolve to the owner, also one that only passes on to what is made inside a folder; a
list that cannot be read counts as one, and an entry that keeps the owner from reading the list,
one that denies the owner `readsecurity` or `readattr`, makes such a list (it keeps `lstat` out
too). A read that finds no list (`ENOENT`), or a volume that keeps none (`ENOTSUP`,
`EOPNOTSUPP`), means no entry; any other error leaves the list unread. An entry that only denies,
or only allows the owner, changes nothing while the owner can still read the list. The checks
read a list only through libc's access list calls (`acl_get_fd_np` on an open handle, or
`acl_get_link_np` by path on a file of the tool's, which needs no read access to it, then
`acl_get_entry`, `acl_get_tag_type`, `acl_get_qualifier` and `mbr_uuid_to_id`; the check of the
`claude` binary in 6.2 also reads each entry's rights whole with `acl_size` and
`acl_copy_ext_native`), never the Security framework and never a child process. A folder of the
tool's with such an entry is refused, with a message that names it and `chmod -N`, and
`uninstall` refuses it the same way
(section 12); a token file with one is not private (4A.4). Every refusal of a folder names it and
its fix: `chmod 700` for a mode wider than 0700, `chmod -N` then `chmod 700` for one that cannot
be opened or searched, `chmod -N` then `chmod 700` on the folder above for one below the data
folder that is missing and could not be made there (for the data folder itself, whose folder
above is the home folder, it names none), each after `chflags nouchg,nouappnd` on that folder
first if it is locked, as it does before `chmod -N` for an access list and for a folder in which
the tool cannot make and delete a file, since a lock or an append-only flag keeps `chmod` from
changing it; for a link, which is never followed and never given a
`chmod`, the
folder to move back in its place, and for a file or another user's folder, a move out of the way.
A folder account's folder is named with its account the same way (section 5). Under the data
folder, every file and folder the writer makes has its list cleared through its open handle when
the list lets another user or group in (`acl_set_fd_np` with an empty list, which drops the
owner's own entries in it too): a temporary file before its first byte is written, a folder
`openFolder` creates, the data folder included, which can take entries from the home, a probe
folder when it is made, and a lock file or a file it appends to each time it opens one. A list
that only denies or only allows the owner is left as it is, and so is one the writer cannot read,
such as one that denies the owner `readattr`: the owner's own denials stay, so the `uninstall`
texts for lists that deny the owner (section 12) still apply, and a folder `openFolder` makes with
such a list is then refused; a probe folder is not checked again once made; the checks before a
`login` sign-in refuse a folder whose new files or probe folders keep a list the owner cannot read
(4A.4). The render output folder, outside the data folder, is checked by its mode alone, and the
files written into it have the list cleared the same way. `doctor` names each folder of the tool's
that the folder checks refuse for its mode or its list, that cannot be opened, searched or
checked, or that is a link, a file or another user's folder, which every command refuses without
opening it, each with its fix (in `engines/`, only `engines/` itself, `engines/codex/` and the
folder of each Codex folder account in the registry, never anything in them); a probe folder that
holds something no probe made, other than Finder's `.DS_Store` file, and names the first such
entry; and each file of the tool's whose list lets another user or group in, cannot be read or
keeps `lstat` out (`config.json`, `links.json`, the lock files, the files in `state/`,
`token-rejections.json` among them, the log, the backups, each token file, the writer's temporary
files in the data folder, `state/`, `logs/`, `backups/`, `locks/`, `tokens/` and each label's
launch folder, and a label's launch files by their folder), each with the commands that clear it,
and exits 1 (section 14, T11). It also names a folder or one of these files, a token file and a
launch file apart, that only a user or system flag locks, such as the Finder's Locked box, with
the `chflags` that clears it. It reads what is in a folder refused for its mode or its list in the
same run, so one run names all of it; what is in a folder that cannot be opened or checked is
checked once its commands have run, as its line says. `doctor` reads `claude --version` and
exits 1 when it is below 2.1.169 with probes in safe mode, or below 2.1.268 when the config has
a folder account. Its text names `claude update` as the fix. Before `login` starts a sign-in or
reads a pasted token it runs the checks of every step after it, from the plans those steps run
under, for each folder and each file they write, replace, delete, read, lock or add lines to (4A.4),
so a refusal never drops a new token; once a token is saved nothing it says asks for a new sign-in,
except a new token the service rejects, whose text names one `refresh` and then a new sign-in only
if the service rejects it again.

Token and launch files are an exception to "never remove a regular file": the tool made them,
so `remove`, a token replace, the upkeep rule and `uninstall` delete them, and only them: a path
directly under `tokens/` named `<label>.json` or directly under `launch/<label>/` named
`l-<8 hex>.json`, opened through the same folder handles, that `lstat` shows as a regular file
owned by the user, the writer's own leftover temporary files there included. Another is upkeep
(4A.6), which also deletes the writer's stale temporary files in the data folder, `state/`,
`state/readings/`, `state/history/`, `backups/`, `logs/`, `locks/` and each folder in
`engines/codex/` whose name can be a label, one no account uses included, and the damaged-event
copies and config backups past the newest 5, each by its writer's
name shape. The last exception
is `uninstall`, which also deletes the tool's own files in `state/`, `logs/`, `backups/`, `probe/`
and `locks/`, by the name rules of section 12, `links.json`, `config.json` and the writer's
temporary files of those two, and nothing else. `remove` also deletes the label's stored reading and its empty launch folder through the
same writer, and a token save, an email or plan change on a `login` or `folder` account, `add` and
`init` delete a label's stored reading, and a rename moves one, the same way (6.3).
A token file is written whole to a random temporary name in `tokens/` and renamed into
place, so a reader never sees half a token, and after a crash the token file is the old one or the
new one. A crash between the write and the rename can also leave the temporary file, which may hold
a whole token; the next `remove`, token replace or upkeep pass deletes it under the pick lock, and
`doctor` counts it until then. A write that stops and cannot delete its temporary file names it in
its error, and `doctor` names such a file that a delete would fail on and exits 1 (Leftover
temporary files, 4A.4). Only the `Tokens` and `Launch` modules open these two folders
(4A.4). `status.json`, the history, the events, the pick log and the log never hold a
token or the path of a token or launch file; the pick log records the lease id.

The history and events files are append-only JSON lines. The status rebuild step is the main writer;
a check that notes a reply it refused for lacking a 5-hour window (7.2 rule 10) also appends one
line, under the same lock for a moment. The rebuild takes `locks/history.lock` before it reads any
reading, lease or config file and holds it until `status.json` has been renamed into place, so
rebuilds run one at a time from start to end. A rebuild that waits more than 30 seconds for the lock
writes neither file and logs it. The rebuild also takes `locks/token-records.lock`, which guards the
write that keeps a token account's rejection as its probe answers (6.4), but holds it only for two
short steps: right after the history lock, to read the rejections, and at the end, to save the
rejections and `current.json`. So a rebuild that stalls in between does not hold up that write, and
a rejection kept after its read stays as it is. That write takes the records lock inside the label's
probe lock and never takes the history lock, so the records lock is the innermost lock: taken after
the history lock and inside any probe lock the command holds, never the other way. The write waits
up to 30 seconds for it and otherwise writes nothing. A rebuild that cannot take it before the
shared end (30 seconds after the rebuild began, for the history lock and both records-lock waits) at
its start writes nothing and logs it, like one that waits for the history lock; at its end it saves
neither the token rejections nor `current.json`, and logs it, but still writes `status.json` from
what it built, so every other account's status stays current; until the next rebuild that file can
show a probe's rejection that neither record holds, which `pick` and `run` do not see. A file at
`locks/token-records.lock` that cannot be opened as a lock (a folder, a link or another user's file)
fails every rebuild and stops that write, as such a file at `locks/history.lock` fails every
rebuild; `status` names the file in its refusal. A `state/token-rejections.json` that is there but
cannot be read as one (a folder, a file that does not decode, or another schema version) keeps every
token account out of `pick` and `run`; no rebuild writes over it, since what it holds is not known,
and `status`, its `banner` in `status --json` and the menu, and `doctor` name it with its fix, which
drops the records of a newer version's file. A rejection that a `pick`'s own probe finds is kept by
that pick's rebuild at its end, since `pick` writes no record early, so a rebuild that is skipped at
its bounded wait for the history lock loses it, and the next probe finds it again. A
`state/leases.json` that is there but cannot be read stops every `pick`; `doctor` names it, says to
move it out and exits 1. The history step runs last, after the command's own result is written and
printed; a failure in it is logged and never changes that output or the exit code, so a damaged
record cannot stop a `pick`. Only `refresh` differs, since the status is its purpose: when the
rebuild cannot write a file, as with a locked `state/status.json` or an events file that is a
folder, `refresh` prints the text that names the file and the fix, and exits 1, so the menu shows
its red line. A pick says nothing. Where no config exists or the data folder is gone, as after an
uninstall, nothing changes. When the events step fails, the rebuild keeps the old `current.json`, so
the next rebuild finds the same changes again (a change only a probe or a sign-in check saw, only
when a later probe or sign-in check of that account sees it; 10.3); the history step still runs, and
because an append that matches the file's last line writes nothing (10.4), the rerun writes no
history line twice. If `current.json` cannot be written after the events were saved, the next
rebuild writes those events again (with the same exception). If the state has gone back by the time
a rebuild could find a change again, it writes nothing: the history, and the events record unless
its own step failed, keep a change the state no longer shows until the label's next change (10.3). A
last line that does not parse is cut off under the lock and logged. An events line in the middle
that does not parse, or whose `seq` does not rise above the previous one, marks the file damaged: it
is written aside under a new name, a new record with a new `recordId` starts, and `seq` restarts at
1. An events line with a value the tool never writes (a label that does not match the label pattern
of 5.2, `\A[a-z0-9][a-z0-9-]{0,31}\z`; a type, code or window outside its list; or a `seq` below 1
or at or above 10^12) counts as a line that does not parse, and an events header whose `recordId` is
not `r-` and six lowercase hex digits counts as a missing header. A history line in the middle that
does not parse, or whose state or source the tool never writes, is skipped by readers. A rewrite of
a history file (to cut its last line, or to prune it) drops every such line and logs how many it
dropped, never their text: such a line has no time that retention could age out, and its content is
unknown. A prune of the events record that drops a last line that does not parse logs it the same
way. A `state/current.json` that does not parse, or holds a label, state, code, window, plan tier,
date, sign-in check result or digest the tool never writes, is logged and started over; a hooks-off
cause in it that names something the settings read never gives is dropped alone, and the rest of the
file is kept (4A.5). Lines older than `history.retentionDays` (default 35) are dropped by rewriting
the file through the same no-follow writer, at most once a day; the newest events line of each label
is always kept. Retention counts back from the earlier of the clock and the newest stored reading of
a configured account that has a `five_hour` or `seven_day` reset time at most 270 seconds before the
reading's own time, and every history file and the events record count back from that one time. It
never counts back from the clock alone or from any other reading: with a retention above 0, while no
configured account has a stored reading that loads and has such a reset time, nothing is pruned, and
a prune that falls due waits for the first rebuild that has one. With `history.retentionDays` 0 a
prune counts back from no time (every history line goes, and the events record keeps each label's
newest line), so it does not wait. So the history of a removed or renamed label, or of an account
whose probes keep failing, ages out once both the clock and the newest such reading of a configured
account are more than `history.retentionDays` past its last line; while no configured account gets a
newer one, the time retention counts back from never passes that reading. The cost: while the newest
reading of every configured account has no such reset time, no line ages out, a removed label's
included. A clock moved forward prunes nothing by itself. A reading taken while the clock runs ahead
is dated ahead too and moves the cutoff ahead by as much as the clock was ahead, until the clock is
set right. The reset times bound that. The service puts a window's reset time at most one window
length after the real time, a reading keeps only reset times that probe replies gave, and a reading
file stores each rounded to the nearest minute, so at most 30 seconds after the time the service
gave; this version and every earlier one round the same way. A reading that counts is dated at most
270 seconds after such a stored time, so at most 300 seconds after the time the service gave: at
most 5 hours 5 minutes ahead when its `five_hour` reset time is at most 270 seconds before its own
time, and at most 7 days 5 minutes ahead otherwise. So for every reading file this version or an
earlier version saved, a line younger than `history.retentionDays` minus 7 days 5 minutes always
stays: with the default 35 days, every line from the last 27 days 23 hours 55 minutes. An edited
reading file is bounded only by what the edit wrote: the history and events files are information,
never authority (section 14, T18). The 270 seconds are the 300 of the range of 6.2 less the 30 that
rounding can add, because an earlier version checked only the minute it stored, so its file can hold
a reading dated 300 seconds after that minute and 330 seconds after the time the service gave. The
cost: a reading this version records keeps no `five_hour` or `seven_day` reset time more than 300
seconds before its own time (the range refuses an earlier one in a reply, and the merge, which
judges a stored reset time at the new reading's own time, the clock read when its probe ended and
never a later one, keeps a stored one over the reply's only while it is still ahead of that time or
not earlier than the reply's), yet one whose such reset times are all more than 270 seconds before
its own time does not count, so retention counts back from another reading that does or waits for
one, which never prunes more. A clock moved back prunes only lines older than its own cutoff, and a
prune time saved more than 60 seconds ahead of the clock counts as due, so pruning does not stop
until the clock catches up. The files hold labels, percentages, times, states and scrubbed texts
only: no email, no organization id, no session name, no path. With five accounts and the 15 minute
floor of 10.4 they stay under about 5 MB. The rebuild after `remove <label>` writes an
`account_removed` event and leaves that label's history to age out. `uninstall` removes the files
with the rest of `state/`.

## 14. Threat model

**Assets:** (1) Claude logins (Keychain entries and fallback files), which the tool never reads,
and the setup-tokens it stores for token accounts, (2) account emails and usage numbers, (3) the
integrity of the shared hooks and settings that apply to every session, (4) the user's weekly
capacity, (5) release artifacts, (6) the machine (no network exposure).

T1 below is the rule list the safety script enforces on `Sources/`: Security or Keychain API;
network API; `http` literals except the one usage-page URL constant in a single named file of the
app; `.credentials.json` or `.claude.json` names; `Process`, `NSTask`, `posix_spawn`, `system(`,
`popen`, `execv` or `dlopen` outside the `Runner` module; file reads (`contentsOf`, `FileHandle`,
`fopen`, `open(`) outside the `Paths` module; environment reads outside the `Env` module;
`security ` or `curl` strings; the Claude Code token variable name or any path built under
`tokens/` or `launch/` outside the `Tokens` and `Launch` modules; a token's value taken out
anywhere but in `LaunchFiles.swift`; and any file deletion outside the no-follow writer. In every
folder and file at the top of the repository that a commit can carry, it also refuses a
non-example.com email, an organization id and an attribution phrase.

| # | Threat | Mitigation |
|---|---|---|
| T1 | The tool reads or leaks a credential it was never given | No code path opens the Keychain, `.credentials.json` or `.claude.json`. The one credential it holds, a token account's setup-token, is covered by T20 to T23. The safety script enforces structure, not behavior; tests cover the rest |
| T2 | A token-like string lands in output or logs (for example echoed in a `claude` error) | The scrubber's token pass works on whole captured buffers after the size cap and before parsing, so a token split across two reads is still caught. Three readers look at the output before that pass. `TokenCapture` takes the new token from the output of `claude setup-token` (T20 to T23). `ClaudeRunner.trustReport` takes the trusted value and the folder root from Claude Code's trust report, because the pass replaces a long folder name, and it keeps nothing else of that text. `ChildExchange` parses each line of a Codex read or of the exchange that records trust to find the answers it waits for, and only those answers go on to the pass. A second pass (email addresses, UUIDs, `/Users/<name>`) runs only on stderr, error texts and log lines, never on the JSON fields the readers map. The leak test plants canaries in every input |
| T3 | Network exfiltration or telemetry | No networking code; the safety script fails if `URLSession`, `Network` or socket APIs appear; the only network user is the `claude` binary |
| T4 | Command injection through config | `Process` with argument arrays only, never a shell; labels and folders must match the patterns in 5.2, and folders must be owned by the user |
| T5 | A fake `claude` earlier on `PATH` | The runner looks for `claude` only in the fixed list in 6.2 and refuses a binary whose real target is not owned by the user or root, or that another user or group can change through its mode or its access list, and `~/.local/bin` the same way when the binary sits there, and the folder that holds the real target unless it is one of Homebrew's bin folders (6.2); `pick` and `run --print-command` refuse such a binary before they write a launch file, but the line they hand out starts the `claude` your shell finds on its own `PATH`, which the tool does not check, so for that line this threat is not mitigated; `doctor` shows the path, and the `chmod -N` or `chmod go-w` that clears it where one is known to; 6.2 lists what these checks leave unjudged |
| T6 | A shared settings link gives chats a second path to edit the settings that apply to every session | Section 5: where links live, and the user's own path rules for settings files |
| T7 | Probe runaway spends capacity | Lock per account folder, the reading-age skip rule (6.2), `--max-budget-usd 0.05`, timeout |
| T8 | Two callers pick the same account at once | `pick` decides and writes its lease under an exclusive lock (7.2 rule 7), so the next pick sees the first one. A launcher whose `--exclude` leaves exactly one of the accounts the pick judges gets that account again, up to its own limits |
| T9 | Supply chain | One dependency (swift-argument-parser, pinned to an exact version); Dependabot; pinned action SHAs; release checksums in the formula; attestations at public release |
| T10 | Wrong account logged into a folder | Email and plan check on every refresh; `wrong_account` error; `pick` skips it |
| T11 | Files readable by others | 0700 and 0600, `umask 077`, mode check on write. Access lists count as much as modes (section 13): an access list entry that lets another user or group in, inherited or not, counts as a mode wider than 0700 or 0600, so a folder of the tool's with one is refused and a token file with one is not used; every file and folder the writer makes under the data folder has such a list cleared before anything is written to it, also when its folder passes entries on; and `doctor` names each such folder and file with `chmod -N`, a folder wider than 0700 with `chmod 700`, and a folder that is a link, a file or another user's folder with its move, and exits 1. Before a `login` sign-in, a folder whose new files would keep a list the owner cannot read is refused with `chmod -N`. An entry that only denies, or only allows the user, changes nothing while the user can read the list; an entry that keeps the user from reading it, one that denies the user `readsecurity` or `readattr`, makes a list that cannot be read, which counts as one that lets others in |
| T12 | An inherited key, token or ambient `CLAUDE_CONFIG_DIR` reaches a child | Allowlisted child environment (6.2); `pick` skips the default-folder candidate under an ambient variable, unless the caller is a launcher that sets the child's environment itself (5.2) |
| T13 | A chat forges consent through a pseudo terminal | Consent commands, `run` and `login` refuse in a chat shell (5.1); the user's own policy can also refuse those commands in chats. The consent commands also refuse a chat they can recognize by the programs that started the tool, and `share-sessions` otherwise takes only the menu app or a terminal, where `on` asks for the label. This is advisory: a chat that drops the variable, detaches and types into a terminal of its own passes every one of these checks (5.1) |
| T15 | Public docs or history leak private labels, paths or tooling details | This document is public-safe; issue bodies, PR text and release notes pass a local banned-string list before they are posted |
| T16 | A same-user process, a chat included, edits files under `~/.agent-balancer/` to skip consent, pass `verify`, move the main role, drop the reserve, forge a reading, or make the tool run a program of its choosing | No executable path is read from any file in the data folder; config changes that give or move protection (`set-main`, `set`, `remove`) refuse in a chat shell and below a chat program they recognize, and `share-sessions` refuses a chat it can recognize (5.1). Against code that runs as the user this is advisory, and these bounds are left: an account's sessions can be shared with no command at all, by a link made in its folder by hand, and while `links.json` lists none for the account, `verify` and `doctor` name it, and `unlink` and `uninstall` say nothing of it; the probe starts `claude` in its probe folder by path, so a process that swaps that folder for a link in between chooses where it starts; a render that a change of a home's tool folder stops leaves the output folder it made, empty when the change came before the first file; `remove` takes a label only, so an account removed and added again with the same label, kind and email between the window's read and the run is the one removed; and the move of a full log to its older copy checks the log and the copy right before its rename, so an entry put at either name in between is moved or replaced, never followed. A token file moved away and back is not among them: the move sets the file's change time, part of the stamp a rejection and a stored reading carry, so a reading made before the move ends no later rejection (4A.5) |
| T17 | A planted symlink redirects one of the tool's writes or deletes | No-follow, handle-relative writes and symlink-only removal (section 13) |
| T18 | The history and events files expose usage patterns, or a same-user process forges or deletes lines to mislead a caller | 0600 files that hold labels, percentages, times and scrubbed texts only; a retention cap; the leak test reads both files. The files are information, never authority: `pick` and `verify` decide from live checks (for a token account, `pick` also from the probe rejection that `state/current.json` or `state/token-rejections.json` records) and read the history only for the no-limit decision of a pool account (7.2 rule 10): a forged line can at worst make a pick treat that account as having no 5-hour limit, which costs one chat that meets the limit |
| T19 | A chat uses the Manage accounts window to add, remove, re-date or sign in an account, to add the main role to one, or to share an account's sessions or stop it: it starts the app itself, or drives the window by scripting the screen | The window runs thirteen command shapes only: its one role change is `config set-main`, which adds the main role and its reserve to an account, never moves the role and takes protection from no account, and none of them moves protection (`config clear-main`, `unlink` and the removal of a main account stay typed in a terminal, `clear-main` shown with Copy on a main account's Role row and never run); it shares the default folder's settings or records its hooks only through a `link` form whose yes carries the digest of the list that a sheet showed, which the tool applies only while the plan still has that digest and only when the app started it with no chat program above it (5.1); it never sets `no-limit`: the tool decides a pool account's setting from its readings and only a person types it, and while a person's setting is on it says under Add main role that the main role would have no such guard; it makes the sessions link only through `share-sessions`, after one confirmation that says what sharing lets chats do, and takes that link out again only for Stop sharing and Remove; the tool also looks at the programs that started the app and refuses a chat it can recognize (5.1); it turns management off when its environment carries the chat-shell variable, and that check is the window's own, because the app starts the tool without the variable; an app opened from a chat without the variable, or a chat that controls the screen, is not detected; the app has no scripting surface |
| T20 | A stored token is read by another process that runs as the user, by a backup or by a sync tool, and stays usable for up to a year | 0600 files in 0700 folders; `tokens/` and `launch/` are marked as excluded from backups; `doctor` warns when the data folder sits inside a synced folder. Against code that runs as the user this is advisory, and it is the same exposure as Claude Code's own fallback credential file |
| T21 | A token reaches output: `pick`'s JSON, an error text, a log line, the history, the app, a crash report | Only the `Tokens` and `Launch` modules read a token, and they return paths, never values. `pick` prints the launch file's path only. The scrubber runs on every captured buffer; `TokenCapture` reads the `claude setup-token` child's raw output first |
| T22 | A caller's settings JSON carries a key that switches hooks off, changes permissions or chooses another account, into a launch file not visible in the typed line | `pick` accepts only allowlisted top-level keys (`env` by default) and only `env` names listed in `launch.envNames` (empty by default), never the protected names such as `CLAUDE_CONFIG_DIR`, the login locations, any `CLAUDE_CODE_*` name, `PATH`, `NODE_OPTIONS`, loader, proxy and certificate variables, and refuses without writing anything (4A.2). The config lists may hold only those keys and names, checked when the config loads and at pick time |
| T23 | Launch files pile up, each with a token, or one outlives its account | The upkeep rule in 4A.6; `remove` deletes every file of the label, or stops, keeping the account, while a file it cannot check or delete may hold a token (4A.4), and leaves the launch file of another account's open pick under the label only while its bytes are exactly the bytes a pick under that label writes, or a tombstone's; a token replace rewrites them, or names each one it could not check, rewrite or delete and `login` exits 1; `uninstall` removes both folders, or says what it left that may hold a token and exits 1; `pick` and `run` name a launch file they wrote and could not check or delete; a write that stops names its temporary file when it cannot delete it, `refresh` names each one its upkeep could not delete, and `doctor` names each one a delete would fail on and exits 1; `doctor` prints the count, each launch file it cannot check included where it can list the folder or a session names the file, names each launch folder it cannot check, and prints the oldest age, never a file's content |
| T24 | Something in the caller's environment beats the recipe: a worker bills another account, or lands in a folder with no hooks | The ambient rule (4A.3): folder-only picks under an inherited `CLAUDE_CONFIG_DIR`, `backgroundOnly` under an inherited credential name, a refused typed line under a stored-login name or a hooks-off name, `unsetEnv` for launchers, and a person launch without the protected group. The post-launch check in section 16 item 4 catches a launch that landed in the wrong folder, but may miss one between accounts that share their sessions (5.2). The profile base folders `HOME` and `XDG_CONFIG_HOME` stay (6.2) |
| T25 | A folder account with a missing link runs sessions with no hooks | `pick` runs `verify` on a folder account before every recipe and refuses on any broken or missing link that `link` makes (a broken sessions link is a warning, since no hook depends on it, 5.7), and a never-linked folder is always refused; `run` refuses the same way |
| T26 | Any chat that can run `pick` learns the path of a file that holds a token, and can read it; a token session can print its own token | Not prevented by the tool, and said so. Same-user limit as T16 and T20: the user's own policy is the boundary. The Limits section of `docs/GUIDE.md` gives a deny-rule snippet for `~/.agent-balancer/tokens/` and `~/.agent-balancer/launch/` |
| T27 | A file the tool reads, a child's reply, a session record or a request line holds JSON nested a few hundred levels deep, which runs the parser out of stack and ends the CLI, the menu app or the MCP server | Every JSON parse goes through `BoundedJSON`: bytes nested more than 64 arrays or objects deep (8 times the deepest JSON in the test fixtures), or holding a zero byte, never reach the parser and read as bytes that do not parse, with the same error. Caller settings keep their own refusal, nested too deeply. `BoundedJSONTests` and `BoundedJSONReaderTests` hold this for every reader, and a source scan in them fails on a parse anywhere else |
| T28 | A chat, or a program that runs as the user, makes an account trust a folder the person never accepted, so the hooks, `env` values, key helper, MCP servers and allow rules of that project count there | Trust is only copied (5.8): Claude Code must report, in the same run, that another account of the registry trusts the same folder. Only `ClaudeRunner.recordTrust`, which takes such a report and nothing else, can build the request, and only a second report counts as success. The report is tied to the folder by device and file number, so a folder put in its place gets no trust, short of the gaps 5.8 names. One of them leaves the account trusting a wider repository that nobody accepted, when a `.git` appears in a folder above between that report and the record: the command then exits 1 and, while that `.git` is still there, says so and names the way to take the trust back. A later copy takes that trust for the person's answer, so it has to be taken back on every account. The command takes no path and refuses the home folder, the folders above it and the data folder, as the folder and as the main checkout, but it does not recognize a home folder that is a linked worktree of another repository. Both calls load user settings alone, and the one that records also starts no MCP server and runs in safe mode. With Claude Code 2.1.354, two hooks, an `env` value, a key helper and an MCP server planted in a project did not run in either call; 5.8 says what else was seen. Against code that runs as the user this is advisory: such code can edit Claude Code's configuration file or send the same request itself, and a later copy takes its answer for the person's |
| T29 | A chat that was misled, or one that skips permission prompts, sends instructions to chats on other accounts through a shared `sessions/` folder | Sharing is off until a person turns it on for one account (T13 and T16 name the ways around that), and the question names the chats that then reach each other, those on the login account and the token accounts included. Claude Code decides which message arrives, as it does within one account (5.1): it holds one from a chat that skips permission prompts to a chat that asks until a person approves it there. In checks with 2.1.353 and 2.1.354, one from a chat that asks to a chat that skips prompts was delivered, although Claude Code's documentation says that it is held there, and so was one between two that skip, so a misled chat can reach a chat that skips prompts and nobody is asked. By its documentation, a message never answers a permission question, and a chat whose settings hold `crossSessionInbound` with `refuse` gets none. The tool neither reads nor filters messages. `off` takes one account out again, and while another still shares it says which chats still reach each other |

Threat numbers are not reused or renumbered.

## 15. Testing

- **Unit (Core):** picker tables (every row of 7.3, Fable bounds in 7.4, end dates, ties, nothing
  fits), config validation, stream parser on recorded events (allowed, limited, missing window,
  garbage), scrubber.
- **Test framework:** Swift Testing (`import Testing`), never XCTest (Build settings). `swift test`
  runs with `HOME` set to a temporary folder, and each test that touches the data folder gets its
  own temporary home, because Swift Testing runs tests in parallel.
- **Debug-only seam:** in a debug build, as `swift test` builds it, the lease save that follows a
  registry save fails while the environment sets `AGENT_BALANCER_TEST_FAIL_LEASE_DROP`, in a
  rename (4A.4 step (3)) and in `remove` (stop (g)), so a test of the binary reaches those stops.
  The same holds for `AGENT_BALANCER_TEST_DEADLINE_SECONDS`,
  `AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS` and `AGENT_BALANCER_TEST_PICK_SPENT_SECONDS`, which let
  a test shorten the command deadline and the status lock wait, and add to the seconds a pick has
  spent, so the cut of its last wait is reached at once. Each variable is read inside `#if DEBUG` only, a source scan test checks every
  `AGENT_BALANCER_TEST_` name in the sources, and a release build such as
  `swift build -c release` and the package reads no such variable and uses the constants.
  In a debug build the look at the programs above the tool (5.1) also ends at the program that runs
  the tests, `swiftpm-testing-helper`, so a test gives the same answer whether a chat or a person
  started the run. That name stands inside `#if DEBUG` only, and the same scan checks it.
  `scripts/package-release.sh` and `scripts/build-app.sh` stop when what they built holds that name
  or an `AGENT_BALANCER_TEST_` name.
- **Fake `claude`:** a small executable that answers `--version`, `--help`, `auth status` (exit 0
  logged in, exit 1 logged out, both with JSON) and `-p` from a scenario file: logged in, logged
  out, wrong email, plan changed, 401, timeout, no `rate_limit_event`, Fable window present. It
  answers the two trust calls too, from one list of trusted folders per configuration folder, to
  which its exchange adds. Tests
  place it at `.local/bin/claude` under the temporary `HOME`, the first entry of the runner's fixed
  list, and one test asserts the runner resolved the fake. No automated test calls a live `claude`.
- **Leak test:** `Tests/CLITests/LeakTests.swift` plants a canary of each shape (an OAuth-shaped
  and an API-key-shaped token, a non-example.com email, a UUID organization id, an organization
  name, a `/Users/<name>` path, and a second OAuth-shaped token in the shape recorded for a real
  one: 108 characters with dashes) in every input a later slice adds (fake `claude`
  stdout and stderr, an extra `auth status` field, the probe `result` error text, a `settings.json` `env`
  value, the parent environment, a token file's value, fake `setup-token` output, a pasted token,
  a caller's settings JSON). It runs every command against every scenario, collects stdout,
  stderr, logs and written files, and fails on any canary outside a token file and that label's
  launch files, on any token-like match, and on any email outside `example.com`. A canary split
  across two 4 KB reads is still caught. A positive control proves the detector fires. Planted
  tokens and planted safety violations are assembled at runtime from split strings, never stored
  whole in a file. The same file runs the leak shapes as patterns (a token or token-like run, an
  org id or org field, an address other than a made-up account's at example.com (one leading
  hyphen allowed, as in the README check), a path the
  fixture does not own, a named session) over every chunk of the README pictures but their pixel
  data, compressed text inflated, and over the scene sources the render tool draws the README
  states from.
- **Safety script tests:** `scripts/check-safety.sh` is tested with planted violations for each
  rule, assembled at runtime in a temporary tree. The script passes on the real tree. One test
  plants an address, an org id and an attribution line in every folder and file at the top of the
  repository that git tracks, so a new one fails until the scans read it.
- **Fixtures:** probe and auth fixtures are recorded from real runs, then scrubbed and relabeled
  to `example.com`; unit normalization (0 to 1 versus 0 to 100) has its own tests.
- **Golden JSON:** `status --json`, `pick --json`, `events --json` and `history --json` outputs for
  fixed scenarios, so schema changes show up in the diff.
- **History and events:** transition tables (ok to limited and back, each error code appearing and
  clearing, `login_expiring` once per earliest end day, an account added and removed), the `notBefore`
  rule, `cursor`, `oldestSeq` and `gap` after pruning, retention, the 15 minute floor, and two
  rebuilds racing for the lock without a lost or doubled `seq`.
- **Caller flag tests:** `pick --caller launcher` returns `launchPrefix: null`; without the flag,
  under an ambient `CLAUDE_CONFIG_DIR`, the default folder is skipped; any other `--caller` value
  exits 1; `--exclude <label>` never returns that label; open leases do not count against the one
  account a launcher's exclusions leave; a lease counts until its account is read again; a lease
  dated an hour ahead is dropped.
- **Contract tests for both callers:** every exit 0 `pick` output carries `label`, `env` and
  `args`; `args` is exactly `--settings` and a path under `launch/<label>/` that exists with mode
  0600; `env` holds `CLAUDE_CONFIG_DIR` exactly for a folder account; the typed strings render the
  same two values; every exit 2 output has them null and wrote no file; `pick` never returns a
  folder that fails `verify`, a token account with no token file, a login account that is logged
  out, or a never-linked folder account.
- **Recipe and launch file tests:** the launch file of each kind holds the label, the token only
  for a token account, and the caller's settings merged. Each refused caller setting (a key off
  the allowlist, an `env` name not in `launch.envNames`, a never-allowed name such as a proxy,
  certificate, `PATH` or `NODE_OPTIONS` name even when listed, a non-string value, more than
  16 KB, not an object) exits 1, writes nothing and names the key in its text, never the value.
  The upkeep rule removes an unclaimed file after `leaseMinutes` and keeps one a live session
  names. `--full-login` never returns a token account.
- **Ambient tests:** one row of the 4A.3 table each, plus a planted settings file with
  `apiKeyHelper` or a key name in `env`.
- **Hook record tests:** after `init` the record exists, empty for a user with no hooks; a deleted
  or unparsable record fails `login` and `token` accounts with `settings_changed` and the "Hook
  record missing" text; `link --accept-source-change` with `accept` restores it.
- **Token tests (fake `claude setup-token`):** capture writes the token file with mode 0600 and
  prints no token; `--paste` reads without echo and never from an argument; a wrong shape is
  refused; replace rewrites the file and every launch file of the label and writes one
  `token_replaced` event; `remove` deletes both; the duplicate warning fires on two accounts with
  equal weekly reset times, and equal 5-hour reset times when both have one still ahead, on any
  probe, and not otherwise; `token_missing` on a deleted or widened file
  and on one whose access list lets another user or group in; `login` and `login --paste` refuse
  before any sign-in each folder and file a later step of the run checks, writes, replaces,
  deletes or reads, a file it cannot delete or that a flag locks and a folder whose new files the
  user could not read, write, add lines to, delete or check among them, and a seam shows, on a
  first use and on a
  renewal, that every folder and file changed after the sign-in starts was checked before it by
  the check of that change, from the plan the step ran under, and that the run reached every
  target of those plans; a change during the sign-in that stops the save says the new token
  was not saved; a failure after the save names `refresh`, never a new sign-in, except a new
  token the service rejects, whose text names one `refresh` and then `login`.
- **Safety tests:** no network APIs linked; no forbidden file names in the source; file modes are
  0600 and 0700 after every command, and what the writer makes takes no access list entry that
  lets another user or group in.
- **Release smoke list (each release):** agents run it in a fresh macOS 14 virtual machine after the
  release commit lands, and the maintainer reviews the result before the release goes public. It
  installs from a local tap built from the release files (`docs/RELEASING.md`), with Claude Code
  installed and one test account logged in; before `init`, the menu and Manage accounts show the
  setup, which goes once `init` has run and stays gone after `add` and `config set-main`; `init`
  in Terminal, with the Copy button of the setup step; Add account... adds a folder account in the
  app, whose Share settings and Sign in steps run there, while a token account shows its sign-in
  command to run in Terminal; Manage accounts shows the account's groups, Account, Usage, Sign-in,
  Warnings and Details, with no blank value, and Add main role on the pool account adds the main
  role while the first main account keeps its own; `status` shows it; log it out and see
  `login_rejected`; `pick` with and without `--model fable`; the menu shows rows, meters and the
  error row in light and dark; a refresh with the menu open animates only the changed rows, and with
  Reduce Motion on they cross-fade in place; with the menu closed and Manage accounts closed or
  minimized, the app rests at about 0% CPU; the end date field has arrows and opens no calendar, and
  Manage accounts answers a click after Escape; the title bar gear opens App
  Settings, whose Show Fable meter and Open at login work, and which closes with Manage accounts;
  Add account... (Command-N) opens Manage accounts with its Add sheet when that window is closed and
  when it is minimized; the Open Anyway steps match `docs/GUIDE.md`; the uninstall dry run lists
  everything. The menu's glass has been checked on macOS 27 only; macOS 26 is not checked yet.

## 16. The contract callers use

This tool keeps its own job and outputs, and the caller builds everything that uses them. One
contract serves any orchestrator, the skill file that ships for other people's Claude (4A.7) and
any program, and it covers both ways of applying a recipe (4A.2). `docs/CONTRACT.md` is the
public copy.

1. **Pick before every launch:**
   `agent-balancer pick --json --model <model> [--settings '<your settings JSON>'] [--full-login]`,
   with a command timeout of at least 90 seconds (`pick` may refresh stale readings for up to 45
   seconds, wait up to 30 seconds for the pick lock, check sign-ins again for up to 10 seconds and
   then wait up to 5 seconds for the status lock, or up to 30 seconds when it found a sign-in
   rejected, never past the 90). Exit 2: do not launch; leave the item waiting and show `reason`.
   Exit 1: no pick; retry a `pick busy:` error by the retry rule of
   `docs/CONTRACT.md` and report any other error. Exit 0: a recipe.
2. **Apply the recipe, the same way for every account:**
   - **Typing caller:** type `<launchPrefix>claude --bg <your own flags> <launchArgs> '<prompt>'`
     as one literal line. Copy the two strings exactly; never rebuild them, wrap the line in a
     script or use a substitution. When `backgroundOnly` is true the line must be a `claude --bg`
     launch.
   - **Launcher:** add `--caller launcher`. Start `claude` with your own environment, minus every
     name in `unsetEnv` and each name of the protected families your environment holds (4A.3 rule
     3), plus every entry of `env`, and with `args` after your own flags, as an argument array.
     Never paste any of it into a shell string. When your environment has no `USER`, or an empty
     one, set it to your user name: without it, Claude Code calls a signed-in account signed out.
   - Your own flags carry the same `--model <model>` you gave `pick`, or none when you gave it none
     (7.2 rule 4).
3. **Never:** pass your own `--settings` to `claude` (give it to `pick`); branch on the account
   kind; open, copy, print or keep a launch file or anything else under `~/.agent-balancer/`;
   build a folder or file path yourself; reuse a recipe. One pick is one launch, within
   `leaseMinutes`.
4. **Check the launch:** `<launchPrefix>claude agents --json --all` (Claude Code 2.1.169 or later)
   lists the new session, matched by its session id, not by its presence in the list (a launcher
   runs the same check with the environment of item 2, never an inherited one). While the account
   shares its sessions, a session in the list does not prove the account it runs on (5.2). A short
   worker may have finished before the check, so `--all` is needed to list finished background
   sessions. If a `claude --bg` session is missing, the launch did not land where the recipe
   pointed: stop launching onto that label and report it. A `claude -p` session is on no list once
   it has ended, so a missing one says nothing about the label. A `claude --bg` launch that ended
   for lack of trust is no such case: step 7 of the launcher in 5.2 says what to do.
5. **If you did not launch** after an exit 0 pick (your own check refused it, the launch or its
   check failed, or your timeout fired after the answer): do nothing about the lease, which lapses
   by itself (7.2 rule 7); pick again, with `--exclude <label>` for a label you refused or one that
   just hit a limit.
6. **Need the full login?** A session that needs claude.ai connectors, Remote Control or the
   claude.ai skills asks with `--full-login`. Token accounts cannot give those.
7. **Read state** with `agent-balancer status --json --cached` for every periodic read: it reads
   saved readings only, starts no child process and never spends a model call. Plain
   `status --json` may run `auth status` and never probes (only `refresh`, `pick` and a token
   account's `login` probe). Never parse the menu or logs.
8. **What changed:** `agent-balancer events --json --after <cursor>`. Keep the `cursor` from each
   call and pass it back, and call again while `more` is true. A `recordId` you have not seen
   means the record was started over: treat it as a gap. On `gap: true`, read `status --json`
   once and carry on from the new `cursor`. An event can come more than once, with a new `seq`
   (10.3): read each event as the state it reports for its label, never as a count, so a repeat
   changes nothing. After a failed save an event can also be missing, and a label's last event
   and `status --json` can disagree; either can be behind until the label's next event, and
   `pick` decides from live checks and, for a token account, from the probe rejection that
   `state/current.json` or `state/token-rejections.json` records. `status --json` carries
   `stateSince` and `limited` (`since`, `until`, `window`), and
   `agent-balancer history --json --label <label>` gives the readings over time.
9. **Information is not authority:** decide a launch from `pick`, never from `events`, `history`
   or an old `status`.
10. **Stable in `schemaVersion: 1`** (new fields may appear, and none of these change or go away):
    in `pick`, the fields and flags that 10.2 lists as stable, `--exclude`, `label` and `eligible`
    in `candidates`, the exit codes, and the promise that a recipe is returned only for an account
    that passed its kind's checks at pick time; in `status`, the fields of 10.1; in `events` and
    `history`, the fields of 10.3 and 10.4. `docs/CONTRACT.md` and the golden-output tests are the
    checked copy.
11. **Per kind, for whoever sets accounts up** (a caller does not need this to launch): `login` and
    `token` sessions share the default folder, so they have one trust list, one list of
    background sessions, working messages between sessions, and the user's own hooks, skills and
    MCP servers. A `folder` session has its own trust list (item 15) and only the MCP servers
    added in that folder, and the plugin switches of the shared settings file. It can message a
    session of another account only while its account
    shares its sessions (5.1); otherwise it reports to one through a file (5.2). `sessionsShared` in
    `status --json` says whether it does, or null when the tool cannot say (10.1).
12. **Separate callers** are serialized only by the pick lock and the lease: launch within
    `leaseMinutes` or pick again.

13. **Commands for people, not callers:** `run`, `uninstall`, `remove`, `login` and `link` are for a
    person in their own terminal. `docs/CONTRACT.md` says so, and the skill file tells a user's
    Claude never to run them. In a chat shell `run` prints the command to type in a terminal and
    writes nothing. `share-sessions` is for a person too, in their own terminal or in the menu app
    (5.1).
14. **The MCP server:** `agent-balancer mcp` serves this contract to an MCP client as exactly two
    tools over newline-delimited JSON-RPC 2.0 on standard input and output. `status` answers with
    the document of `status --json --cached` without each account's `email` and `planTier`, each
    running session's `name` and each other engine account's `plan`, and starts no child process.
    An MCP answer goes into the client's model context, and so to that client's vendor: a Codex
    session that calls `status` would otherwise send the emails of Claude accounts to another
    vendor. `pick` is
    `pick --json --caller launcher` with the same inputs, run in the server's process and
    environment: the same lease, the same `picks.log` line and the same answer the command gives
    there, and a refusal comes back with `isError` true and the command's text. A launcher removes
    the protected families its own environment holds as well (4A.3 rule 3). The server never runs a recipe and has no launch tool and no
    config writer; it writes only what the pick and the status rebuild write, under
    `~/.agent-balancer/`, never a vendor home, a config file or another tool's settings.
    `agent-balancer mcp --print-config` only prints the setup lines for Claude Code and Codex.
    It answers the protocol revisions 2025-11-25, 2025-06-18 and 2024-11-05, but not 2025-03-26,
    whose servers must take batches, and a request that names another under `params._meta` gets
    -32022. Standard output carries only its replies, a line over 1 MiB is refused unread, and it
    exits when its input closes. `docs/CONTRACT.md` has the full form.
15. **Folder trust:** `agent-balancer trust ensure <label>`, run in the folder a session starts in,
    copies the folder's trust to the account from another one (5.8). Exit 0: the account trusts the
    folder. Exit 1: the command found no trust there or could not check it. It copies only an answer
    that a person gave Claude Code, and cannot stop another program that runs as the person (T28).
    `pick` does not check trust. A caller runs it between the pick and a `claude --bg` launch, which
    Claude Code 2.1.281 or later refuses in an untrusted folder where it cannot ask a person, or a
    `claude -p` launch, which never asks. Step 7 of the launcher in 5.2 says what a caller does on
    exit 1.

Notes for the caller's side: the caller's own policy must allow `--settings <launch file>` in a
typed line; its launch check must ask the supervisor the recipe points at, not the default one;
its messaging features must work with workers that can report only through a file when they sit in
a folder account that does not share its sessions; and a caller that itself runs on a token account
gets `backgroundOnly: true` on every pick, while one inside a folder account is offered only folder
accounts by a typed pick (4A.3).

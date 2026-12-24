# The agent-balancer contract

This page is what a caller can rely on without reading the source. A caller is a person who types
a launch line, a skill that tells Claude what to type, or a program that starts `claude` itself.
Fields and rules named here do not change within schema version 1. New fields may appear, so a
caller ignores fields it does not know.

## Pick before every launch

```
agent-balancer pick --json [--model <model>] [--settings '<your settings JSON>']
                    [--full-login] [--caller typed|launcher] [--exclude <label>] [--dry-run]
```

Use a command timeout of at least 90 seconds. `pick` can refresh stale readings for up to 45
seconds, wait up to 30 seconds for the pick lock and then check sign-ins again for up to 10 seconds.
At its end it waits up to 5 seconds for the status lock, or up to 30 seconds when it found a sign-in
rejected, and never past the 90 seconds.

### Exit codes

| Exit | Meaning | What the caller does |
|---|---|---|
| 0 | A recipe, or none with `--dry-run` | Apply the recipe. With `--dry-run` there is none: `env`, `args`, `launchPrefix`, `launchArgs` and `unsetEnv` are null, so launch nothing |
| 2 | Nothing fits | Do not launch. Leave the item waiting and show `reason` |
| 1 | No pick: a refused flag, refused settings, a busy lock or another error | Retry a `pick busy:` error as the rule below says; report any other error text. No lease was written, and a launch file stays only when the error names it: never use that file; the commands the error names are for a person in their own terminal |

Exit 1 with standard error starting `Error: pick busy:`, or an MCP error text starting
`pick busy:`, means another agent-balancer command held the pick lock past the 30-second wait,
and no lease or launch file was written; the status records what its probes found. Wait 10 seconds
and pick again with the same arguments. A command that changes an account can hold the lock while
that account's check finishes, up to about 5 minutes with the default timeouts, so stop and report
the text 5 minutes after the first busy answer. Report any other exit 1 text and do not retry it.

### Fields stable in schema version 1

| Field | Type | Notes |
|---|---|---|
| `schemaVersion` | number | `1` |
| `label` | string or null | The chosen account, null when nothing fits |
| `reason` | string | In every answer. The text is informational |
| `env` | object of strings or null | Exit 0: an object, possibly empty; null with `--dry-run`. Exit 2: null |
| `args` | list of strings or null | Exit 0: always `--settings` and a path; null with `--dry-run`. Exit 2: null |
| `launchPrefix` | string or null | Typed form. A literal, possibly empty. Null under `--caller launcher` and with `--dry-run` |
| `launchArgs` | string or null | Typed form. A literal. Null under `--caller launcher` and with `--dry-run` |
| `unsetEnv` | list of strings or null | A list under `--caller launcher`; null otherwise, at exit 2 and with `--dry-run` |
| `backgroundOnly` | boolean | When true, a typed line must be a `claude --bg` launch |
| `candidates` | list | Each entry has `label` and `eligible` (stable) and `reason` (informational) |
| `model` | string | The model you asked for. Informational |
| `pickedAt` | string | When the pick was made, as a UTC time. Informational |
| `dryRun` | boolean | Present, and true, only with `--dry-run`; absent otherwise |
| `warnings` | list of strings | Present only when the status rebuild at the end of the pick was skipped because another command holds the status lock; absent otherwise |

A recipe is returned only for an account that passed its checks at pick time.

When the status rebuild at the end of a pick is skipped because another command holds the status lock, the answer carries a `warnings` list with one line saying so, and the text form prints it as a `Warning:` line. A pick waits up to 5 seconds for that lock; a pick that found a sign-in rejected waits up to 30 seconds, because only that rebuild keeps the finding. Neither wait runs past the 90 seconds that a caller waits for a pick: it takes what is left of them after the checks, the probes and the pick lock. The key is absent otherwise, and the exit code and the other fields do not change. A failed rebuild carries no warning, and a pick that exits 1 carries none either.

`refresh` exits 1 and prints a line that names the file and the fix when the status rebuild at its end cannot write one, such as a locked `state/status.json` or an events file that is a folder, because the status is the purpose of a refresh. A pick stays silent in that case. It also exits 1 when a sign-in check fails or the service refuses a sign-in, but not for `plan_changed` or a login or folder account with no recorded email, which wait for your decision in the row. A usage check that fails for another reason still exits 1.

A typed pick offers a `login` or `token` account only where your own session is shown to run in
the default folder; from inside another folder it offers folder accounts, each with its own
`launchPrefix`, or exits 2. The `reason` of an exit 2 begins `No account has room.`, or
`No account could be checked.` when a check failed and no account was refused for its use, and
then, for a reply with no 5-hour usage, the step of running `agent-balancer status`; then
pick again later.

A folder account is offered only when its folder is shown to be its own: the sign-in must report
an absolute `configDirectory` that is that folder, and a missing or unclear report refuses the
account. A shared source that appeared after `link` also refuses it until `link --repair`. If repair
refuses, its message names the item to fix and the command to run again.
A damaged `links.json` (including a hook record with a malformed hash) stops `link` and `unlink`,
which write nothing and name the command that clears it. It also stops `share-sessions` and the
`remove` of a Claude Code folder account. `share-sessions <label> off` never says that an account
does not share from a file it cannot read. When the whole file cannot be read, the text also says
to end the chats of each account that shares, delete its `sessions` link and rename its earlier
folder back to `sessions`, since the tool no longer knows that link once the file is moved aside.
When several earlier folders are kept, the newest has the highest number: `sessions-before-sharing`
is the oldest, then `sessions-before-sharing-2` and up.

`configDir` is not a contract field. A caller never builds an account folder path from anything it
reads.
`status --json` shows `configDir` for people to read, not for a caller to use.

### Flags

- `--settings '<json>'`: your own settings for the session, as one JSON object. The tool checks
  them against an allowlist, merges them into the launch file and exits 1 with the offending key
  name, never its value, when they do not pass. A caller never passes `--settings` to `claude`.
  Only `env` and `crossSessionInbound` can pass, and `crossSessionInbound` only when a person added
  it to `launch.settingsKeys` in config.json. A name inside `env` passes only when a person listed
  it under `launch.envNames`. That list starts empty, so a new setup takes no `env` name at all. Any
  other key is refused with exit 1.
- `--full-login`: offer only accounts with a full login, for a session that needs claude.ai
  connectors, Remote Control or claude.ai skills.
- `--caller typed|launcher`: how the recipe is applied. The default is `typed`.
- `--exclude <label>`: leave that account out of this pick. Repeat the flag for more labels. Use
  it for a label your own check refused, or one whose worker just hit a limit. After a limit hit,
  leave the label out of every pick until the reset time that the worker's message names. When your
  labels leave a `--caller launcher` pick exactly one of the accounts it judges, open leases do not
  count against that account. Its own limits still do. This holds for a main account too, so several
  workers started on one reading can fill its 5-hour window. A pick that judges no Claude Code
  account, such as `--engine codex`, follows the same rule for the accounts it judges.
- `--dry-run`: decide only. It writes no lease and no launch file and returns no recipe. A dry run
  refuses a `claude` the tool refuses, as a pick does.
- `--model <name>`: the model the session starts with. Start `claude` with the same model, or leave
  `--model` out of both. A name with `fable` in it also needs room in the Fable allowance; a name
  with `opus`, `sonnet` or `haiku` in it is another model's. With no `--model`, or a name `pick`
  cannot place, such as `default` or `best`, the session may run a Fable model, so `pick` skips
  every account set to refuse Fable launches, does not check Fable room, and says so in `reason`.
  `pick` trusts the name: it does not read what a model name maps to. Some plans have a limit for
  Opus or Sonnet alone, and `pick` cannot see it. When a worker stops with
  `You've hit your Opus limit`, leave that label out for this model until the reset time in the
  message.

The main account refuses Fable launches unless
`agent-balancer config set <label> fable-launches true` allows them, and a pool account takes them
unless set to `false`. Upgrade note: a main account with no `fable` key in `config.json` used to
take Fable launches. It now takes no pick for a Fable model, and no pick with no `--model` or a
name `pick` cannot place, until that command sets it `true`, so such a pick exits 2 more often
when the pool is full.

## Pick across engines

```
agent-balancer pick --json --engine <engine> [--caller typed|launcher] [--dry-run]
agent-balancer pick --json --task <name> [--caller typed|launcher] [--exclude <label>]
```

`--engine` judges the accounts of one engine with the rules `pick` uses today. `--task` judges the
engines you listed for that task, which you set in your own terminal:

```
agent-balancer config set task.review claude,codex
```

An engine can win only when an account of it was added and, with `--task`, when the task lists it.
An unknown engine, an unknown task, and both flags together exit 1. An engine with no account
gives exit 2 and a `reason` that says it is off. Antigravity is judged only for a task that lists
it, so `--engine antigravity` exits 1. Without either flag the pick is the one above: schema
version 1, and it never offers an account of another engine.

With either flag the answer is schema version 2, and `schemaVersion` is `2`. It holds every field of
schema version 1 and these.

| Field | Type | Notes |
|---|---|---|
| `engine` | string or null | The engine of the chosen account. Null when nothing fits |
| `program` | string or null | The program to start: not `claude` for another engine. Null when nothing fits and with `--dry-run` |
| `candidates[].engine` | string | The engine of that account |

For another engine, `args` is the engine's own arguments and never carries `--settings`, `env` holds
at most that engine's home variable, and `unsetEnv` names every account home variable
(`CLAUDE_CONFIG_DIR`, `CODEX_HOME`) and that engine's own keys, less a name the recipe sets: for
Codex, `OPENAI_API_KEY` and `CODEX_API_KEY`. It never names another vendor's key, such as
`GEMINI_API_KEY`, `GOOGLE_API_KEY` or `XAI_API_KEY` for Codex, since that key cannot choose the
account. A `claude` recipe keeps all five of those keys too, and its `unsetEnv` also names
`CODEX_HOME` and every credential and sign-in name the tool lists by name, whatever any
environment holds. Typed form: `launchPrefix` is the engine's own literal,
empty when it has none, after the engine's home variable when the recipe sets one, as a Claude Code
folder account's carries its own (for a Codex folder account `CODEX_HOME='<folder>' `, so the line
never starts the default account), `launchArgs` is the engine's own literal argument string, and
`backgroundOnly` is false, since no other engine has a `claude --bg` form. A typed line cannot
remove a variable, so while your shell holds that engine's home variable or one of its own keys
(for Codex `CODEX_HOME`, `OPENAI_API_KEY` or `CODEX_API_KEY`), a typed pick skips its accounts with
a `reason` that names the variable; another vendor's key skips nothing. Under `--caller launcher`,
`launchPrefix` and `launchArgs` stay null, as they are today.

The pick orders the engines by what each vendor reports the same way, the time of the weekly reset.
An account whose 5-hour use is known goes first, then the soonest weekly expiry to the minute (a
weekly window with no reset time goes last), then your order for the task. Inside one engine the
rules are today's: most room, then registry order. A percent never ranks one engine against another.
No recipe is given for an account whose reading is missing, stale, unreadable or past a reset,
that lacks a weekly window, that came from a program version outside the tested window, whose
sign-in is not `ok`, or whose vendor says ordinary use is closed, which counts as limited. A pick of
another engine never reads or spends the main account's reserve.

`status --json` gains two keys only while an account of another engine exists, so a setup of Claude
alone keeps the bytes it has. `accounts[]` stays the accounts of `claude`.

| Field | Type | Notes |
|---|---|---|
| `engines` | object | Each engine other than `claude` that has an account, with `accounts[]` |
| `engines.<engine>.accounts[].label` | string | The account's label |
| `engines.<engine>.accounts[].kind` | string | The account's kind |
| `engines.<engine>.accounts[].signIn` | string | `ok`, `signed_out` or `unknown` |
| `engines.<engine>.accounts[].windows` | list | The stored windows, in the shape of `accounts[].windows` |
| `engines.<engine>.accounts[].allowed` | boolean or null | Whether the vendor says ordinary use is allowed. Null when the engine does not say |
| `engines.<engine>.accounts[].limited` | object, only when set | A Codex window at or past `picker.limitedAtPercent`: `window` (`weekly` or `fiveHour`) and `resetsAt`. Absent when no window is |
| `engines.<engine>.accounts[].plan` | string or null | The plan the account is expected to hold |
| `engines.<engine>.accounts[].vendorVersion` | string or null | The program version of the reading |
| `engines.<engine>.accounts[].unavailable` | object or null | Null, or a `code` and the `command` that mends it |
| `engines.<engine>.accounts[].modelGroup` | string or null | Antigravity only: the model group whose windows `windows` holds, null when none can be judged |
| `engines.<engine>.accounts[].modelGroups` | list | Antigravity only: each model group of the reading, with `name` and its `windows` |
| `tasks` | object | The engines each task lists, in order |

### Engines and sources

Accounts can be added for the engines `claude` and `codex`, and Codex is being tested. Each engine's
usage is read only through its documented source: the one-turn probe for `claude`, and the rate
limits that `codex app-server` reports (`account/rateLimits/read`) for `codex`. Grok: not supported
yet, because xAI documents no machine-readable quota command. Antigravity: not verified with a real
account yet, off unless you turn it on, and waits for a tested agy version. Once one is recorded,
it is read only on your click. `add` refuses Grok, and
Antigravity while it is off (Antigravity accounts, below). The accounts are the person's own: a pick
chooses one account for one launch and never pools usage across accounts, and the tool never moves
a running task to another account.

### Codex accounts

```
agent-balancer add <label> --engine codex
```

adds your Codex account as a login account in Codex's own folder, which this tool never writes. Sign
in with Codex in your own terminal first. One such login account exists at a time; folder accounts,
below, can be added beside it. `refresh` reads its
two usage windows through `codex app-server` and nothing else: no session or log file is opened,
and Codex is never asked to refresh your sign-in. `status` shows one row for it after the rows of
`claude`:

```
cx [codex, login] sign-in ok week 34.0% 5h 12.0% resets Mon 9:00 AM
  limited: the vendor says ordinary use is closed
  unavailable no_reading: run agent-balancer refresh
```

The second line shows when Codex says ordinary use is closed, which counts as limited. A window at
or past `picker.limitedAtPercent` adds a line of its own, `limited (weekly) until <time>` or
`limited (fiveHour) until <time>`, with the later reset of the windows over the percent. Only `run`
records an event for it. The third shows when the account cannot be picked: `no_reading` (never
read, or the last read failed; `refresh` prints why), `signed_out` (the last read found it signed
out, within the age a reading counts for, and the next good read clears this; run `codex login`; for
a folder account, which signs in only in its own folder, `agent-balancer login <label>`),
`version_untested` (the program is outside the tested versions, or prints a version this tool cannot
read), `account_ended` (the end date of the account has passed; `config set <label> ends none`
clears it), `reading_stale` (the reading is older than a pick accepts, or a window of it has reset;
run `agent-balancer refresh`), `folder_unusable` (the folder of a folder account is missing or cannot
be used; `agent-balancer doctor` names why) or `unknown`. A failed read is `unavailable`: its stored
reading is removed and `pick` offers no recipe for it. The same fields are in
`engines.codex.accounts[]` of `status --json`. No account id, email or plan name of Codex is stored
anywhere.

```
agent-balancer add <label> --engine codex --kind folder
agent-balancer login <label>
agent-balancer logout <label>
```

gives a Codex account a folder of its own, `~/.agent-balancer/engines/codex/<label>`, private to you
(0700). The tool writes one file there, `config.toml`, at 0600, holding
`cli_auth_credentials_store = "file"` and nothing else, so Codex keeps that account's sign-in in
that folder. Every other file there is Codex's own, and the tool never opens, reads, copies or
deletes one, its sign-in included. The one exception is a temporary file that a stopped write of
`config.toml` left: the upkeep that `pick` and `refresh` run deletes it once it is stale and holds
only the start of that text. `add` refuses a folder that is already there and holds anything,
and one that is a link. Folder accounts can be added beside the login account and beside each other.
`login <label>` runs `codex login` in the folder with your terminal attached; any browser or window
it opens is Codex's own. `logout <label>` runs `codex logout` there and shows nothing it prints. Each
deletes the account's stored reading, so `pick` offers no recipe for it until `refresh` reads it
again, and neither starts anything in a chat shell. Every start of `codex` for the account (its read,
its launch, `login` and `logout`) sets `CODEX_HOME` to the folder, never leaves it out and never
points it at Codex's own folder; when the folder is missing, is a link or lacks the tool's
`config.toml`, nothing starts, and `pick` leaves the account out and names why, so another account
can still win. `status` shows the account as `<label> [codex, folder]`.

`remove <label>` first runs every check of the remove that needs no sign-out, so one that refuses
stops it before Codex starts. Then it runs `codex logout` in the folder and deletes the account's
stored reading, whatever Codex answered, so `pick` never offers the account on the sign-in before.
When Codex does not sign it out, `remove` keeps the account and its whole folder, exits 1 and says to
run it again. Once Codex has signed it out, `remove` deletes `config.toml` only while it is exactly
the file the tool wrote: a regular file of yours whose bytes are that one line and nothing else. It
opens no file of another size, reads with a limit one byte over the line, and checks that the name
is still the file it read, unchanged. It then moves the file to a new random name in the same
folder and deletes it there only while that name is still the same file holding the same line, so
a `config.toml` another program saves meanwhile stays. A file that fails that check moves back to
`config.toml` and stays. If another file took that name meanwhile, it stays under the random name,
and `remove` names both. If it cannot move back for another reason, such as a locked file, it stays
under the random name, and `remove` names that path. Then it deletes the folder once
nothing else is in it. A `config.toml` that holds anything else stays with the folder, and `remove`
names it; Codex's own files stay too, and `remove` names the folder that remains. A stop after the
sign-out says that Codex signed it out. When the folder is a link or lacks `config.toml`, Codex is
not started, the whole folder stays as it was, and `remove` says so and names it. `doctor` then
names each folder in `~/.agent-balancer/engines/codex` whose name can be a label and that no account
uses, with the steps to clear it: sign it out with `CODEX_HOME=<that folder> codex logout` while its
`config.toml` still holds that one line, or delete the folder yourself. It lists only the names there and never opens
anything in such a folder; only the upkeep that `pick` and `refresh` run deletes a stale temporary
file of the tool's there, as in an account's folder. `uninstall` never opens such a
folder and leaves it, as it leaves every account folder.

The Codex recipe that `pick` gives is the program `codex` and nothing else. `args` is empty, so
there is no `--settings`, and `env` is empty, since your account uses Codex's own default folder.
No key or token travels with it. `unsetEnv` names `CLAUDE_CONFIG_DIR`, `CODEX_HOME`,
`OPENAI_API_KEY` and `CODEX_API_KEY`, so a started program inherits no account home and no Codex
key; another vendor's key, such as `GEMINI_API_KEY`, is not named and passes. No recipe is given
while `codex` is missing from or refused in the folders this tool checks. A folder account's recipe
differs in one way: `env` holds `CODEX_HOME`, set to the account's folder, so `unsetEnv` does not
name it, and a typed pick's `launchPrefix` is `CODEX_HOME='<folder>' `.

```
agent-balancer run <label>
```

starts Codex in your own terminal, with the terminal attached, no argument and your environment
minus `OPENAI_API_KEY`, `CODEX_API_KEY`, every account home variable (`CLAUDE_CONFIG_DIR`,
`CODEX_HOME`) and Claude Code's protected group. Other names, such as `GEMINI_API_KEY`, pass, but
`USER` and `LOGNAME` hold your own user name, whatever your environment says. A folder account's run
then sets `CODEX_HOME` to its folder.
`run` takes no arguments for Codex, and a chat shell gets the line
to type and exits 1, as for Claude Code. When the session ends, `run` reads the account's usage
again, as `refresh` does, and records a `limited` event when the vendor says ordinary use is closed
or a window has reached `picker.limitedAtPercent`, and a `limit_cleared` event when the read after a
later `run` shows it open. `refresh` records neither. A failed read records nothing and does not
change the exit status, which is the one Codex gave. `agent-balancer run --print-command <label>`
prints `codex`, for a folder account `CODEX_HOME='<folder>' codex`, and starts nothing. It
refuses and exits 1 while your shell holds `CODEX_HOME`, `OPENAI_API_KEY` or `CODEX_API_KEY`, which
a typed line cannot remove; another vendor's key does not refuse it. A background read of a Codex
account waits as long as one of Claude Code does: a reading younger than
`picker.maxReadingAgeMinutes` is kept, unless one of its windows has reset. A pick of a Codex
account reads nothing: it uses a stored reading up to 75 minutes old with the defaults, and an
older one leaves the account out with the reason `reading is <n> minutes old`, which names
`agent-balancer refresh`.

When a task lists `claude` and another engine and only Claude is refused (hooks off, a stored login
name in the shell, or a `claude` program the tool refuses), `pick --task` leaves Claude out with
that reason and judges the other engines. A task that lists `claude` alone still exits 1.

### Antigravity accounts

Antigravity is not verified with a real account yet, and it is off unless you turn it on, in your
own terminal:

```
agent-balancer config set antigravity.enabled true
agent-balancer add <label> --engine antigravity --free-personal
agent-balancer refresh --engine antigravity
```

While it is off, which is the default, `add` refuses an Antigravity account with one line that names
the command above, `refresh --engine antigravity` and a task that lists it refuse the same way, and
`status`, `pick`, `doctor`, the menu and the MCP tools show nothing of it; nothing starts `agy`.
`config show` and `history` show the registry as it is stored, so they still list a stored
Antigravity account: `config show` its account and each task as written, `history` its label. Turning
it off again keeps its account in the registry and hides it the same way.

Once it is on, `add` makes one Antigravity account at most: a login account in Antigravity's own
profile, since no variable that moves the profile is documented. Add it only for your own free
personal Google account, never a work one: `--free-personal` is that confirmation, `add` records it
as `freePersonal` and refuses an account without it, and it refuses in a chat shell. Sign in with
Antigravity in your own terminal (`agy login`, which Google documents with `agy logout` at
antigravity.google/docs/cli/reference) first. The tool never opens, reads, copies or deletes
an Antigravity or Gemini sign-in file and never asks `agy` to refresh a sign-in.

No version of `agy` is tested yet, so nothing reads it yet: until a real-account test records a
tested version window in the engine table, `agent-balancer refresh --engine antigravity` and the
refresh button beside Antigravity in the menu, which runs it, refuse before anything starts, not
even `agy --version`: each prints the account's label and
`Antigravity waits for a tested agy version.` and exits 1. Once a window is recorded, its usage is
read only when you ask: with that button, or with that command in your own terminal; in a chat
shell the command refuses, as a consent command does. No timer, no background refresh, no plain
`refresh` and no `pick` reads it; a plain `refresh` names the account and says why. A read runs
`agy --version`, asks only a version inside the window for its usage, and then runs
`agy usage --json`, each with arguments from the engine table, the probe environment and no
profile variable, and both end within 30 seconds; a read that does not finish in time, or a
version outside the window, leaves no reading. Google documents the command's columns, not its
field names: one row per quota limit with the model group, the limit (`weekly` or `five_hour`),
how much is left and when it resets. The tool
reads one shape built from those columns, a list of rows that each hold exactly `model_group`,
`limit`, `remaining_percent` and `reset_time`, and a reply of any other shape is unavailable. No
real reply has confirmed that shape yet. Google documents no exit status, so any failed run reads
as signed out; Google says the command is not available with a Gemini API-key sign-in. A model
group name has no run of more than 16 letters, digits and underscores, so an account id given as
one reads as out of shape. Any failure leaves no reading, and `refresh` prints why
in the tool's own words: no email, account id or plan name that `agy` prints reaches any output or
file.

Each model group has its own 5-hour and weekly windows. `status --json` shows every group in
`engines.antigravity.accounts[].modelGroups`, and in `windows` the group a pick judges, named in
`modelGroup`: the one you name with `agent-balancer config set <label> model-group <name>`, or the
most used group, the one with the highest use in any window, while you name none
(`model-group none`). A named group the reading lacks judges none, so the account is not picked:
its row is `unavailable` with the code `model_group_missing` and the command
`agent-balancer config set <label> model-group none`.
`status` prints that group on a line under the row, as here once a tested version is read:

```
ag [antigravity, login] sign-in ok week 34.0% 5h 12.0% resets Mon 9:00 AM
  model group: Gemini models
```

Until a version is tested, its row in `status --json` is `unavailable` with the code
`no_tested_version` and the command `agent-balancer doctor`, which says that Antigravity waits for a
tested agy version, and the menu's row offers no refresh. Once one is, a signed-out row names
`agy login` and a row with no reading names `agent-balancer refresh --engine antigravity`.
Antigravity joins a pick only through a task that
lists it (`agent-balancer config set task.<name> antigravity`), and no version of `agy` is tested
yet, so until a real-account test records one, `pick` gives no recipe for it and says why in its
candidates. Its recipe will be the program `agy` and nothing else: no `args`, no `env`, and
`unsetEnv` names `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `GEMINI_API_KEY` and `GOOGLE_API_KEY`. `run`
does not start it.

## Apply the recipe

The caller applies the recipe the same way for every account and never branches on the account kind.
Your own flags carry the same `--model <model>` you gave `pick`, or none when you gave it none.

**A typing caller** types this as one literal line:

```
<launchPrefix>claude <your own flags> <launchArgs> '<prompt>'
```

Copy `launchPrefix` and `launchArgs` exactly. Never rebuild them, wrap the line in a script or use
a substitution.

**A launcher** is a program that starts `claude` itself. Ask for `--caller launcher`. Start
`claude` with your own environment, minus every name in `unsetEnv` and each name of the protected
families your environment holds, plus every entry of `env`, and with `args` after your own flags,
as an argument array. The protected families are every `ANTHROPIC_*` name, every `CLAUDE_CODE_*`
name but `CLAUDE_CODE_CHILD_SESSION`, `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` and, for an
editor's chat, `CLAUDE_CODE_ENTRYPOINT` with the exact value `claude-vscode`, and every
`CLAUDE_BG_*`, `CLAUDE_BRIDGE_*`, `CLAUDE_RUNNER_*`, `CCR_*` and `CLAUDE_LOCAL_OAUTH_*` name.
`unsetEnv` names every account home variable `env` does not set and every credential and sign-in
name the tool lists by name, whatever any environment holds, but any other family name only when the
environment `pick` runs in holds it, and the MCP `pick` runs in the server's.
Never paste any of it into a shell string. When your environment has no `USER`, or an empty one, set
it to your user name: without it, Claude Code calls a signed-in account signed out.

An editor sets two of the kept names:

- `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` turns file checkpoints on. Keep it: without it, "Rewind
  code" fails in the chat you start. `unsetEnv` never names it.
- `CLAUDE_CODE_ENTRYPOINT` says which kind of program starts the chat. Keep `CLAUDE_CODE_ENTRYPOINT`
  only in a chat that you start for the editor, as its process wrapper does, and only with the exact
  value `claude-vscode`. Without it, Claude Code records the chat as if a script had started it, and
  the Claude Code documentation says that the session picker and `claude --continue` leave such a
  chat out. With it, the managed settings of an organization may not load in the chat, as in a chat
  that the editor starts by itself.
  - `unsetEnv` names it when the environment `pick` runs in holds any other value. Your own value
    decides: when it is exactly `claude-vscode`, keep it in an editor's chat even when `unsetEnv`
    names it.
  - Remove it from a worker of your own, also when `unsetEnv` does not name it: a program that runs
    in the shell of an editor's chat can inherit the value, and Claude Code then records the worker
    as an editor's chat.

The tool checks only the `claude` it would start itself, the first of its fixed list that exists
(docs/ARCHITECTURE.md section 6.2), not the one your typed line or your launcher starts.

## Copy a folder's trust

```
agent-balancer trust ensure <label>
```

Claude Code keeps one list of trusted folders for the login account and the token accounts, and one
for each folder account. `pick` does not check them. From
version 2.1.281 on, a `claude --bg` launch that cannot ask a person stops in a folder its account does
not trust. A `claude -p` launch goes on there. Between the pick and the launch, run this command in
the folder the session starts in, with the `label` of the answer, and skip this command only when the
answer's `engine` is present and is not `claude`. It copies the trust that the person
gave the folder on another of their accounts. It takes no path, and the rule is the same inside a
Claude Code chat shell and outside one. For a launch with `claude --add-dir <folder>`, run it in each
added folder too: from 2.1.326 on, `claude --bg` refuses an added folder that the account does not
trust.

The exit code is the answer:

- **Exit 0:** the account trusts the folder. Launch.
- **Exit 1:** the command found no trust for the folder on the account, or could not check it.
  Standard error says why in one line. What you do depends on the session:
  - **Interactive session:** launch it anyway. Claude Code asks the person when it needs to.
  - **Session that a program starts with `claude --input-format stream-json`:** it asks nothing.
    Claude Code ignores the project's `permissions.allow` rules there, but the project's hooks,
    `env` values, key helper and MCP servers still run (seen with 2.1.354). Claude Code's own editor
    extension asks before it starts a chat. So launch it anyway when your program has asked the
    person, and otherwise only after an exit 0.
  - **`claude --bg` with Claude Code 2.1.281 or later:** launch it anyway. Claude Code checks trust
    itself: it asks for it first, or ends with `Workspace not trusted` where nobody can answer. Try
    another account only when it ends that way or refuses an added folder.
  - **`claude --bg` with an older version:** launch only after an exit 0. That version starts in a
    folder that nobody trusted and runs the project's hooks.
  - **`claude -p`:** try another account first, and launch only after an exit 0. It never asks and
    never stops: Claude Code's page on permissions says that it ignores the project's
    `permissions.allow` rules there, but that the project's hooks, `env` values and MCP servers still
    run.

To try another account, pick again with `--exclude <label>`, repeated for each refused label, and run
the command for the new account too. When that pick exits 2, start nothing more and show the person
the last line of `trust ensure`. With Claude Code older than 2.1.353, no account gets an exit 0, so try
no other one for a launch that needs it: start nothing and show the line. For more sessions in the
same folder, keep the refused labels: every pick reserves part of its account for
`picker.leaseMinutes` (10 minutes by default), launched or not. A lease that has ended still
counts until the account is read again.

When none of the accounts trusts the folder, the command records nothing. It copies only an answer
that a person gave Claude Code: they run `agent-balancer run <label>` in this folder once, for any of
their accounts, and accept Claude Code's question. After that the command copies the answer to each
account you name, so drop the refused labels. It cannot stop another program that runs as the person
from changing Claude Code's own list.

The command ends by itself, usually in under 2 seconds and always within 28. To wait less, send it the
terminate signal: it ends the program it started, then itself. Claude Code may be renewing the
account's sign-in at that moment, and a renewal that is cut off can sign the account out, so wait
when you can. Waiting is not always enough: 20 seconds after its start, the command itself ends a
Claude Code that still runs, and a renewal on a slow connection can take longer. Two calls for the
same account and folder run one after the other, so several launches at once are safe.

A worktree counts through its main checkout. A trusted folder above does not count for the command,
although Claude Code asks nothing in a plain folder below a trusted one, unless the project brings
something that needs an answer for that very folder, such as allow rules. So exit 1 does not always
mean that a session would ask. The command refuses the home folder, a folder above it, a repository
that holds the home folder, a folder that no longer exists and `~/.agent-balancer` with everything in
it. In the home folder, a folder above it and `~/.agent-balancer` it does so for every account, so try
no other one there. Claude Code never saves trust for the home folder, so start background sessions
from a project folder. Read the exit code, not the text of the line, but show the person each line.
One can ask them to take trust back, and no later call repeats it.

It works with Claude Code 2.1.353 and later 2.1 versions. With an older version it does nothing and
says so. With a newer version it copies nothing and says so, but it still exits 0 when the account
trusts the folder, so an update of Claude Code does not stop your launches there.

To see whether a tool has the command, run the tool with `help trust` and look for a line that starts
with `USAGE: agent-balancer trust`. A tool without it prints its main help there. The interface number
does not tell, because the menu app does not use the command.

## Never

- Pass your own `--settings` to `claude`. Give it to `pick`.
- Branch on the account kind.
- Open, copy, print or keep a launch file, or read anything else under `~/.agent-balancer/`.
- Build a folder or file path yourself.
- Reuse a recipe. One pick is one launch, within the lease window. A pick you did not launch needs
  no action: the lease ends by itself, and the next pick reads the account again.

## Check the launch

List the sessions in the environment you started the session with, and find the new one by its
session id. For a typed line, type `launchPrefix` in front of `claude agents --json --all`. A
launcher runs `claude agents --json --all` in the environment it built for `claude`, not in its
own. `--all` (Claude Code 2.1.169 or later) also lists a session that has finished, as a short
worker may have before the check. If a `claude --bg` session is missing there, the launch did not
land where the recipe pointed: stop launching onto that account and report it. A `claude -p`
session is on no list once it has ended, so a missing one says nothing about the account. A
`claude --bg` launch that ended for lack of trust is no such case:
[Copy a folder's trust](#copy-a-folders-trust)
says what to do.

Unless `accounts[].sessionsShared` is false for the account, the list may also hold sessions of
other accounts. A session you find there does not show where the launch landed, and the list of
another account leaves out that account's background sessions, so list in the environment the
session was started with. For a background session, `agent-balancer status --json --cached` does:
`inUse.sessions` of the account that runs its job names it by the first 8 characters of its id.

## Read state

`agent-balancer status --json --cached` reads saved readings only. It starts no child process and
spends no model call, so it is the form for every periodic read. Plain `status --json` may check
sign-in state. Only `refresh`, `pick` and a token account's `login` probe. The fields of
`status --json` that its schema documents are stable in version 1.

`status` exits 0 with the document, or exits 1 with no document when it cannot save. It exits 1 with
the line `status busy: another command is updating the status. Try again.` when another command
holds the history lock for more than 30 seconds. Nothing is wrong with the setup: wait a little and
read again. `signin-check` exits 1 with the same line in the same case.

`agent-balancer status --line` prints one line for a person's own status line
([GUIDE.md](GUIDE.md#show-it-in-your-status-line)) from the saved `state/status.json` alone, read
as the menu reads it. It rebuilds nothing, takes no lock, writes nothing and starts no child
process, so the line is as old as the last rebuild. A program reads
`agent-balancer status --json --cached` instead. The line has this shape:

```
$ agent-balancer status --line
next: personal week 47.0% 5h 9.0% | next for fable: lab
```

It holds the label of `next.all`, that account's weekly and five-hour `usedPercent` with one
decimal (`n/a` when there is none, and `0.0%` for a window whose `resetsAt` has passed, as the
choice of `next` counts it), then the label of `next.fable`. A null label shows as none,
with no use after it. When the readings of `next.all` are more than two hours old, counted from
its `readingsAge` plus the time since the file was saved, the line ends with
` | <n> h old`, with the whole hours of that age. It names an account by its label only, never by an email, token, account id
or plan. It exits 1 with no line when the file is missing, cannot be read, is newer than the tool
reads, has no `next`, or holds a label the tool could not have made, and when `--json` or
`--cached` comes with it.

A row's `readingsAge` is the age of its reading in seconds, null with no reading, and 0 for a
reading stamped in the future. A `main` account's row carries `reserve`, and `reserve.daysLeft` is
the days to the reset of its weekly window with one decimal, null when no reset time is stored or
that time has passed. The reserve is judged on the reading that `next` uses, in which a window whose
reset has passed counts as empty.

`next` counts the open picks of each account as `pick` does. A login or folder account whose probe
the service rejected is left out of `next`, while `pick` runs the sign-in check and takes the account
when the check passes, so `next` and `pick` can differ there.

A `folder` account's row also carries `signInCheck`: what the last sign-in check of that folder that
got an answer saw. `signed_in` is the expected account (a folder account with no email is never confirmed) signed in
in its own folder, `signed_out` is no account, `other_account` is another account in that folder,
and `not_confirmed` is an account signed in that the check could not place in that folder, or
could not confirm as the expected account because the sign-in reported no email. It is
null before the first such check and stays as it was after a check that got no answer; `login` and
`token` rows have no such key. The row shows one `error` code, and a higher one can hide
`wrong_account`, so read `signInCheck` for the folder's sign-in. `planTier` is null after any check
that did not place the expected account's sign-in. A check counts only for the account and email
it was made for: after an account's email changes, by `config set <label> email`, by an edit of
`config.json`, or by `remove` and `add` of the same label, its row has a null `planTier`, and a
null `signInCheck` where the last check saw `signed_in`, until a check of the new email. A `login`
account's `planTier` follows the same rule. These commands record a check: `status` (not
`status --cached`), `doctor`, `pick`, `run` (once it has written its launch file), `verify`, `refresh` (for
each `login` and `folder` account whose reading did not fail, every time it runs), `init`,
`login` for a folder account, `link <label>` (once its links are made), `signin-check`,
`config set <label> email` and `config set <label> plan`. `refresh` also probes again an account
whose five-hour or weekly reset time has passed, or whose sign-in a probe found rejected, as the
status records it, even when its reading is fresh. It does not probe an account whose last day is
over, and prints `<label>: not read: the account has ended` for it, unless you name it with
`--label`.
When a row's `login_rejected`
error names an `agent-balancer` command, it is one of these, to run once the account is signed in
again: `refresh`, or `login <label>` for a `folder` account, which signs the folder in itself.

A row also carries `noLimit`, a list of usage window names, as a person set it with `config set
<label> no-limit`: `["five_hour"]` says the account's plan has no 5-hour limit. The row has no key
for `no-limit none`, which says the plan has the limit and the tool does not guess, and none for
`no-limit auto`, the default that leaves the decision to the tool. While an account's reading holds
no 5-hour window and the plan is set or detected as having no limit, `pick` and `next` judge it on
its weekly use. A stored 5-hour window counts until a probe reply comes without it. That reply is
stored and the window goes when the person set `five_hour`, or when the tool detected the missing
limit of a pool account and another Claude account still shows a window at its last check; otherwise it is refused
with `check_failed`, and the error text names the command, with `<label>` for the account's label.

A pool account whose plan the tool detected as having no 5-hour limit also carries
`noLimitDetected`, the list `["five_hour"]`, and `noLimitDetectedSince`, the ISO 8601 time of the
first reading the decision counts. Other rows have neither key, and `noLimit` never shows a
detection. The tool works the decision out from the stored readings each time and writes nothing
to `config.json`. It takes the full readings of the account's current key and sign-in that are
newer than its last reading with a 5-hour window, none dated after now, and the plan has no
limit when the first is at least 3 days old, there are at least 12, and the weekly use rose by
at least 10 points over them. A reading with a window dated after now holds the decision back
until that time has passed. The first reading with a window, a new sign-in, another account
key or a changed plan ends it at once. A wrong guess costs one chat, which meets the limit, and
the next reading with a window ends the guess. A main account is never decided this way.

### Usage, sign-in state and settings in one document

`status --json` carries each account's usage windows, its sign-in state and the display settings,
so a caller reads one document. These fields are stable in schema version 1, and every field above
keeps its name and meaning:

| Field | Type | Notes |
|---|---|---|
| `accounts[].windows` | list | Every usage window of the account's stored reading, in this order: `five_hour`, `seven_day`, the Fable window `seven_day_overage_included`, then the rest by name. An account with no reading has an empty list. A caller never assumes a name is present |
| `accounts[].windows[].name` | string | The window's name as the reading stores it |
| `accounts[].windows[].usedPercent` | number or null | Percent used, 0 to 100 with one decimal. The type allows null, so handle it; an account with no reading has an empty `windows` list. For the Fable window it is a share of the Fable cap, as `fable.usedPercent` is |
| `accounts[].windows[].resetsAt` | string or null | ISO 8601 time the window resets, null when the reading holds none |
| `accounts[].windows[].readAt` | string or null | ISO 8601 time a reading last showed that window's value, so a refresh that finds the same use in the same window moves it. The type allows null, so handle it. A reading's age is `generatedAt` minus `readAt` |
| `accounts[].windows[].source` | string | `probe`, `app_server` or `usage_command`, the source of the reading |
| `accounts[].signIn` | object or null | Null when no end is known for the account's sign-in and the sign-in is not rejected or signed out |
| `accounts[].signIn.endsAt` | string or null | ISO 8601 time of the earliest end that Claude Code documents. Null only when `level` is `error` and no end is known |
| `accounts[].signIn.latestEndsAt` | string or null | The later end, when Claude Code documents a range. Null when no range is documented, and always null when `endsAt` is null |
| `accounts[].signIn.endsSource` | string or null | `auth-text`, `auth-json` or `token-estimate`. Null exactly when `endsAt` is null |
| `accounts[].signIn.level` | string | `ok`, `notice`, `warning` or `error`. It is `ok` when the account's own end, at the end of its last day, is not after `endsAt`, because the account is gone before the sign-in is. This does not apply to an ended or rejected sign-in, which keeps level `error` and its command |
| `accounts[].signIn.command` | string or null | The command to run, set whenever `level` is not `ok` |
| `accounts[].signIn.notifiedEndsAt` | string or null | ISO 8601 time of the notice key (`latestEndsAt`, or `endsAt` when that is null) of the sign-in the menu app last gave a notice for, as `agent-balancer signin-noted <label> --ends-at <instant>` recorded it. Null until a notice is recorded for the label, and after a change of the account's sign-in. It differs from the row's notice key once the sign-in's end moves |
| `accounts[].noLimitDetected` | array | Only on a pool row where the tool detected that the plan has no 5-hour limit: `["five_hour"]` |
| `accounts[].noLimitDetectedSince` | string | Only with `noLimitDetected`: ISO 8601 time of the first reading the decision counts |
| `accounts[].fiveHourSuggestion` | object or null | Null unless the tool suggests that this main account's plan has no 5-hour window |
| `accounts[].fiveHourSuggestion.since` | string | ISO 8601 time of the first reading of the span |
| `accounts[].fiveHourSuggestion.command` | string | The exact command to run |
| `accounts[].sessionsShared` | boolean or null | True while a folder account shares its sessions, so they and the sessions of your login account, your token accounts and any other account that shares can message each other. False for any other folder account. Null for a login or token account, whose sessions are in the default folder, and when the tool cannot say: it refuses the account's folder while `links.json` lists a sessions link for it, or `links.json` lists none while the account's `sessions` is a link. Do not read null as not shared |
| `settings` | object | The display settings |
| `settings.showFable` | boolean | The `menu.showFable` setting, false by default |
| `settings.limitedAtPercent` | number | The `picker.limitedAtPercent` setting, 95 by default. A usage bar turns critical at it or at 95, whichever is lower |
| `settings.maxReadingAgeMinutes` | number | The `picker.maxReadingAgeMinutes` setting, 15 by default. The menu marks a reading of another engine stale after this many minutes plus the engine's read interval, as a pick does |

The `windows` list holds every window the last probe stored: `five_hour`, `seven_day`, the Fable
window and up to 14 others. The Fable window is listed only while a probe has read it; the estimate that stands in for it is
not a window. `fiveHour`, `weekly` and `fable` stay as they were.

`signIn` follows one rule for `login`, `folder` and `token` accounts. For a `login` or `folder`
account, `endsAt` is the first date of the line "Sign-in ends: between <date> and <date>" that
`claude auth status --text` prints, as 00:00 UTC of that day, and `latestEndsAt` is
`loginExpiresAt`, the end `claude auth status --json` gives; `endsSource` is `auth-text`. When the
text has no such line or the line does not parse, `endsAt` is `loginExpiresAt`, `latestEndsAt` is
null and `endsSource` is `auth-json`. For a `token` account, `endsAt` is the token's creation
plus 365 days, the one-year life of `claude setup-token`, `latestEndsAt` is null and `endsSource`
is `token-estimate`. `loginExpiresAt` and `loginExpiresSource` keep their meaning: the later end,
and `auth` or `estimate`.

`level` is `error` once the time reaches `latestEndsAt` (`endsAt` when `latestEndsAt` is null), or
when Claude Code reports the sign-in ended or rejected. Otherwise it is `warning` from 3 days
before `endsAt`, `notice` from 14 days before, and `ok` before that. `command` is
`claude auth login` for a `login` account and `agent-balancer login <label>` for a `folder` or
`token` account. Run it in your own terminal; a caller never runs it. A level is worked out each
time the status is built, so `status --json --cached` moves it as the end nears, from the end it
last stored. `agent-balancer signin-check` checks every account's sign-in end again: it runs
`claude auth status` for each `login` and `folder` account, works out each `token` account's end
again, rebuilds the status and prints one line per account. It starts no usage probe, so it spends
no model call. A `signIn` is also present, with `level` `error`, its `command` and null `endsAt`,
`latestEndsAt` and `endsSource`, for a rejected or signed-out sign-in whose end was never read. So
`signIn` is null only when no end is known and the sign-in is not in error. `signin-check` exits 1
when `claude auth status` could not be run or read for any account, and says so on that account's
line; a signed-out answer is a finished check and exits 0. It also exits 1 when an uninstall removed
the setup while it ran. The line of an account whose folder
holds another account's sign-in says so, and the line of an ended account says it ended, with no
sign-in command.

`agent-balancer signin-noted <label> --ends-at <instant>` records `<instant>` as the notice key of
the sign-in a notice was given for. `--ends-at` is required and takes an ISO 8601 instant in the
form `status.json` writes. The command records that instant, the key the notice was for and not the
row's current one, and never lowers a later instant already stored for the label, unless the instant
is the key of the sign-in the account has now. It rebuilds the status and prints `<label>: sign-in
notice recorded for <yyyy-MM-dd>.` (UTC) on exit 0. It exits 1 with a plain line for a label no
account holds, and with the usage line for a missing or unreadable `--ends-at`, and then changes
nothing. It starts no `claude`, checks no sign-in and reads no credential, and it runs in a chat
shell like `refresh` and `signin-check`, since it changes no consent or account setting. The menu
app runs it after macOS takes a notice, so the app itself writes no file. A `login` account's rename
carries the record to the new label; a change of its sign-in, or its removal, drops it.

A sign-in's notice key is its `latestEndsAt`, or its `endsAt` when `latestEndsAt` is null: the
date both of Claude Code's sources agree on, so a failed `--text` read does not repeat a notice
and a new sign-in does. `notifiedEndsAt` holds the notice key of the sign-in the last notice was
given for, or null when none was. The menu app posts a notice when `level` is `warning` or `error`
and `notifiedEndsAt` differs from the row's notice key; a row with no end has no key and no notice,
and a row whose `state` is `ended` gets no notice.
The app runs `signin-check` once a day, tries again after an hour when a check fails, and never
runs one at the same time as its own refresh.

A row's `login_expiring` warning, and the `login_expiring` event, follow `signIn.endsAt` and show
while the level is `notice` or `warning`: "Login expires Dec 7." names the earliest end, even after
that day has passed and before the later end. With `endsSource` `auth-text` that is the day Claude
Code prints, in every time zone; otherwise it is the local day. Once the later end has passed, the text is
"Login ended Dec 7." with that date. A sign-in that Claude Code reports as ended or rejected shows
its own error on the row instead. The event is written once for each earliest end day.

`fiveHourSuggestion` is set for a main account whose stored readings span at least 7 days, none of
them carried a 5-hour window, and whose `noLimit` does not already list `five_hour` and whose person did not run `no-limit none`
(a row has no key for that, so a null field can mean it). A pool
account has none: the tool decides it. Its `since` is the
time of the first reading, and its `command` is
`agent-balancer config set <label> no-limit five_hour`. Nothing sets the limit for the user: the
text is advice, and a person who knows the plan has no 5-hour limit runs the command. A new email or a new token drops the account's reading, and the seven days then
start again from the first reading of the new sign-in. Stored
readings are pruned to `history.retentionDays` at most once a day, so a short retention can keep the
span under 7 days and the suggestion unset.

`settings.showFable` is the `menu.showFable` setting that the menu reads to show the Fable meter.
`agent-balancer config set menu.showFable true` turns it on, and `false` is the default. It does not
change the `fable` field.

`settings.limitedAtPercent` is the `picker.limitedAtPercent` setting: an account whose weekly or
5-hour use is at or above it counts as limited. The menu turns a usage bar critical at it or at 95,
whichever is lower, and warning from 80 below that, so a setting of 80 or less leaves no warning
band. The Fable bar keeps its own look. A status without the field, or with a value outside 1 to
100, reads as 95. A status without `settings.maxReadingAgeMinutes`, or with a value outside 1 to
10080, reads as 15.

## What changed

```
agent-balancer events --json [--after <cursor>] [--since <time>] [--label <label>]
                      [--type <type>] [--limit <n>]
agent-balancer history --json [--label <label>] [--since <time>] [--limit <n>]
```

`agent-balancer history --label <label>` and `agent-balancer events --label <label>` still answer for an account that you removed, because the tool keeps its readings and events until the history retention ends; they refuse only a label that no account and no stored line holds.

`events` is the record of state changes. Keep the `cursor` of each answer and pass it back as
`--after`. Call again at once while `more` is true. Treat `gap: true`, or a `recordId` you have not
seen, as a gap: read `status --json` once and carry on from the new `cursor`. A caller skips event
types it does not know. An event can come more than once, with a new `seq` and the same `label`,
`type`, `code`, `window`, `resetsAt` and `notBefore`: read each event as the state it reports for
its label, never as a count, so a repeat changes nothing. A `recovered` is followed, in the same
rebuild, by the `limited` or `limit_cleared` the error hid, so the label's last limit event says
whether it is limited. It is the one case of two state events for one account in one rebuild. A
limit that moves to another window or reset time, with or without an error between, writes no event
and keeps its start time: `status --json` names the limit it has now. All this holds for Claude Code
accounts. A Codex account gets a limit event only when an `agent-balancer run` of it ends, so its last
one can be old: read `engines.codex.accounts[]` in `status --json` instead. A new email or a new token
drops the old reading and writes no `limit_cleared`: read `status --json` after either. A limit that
version 1.4.0 or earlier hid behind an error can end with `recovered` alone: after an upgrade, read
`status --json` once the error is over. After a failed save an event can also be missing, and a
label's last event and `status --json` can disagree; either can be behind until the label's next
event, and `pick` decides from live checks and, for a token account, from the probe rejection that
`state/current.json` or `state/token-rejections.json` records. A rejection
that only the second holds, as after a `refresh` the menu ended or a clock set back, stays until
a probe stores a reading newer than it or a new token or sign-in comes, and `status --json` shows
that account's row as `login_rejected`. A `~/.agent-balancer/state/token-rejections.json` that
cannot be read, or that a newer version wrote, keeps every token account out of `pick`, as
`login rejected`, and of `run`; `status --json` (in `banner`), the menu, `agent-balancer status`
and `agent-balancer doctor` name it with its fix, which drops that version's records. `history` gives the readings over time, for a chart
or a burn-rate estimate. The fields of each answer that the schema documents are stable in
version 1.

## Information is not authority

Decide a launch from `pick`, never from `events`, `history` or an old `status`. A reading or an
event can be stale, and only `pick` applies the checks that gate a launch.

## Separate callers

Separate callers are serialized only by the pick lock and the lease. Launch within the lease
window or pick again.

## Serve status and pick over MCP

```
agent-balancer mcp
agent-balancer mcp --print-config
```

`agent-balancer mcp` is an MCP server for a client such as Claude Code or Codex. It speaks
newline-delimited JSON-RPC 2.0 on standard input and output: one message per line, and standard
output carries nothing but its replies. It answers one request at a time, in the order they come,
and exits 0 when its input closes. It opens no network socket and never runs a recipe. A pick runs
the same sign-in checks and usage probes the `pick` command runs, and the server starts no other
program. It lists exactly two tools:

- `status` takes no input. Its answer is the document `agent-balancer status --json --cached`
  prints, without each account's `email` and `planTier`, each running session's `name` and each
  other engine account's `plan`, built in the server's own process, so it starts no child
  process. The answer goes into the client's model context, and so to that client's vendor; the
  command itself still prints those fields.
- `pick` is the pick of `agent-balancer pick --json --caller launcher`, run in the server's own
  process and environment: the same lease, the same line in `picks.log` and, for the same inputs,
  the same answer the command gives there. Launch from it as a launcher does (above), removing the
  protected families your own environment holds as well. Each input is optional and is the value
  of one flag, and `--caller` is always `launcher`:
  - `model`: a string, as `--model`.
  - `settings`: a JSON object, the value `--settings` takes.
  - `fullLogin`: true or false, as `--full-login`.
  - `exclude`: a list of labels, as `--exclude`.
  - `dryRun`: true or false, as `--dry-run`.
  - `engine`: a string, as `--engine`.
  - `task`: a string, as `--task`.

A tool answers with a result whose `content` holds one `text` item: the JSON the list above names,
without its line break. When nothing fits, that text is the answer of exit 2, with a null `label`:
do not launch. Where the command exits 1, the result has `isError` true and its text is the
command's error message. The server never runs the recipe: apply it as "Apply the recipe" says,
or start its `program` as "Pick across engines" says, and pick again for the next launch. A pick
takes as long as the command, so give a tool call the same timeout of at least 90 seconds. Each
server is a separate caller: the pick lock and the lease serialize its picks with every other pick.
A running MCP server keeps the version it started with: after an upgrade, restart each chat or
client that uses it.

`agent-balancer mcp --print-config` prints the setup and writes nothing, so the tool never changes a
vendor's config file. Run the first line in your own terminal, and add the block to Codex's config
yourself:

```
# Claude Code: run this line in your own terminal.
claude mcp add --scope user agent-balancer -- /opt/homebrew/bin/agent-balancer mcp
# A folder account keeps its own list: run the line once more for each, with CLAUDE_CONFIG_DIR='<its folder>' in front.

# Codex: add these lines to ~/.codex/config.toml yourself.
[mcp_servers.agent-balancer]
command = "/opt/homebrew/bin/agent-balancer"
args = ["mcp"]
```

The path is the first of the tool's fixed paths, `/opt/homebrew/bin/agent-balancer` and
`/usr/local/bin/agent-balancer`, whose tool passes the test of a binary (docs/ARCHITECTURE.md
section 6.2), else the first. A path whose tool is refused is passed over.

The protocol: `initialize` answers with the revision the client asks for when it is 2025-11-25,
2025-06-18 or 2024-11-05, and with 2025-11-25 otherwise, and offers the `tools` capability. A
client that asks for 2025-03-26 gets 2025-11-25 too: that revision requires a server to take
batches, and this server refuses them. `ping` answers an empty result, and a notification gets no
reply. A request whose `params._meta` names, under `io.modelcontextprotocol/protocolVersion`, a
revision outside that list gets error -32022, "Unsupported protocol version", with the `supported`
revisions and the `requested` one in its `data`. An unknown method gets -32601; an unknown tool,
or an input the tool's schema does not allow, gets -32602; a line that is not JSON, or that nests
arrays or objects more than 64 deep, gets -32700; and a line longer than 1048576 bytes, a batch or
another message that is not one request object gets -32600. A response object from the client
that carries an id is ignored without a reply.

What the server writes is what the pick and the status rebuild write, under `~/.agent-balancer/`,
as the commands write it: never a vendor home, a config file or another tool's settings.

## Version and interface

```
agent-balancer --version
```

prints two lines: the release, such as `1.6.0`, then `interface 5`. The interface number names
the commands, keys and options the tool answers. It rises when a release adds one that the menu
app runs, and a later number keeps every call of an earlier one. A tool from before the number
prints only the release and counts as interface 1. Interface 2 adds `signin-check`,
`signin-noted` and `config set menu.showFable`. Interface 3 adds `pick --engine`, `pick --task`,
`refresh --engine`, `config set task.<name>`, the `engines` and `tasks` keys of `status --json` and
the `modelGroup` and `modelGroups` keys of its Antigravity rows. Interface 4 adds
`share-sessions` and the `sessionsShared` key of `status --json`. Interface 5 adds the `Plan digest:`
line that `link --dry-run` prints, the `--plan-digest` option of `link`, and
`config set <label> plan <plan>`. Interface 5 also carries, with no new number, the additive
`noLimitDetected` and `noLimitDetectedSince` keys of `status --json`, the `detectNoLimit` key of
`config.json` and `config set <label> no-limit auto`. A caller of 1.5.0 never sends `auto`, and
1.5.0 keeps a key of `config.json` that it does not know, so the way back needs no step. The
release alone cannot tell them
apart: 1.3.0 rc1 and later builds of 1.3.0 all print `1.3.0`.

The menu app checks the tool it found at launch and before each command it runs, and asks it for
its version once while the same file is at the path. When the tool speaks
an older interface than the app, the menu and the App Settings window show one notice, the same in
both: "The command line tool is out of date. Update it to use every feature:", then
`brew upgrade agent-balancer` with a Copy button, then both versions, such as "Tool 1.4.0 (interface
3), app 1.5.0 (interface 4).". The app does not run the calls that need the newer interface: the
Fable meter setting, the daily sign-in check, the record of a sign-in notice, Share sessions and
Stop sharing in Manage accounts (interface 4), and Share settings, Review hooks, Accept hooks and
Accept new plan in Manage accounts (interface 5). Its other calls run as before. A tool at the app's interface or a later one is never told to update.

When a failed command answers with the tool's own usage text, a line that is its parser's
`Usage: agent-balancer` line or that starts `Error: Usage:`, no screen shows that text. For a tool
the last check found below the app's interface, or did not judge, the app shows "The command line
tool is out of date. Update it to use every feature: brew upgrade agent-balancer" instead of that
text. A tool at the app's interface or a later one lacks no call, so for it the app shows "The
command line tool did not accept this command.", then "Run agent-balancer doctor in Terminal for
details." with a Copy button for `agent-balancer doctor`, then the same small line with both
versions, and gives no upgrade advice. It shows them where that text would have shown: in the menu's
refresh error, in the Manage accounts bar, and under the Show Fable meter checkbox in App Settings
in place of the line under it. The rule reads these forms wherever a line came from: `claude`'s own
`Usage: claude` line never counts, nor does a run that succeeded. Every other error shows as the
tool printed it.

A tool that gives no answer to `--version` within 2 seconds, an answer without a release on its
first line, or a line that starts with `interface` and that the app cannot read as `interface` and
a number, such as `interfaces 2`, is not judged, and its calls run. Such an answer is not kept:
the next command asks again. An answer that judged something stands while the same file is at the
path, and a replaced file is asked again at the next command.

## Commands for people

`run`, `uninstall`, `remove`, `login` and `link` are for a person in their own terminal. Inside a
Claude Code chat shell, each of them refuses before it starts a session or changes anything. Below a
Claude Code, Codex or Antigravity program that the tool recognizes, `uninstall`, `remove`, `login`
and `link` refuse too, but `run` does not look at the programs above it. A form that changes
nothing, such as `link --dry-run`, refuses the same way. A caller applies the recipe from `pick` and
does not use them, except `run <label> --report-limit` from a script's own terminal (see [Report a
limit hit after a run](#report-a-limit-hit-after-a-run)). In a chat shell `run` writes nothing,
starts nothing and prints the line to type in your own terminal, `agent-balancer run <label> --
<arguments>`, then exits 1. `uninstall` exits 0 once the removal is done or when there is nothing to
remove, and 1 when it refuses, stops, is not confirmed, could not check or delete a token file or a
temporary file that may hold a token, or leaves unopened an entry that may hold one: one named like
a token file or a launch folder in other letter case, or a link, a file, another user's folder or an
entry it cannot check where a label's launch folder belongs.

`run`, and `login` when it starts Claude Code or `codex login` for a folder account, start the
program with your terminal attached. When standard input is a terminal and `agent-balancer` is its
foreground job, the program's process group becomes the terminal's foreground group as soon as it
starts, so the program can set the terminal's mode and read keys, and Ctrl-C and Ctrl-\ reach the
program, not `agent-balancer`. When the program ends, `agent-balancer` takes the terminal back
before it prints or exits; an interrupt, terminate or hangup signal sent to `agent-balancer` itself
takes the terminal back first, then ends it as before. With no terminal, plain `run` ends on a
terminate or hangup signal only after the program has ended, and the program does not receive the
signal; with `--report-limit` both end at once. With input from a pipe or a file, or with
`agent-balancer` in the background, the start is as before, except that a Ctrl-C or Ctrl-\ that
reaches `agent-balancer` is sent on to the program, which `agent-balancer` goes on waiting for.
Ctrl-Z stops the program, and `agent-balancer` stops with it when a shell that controls jobs is
above it, so the shell gets the terminal back and typing fg goes on with the program. With no such
shell, `agent-balancer` continues the program at once, so Ctrl-Z changes nothing.

Before it starts Claude Code, `run` copies the folder's trust to the account, as `trust ensure` does
(see [Copy a folder's trust](#copy-a-folders-trust)). No failure of the copy stops the start. When
standard output is a terminal, `run` first prints at most one line, with what it copied or why it
could not. Otherwise it adds nothing to the output of the session. When `run` refuses to start after
the copy, its error ends with what the copy changed.

### Report a limit hit after a run

```
agent-balancer run <label> --report-limit [-- <program arguments>]
```

starts the program as `run` does and waits for it. The recipe, the environment, the folder's trust,
the lease and the terminal's hand-over are those of `run` without the option; its signals are not,
see below. When the program has ended, `run` reads the account's usage once, through the source that
its engine's entry in the engine table names: for a Claude Code account the plain probe, forced, for
this one account and without the Fable probe, and for a Codex account the read that `run` makes
after a Codex session. The reading, its event and the status are kept as after every read. A limit
is hit by the rule that the status uses for `limited`, and for Codex also when the vendor says
ordinary use is closed. Without the option `run` reads nothing and prints nothing more than before.

Then `run` prints one line on standard error, after the last output of the program, and nothing on
standard output, which belongs to the program. The line has one of three forms:

```
limit: hit <label> <window> resets <time> (program exit <status>)
limit: none <label> (program exit <status>)
limit: unknown <label> (program exit <status>): <reason>
```

For example, `limit: hit work five_hour resets 2026-12-22T18:00:00Z (program exit 1)`, `limit: none work (program exit 0)` and `limit: unknown work (program exit 0): the read failed`.

- `<window>` is `five_hour` or `seven_day`, the window that is hit and resets later when both are,
  or `usage` when the vendor says ordinary use is closed without naming a window.
- `<time>` is the reset time in UTC, written `yyyy-MM-ddTHH:mm:ssZ`, or `unknown`.
- `<status>` is the exit status of the program, or 128 plus the signal number when a signal ended
  it, as `run` tells it without the option.
- `<reason>` is one of `the read failed`, `the read timed out`, `the read was interrupted` and
  `no reading was made`.

The line holds the label, the window name, the time in UTC and the exit status, and no email, no
text of the vendor and no path. It is the last line of standard error, so read the last line that
begins `limit:`: the program may print one of that form itself.

The exit status of `run --report-limit` is 75 when a limit is hit, whatever the exit status of the
program was; the line holds that status. Otherwise it is the exit status of the program, as without the
option. `unknown` never becomes `none` and keeps the exit status of the program. No other status of
`run` or of `pick` means 75, which is `EX_TEMPFAIL` of sysexits. A program may also exit 75 by
itself, so read the line and not the status alone.

The read after the program ends has a deadline of its own, the probe timeout plus 5 seconds, which
is 65 seconds by default and no more than one account's check takes in a refresh. When it passes,
the line says `unknown` with `the read timed out`. A `claude` that is renewing its sign-in at the
deadline gets up to 22 more seconds to save it, so the line can follow the deadline by that long.
Ctrl-C during the read ends it at once with `the read was interrupted`. The program has no deadline.
With `--report-limit` the program never outlives `agent-balancer`: the terminate or hangup signal sent
to `agent-balancer` ends the program and the programs it started within 2 seconds, then ends
`agent-balancer` as the signal does, with no line. Plain `run` does not end the program on that
signal: it leaves the program to the terminal's own hangup.

`run --report-limit` never restarts the task, never moves it to another account, never starts a
second program, never reads a vendor's session, log or transcript file and never looks at the output of the
program. It refuses with a plain text, starts nothing and exits 1 together with `--print-command`,
which waits for nothing, and for an engine that is read only on a click, such as Antigravity. In a chat
shell it keeps the rules of `run`: it prints the line to type, `agent-balancer run <label>
--report-limit`, and exits 1.

Applying a link change (`link`, `link --repair`, `link --accept-source-change`, `unlink`) also needs a
person at an interactive terminal who types the label (or `accept`) back. Input from a pipe is
refused before the prompt and nothing changes; `link --dry-run` needs no interactive terminal, but
it still refuses inside a chat shell.

`link <label>`, `link <label> --repair` and `link --accept-source-change`, with or without `--all`,
print their plan with `--dry-run` and end it with the line `Plan digest: ` and 64 hexadecimal
digits. The menu app applies that plan, from the Manage accounts window after the person confirmed
the list and with no terminal, when it gives the digest back with `--plan-digest <digest>`. The tool
works out the plan again under its lock, right before the change. It applies the plan only while the
digest still stands for it, and for any difference it changes nothing and prints "The list changed
after you saw it, so nothing was changed. Open it again." The digest covers the label, the account
behind it, every link and target and the hooks, and not the time stamp of the settings file. `link
<label>` uses the saved settings check and never opens the file, so a file written again since the
list stops it until a reader saves a new check, which the window does right before it gives the
digest back. The list names each hook by its event, its matcher and a short hash, never by its
command. The option counts only when the menu app started the tool itself and no Claude Code, Codex
or Antigravity program is above it. In a chat shell, and below a chat program, it is refused like
every other form. In a terminal each command still asks for the typed answer, also when a digest is
given, and `--yes` is no option.

`share-sessions` is for a person too, in their own terminal or with Share sessions and Stop sharing
in Manage accounts. A caller never runs it. It joins the chats of a Claude Code folder account to
those of your login account, your token accounts and any other account that shares, so that they
list and message each other, and it ends that:

```
agent-balancer share-sessions <label> on
agent-balancer share-sessions <label> off
```

In a terminal, `on` first says what the person agrees to, here for an account labelled `lab`: "Any
chat on lab, on your login account, on a token account and on any other account that shares can then
send instructions to any of the others. This includes a chat that skips permission prompts." Then it
asks for the label. Once sharing is on, it says this again, with "can now" in place of "can then".
`off` asks nothing. While another account still shares, it adds: "Chats on your login account, your
token accounts and any other account that shares still reach each other."

Its exit codes:

- **Exit 0:** sharing is on or off, as asked, whether or not it was before.
- **Exit 1:** refused, or not finished. Standard error says why. Nothing was changed, unless the
  text says what was.
- **Exit 64:** a wrong argument, such as a setting that is neither `on` nor `off`.

It refuses:

- in a Claude Code chat shell, and when a program that it recognizes as Claude Code, Codex or
  Antigravity started it, directly or through a program that still runs above it;
- when it cannot see which programs started it;
- without a terminal, unless the menu app started it;
- for a label that is no Claude Code folder account;
- while that account's folder is missing or the tool refuses it (the text names the fix);
- for `on`, while the default folder has no `sessions` folder that it can share, or what is at the
  account's `sessions` is neither a folder nor the tool's own link;
- while a session runs on the account or may run on it, or a session record cannot be read;
- while `links.json` cannot be read.

The text names each session by its kind and the first 8 characters of its id. `off` also exits 1
when the account's `sessions` is a link that `links.json` does not list, or one that took the place
of the tool's: it names that link and leaves it, and the account shares until the person ends its
chats and deletes the link.

`unlink` and `remove` take the link of an account that shares out and put its own `sessions` folder
back, so both refuse in the last two cases too. `uninstall` does the same and refuses while a
session runs on such an account or may; a record that it cannot read does not stop it.

A finished background session counts as running until its process ends, although the status no longer
shows it. For `on`, every live session listed in the account's own `sessions` folder counts as
running on the account.

The look at the programs that started the command is advisory. It is a guard against a chat that
acts in the ordinary way, not a security boundary. A program that runs as the user can detach from
its chat and type the label in a terminal of its own, run under the app's name, click in the app by
controlling the screen, or make the link with no command. A caller never does this for a user.

`remove <label>` of the main account also needs a person at an interactive terminal: with
standard input from a pipe it exits 1, changes nothing, and says to run
`agent-balancer remove <label>` in Terminal. Removing a pool account needs no interactive terminal,
but `remove` still refuses inside a chat shell. Every
command that saves `config.json` (`init`, `add`, `login`, `refresh`, `config set`,
`config set-main`, `config clear-main`, `remove`) saves it under the pick lock, so two at once
never save over each other, and a role change or a rename is seen by a `remove` that runs at the
same time. `remove` deletes the entry only while it is still the account it checked, and when
the label names another account by then it exits 1 and keeps it. A `remove` that waited while
another `remove` of the same label finished exits 0, as a rerun of a remove that stopped part
way does.

An account keeps one end marker. `config set <label> ends <date>` also clears its ending-soon
flag, `config set <label> ending-soon true` also clears its date, `config set <label> ends none`
clears both, and `ending-soon false` clears only the flag; each is one save. `add` refuses
`--ends` together with `--ending-soon` and writes nothing. A config saved earlier with both keeps
working, the date first, until the next change clears one.

An account whose plan changes shows `plan_changed`, whose text names the commands for a person but no
plan, and `pick` skips it until a person accepts the new plan in their own terminal with
`config set <label> plan <plan>`, where `<plan>` is the row's `planTier`. When the check read no
plan, the text names `config set <label> plan none` instead, which forgets the recorded plan so that
the next refresh records one; it works only after a check that stored `plan_changed` and read no
plan. While a probe's `check_failed` leaves `planTier` null,
`config show --emails` still prints the plan that the last sign-in check saw. The command exits 1
and changes nothing when that check saw another plan, no plan or another account, when the sign-in
was rejected, or when the plan has not changed. On success it exits 0 and deletes the account's
stored reading, so the next `pick` or `refresh` reads the account on its new plan. It names no plan
in its output. It refuses inside a chat shell, and nothing accepts a plan by itself.

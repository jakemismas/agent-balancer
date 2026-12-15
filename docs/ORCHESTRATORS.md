# Scripts and orchestrators

This page shows how a program that starts Claude Code sessions, such as a script, a scheduler or
an orchestrator that runs many workers, gets an account from agent-balancer before each launch.
[CONTRACT.md](CONTRACT.md) is the full contract.

The loop is short: ask `agent-balancer pick --json` for an account, read the exit code, and start
`claude` with the recipe in the answer. One pick is for one launch. [Start to finish](#start-to-finish)
shows the whole path with copyable examples.

## Before you start

- A person sets up the accounts once, in their own terminal: `agent-balancer init`,
  `agent-balancer add`, `agent-balancer login` and, for a folder account, `agent-balancer link`.
  See the [guide](GUIDE.md#first-five-minutes).
- Your program never runs `run`, `uninstall`, `remove`, `login` or `link`. They are for a person,
  and inside a Claude Code chat shell they refuse.

## Start to finish

An orchestrator that picks the account for each launch does three things, in this order. It never
ranks accounts itself: the tool decides, and one pick is for one launch.

1. Read state with `agent-balancer status --json --cached`. This is information for dashboards and
   schedulers, not the decision.
2. Pick with `agent-balancer pick --json --caller launcher --model <model>`. Read the exit code
   first, then the answer.
3. Launch `claude` with the recipe in the answer.

### Step 1: read state

```
agent-balancer status --json --cached
```

It reads saved readings only, starts no child process and spends no model call. Exit 0 prints the
document; any other exit is an error on standard error with nothing to parse, and the sketch below
skips the report and goes on to the pick. Exit 1 with the line `status busy: another command is
updating the status. Try again.` means another command holds the history lock: wait a little and
read again. An orchestrator relies on these fields, with the
contract's meaning:

| Field | Type | Notes |
|---|---|---|
| `accounts[].windows` | list | Every usage window of the account's stored reading. A caller never assumes a name is present |
| `accounts[].windows[].name` | string | The window's name as the reading stores it |
| `accounts[].windows[].usedPercent` | number or null | Percent used, 0 to 100 with one decimal. The type allows null, so handle it; an account with no reading has an empty `windows` list |
| `accounts[].windows[].resetsAt` | string or null | ISO 8601 time the window resets, null when the reading holds none |
| `accounts[].signIn` | object or null | Null when no end is known for the account's sign-in and the sign-in is not rejected or signed out |
| `accounts[].signIn.level` | string | `ok`, `notice`, `warning` or `error` |
| `accounts[].signIn.command` | string or null | The command to run, set whenever `level` is not `ok` |
| `settings.showFable` | boolean | The `menu.showFable` setting, false by default |

Do not decide a launch from this read: only `pick` applies the checks that gate one.

### Step 2: pick

```
agent-balancer pick --json --caller launcher --model opus
```

Give the command a timeout of at least 90 seconds. Read the exit code before anything else: 0 is a
recipe (none with `--dry-run`, so launch nothing then), 2 means nothing fits and you do not launch, and 1 is an error with no pick. The tables
below, [Read the exit code](#read-the-exit-code) and [Read the answer](#read-the-answer), have the
detail. At exit 0 and 2 the answer is JSON on standard output. An orchestrator relies on these
fields:

| Field | Type | Notes |
|---|---|---|
| `label` | string or null | The chosen account, null when nothing fits |
| `reason` | string | In every answer. The text is informational |
| `env` | object of strings or null | Exit 0: an object, possibly empty; null with `--dry-run`. Exit 2: null |
| `args` | list of strings or null | Exit 0: always `--settings` and a path; null with `--dry-run`. Exit 2: null |
| `unsetEnv` | list of strings or null | A list under `--caller launcher`; null otherwise, at exit 2 and with `--dry-run` |

### Step 3: launch

A program starts `claude` itself with the recipe: its own environment, minus every name in
`unsetEnv` and each name of the protected families it holds (see
[Launch Claude Code](#launch-claude-code)), plus every entry of `env`, and `args` after its own
flags, as an argument array. Use the same `--model` for `claude` as for `pick`.

`agent-balancer run <label>` is the other way to start Claude Code, and it is for a person in their
own terminal. It takes the label you give it and does not pick, so it never decides which account
to use. Inside a Claude Code chat shell it starts nothing: it prints the line to type in your own
terminal and exits 1. `agent-balancer run --print-command <label>` prints that line and starts
nothing.

### The whole path in Python

Copy this and change the model and the prompt. It reads state, picks, and launches only when the
pick exits 0.

```python
import json
import os
import subprocess

MODEL = "opus"

# Step 1: read state. It informs a dashboard; it does not decide.
read = None
try:
    read = subprocess.run(
        ["agent-balancer", "status", "--json", "--cached"],
        capture_output=True, text=True, timeout=60)
except subprocess.TimeoutExpired:
    print("No state report: the read timed out.")
if read is not None:
    if read.returncode != 0:
        print("No state report:", read.stderr.strip())
    else:
        for account in json.loads(read.stdout)["accounts"]:
            for window in account["windows"]:
                print(account["label"], window["name"], window["usedPercent"], window["resetsAt"])

# Step 2: pick, and read the exit code first.
try:
    done = subprocess.run(
        ["agent-balancer", "pick", "--json", "--caller", "launcher", "--model", MODEL],
        capture_output=True, text=True, timeout=120)
except subprocess.TimeoutExpired:
    raise SystemExit("The pick timed out. Nothing was launched.")
if done.returncode not in (0, 2):
    raise SystemExit(done.stderr.strip())
answer = json.loads(done.stdout)
if done.returncode == 2:
    raise SystemExit("No account has room: " + answer["reason"])

# Step 3: launch with the recipe in the answer, without the protected families either.
FAMILIES = ("ANTHROPIC_", "CLAUDE_CODE_", "CLAUDE_BG_", "CLAUDE_BRIDGE_", "CLAUDE_RUNNER_", "CCR_",
            "CLAUDE_LOCAL_OAUTH_")
def kept(name):
    family = name.startswith(FAMILIES) and name != "CLAUDE_CODE_CHILD_SESSION"
    return name not in answer["unsetEnv"] and not family
env = {name: value for name, value in os.environ.items() if kept(name)}
env.update(answer["env"])
subprocess.run(["claude", "-p", "--model", MODEL, *answer["args"], "Summarize the open issues"], env=env)
```

## Pick an account

A program that starts `claude` itself is a launcher. Ask for the launcher form:

```
agent-balancer pick --json --caller launcher --model <model>
```

Give the command a timeout of at least 90 seconds: `pick` can refresh stale readings for up to 45
seconds and wait up to 30 seconds for the pick lock.

| Flag | Use it to |
|---|---|
| `--caller launcher` | Say that your program starts `claude` itself, so the answer carries `unsetEnv`. The default, `typed`, is for a caller that types a command line. |
| `--model <model>` | Name the model the launch is for, and start `claude` with the same model. A name with `fable` in it also needs room in the Fable allowance. Without it, or with a name the tool cannot place, such as default or best, the pick leaves out every account set to refuse Fable launches. |
| `--full-login` | Get only accounts with a full login, for a session that needs claude.ai connectors, Remote Control or claude.ai skills. |
| `--exclude <label>` | Leave out an account your own check refused, or one whose worker just hit a limit. Repeat it for more labels. |
| `--settings '<json>'` | Pass your own settings for the session, as one JSON object. Never pass `--settings` to `claude` yourself. |
| `--dry-run` | Decide only. It writes no lease and no launch file and returns no recipe. It still refuses a `claude` the tool refuses, as a pick does, and exits 1. |

## Read the exit code

| Exit | Meaning | What your program does |
|---|---|---|
| 0 | A recipe, or none with `--dry-run` | Launch with the recipe. With `--dry-run` there is none, so launch nothing |
| 2 | Nothing fits | Do not launch. Leave the work waiting, show `reason` and pick again later |
| 1 | No pick: a refused flag, refused settings, a busy lock or another error | Report the error text. No lease was written, and a launch file stays only when the error names it: never use that file; the commands the error names are for a person in their own terminal |

Treat any other exit code as a failed call, like exit 1. At exit 0 and 2 the answer is JSON on
standard output; at exit 1 the error text is on standard error.

## Read the answer

A made-up answer for a folder account labeled `lab`:

```json
{
  "args" : [
    "--settings",
    "/Users/example/.agent-balancer/launch/lab/l-1a2b3c4d.json"
  ],
  "backgroundOnly" : false,
  "candidates" : [
    { "eligible" : false, "label" : "work", "reason" : "Limited until Thu 2:00 PM." },
    { "eligible" : true, "label" : "lab", "reason" : "Resets Wed 6:00 PM." }
  ],
  "env" : {
    "CLAUDE_CONFIG_DIR" : "/Users/example/.agent-balancer/accounts/lab/.claude"
  },
  "label" : "lab",
  "launchArgs" : null,
  "launchPrefix" : null,
  "model" : "opus",
  "pickedAt" : "2026-11-09T21:13:00Z",
  "reason" : "Soonest weekly reset: resets Wed 6:00 PM.",
  "schemaVersion" : 1,
  "unsetEnv" : [
    "CLAUDE_CODE_OAUTH_TOKEN",
    "ANTHROPIC_API_KEY",
    "ANTHROPIC_AUTH_TOKEN",
    "ANTHROPIC_BASE_URL",
    "CLAUDE_CODE_USE_BEDROCK",
    "CLAUDE_CODE_USE_VERTEX",
    "CLAUDE_CODE_USE_FOUNDRY",
    "CLAUDE_CODE_USE_MANTLE",
    "CLAUDE_SECURESTORAGE_CONFIG_DIR",
    "CLAUDE_CODE_CUSTOM_OAUTH_URL",
    "CLAUDE_CODE_SIMPLE",
    "CLAUDE_CODE_SAFE_MODE",
    "CLAUDE_CODE_PERSONAL_HOOKS_OFF",
    "CLAUDE_CODE_RESTRICTED",
    "CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG",
    "CLAUDE_CODE_MANAGED_SETTINGS_PATH",
    "CLAUDE_CODE_REMOTE_SETTINGS_PATH",
    "CLAUDE_CODE_MOCK_REMOTE_SETTINGS",
    "CLAUDE_JOB_DIR",
    "CLAUDE_PID",
    "CODEX_HOME",
    "AGENT_PROXY_AUTH_TOKEN",
    "ANTHROPIC_AWS_API_KEY",
    "ANTHROPIC_CONFIG_DIR",
    "ANTHROPIC_CUSTOM_HEADERS",
    "ANTHROPIC_FEDERATION_RULE_ID",
    "ANTHROPIC_FOUNDRY_API_KEY",
    "ANTHROPIC_FOUNDRY_AUTH_TOKEN",
    "ANTHROPIC_IDENTITY_TOKEN",
    "ANTHROPIC_IDENTITY_TOKEN_FILE",
    "ANTHROPIC_ORGANIZATION_ID",
    "ANTHROPIC_PROFILE",
    "ANTHROPIC_SCOPE",
    "ANTHROPIC_SERVICE_ACCOUNT_ID",
    "ANTHROPIC_UNIX_SOCKET",
    "ANTHROPIC_WORKSPACE_ID",
    "CCR_OAUTH_TOKEN_FILE",
    "CLAUDE_BG_AUTH_SNAPSHOT_PATH",
    "CLAUDE_BG_CLAIM_AUTH",
    "CLAUDE_BG_PTY_AUTH",
    "CLAUDE_BG_RV_AUTH",
    "CLAUDE_BG_SESSION_CREDENTIAL",
    "CLAUDE_BG_SOCKET_TOKENS_PATH",
    "CLAUDE_BRIDGE_BASE_URL",
    "CLAUDE_BRIDGE_OAUTH_TOKEN",
    "CLAUDE_BRIDGE_SESSION_INGRESS_URL",
    "CLAUDE_CODE_API_BASE_URL",
    "CLAUDE_CODE_FEDERATION_CACHE_DIR",
    "CLAUDE_CODE_GATEWAY_TOKEN",
    "CLAUDE_CODE_HOST_AUTH_ENV_VAR",
    "CLAUDE_CODE_HOST_CREDS_FILE",
    "CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST",
    "CLAUDE_CODE_SESSIONS_OAUTH_TOKEN",
    "CLAUDE_CODE_SESSION_ACCESS_TOKEN",
    "CLAUDE_ENV_FILE",
    "CLAUDE_LOCAL_OAUTH_API_BASE",
    "CLAUDE_LOCAL_OAUTH_APPS_BASE",
    "CLAUDE_LOCAL_OAUTH_CONSOLE_BASE",
    "CLAUDE_REMOTE_TOOLS_BRIDGE_URL",
    "CLAUDE_SESSION_INGRESS_TOKEN_FILE",
    "CLAUDE_TRUSTED_DEVICE_TOKEN",
    "USE_LOCAL_OAUTH",
    "USE_STAGING_OAUTH"
  ]
}
```

The fields a launcher relies on, stable in schema version 1:

| Field | What it holds |
|---|---|
| `schemaVersion` | `1` |
| `label` | The chosen account, or null when nothing fits |
| `reason` | Why, in every answer. Show it; do not parse it |
| `env` | Names and values to add to the environment of `claude`. Null at exit 2 and with `--dry-run` |
| `args` | Arguments to put after your own flags: always `--settings` and a path. Null at exit 2 and with `--dry-run` |
| `unsetEnv` | Names to remove from the environment of `claude`: a fixed list that never depends on an environment and names every account home variable, such as `CODEX_HOME`, and every credential and sign-in name the tool lists by name, plus each other protected name the environment `pick` runs in holds, less any name `env` sets. Remove the protected families your own environment holds as well (see Launch Claude Code). A list under `--caller launcher`; null at exit 2 and with `--dry-run` |
| `candidates` | One entry per account, with `label` and `eligible`, and a `reason` to show |

`launchPrefix`, `launchArgs` and `backgroundOnly` belong to the typed form below. Ignore fields you
do not know: new ones may appear within schema version 1.

## Launch Claude Code

Start `claude` with your own environment, minus every name in `unsetEnv` and each name of the
protected families your environment holds, plus every entry of `env`, and with `args` after your
own flags, as an argument array. The protected families are every `ANTHROPIC_*` name, every
`CLAUDE_CODE_*` name but `CLAUDE_CODE_CHILD_SESSION`, and every `CLAUDE_BG_*`, `CLAUDE_BRIDGE_*`,
`CLAUDE_RUNNER_*`, `CCR_*` and `CLAUDE_LOCAL_OAUTH_*` name. `unsetEnv` names a family name that the
tool does not list by name only when the environment `pick` runs in holds it, and the MCP server's
`pick` runs in the server's environment, not yours. Never paste any of it into a
shell string, and never branch on the account kind: the recipe is the same for every account. Your
own flags carry the same `--model` you gave `pick`.

The sketch in [Start to finish](#start-to-finish) launches this way.

Launch within the lease window, `picker.leaseMinutes` (10 minutes by default). A pick you did not
launch needs nothing: its lease lapses by itself. Never reuse a recipe; pick again for the next
launch.

After each launch, check that it landed, as [CONTRACT.md](CONTRACT.md#check-the-launch) says: if
its session is missing, stop launching onto that account and report it.

## When no account is free

Exit 2 means no account fits right now, and each entry of `candidates` says why. Do not launch,
and do not choose a label yourself:

1. Keep the work waiting and show `reason`.
2. Pick again later. `agent-balancer events --json --after <cursor>` tells you what changed since
   your last read, and `agent-balancer status --json --cached` shows each account's state and reset
   times.
3. When a worker hits a limit during a run, pick again with `--exclude` and that worker's label.

Decide a launch from `pick` only, never from `events`, `history` or an old `status`: only `pick`
applies the checks that gate a launch.

## Pick across engines

When a person has added accounts of more than one engine, ask for the engine or the task:

```
agent-balancer pick --json --caller launcher --task <name>
```

A person sets the task in their own terminal with `agent-balancer config set task.<name> claude,codex`.
The list is the person's order. Use `--engine <engine>` instead to judge one engine. The answer
holds every field above, with `schemaVersion` at `2`, and these.

| Field | What it holds |
|---|---|
| `engine` | The engine of the chosen account, or null when nothing fits |
| `program` | The program to start. Start this, never `claude`, when `engine` is not `claude`. Null when nothing fits and with `--dry-run` |
| `candidates` | Each entry also has the `engine` of the account |

Start `program` with `args` after your own flags, as an argument array. For another engine `args`
never carries `--settings`, `env` holds at most that engine's home variable, and `unsetEnv` lists
the account home variables and that engine's own keys the recipe does not set, so remove each from
the environment you pass.
Exit codes mean what they mean above. Exit 2 with a `reason` that says an engine is off means no
account of it was added. Without `--engine` or `--task`, `pick` answers as it did before and never
offers an account of another engine.

A Codex account is added by the person with `agent-balancer add <label> --engine codex` and read by
`agent-balancer refresh`. `pick --engine codex` offers it once a reading exists, and gives the program
`codex`, with empty `args` and `env`, so there is no `--settings` and no credential, and an
`unsetEnv` that names `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `OPENAI_API_KEY` and `CODEX_API_KEY`;
another vendor's key is not named. A Codex folder account, which the person adds with
`agent-balancer add <label> --engine codex --kind folder` and signs in with
`agent-balancer login <label>`, differs in one way: `env` holds `CODEX_HOME`, set to the account's
own folder, `unsetEnv` does not name it, and a typed `launchPrefix` sets it before `codex`. Apply
the recipe the same way for both, without branching on the kind. A failed read leaves no reading,
so `pick` gives exit 2 for it
until a refresh succeeds, and it gives exit 2 while `codex` is missing from or refused in the
folders this tool checks. `status --json` shows it under `engines.codex.accounts[]`. When a task
lists `claude` and `codex` and only Claude is refused, `pick --task` skips Claude with its reason
in `candidates` and offers the Codex account. A person starts it with
`agent-balancer run <label>`, which takes no arguments for Codex and reads its usage again when the
session ends.

The accounts are the person's own. A pick chooses one account for one launch and never pools usage
across accounts, and the tool never moves a running task to another account: a worker that hits a
limit stays on its account, and your next launch picks again. Each engine is read only through its
documented source: the probe for `claude`, and the rate limits that `codex app-server` reports for
`codex`, which is being tested. Grok: not supported yet, because xAI documents no machine-readable
quota command. Antigravity: not verified with a real account yet, off unless you turn it on, and
waits for a tested agy version. Once one is recorded, it is read only on your click. A pick never
reads it: it joins a pick only through a task the person lists it in (`--engine antigravity`
exits 1), and no recipe is given for it until a real-account test records a tested version. Until
then its row in `status --json` is unavailable, with `agent-balancer doctor` as its command, and
`refresh --engine antigravity` refuses before anything starts. While it is off, `status --json`,
`pick` and the MCP tools show nothing of it.

## Read state between launches

`agent-balancer status --json --cached` reads saved readings only. It starts no child process and
spends no model call, so use it for every periodic read. Plain `agent-balancer status --json` may
check sign-in state. `agent-balancer status --line` prints one line for a person's own status
line; a program does not parse it. For changes, keep the `cursor` of each
`agent-balancer events --json` answer and pass it back with `--after`.
[CONTRACT.md](CONTRACT.md#what-changed) has the rules.

### Usage, sign-in state and settings in one read

One `agent-balancer status --json --cached` answer holds all three, so a scheduler needs no other
call. A made-up row for a login account, cut to the fields below:

```json
{
  "accounts" : [
    {
      "fiveHourSuggestion" : null,
      "label" : "work",
      "planTier" : "max_20x",
      "signIn" : {
        "command" : "claude auth login",
        "endsAt" : "2026-12-20T00:00:00Z",
        "endsSource" : "auth-text",
        "latestEndsAt" : "2026-12-23T02:29:01Z",
        "level" : "notice"
      },
      "windows" : [
        { "name" : "five_hour", "readAt" : "2026-12-09T09:00:00Z", "resetsAt" : "2026-12-09T13:00:00Z", "source" : "probe", "usedPercent" : 18.0 },
        { "name" : "seven_day", "readAt" : "2026-12-09T09:00:00Z", "resetsAt" : "2026-12-12T02:00:00Z", "source" : "probe", "usedPercent" : 41.0 },
        { "name" : "seven_day_opus", "readAt" : "2026-12-09T09:00:00Z", "resetsAt" : "2026-12-12T02:00:00Z", "source" : "probe", "usedPercent" : 12.5 }
      ]
    }
  ],
  "settings" : { "showFable" : false }
}
```

- `windows` lists every usage window of the account, each with its percentage used, its reset time
  and when it was read, including windows the menu does not show. Look a window up by `name`, and
  never assume a name is there.
- `planTier` is the plan. It is null for a `token` account and when no sign-in check has placed it.
- `signIn` is null only when no end is known and the sign-in is not in error. A rejected or
  signed-out account with no end gets `level` `error`, its `command` and a null `endsAt`.
  Otherwise `endsAt` is the earliest end that Claude Code
  documents, and `level` is `ok`, `notice` (14 days before the end), `warning` (3 days before) or
  `error` (ended). While `level` is not `ok`, `command` is the command that signs the account in
  again. Tell a person to run it in their own terminal; never run it yourself.
- `fiveHourSuggestion` is null, or advice that an account whose readings never carried a 5-hour
  window may have none. A person decides: its `command` is theirs to run.
- `settings` holds the display settings. `showFable` is the `menu.showFable` setting.

A sketch in Python that lists the accounts needing a sign-in and the windows above 80 percent:

```python
import json
import subprocess

try:
    done = subprocess.run(
        ["agent-balancer", "status", "--json", "--cached"],
        capture_output=True, text=True, timeout=60)
except subprocess.TimeoutExpired:
    raise SystemExit("No state report: the read timed out.")
if done.returncode != 0:
    raise SystemExit("No state report: " + done.stderr.strip())
status = json.loads(done.stdout)
for account in status["accounts"]:
    sign_in = account["signIn"]
    if sign_in is not None and sign_in["level"] != "ok":
        print(account["label"], sign_in["level"], "run:", sign_in["command"])
    for window in account["windows"]:
        if window["usedPercent"] is not None and window["usedPercent"] >= 80:
            print(account["label"], window["name"], window["usedPercent"], window["resetsAt"])
```

`agent-balancer signin-check` checks every account's sign-in end again without a usage probe. Run
it, then read `status --json --cached`, when a level matters before the next refresh.

## Use the MCP server

An MCP client, such as Claude Code or Codex, can call `status` and `pick` as tools instead of
running the commands. `agent-balancer mcp` serves exactly these two tools over standard input and
output. A pick runs the same sign-in checks and usage probes the `pick` command runs, and the
server starts no other program. It never runs a recipe and writes only what the commands write,
under the tool's own folder. `agent-balancer mcp --print-config` prints the setup and writes
nothing: run the first line in your own terminal, and paste the block into Codex's config
yourself.

```
# Claude Code: run this line in your own terminal.
claude mcp add --scope user agent-balancer -- /opt/homebrew/bin/agent-balancer mcp

# Codex: add these lines to ~/.codex/config.toml yourself.
[mcp_servers.agent-balancer]
command = "/opt/homebrew/bin/agent-balancer"
args = ["mcp"]
```

- `status` takes no input. Its answer is the document of `agent-balancer status --json --cached`
  without any account's email or plan name and without the names of running sessions, since the
  answer goes into the client's model context, and so to that client's vendor. It starts no
  child process.
- `pick` is `agent-balancer pick --json --caller launcher` run in the server, with the same lease,
  the same line in the tool's pick log and, for the same inputs, the same answer the command gives
  in the server's environment. Launch from it as [Launch Claude Code](#launch-claude-code) says,
  so you remove the protected families your own environment holds too. Each input is
  optional and stands for one flag: `model` for `--model`, `settings` (a JSON object) for
  `--settings`, `fullLogin` for `--full-login`, `exclude` (a list of labels) for `--exclude`,
  `dryRun` for `--dry-run`, `engine` for `--engine` and `task` for `--task`.

The text of each answer is the JSON the list above names, so read it as the sections above say. A
null `label` is the command's exit 2: nothing fits, so do not launch. A refusal, the command's
exit 1, comes back with `isError` true and the command's error text. The server hands the recipe
back and never starts it: launch as [Launch Claude Code](#launch-claude-code) says, or start its
`program` as [Pick across engines](#pick-across-engines) says, and pick again for the next launch.
[CONTRACT.md](CONTRACT.md#serve-status-and-pick-over-mcp) has the protocol.

## A typed launch

A caller that types a command line, such as a Claude Code session that starts workers in a
terminal, uses the default `--caller typed` and types one literal line:

```
<launchPrefix>claude <your own flags> <launchArgs> '<prompt>'
```

Copy `launchPrefix` and `launchArgs` exactly; never rebuild them, wrap the line in a script or use
a substitution. When `backgroundOnly` is true, the line must be a `claude --bg` launch.

## Install the skill

The skill tells a Claude Code session how to read state, pick and launch by these rules. Homebrew
installs it with the tool. Link it into your skills folder yourself; the tool never writes inside
`~/.claude`:

```
mkdir -p ~/.claude/skills && ln -s "$(brew --prefix)/share/agent-balancer/skill/agent-balancer" ~/.claude/skills/agent-balancer
```

Once `agent-balancer link` has made its links, a folder account shares that skills folder. If
`~/.claude/skills` did not exist when you ran `agent-balancer link`, run
`agent-balancer link --repair <label>` for each folder account; until then `pick` skips it.

## Never

- Pass your own `--settings` to `claude`. Give it to `pick`.
- Branch on the account kind.
- Open, copy, print or keep a launch file, or read anything else under `~/.agent-balancer/`.
- Build a folder or file path yourself.
- Reuse a recipe.

---
name: agent-balancer
description: Use when you launch Claude Code sessions and want them spread across the user's subscription accounts; it reads account usage with agent-balancer and applies the launch recipe that agent-balancer pick returns.
---

# Launching on the right account

`agent-balancer` keeps one reading of each subscription account's usage and picks the account for
the next launch. You read from it and you apply what it returns. You never choose an account, and
you never open its files.

## Read state

Use `agent-balancer status --json --cached` for every read. It reads saved readings only, starts
no child process and spends no model call. Plain `agent-balancer status --json` may check sign-in
state and is slower. Never parse the menu bar app or the log files.

## Before every launch

1. Run `agent-balancer pick --json --model <model>` with a command timeout of at least 90 seconds,
   where `<model>` is the model your launch line starts. If your launch line names no model, leave
   `--model` out; `pick` then skips accounts set to refuse Fable launches. The main account
   refuses them unless the user ran `agent-balancer config set <label> fable-launches true`.
   When a program starts `claude` instead of a typed line, add `--caller launcher`.
2. Read the exit code.
   - Exit 0: a recipe. Go on to the next step.
   - Exit 2: nothing fits. Do not launch. Leave the work waiting and show `reason` to the user.
   - Exit 1: no pick. If standard error starts with `Error: pick busy:`, wait 10 seconds and pick
     again, for up to 5 minutes; otherwise report the error text and stop.
3. Before a `claude --bg` or `claude -p` launch, run `agent-balancer trust ensure <label>` in the
   folder the session starts in, with the `label` of the answer. For a launch with
   `claude --add-dir <folder>`, run it in each added folder too. It copies the trust that the user
   gave the folder on another of their accounts. An interactive session in a terminal does not need
   this step: Claude Code asks the user itself.
   - Exit 0: the account trusts the folder. Go on.
   - Exit 1 for `claude --bg`, when `claude` is 2.1.281 or later: go on. It checks trust itself. Try
     another account only when it ends with `Workspace not trusted` or refuses an added folder.
   - Exit 1 for `claude -p`, or for an older `claude --bg`: try another account first, and go on
     only after an exit 0. By Claude Code's own pages neither asks, and both run the project's
     hooks. When `claude` is older than 2.1.353, no account gets an exit 0, so try none.
   - To try another account, pick again with `--exclude <label>`, repeated for each refused label,
     and run the command for the new account too. When that pick exits 2, none is left. Keep the
     refused labels for more sessions in the same folder. Try none in the user's home folder or
     above it: the command exits 1 for every account there.
   - If `claude` asks for trust, or no account is left to try, start nothing more. Show the user
     that and the last line of `trust ensure`: only they can do what it says, such as run
     `agent-balancer run <label>` in this folder once, for any of their accounts, and accept Claude
     Code's question.
4. Apply `env` and `args` (or the typed strings) the same way for every account. Your own flags
   carry the same `--model <model>` you gave `pick`, or none when you gave it none.
   - Typing a line: type `<launchPrefix>claude <your own flags> <launchArgs> '<prompt>'` as one
     literal line. Copy `launchPrefix` and `launchArgs` exactly. Never rebuild them, never wrap
     the line in a script, never use a substitution. When `backgroundOnly` is true, the line must
     be a `claude --bg` launch.
   - Starting `claude` from a program, with the answer of a `--caller launcher` pick: start it with
     your own environment minus every name in `unsetEnv` and each name of the protected families
     your environment holds (every `ANTHROPIC_*` name, every `CLAUDE_CODE_*` name but
     `CLAUDE_CODE_CHILD_SESSION`, `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` and, for an editor's
     chat, `CLAUDE_CODE_ENTRYPOINT` with the exact value `claude-vscode`, and every `CLAUDE_BG_*`,
     `CLAUDE_BRIDGE_*`, `CLAUDE_RUNNER_*`, `CCR_*` and `CLAUDE_LOCAL_OAUTH_*` name), plus every
     entry of `env`, and put `args` after your own flags, as an argument array. Without the second
     kept name, "Rewind code" fails in an editor's chat. When your environment has no `USER`, or an
     empty one, set it to your user name: without it, Claude Code calls a signed-in account signed
     out.
   - `CLAUDE_CODE_ENTRYPOINT`: remove it from a worker of your own, also when `unsetEnv` does not
     name it. The shell of an editor's chat can hand it down, and Claude Code then records the
     worker as an editor's chat. Keep it only in a chat that you start for the editor. Your own
     value decides there: keep `claude-vscode` even when `unsetEnv` names the variable. Without it,
     Claude Code records the chat as if a script had started it, and the Claude Code documentation
     says that the session picker leaves such a chat out. With it, the managed settings of an
     organization may not load in the chat, as in a chat that the editor starts by itself.
5. One pick is for one launch, within a few minutes. If you did not launch, do nothing about it
   and pick again. Use `--exclude <label>` for a label your own check refused or one that just
   hit a limit. After a limit hit, leave the label out of every pick until the reset time that the
   worker's message names. Some plans have a limit for Opus or Sonnet alone, and `pick` cannot see
   it. When a worker stops with `You've hit your Opus limit`, leave that label out for this model
   until the reset time in the message.

## Rules

- Pass your own settings to `pick --settings '<json>'`. Never pass `--settings` to `claude`
  yourself. The recipe already adds the one `--settings` the session needs. Only `env` and
  `crossSessionInbound` can pass, and `crossSessionInbound` only when the user added it to
  `launch.settingsKeys`. A name inside `env` passes only when the user listed it under
  `launch.envNames`, which starts empty. Any other key is refused with exit 1.
- Never branch on the account `kind`. The recipe is the same for every account.
- Never open, copy, print or keep a launch file, and never read anything under
  `~/.agent-balancer/`.
- Never build a folder or file path yourself.
- When a session needs claude.ai connectors, Remote Control or claude.ai skills, run
  `agent-balancer pick --json --full-login --model <model>`. Accounts without a full login cannot
  give those.
- Information is not authority: decide a launch from `pick`, never from `status`, `events` or
  `history`.
- Run `agent-balancer events --json --after <cursor>` to learn what changed. Keep the `cursor`
  from each answer. While `more` is true, call again at once with the new cursor before you use
  the events. If `gap` is true or `recordId` is new, read `status --json --cached` once and
  carry on from the new cursor. An event can come more than once: read each one as the state it
  reports, never as a count. After a failed save an event can also be missing, and a label's last
  event and `status --json --cached` can disagree; either can be behind, and only `pick` decides.
- Never run `agent-balancer run`, `uninstall`, `remove`, `login`, `link` or `share-sessions`. They
  are for the user's own terminal. In a chat shell `run` only prints the line for the user to type.
- A script outside a chat shell may start its program with `agent-balancer run <label>
  --report-limit -- <arguments>`. It prints one `limit:` line on standard error and exits 75 when
  the account hit a limit. On 75, pick again for the next task with that label excluded; judge the
  cut-off task yourself, because `run` never restarts it or moves it.

The full contract is in `docs/CONTRACT.md` of the agent-balancer repository.

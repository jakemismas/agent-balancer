# agent-balancer

agent-balancer is a macOS menu bar app and command line tool for people with several Claude Code accounts or subscriptions who run into five-hour or weekly usage limits: it picks which account to use next.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/hero-dark.png">
  <img alt="The menu bar app open below its icon, with three made-up accounts and the next launch" src="docs/media/hero-light.png" width="429">
</picture>

*The menu with three made-up accounts.*

</div>

## How it works

- `agent-balancer refresh` reads usage only from each tool's documented source: a one-turn probe for
  Claude Code, and codex app-server rate limits for Codex (being tested). Grok: not supported yet,
  because xAI documents no machine-readable quota command. Antigravity: not verified with a real
  account yet, off unless you turn it on, and waits for a tested agy version.
- `agent-balancer pick` chooses the account whose unused room resets soonest. It is for your own
  accounts only, with no pooling of usage and no rollover: a running task stays on its account.
- The menu bar app shows the same state.

## Quick start

You need macOS 14 or later on Apple silicon, Homebrew, the GitHub CLI (signed in for the check),
Claude Code 2.1.169 or later signed in (2.1.268 for a folder account) and two or more Claude
accounts. Typed picks and folder accounts need a home folder whose path holds only
letters, digits, dots, hyphens and underscores.

1. Install the tool, download `AgentBalancerBar.zip` and check it.
   Homebrew 7 refuses an untrusted tap's formula, so trust it:

   ```
   brew tap jakemismas/tap
   brew trust --formula jakemismas/tap/agent-balancer
   brew install jakemismas/tap/agent-balancer
   gh release download --repo jakemismas/agent-balancer --pattern AgentBalancerBar.zip --clobber
   gh attestation verify AgentBalancerBar.zip --repo jakemismas/agent-balancer
   ```

2. Unzip it and drag `AgentBalancerBar.app` to Applications. The app is not notarized, so
   opening it takes [four steps](docs/GUIDE.md#install).
3. Register the signed-in account, then the others;
   `agent-balancer login <label>` opens the browser to approve as that account.

   ```
   agent-balancer init --label main
   agent-balancer refresh
   agent-balancer add personal
   agent-balancer login personal
   agent-balancer add lab
   agent-balancer login lab
   agent-balancer config set-main main
   agent-balancer refresh
   ```

4. For the pictured accounts, `agent-balancer status --cached` prints:

   ```text
   $ agent-balancer status --cached
   main [login, main] ok week 41.0% 5h 18.0% resets Tue 2:00 PM in use 0
   personal [token, pool] ok week 47.0% 5h 9.0% resets Sat 10:00 AM in use 0
   lab [token, pool] ok week 22.0% 5h 4.0% resets Sun 7:00 PM in use 0
   next: personal
   next for fable: lab
   ```

5. Launch the account on the next line of the status, for example `agent-balancer run personal`, or link the skill:

   ```
   mkdir -p ~/.claude/skills && ln -s "$(brew --prefix)/share/agent-balancer/skill/agent-balancer" ~/.claude/skills/agent-balancer
   ```

Upgrade with `brew upgrade agent-balancer` and the new zip. To uninstall, take the MCP entry and the skill link out, turn off Open at login in App Settings, choose Quit agent-balancer, run `agent-balancer uninstall` (twice if told), drag the app to the Trash, then `brew uninstall agent-balancer`. The
[guide](docs/GUIDE.md) covers the rest: where `claude` must be, privacy and limits.

## Engines

| Engine | Status | How usage is read |
|---|---|---|
| Claude Code | Works | A one-turn probe that reads the limits `claude` reports |
| Codex | Being tested | The rate limits that the Codex app server reports |
| Antigravity | Off until tested | Nothing is read until a tested agy version is recorded |
| Grok | Not supported yet | xAI documents no machine-readable quota command |

To add a Codex account, sign in with Codex in your own terminal, then run
`agent-balancer add work --engine codex` and `agent-balancer refresh`. To give Codex a folder of its
own, run `agent-balancer add work --engine codex --kind folder`, then `agent-balancer login work`.
The [guide](docs/GUIDE.md#tools-and-sources) has the details, Antigravity included.

## Pick and launch

`agent-balancer pick` skips accounts that are ended, limited or in error, and exits 2 when nothing
fits.

With a Codex account added, you can pick across engines:

```
agent-balancer pick --engine codex
agent-balancer config set task.review claude,codex
agent-balancer pick --task review
```

The engine flag judges one engine. A task lists the engines it may use, in your order. Start the account
with `agent-balancer run <label>`: it starts Claude Code or Codex on that account in your terminal.
Without the engine or task flag, a pick offers Claude accounts only.
[How it picks](docs/GUIDE.md#how-it-picks) has the rules.

## The app

With a Codex account, the menu groups accounts by engine, and an "Expiring soon" line names up to
two accounts whose weekly limit resets within a day with at least 20% left.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/manage-tokens-dark.png">
  <img alt="Manage accounts with made-up token accounts, one ending soon" src="docs/media/manage-tokens-light.png" width="752">
</picture>

*A token account: its usage, sign-in and end date.*

</div>

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/manage-folders-dark.png">
  <img alt="Manage accounts with made-up folder accounts, one ending soon" src="docs/media/manage-folders-light.png" width="752">
</picture>

*A folder account: its own folder, linked to your shared settings.*

</div>

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/menu-dark.png">
  <img alt="The menu with four made-up accounts, one limited and one whose sign-in was rejected" src="docs/media/menu-light.png" width="429">
</picture>

*A weekly limit and a rejected sign-in: the pick skips both.*

</div>

## MCP server

`agent-balancer mcp` serves two tools to an MCP client: status only
reads; pick holds an account for one launch. It never runs a recipe, and its status answer leaves
out emails and plan names.
`agent-balancer mcp --print-config` prints the setup lines and writes nothing: you run them yourself.
See [Use the MCP server](docs/ORCHESTRATORS.md#use-the-mcp-server).

## Status line

`agent-balancer status --line` prints one short line from the saved status: the next account and its
use. To show it in Claude Code, paste this into your own Claude Code settings:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/opt/homebrew/bin/agent-balancer status --line"
  }
}
```

The tool never writes this setting. The [guide](docs/GUIDE.md#show-it-in-your-status-line) covers keeping
a status line you already have and removing the setting when you uninstall.

## Privacy

- It never reads, copies or refreshes a sign-in, and it never reads the Keychain.
- It reads usage only from each tool's documented source.
- It has no telemetry and makes no network calls of its own.
- The only credential it keeps is a setup-token that you make yourself.

The [privacy section](docs/GUIDE.md#privacy) of the guide lists the rest.

## FAQ

**How do I use several Claude Code subscriptions on one Mac?** Add each account, then launch
the one `agent-balancer status` names next.

**What happens at a five-hour or weekly usage limit?** The pick skips the account until its window
resets.

**How does it switch accounts?** A token account uses a setup-token from `claude setup-token`; a
folder account, its own CLAUDE_CONFIG_DIR.

**Can a script or an orchestrator pick the account?** Yes: run `agent-balancer pick --json` before
each launch, and see [docs/ORCHESTRATORS.md](docs/ORCHESTRATORS.md).

**Where are the details?** See the [guide](docs/GUIDE.md) and the [contract](docs/CONTRACT.md), which lists the JSON fields and exit codes a caller can rely on.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and the [code of conduct](CODE_OF_CONDUCT.md); report
vulnerabilities as [SECURITY.md](SECURITY.md) describes.

## License

[MIT](LICENSE).

> agent-balancer is an independent project. It has no affiliation with Anthropic, and Anthropic does not endorse it. Claude and Claude Code are products of Anthropic.

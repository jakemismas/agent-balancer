# agent-balancer

agent-balancer is a macOS menu bar app and command line tool for people with several Claude Code accounts or subscriptions who run into five-hour or weekly usage limits: it picks which account to use next.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/hero-dark.png">
  <img alt="The menu bar app open below its icon, with three made-up accounts and the next launch" src="docs/media/hero-light.png" width="457">
</picture>

*The menu with three made-up accounts.*

</div>

## How it works

- `agent-balancer refresh` reads usage only from each tool's documented source: a one-turn probe for
  Claude Code, and codex app-server rate limits for Codex (being tested). Grok: not supported yet,
  because xAI documents no machine-readable quota command. Antigravity: not supported yet. Its usage
  command is documented, but its output is not, so it waits on a real-account test.
- `agent-balancer pick` chooses the account whose unused room resets soonest. It is for your own
  accounts only, with no pooling of usage and no rollover: a running task stays on its account.
- The menu bar app shows the same state.

## Quick start

You need macOS 14 or later on Apple silicon, the GitHub CLI (signed in for the check), Claude Code
signed in and two or more Claude accounts.

1. Install the tool, download `AgentBalancerBar.zip` and check it.
   Homebrew 7 refuses an untrusted tap's formula, so trust it:

   ```
   brew tap jakemismas/tap
   brew trust --formula jakemismas/tap/agent-balancer
   brew install jakemismas/tap/agent-balancer
   gh release download --repo jakemismas/agent-balancer --pattern AgentBalancerBar.zip
   gh attestation verify AgentBalancerBar.zip --repo jakemismas/agent-balancer
   ```

2. Unzip it and drag `AgentBalancerBar.app` to Applications; its first open takes
   [four steps](docs/GUIDE.md#install).
3. Register the signed-in account, then the others;
   `agent-balancer login <label>` opens the browser to approve as that account.

   ```
   agent-balancer init --label main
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

Upgrade with `brew upgrade agent-balancer` and the new zip. To uninstall, run
`agent-balancer uninstall`, turn off Open at login in App Settings, drag the app to the Trash, then `brew uninstall agent-balancer`. The
[guide](docs/GUIDE.md) covers the rest: where `claude` must be, privacy and limits.

## The app

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/manage-tokens-dark.png">
  <img alt="Manage accounts with made-up token accounts, one ending soon" src="docs/media/manage-tokens-light.png" width="752">
</picture>

*Manage accounts shows the `agent-balancer` command behind each change.*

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
  <img alt="The menu with four made-up accounts, one limited and one whose sign-in was rejected" src="docs/media/menu-light.png" width="441">
</picture>

*A weekly limit and a rejected sign-in: the pick skips both.*

</div>

## FAQ

**How do I use several Claude Code subscriptions on one Mac?** Add each account, then launch
the one `agent-balancer status` names next.

**What happens at a five-hour or weekly usage limit?** The pick skips the account until its window
resets.

**How does it switch accounts?** A token account uses a setup-token from `claude setup-token`; a
folder account, its own CLAUDE_CONFIG_DIR.

**Does it read my sign-ins?** No, nor the Keychain or any vendor's credential files.

**Can a script or an orchestrator pick the account?** Yes: run `agent-balancer pick --json` before
each launch, and see [docs/ORCHESTRATORS.md](docs/ORCHESTRATORS.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and the [code of conduct](CODE_OF_CONDUCT.md); report
vulnerabilities as [SECURITY.md](SECURITY.md) describes.

## License

[MIT](LICENSE).

> agent-balancer is an independent project. It has no affiliation with Anthropic, and Anthropic does not endorse it. Claude and Claude Code are products of Anthropic.

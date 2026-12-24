# Using agent-balancer

This guide holds what the [README](../README.md) leaves out: the first open of the app, the first
run, how folder trust follows you, how to share sessions between accounts, how the pick works, the
tools it reads, an optional handoff template, what the tool does not do, privacy, where tokens live,
its limits, where `claude` must be and uninstalling.

## Install

The [quick start](../README.md#quick-start) installs the command line tool with Homebrew and
downloads and checks the app. Homebrew installs a prebuilt tool, so your Mac needs no developer
tools. Homebrew 7 refuses an untrusted tap's formula, so tap, trust the one formula (not the whole
tap), then install:

```
brew tap jakemismas/tap
brew trust --formula jakemismas/tap/agent-balancer
brew install jakemismas/tap/agent-balancer
```

The app is ad hoc signed and not notarized, so macOS stops its first open. On macOS 14 that open
takes four steps (newer versions may word them differently):

1. Open the app. macOS says it cannot open it and shows only an OK button. Choose OK.
2. Open System Settings, then Privacy & Security. Under Security, below the line that says
   "AgentBalancerBar" was blocked from use, choose Open Anyway.
3. Enter an administrator's password when asked, and choose Modify Settings.
4. macOS asks whether you are sure you want to open it. Choose Open.

Do these four steps again after each upgrade until the app is notarized. Upgrade the tool with
`brew upgrade agent-balancer`, which works once the formula is trusted, and replace the app from the
new zip. Always do both: the app names an old tool only when that tool lacks a command the app runs,
not for every older version. A running MCP server keeps the version it started with: after an
upgrade, restart each chat or client that uses it. When the tool is out of date for the app, the
menu and App Settings say so, with that command to copy and both versions. Only a tool older than
1.3.0 also leaves the Show Fable meter setting in App Settings and the daily sign-in check off until
you upgrade it. From 1.3.0 on, both work.

## First five minutes

1. `agent-balancer init --label <label>` registers the account that Claude Code is signed in to.
   If your shell sets CLAUDE_CONFIG_DIR, `claude` uses that folder and `agent-balancer init` reads
   only `~/.claude`: start `claude` in a shell without the variable and sign in there first.
2. `agent-balancer refresh` reads its usage and `agent-balancer status` shows it. Open the app:
   your first account shows at once. Until an account is registered, the menu and Manage
   accounts show one setup step instead: register the signed-in account, with `agent-balancer init`
   and a Copy button. It goes once the first account is there and does not come back while any
   account is left: Add account... adds the others, and step 6 below chooses the main one. Until
   `agent-balancer init` has run, Manage accounts' plus button stays off.
3. Add each further account and sign it in. A token account is the default kind:

   ```
   agent-balancer add <label> [--ends YYYY-MM-DD | --ending-soon]
   agent-balancer login <label>
   ```

   An account keeps one end marker: its last day with
   `agent-balancer add <label> --ends YYYY-MM-DD` (a real day, today or later), ending soon with
   `agent-balancer add <label> --ending-soon` when the day is not known, or neither.
   For an account that exists already, run `agent-balancer config set <label> ends YYYY-MM-DD` or
   `agent-balancer config set <label> ending-soon true`, or use the Ends choice in Manage accounts.
   `agent-balancer login <label>` runs `claude setup-token` in Terminal, takes the token without
   showing it and saves it. Approve the token in the browser as the account you are adding: the
   tool does not check which account a token belongs to. When the terminal cuts the token at a
   line break, the command saves nothing and names `agent-balancer login <label> --paste`.
   `agent-balancer login <label> --paste` is the fallback: you run `claude setup-token` and paste
   the token at a prompt that does not echo it.
4. `agent-balancer status` shows the new account with its first reading.
5. For an account that needs your full login with connectors, add a folder account instead. Read
   the dry run's list of links, then apply it, typing the label back when asked, and sign the
   folder in:

   ```
   agent-balancer add <label> --kind folder --email <address>
   agent-balancer link <label> --dry-run
   agent-balancer link <label>
   agent-balancer login <label>
   ```

   What a folder account shares and keeps. `agent-balancer link` shares `settings.json`,
   `CLAUDE.md` and your skills, agents and commands folders. `agent-balancer link` also links your
   rules folder when the default folder has one. A missing rules link only brings a warning from
   `agent-balancer verify`, `agent-balancer doctor` and the account's row in the status and the
   menu, and the account stays in every pick. MCP
   servers do not carry over: add them in that folder. Your accounts share one settings file, so
   turning a plugin on or off in one account does it for all. Claude's notes, saved workflows,
   output styles and key bindings stay with each account, unless you linked them yourself. What
   every chat must know belongs in `CLAUDE.md`, which is shared.

   The dry run ends with a line that reads "Plan digest:" and 64 characters. The menu app gives
   that digest back with `agent-balancer link <label> --plan-digest <digest>` after you confirm
   the list in its Manage accounts window, and the tool then applies that plan and no other. If anything in the list changed, the tool changes nothing and says to
   open the list again. In your own terminal the digest does not replace the typed answer.

   In Manage accounts, Share settings (a step of the Add sheet, and a button on the account's
   panel) does the same: it lists what it will do, and nothing changes until you press its yes.
   If you edit or remove a hook in your default settings, every account, login, token and folder,
   stops until you accept the hooks as they are. The menu then shows a Review hooks button under
   its red banner. It opens the same kind of list, hook by hook, and Accept hooks records exactly
   that list. The `agent-balancer link --accept-source-change --all` command in Terminal does
   the same.

   `agent-balancer status` and the menu show the result of the last check of your default settings
   and never read the file. After you save a change, `agent-balancer status` can still say ok while
   `agent-balancer pick` already refuses, and after you restore the file it still shows the error
   until a later check. Any saved change, a permission as well as a hook, makes `agent-balancer run`
   refuse with "Settings changed since the last check" until `agent-balancer doctor`,
   `agent-balancer verify` or `agent-balancer pick` has checked the file again.

   **One account per folder, for good.** A folder stays on the account it was first signed in
   to. Saved thinking from current models works only in the account that produced it, and a
   chat that meets a second sign-in loses it (see
   [preserved thinking](https://platform.claude.com/docs/en/build-with-claude/preserved-thinking)).
   Never sign a different account into a folder that already has chats. Add a new folder for
   the new account instead. For a label that a removed account used, `agent-balancer add` checks the folder
   first: it refuses another email than the one signed in there, and it says so in its first line
   when the earlier folder and its chats are used again.
6. Choose the main account: `agent-balancer config set-main <label>`, or Add main role on the
   account's Role row in Manage accounts, protects the account you work on yourself. It adds the
   main role and never moves it: other main accounts keep theirs. No account is protected until
   you name one. Taking the role off again is `agent-balancer config clear-main <label>`, in
   Terminal only; a main account's Role row in Manage accounts shows that command with a Copy
   button.
7. Link the skill file into your skills folder so your own Claude knows how to pick an account.
   Run this yourself; the tool never writes inside `~/.claude`:

   ```
   mkdir -p ~/.claude/skills && ln -s "$(brew --prefix)/share/agent-balancer/skill/agent-balancer" ~/.claude/skills/agent-balancer
   ```

   If the default folder had no `CLAUDE.md` file, skills folder, agents folder or commands folder
   when you ran `agent-balancer link`, and you make one later, every linked folder account stops,
   because a chat there would start without your new instructions. For each folder account, run
   `agent-balancer link --repair <label>` in your own terminal, or press Repair on its panel in
   Manage accounts. Until then `agent-balancer pick` skips it, and `agent-balancer verify` says
   which item is not linked. The tool stops these accounts on purpose and does not turn the stop
   into a warning. If you move or remove one of those items from the default folder later, every
   linked folder account stops until it is back, and a repair drops the link to it, so the
   account needs a second repair after the item returns.

## Trust a folder once

Claude Code asks whether you trust a project folder, because a project can bring hooks, settings and
helpers that run on your Mac. Your login account and your token accounts share one list of trusted
folders, and each folder account has its own. Without help, every folder account you add asks again,
and from Claude Code 2.1.281 on a background session does not start in a folder that its account
does not trust.

The tool copies your answer from one account to another:

1. Run `agent-balancer run <label>` in this folder once, for any of your accounts, and accept Claude
   Code's question.
2. From then on, `agent-balancer run <label>` copies the trust to any other account before it starts
   Claude Code there. For a session you start another way, run `agent-balancer trust ensure <label>`
   in the folder first. A program that starts sessions for you can do the same.

When it cannot copy your answer, `agent-balancer trust ensure` says why in one line.
`agent-balancer run` does so on a terminal, except for a folder whose trust is never copied, or when
no other account has a list that can be asked. You can start Claude Code there all the same, and it
asks you if it needs to. From Claude Code 2.1.281 on, a background session asks for the trust first,
or ends with "Workspace not trusted" where nobody can answer. An older version starts it and runs
the project's hooks, so start none there. `claude -p` never asks and runs them too, so start it only
after `agent-balancer trust ensure` exits 0.

What one answer covers, by Claude Code's own rules:

- In a repository, it covers the whole repository and all its worktrees, also when you start in a
  subfolder, but no other repository inside it. A worktree counts through its main checkout.
- Outside a repository, it covers every folder below the one you accepted, except a repository in
  it. The hooks of those folders then run without a question. So accept the project's own folder, not
  one that holds many projects.

What the tool copies, and what it does not:

- It copies your answer for the folder you are in, or for the repository it is in. A trusted folder
  above it does not count for the tool, although Claude Code may ask nothing there.
- It copies the trust alone. What you answered with "don't ask again" is kept in the project's own
  folder, in `.claude/settings.local.json`, and so is your approval of a server in the project's
  `.mcp.json`. So those answers count on every account that trusts the folder.
- When none of your accounts trusts the folder, it copies nothing, and Claude Code asks you if it
  needs to.
- It never copies trust for your home folder, a folder above it, a repository that holds your home
  folder or `~/.agent-balancer`, with one exception: it does not recognize a home folder that is a
  linked worktree of another repository.
- Claude Code records the trust itself. The tool tells it that you accepted its question for this
  folder, which you did on another account, and never opens Claude Code's configuration file.
- It works with Claude Code 2.1.353 and later 2.1 versions. With an older version it does nothing and
  says so. With a newer version it copies nothing and says so, but a folder that the account trusts
  already goes on working.

**Take trust back on every account.** Removing it on one account is not enough: the next start on
that account copies it again from an account that still has it. Do this in your own terminal:

1. Start nothing in the folder until you are done. One start in between can bring the trust back.
2. Run `claude purge <folder> -i`. It covers your login account and every token account, which share
   one list. Claude Code goes through what it keeps for the project, one item at a time. Answer yes
   to the item named config, which holds the trust, a history of the project and its MCP servers:
   all three go. Answer no to the others to keep your transcripts.
3. Run the same command for each folder account, with the variable CLAUDE_CONFIG_DIR set to that
   account's folder, `~/.agent-balancer/accounts/<label>/.claude`.
4. Check every account the same way with `claude purge <folder> --dry-run`, which deletes nothing. No
   account may list a config item. An error that nothing matches the folder is fine too.

For a folder in a repository, name the repository's main checkout. Outside a repository, a trusted
folder above covers this one as well, so take that trust back the same way.

## Share sessions between accounts

A Claude Code chat can list your other sessions on this Mac and send them messages, but it finds
only those of its own configuration folder. Your login account and your token accounts use one
folder, so their chats reach each other. A folder account has a folder of its own, so its chats
reach only each other.

You can let a folder account join the others. Sharing is off until you turn it on, for one account
at a time. This is what you agree to, here for an account labelled lab: "Any chat on lab, on your
login account, on a token account and on any other account that shares can then send instructions to
any of the others. This includes a chat that skips permission prompts."

To share a folder account's sessions, open Manage accounts, select the account and press Share
sessions on its Shared sessions row. Its chats and those on your login account, your token accounts
and any other account that shares can then list and message each other. A sheet first says what that
allows and names the sessions to close, and one click on Share sessions there turns it on. Stop
sharing, on the same row, turns it off again. While a session still runs on the account, nothing
changes, and the bar at the bottom of the window names it. A background session that has finished
can keep its process for a while. It stops the change too, although the menu does not count it. When
the tool says that a session record cannot be read, `agent-balancer doctor` names the record.

In your own terminal, `agent-balancer share-sessions <label> on` says what sharing allows and asks
for the label, and `agent-balancer share-sessions <label> off` turns it off. When you turn it off
while another account still shares, the tool says who is left: "Chats on your login account, your
token accounts and any other account that shares still reach each other."

Claude Code decides which messages arrive, by the same rule as within one account. This was seen
with versions 2.1.353 and 2.1.354:

| Message from a chat that | To a chat that | What happens |
|---|---|---|
| asks for permission | asks for permission | Delivered |
| skips permission prompts | skips permission prompts | Delivered |
| skips permission prompts | asks for permission | Held until you approve it there. It expires when nobody does |
| asks for permission | skips permission prompts | Delivered, although Claude Code's documentation says that it is held |

Auto mode counts as a chat that asks. A result you cannot do without belongs in a file as well.

Claude Code's documentation says more about these messages:

- They need version 2.1.224 or later. A held one expires after five minutes unless you change that.
  In a background session with no terminal attached, the five minutes start only when you attach.
- A message never answers a permission question, and the chat that gets it keeps its own permission
  rules.
- A delivered message counts toward usage, like a prompt you type.
- The setting crossSessionInbound in the Claude Code settings of a chat comes before the table:
  accept takes every message, hold shows you a notice only, and refuse keeps every message out.
  Your accounts share one settings file, so a value there counts for every chat on every account. To
  keep messages out of one project's chats only, set hold or refuse in that project's
  `.claude/settings.local.json`.

What changes in the account's folder:

- Its `sessions/` folder becomes a link to `~/.claude/sessions/`. The account's own folder stays
  beside the link, as `sessions-before-sharing/`, and goes back when you stop sharing. The tool
  never merges the two and deletes neither.
- Nothing else is shared by this. The account keeps its own sign-in, chat history, background jobs
  and folder trust.
- `agent-balancer verify <label>` and `agent-balancer doctor` print a line for an account that
  shares. When the link is gone or changed, that line is a warning and the Shared sessions row says
  Broken. The tool still picks the account. Press Share sessions to repair the link, or Stop
  sharing. Only when another link is in its place do both refuse: end the account's chats, delete
  that link yourself, then press either.
- `agent-balancer unlink <label>`, `agent-balancer remove <label>` and `agent-balancer uninstall`
  end the sharing too, and change nothing while a session runs on the account. When the tool says
  that the link stays in the folder, end the account's chats, then delete the link yourself. Until
  then the folder still shares, also when you add the account again.
- Turn sharing off before you go back to version 1.4.0 or earlier. Those versions forget the link
  when they save their own links. It then stays, and the account shares, until you end its chats and
  delete the link yourself. `agent-balancer share-sessions <label> off` and
  `agent-balancer remove <label>` name such a link, and `agent-balancer unlink <label>` and
  `agent-balancer uninstall` say nothing of it.

The [limits](GUIDE.md#limits) say what the tool cannot stop.

## How it picks

1. It skips an account that is ended, limited or in error. A login or folder account is in error,
   for example, when a sign-in check finds it signed out, or signed in as another email or on
   another plan than the tool expects. It runs that check itself at pick time, so a probe's earlier
   rejection alone does not skip a login or folder account whose check passes. A token account is in
   error, for example, when its token file is missing or unusable, while the status shows its token
   rejected and has seen its latest reading (only a probe that works stores a newer one), or while
   a rejection that `agent-balancer refresh` kept as the menu ended it stands, or one that a
   working probe dated before it, after a clock set back, does not end, which the status shows as
   a rejected login, or while `~/.agent-balancer/state/token-rejections.json` cannot be read, which
   the status, the menu and `agent-balancer doctor` name with its fix; its email is a note that is never
   checked against the token. `agent-balancer add` and `agent-balancer config set <label> email <address>` refuse an
   email that another account has, because every pick leaves out an account that shares an email, unless that account is the main one.
2. It keeps accounts with enough room in the weekly window (and the five-hour window when there is
   one), and keeps the main account only when it has a five-hour reading or you have set that its
   plan has no five-hour limit. For a Fable launch, it also needs room in the Fable allowance.
3. The main account has a reserve: it is eligible only while its weekly use stays under a line
   that rises as its weekly reset gets closer, so less of its week is held back for you.
4. Among the rest, the account whose use resets soonest goes first, because its unused room is
   about to be lost, but an account with no five-hour reading goes after every account that has
   one, unless you have set, or the tool has detected, that its plan has no five-hour limit. An account with an end date
   ranks by that date when it is sooner, and one marked as ending soon ranks as if it ended
   `picker.endingSoonAssumeDays` days from now (2 by default).
5. If nothing fits, it says so and picks nothing.

The next account that `agent-balancer status`, the status line and the menu name counts your open
picks as a pick does, so it is the account a pick would take right now. The one place where the
two can differ is a login or folder account whose probe the service rejected: the next account
leaves it out, while a pick runs the sign-in check first and takes it when the check passes.

Claude can reset an account's limit before its usual time. One low reading can also be a mistake, so
the menu, `agent-balancer status` and every pick keep the old numbers until two readings in a row,
at least five minutes apart, show less use than before. Then the numbers of the second one count.
The two can differ, so a small dip and then one wrong reading can still show a full account as free,
until the next reading. With the default refresh interval of 60 minutes, the new numbers show within
about two hours of the reset while the app runs. To see them sooner, run
`agent-balancer refresh --force`, wait five minutes and run it again. The Fable meter is read about
once a day. When only the Fable limit is reset, `agent-balancer refresh` shows the new number only on its
daily Fable read, and `agent-balancer refresh --force` does not read it sooner. A Fable pick reads
it again when that reading is a day old, the Fable limit has reset or your weekly use has risen by
5 points, but not within 10 minutes of the last Fable probe. Each of these Fable checks costs about
20 to 35 cents for each account. To stop them, set `fable.probe` to false in `config.json` in
the tool's data folder; a Fable pick then judges by the weekly estimate. On a plan that has no
Fable without usage credits, run `agent-balancer config set <label> fable-launches false`, so
that no Fable pick takes that account.

Some plans have a weekly limit and no five-hour limit.
For a pool account the tool detects this from its readings: at least 12 full readings over at least
3 days with no five-hour window, while the week's use rose by 10 points or more, and the account
then ranks by its weekly reset with the others.
The menu says No 5-hour limit with a help tag that says since when; an account that had a
five-hour window loses it only while another account still shows one at its last check.
A wrong guess costs one chat that meets the limit, and the next reading with a five-hour window
ends the guess. The guess also ends when the readings that prove it leave `history.retentionDays`.
To decide yourself, run `agent-balancer config set <label> no-limit five_hour`, or
`agent-balancer config set <label> no-limit none` when the plan has the limit and the tool must not
guess, or `agent-balancer config set <label> no-limit auto` to hand the decision back; a new email
on a login or folder account also hands it back.
The main account is never guessed, because a limit the tool cannot read can lock you out until it
resets: its guard stays, and after seven days of readings without a window the tool names the
command for you to run, unless you set `agent-balancer config set <label> no-limit none`.

When the plan of an account you already added changes, its row shows the error "Plan differs from the
expected tier." with the two commands below, and the pick skips it, because the tool cannot tell a
plan you changed from a mistake. To accept the new plan:

1. Run `agent-balancer config show --emails` in your own terminal. It prints the recorded plan and,
   below it, the plan at the last sign-in check.
2. Run `agent-balancer config set <label> plan <plan>` with the second one. The tool refuses a plan
   its last sign-in check did not see. It deletes the usage it read on the old plan, so the row
   shows n/a until the next read; the answer names `agent-balancer refresh` for it, and the next
   pick reads the account again too.
3. If only one of the two plans has a five-hour limit, update that setting too: run
   `agent-balancer config set <label> no-limit five_hour` when the new plan has none, or
   `agent-balancer config set <label> no-limit none` when it has one. Without the first command, the
   pick skips a main account whose plan has no five-hour limit. A pool account you never set is decided
   again by the tool from the readings of the new plan; if you set it, run
   `agent-balancer config set <label> no-limit auto`, or the command above that fits.

In Manage accounts, the account's Plan row shows both plans and an Accept new plan button. Press it,
read the question, which names both plans, and confirm. It runs step 2 for you with the plan the
last check saw.

The tool refuses to accept a plan for a chat that it can recognize. It looks for the mark Claude
Code leaves in the shells of a chat, and for Claude Code, Codex or Antigravity among the programs
that started the command. It knows no other chat program, such as an editor's own agent. It cannot
stop a chat with shell access that works around this on purpose. Such a chat runs as you. It can
detach from its own program and run the command itself, act under the app's name, or click in the
app by controlling your screen.

If the error says that the last check read no plan, there is no plan to accept. If the account still
has its plan, run `agent-balancer config set <label> plan none` in your own terminal. The tool
forgets the recorded plan, and the next `agent-balancer refresh` records the plan that it reads.

When the main account has had readings for at least seven days and none of them carried a
five-hour window, `agent-balancer status` prints a line under its row that says so and names that
command, and `agent-balancer status --json` carries the same advice for a program. For a pool
account the line says that the tool detected the missing limit and since when, and
`agent-balancer status --json` carries a noLimitDetected list. When you give the account another email or token, the count starts again
with the new sign-in. With a short `history.retentionDays` the tool may not keep enough readings,
so neither line may show.

The menu shows this too. In place of the account's five-hour meter it says No 5-hour use reported,
and No 5-hour limit once you set it or the tool detects it. The help tag of a detected line says
since when, and the command that corrects it. Manage accounts shows only a word in its No 5-hour
limit row, On, Detected or Off, because the date and the command stay in the menu and in `agent-balancer status`.
For the main account it shows the advice with the command and a Copy button. An account keeps your setting when you give it the main role, so Manage accounts
reminds you under Add main role that nothing then guards five-hour use the tool cannot read. For a
detected account it reminds you that the main role gives it its five-hour guard again, so it drops
out of picks until its reading holds a window, and shows the command that keeps it in picks.

## Sign-in warnings

A login or folder account signs in through Claude Code, and the sign-in ends on a date that
`claude auth status` reports. In Claude Code 2.1.341, that report gives a range, "Sign-in ends:
between <date> and <date>", and Claude Code warns from the earlier date, so the tool warns from the
earlier date too. A token account from `claude setup-token` ends one year after its token was made.

For each kind of account, a row shows a notice from 14 days before the end and a warning from 3 days
before. After the end, the row stays a warning until Claude Code rejects the login, then it shows an
error. The tool keeps the account in picks until then, because Claude Code may still accept the
login. Each warning names the command to run in your own terminal: `claude auth login` for the login
account and `agent-balancer login <label>` for a folder or token account. Run
`agent-balancer signin-check` to look at every account's sign-in end again; it starts no usage probe.

The app posts one macOS notice for each sign-in when it comes to a warning or an error. To allow
it, open System Settings, Notifications, and turn on notices for the app. A notice that macOS does
not show is not counted as given, so the app tries it again the next time it starts.

You can renew a folder account's sign-in as soon as its row shows the notice. Run the command and
sign in with the same account; the command exits 1 when no new sign-in came of it. Look at the
account name in the browser before you approve: approving with another account replaces the
sign-in that still works.

If you approve in the browser with the wrong account, the tool says that the folder is signed in to
another account. Run `agent-balancer login <label> --browser` and approve with the expected one. If
the email you gave the tool is the mistake, run `agent-balancer config set <label> email <address>`.

When the folder may have chats, the tool refuses to sign in over another account, because it cannot
tell whose chats they are. If they belong to the expected account, run the sign-out command that the
refusal shows, then `agent-balancer login <label> --browser`. If they belong to the other account,
leave the folder as it is and add a new folder for the expected account.

## Settings

`agent-balancer config show` lists every setting that the saved file holds, with its default. The
settings that no `agent-balancer config set` command changes stand in `~/.agent-balancer/config.json`, and
`agent-balancer config validate` checks that file. The Fable meter is hidden by default; run
`agent-balancer config set menu.showFable true` to show it in the menu, and
`agent-balancer config set menu.showFable false` to hide it again. The app has the same setting
as Show Fable meter in App Settings, which the gear in the title bar of Manage accounts opens,
and so does Command-comma there, next to Open at login. The Tab key does not reach the gear, so use
Command-comma from the keyboard. The setting does not change which
account `agent-balancer pick` chooses for a Fable launch. A program reads it as `settings.showFable`
in `agent-balancer status --json`, next to each account's usage windows and sign-in state
([ORCHESTRATORS.md](ORCHESTRATORS.md)).

If you reach the network through a proxy, set HTTPS_PROXY in the env block of
`~/.claude/settings.json`, and NO_PROXY for the hosts that skip it. Claude Code reads that block at
every start and respects the standard proxy names, also when the menu app starts it, where no shell
variable is set. Your folder accounts share that file once you link them. The tool does not pass the
proxy names of your shell to its sign-in check. `probe.passProxyEnv` in
`~/.agent-balancer/config.json` passes them to the usage check only. It is off by default, because
whoever can start the tool could otherwise send that check through an address of their own and feed
it false numbers. No run of this tool has shown whether a usage check that runs with safe mode
applies that env block, and the documentation of Claude Code does not say.

The main account refuses Fable launches until you allow them with
`agent-balancer config set <label> fable-launches true` in your own terminal, and
`agent-balancer config set <label> fable-launches false` refuses them again. A pool account takes
Fable launches unless you set it to refuse them the same way. While an account refuses them,
`agent-balancer pick` also skips it for a launch that names no model, or a model name it cannot
place, since such a session may run a Fable model. The next account in the menu and in
`agent-balancer status` is judged for a model other than Fable, so it can be an account that a pick
with no model skips: name your model with `agent-balancer pick --model <model>`.
`agent-balancer config show` prints the setting under each Claude Code account, with "(default)"
while you have not set it.

## How it works

- `agent-balancer refresh` reads each Claude Code account's usage with a one-turn probe, skipping
  a reading that is still fresh, but for the daily Fable probe, and stores the usage that `claude`
  reports as a percent from 0 to 100. It also checks the sign-in of each login and folder account
  whose probe did not fail, and prints the error it finds, such as a changed plan. It probes again
  an account whose five-hour or weekly limit has reset, or whose sign-in a probe found rejected, as
  the status records it, even when its reading is fresh. It does not probe an account whose last
  day is over, unless you name it with `agent-balancer refresh --label <label>`. It starts no usage check
  in a folder account whose settings are not linked or whose links are broken, because Claude Code
  would run there with its own defaults, and a start can delete old chats. It says so and keeps the
  stored numbers until you link the account again in Terminal. It still makes the free sign-in
  check there.
  `agent-balancer pick` refreshes readings that are too old, then returns a recipe: the
  environment and arguments to launch `claude` with.
- `agent-balancer run <label>` starts Claude Code on one account for you. The session has your
  terminal while it runs, so Ctrl-C reaches the session, and `agent-balancer run` takes the
  terminal back when the session ends. Ctrl-Z gives you the prompt back, and typing fg goes on with
  the session ([CONTRACT.md](CONTRACT.md)). Start it with `agent-balancer run <label> --report-limit` and,
  once the session ends, it reads the account's usage once and prints one line on standard error that
  says whether the account hit a limit. When it did, `agent-balancer run` exits 75, so a script
  can pick another account for its next task. Programs and skills
  call `agent-balancer pick --json` before every launch. The calling rules are in
  [CONTRACT.md](CONTRACT.md), and [ORCHESTRATORS.md](ORCHESTRATORS.md) shows a program that
  follows them.
- `agent-balancer status`, `agent-balancer events` and `agent-balancer history` show state, what
  changed and readings over time. The menu bar app shows the same state, writes no file in
  normal use and makes every account change by running `agent-balancer`. A
  `~/.agent-balancer/state/token-rejections.json` that cannot be read keeps every token account
  out of `agent-balancer pick` and `agent-balancer run`. The menu and
  `agent-balancer status --json` name it with its fix, as do `agent-balancer status` and
  `agent-balancer run`, and `agent-balancer doctor` names it with its fix and exits 1.
  `agent-balancer history --label <label>` and `agent-balancer events --label <label>` still
  answer for an account that you removed, because the tool keeps its readings and events until the
  history retention ends; they refuse only a label that no account and no stored line holds.
- If you go back to version 1.5.0, it reads the events that this version wrote. It cannot read a
  log that still holds a Codex limit line that version 1.5.0 wrote itself, with the window named
  seven_day or five_hour, which this version keeps and reads. Version 1.5.0 then moves that log
  to `~/.agent-balancer/state/events-damaged-*.jsonl` and starts a new one. Nothing is deleted, so
  the older lines stay in that file.
- Other tools also switch accounts by remaining usage, and the biggest of them does it by
  swapping login tokens. agent-balancer never reads the Claude login, the Keychain or the
  credential files, and the only credential it keeps is a setup-token that you make yourself.
  What it adds is a reserve for a main account, a menu bar view and one launch recipe for every
  caller.
- Design and threat model: [ARCHITECTURE.md](ARCHITECTURE.md).

## Tools and sources

agent-balancer is for your own accounts only. It picks one account for each launch, never pools
usage across accounts and never rolls a task over to another account: when an account reaches a
limit, the task on it stays there, and the next launch picks again.

It reads each tool's usage only through the source that tool documents:

- Claude Code: a one-turn probe, read from the rate limits that `claude` reports in its reply.
- Codex, which is being tested: the rate limits that codex app-server reports. After its opening
  handshake, the tool asks it only for the account and its rate limits. Sign in with Codex in your
  own terminal, then add the account with `agent-balancer add <label> --engine codex`. To give a
  Codex sign-in a folder of its own, add it with
  `agent-balancer add <label> --engine codex --kind folder` and sign it in with
  `agent-balancer login <label>`, which runs Codex's own login in that folder.
- Grok: not supported yet, because xAI documents no machine-readable quota command.
- Antigravity: not verified with a real account yet, off unless you turn it on, and waits for a
  tested agy version. Once one is recorded, it is read only on your click. Google documents its
  usage command's columns but not their names, so the tool reads one shape built from that page
  until a real-account test records the real one and a tested version; until then nothing starts
  agy, not even your click, and pick does not offer it. To try it with your own free personal
  Google account, never a work one, turn it on in your own terminal with
  `agent-balancer config set antigravity.enabled true`, sign in with Antigravity's own login (agy
  login, on antigravity.google/docs/cli/reference), and add the account with
  `agent-balancer add <label> --engine antigravity --free-personal`. Once a version is tested, the
  refresh button beside Antigravity in the menu, or `agent-balancer refresh --engine antigravity`
  in your own terminal, reads it; nothing else does, no timer and no pick.

It never opens, reads or copies a vendor's sign-in, and never asks Codex to refresh one.

## Hand work to a new session

This handoff template is optional and docs only: agent-balancer never writes a handoff file. When
you stop a session and want to carry on in a new one, copy these headings into a file of your own,
such as one your repository ignores, fill them in by hand, and ask the new session to read it:

1. Intent and goal: what the work is for and what done looks like.
2. State of play: what is done and what is not, checked with git status before you write it.
3. Learnings and landmines: what you found out and what to avoid.
4. Pointers: the files, branches and commands that matter.
5. Next steps: what to do next, in order.
6. Open questions: what is still undecided.

agent-balancer never moves a running task to another account. Resuming a Claude Code session on
another of your accounts is untested: it was checked against Claude Code's documentation only, not
run with real accounts. That documentation gives each configuration folder its own session history
and its own claude.ai login or API key. A login account and token accounts share the default folder
and its session history. For Claude Code 2.1.341 or later, the documentation gives
`claude -p --continue --allow-account-switch` for a resume that stops with a "This session was
started with" message. To carry work to another account, fill in the template and start a new
session on that account.

## Show it in your status line

This status line is optional and docs only: agent-balancer never writes it. Claude Code shows a
line of your own at the bottom of each session: it runs the command your settings name and shows
what that command prints. To show the tool's next account there, paste this into your own Claude
Code settings, such as `~/.claude/settings.json`, yourself:

```json
{
  "statusLine": {
    "type": "command",
    "command": "/opt/homebrew/bin/agent-balancer status --line"
  }
}
```

The command prints one line: the
account the next launch would use, with its weekly and five-hour use, then the account for a Fable
launch, with none in place of an account when no account has room. A window that has reset since
the last reading shows 0.0%. When the readings of that account are more than two hours old, for
example because the menu bar app is not running or every refresh fails, the line ends with their
age in hours, such as "26 h old". Settings hold one status line, so this replaces one you already
have. To keep yours, have your own status line script run the
same command as its last line: Claude Code shows each line a script prints as a row of its own.

The command prints no line and exits 1 when it cannot show one: no status is saved yet, the tool
refuses a folder of its own, or you ran `agent-balancer uninstall`. Claude Code then shows a
blank status line, so a script that ends with the command loses its own rows too. To keep them,
guard the call so your script still exits 0: end it with `agent-balancer status --line || true`,
with the tool's full path as in the setting above.

Its limits:

- It shows the tool's own data only: the status the tool saved last, which the menu bar app saves
  again each minute while it runs. The tool picks again at each launch, so a launch can get
  another account than the line shows.
- It never refreshes a reading, starts no other program, writes nothing and reads nothing from
  `~/.claude`. It ignores the session data Claude Code sends it.
- Claude Code runs it when a session starts and again after events such as each new reply, so the
  line changes only then.
- Claude Code's own usage data for a status line comes only after the session's first API
  response, and only for claude.ai Pro, Max, and Ultra subscribers, or behind a Claude apps gateway
  that sets a spend limit for you. Its five-hour, seven-day and spend limit windows may each be
  absent, and it has no window for the largest model tier, which the tool tracks as its Fable
  meter. The line does not use that data.

## What it does not do

- It does not read your Claude login, the Keychain or the credential files.
- It starts `claude` only for a one-turn usage probe, a sign-in check, a sign-in you ask for, a
  session you start with `agent-balancer run` and `claude --version` in `agent-balancer doctor`,
  and for the short calls that copy a folder's trust.
  It never moves a running session or stops one.
- It does not cancel a setup-token, and it does not sign a folder in for you.
- It never writes inside `~/.claude` and never changes the default folder's settings file. In an
  account folder it makes only the empty folder (`agent-balancer add <label> --kind folder`), links
  to your shared settings, only after you type the label back to
  `agent-balancer link <label>` or `agent-balancer link <label> --repair`, or after you confirm the
  list in the menu app, and one link to
  `~/.claude/sessions/`, only after you agree to share. For that link it moves the account's own
  `sessions/` folder aside, in the same place, and back when you stop.
  `agent-balancer unlink <label>` and `agent-balancer uninstall` remove only links it made and
  still lists.
- It sends no message between your chats and reads none. Claude Code does that itself.
- It makes no network calls of its own. The `claude` it starts does, and Open usage page opens
  the usage page in your browser, from the button in an account's heading in Manage accounts.
  The page is the same for every account, so the browser shows the account signed in to it.
- It does not guarantee a limit will not be hit: readings are estimates from a probe.

## Privacy

- No telemetry.
- No network calls of its own.
- It never reads the Claude login, the Keychain or the credential files. It runs
  `claude auth status`, which reads the login itself, and uses the answer, and
  `agent-balancer login` can start a sign-in that you finish yourself.
- The only credential it keeps is a setup-token that you make yourself.
- Its files are mode 0600 and its folders are mode 0700. A file it writes takes no access list
  entry that lets another user or group in. It refuses a folder of its own whose access list lets
  one in or cannot be read, and `agent-balancer doctor` names each such folder and file with the
  command that clears it.
- It starts `claude` only from `~/.local/bin`, `/opt/homebrew/bin` or `/usr/local/bin`. It refuses
  one when another user or group can change, by its mode or an access list, the file its path
  resolves to, the folder that holds that file unless it is `/opt/homebrew/bin` or `/usr/local/bin`,
  or `~/.local/bin` when `claude` sits there. `agent-balancer doctor` names what it refuses and,
  where one is known, the command that clears it, and `agent-balancer pick` and
  `agent-balancer run --print-command` refuse such a `claude` before they check a sign-in or write a
  launch file. Under a umask that leaves new folders group-writable, such as 002, each new version
  of a Homebrew cask or npm install of `claude` comes in a new folder that others in your group can
  write, so it refuses that version until you run chmod -R go-w on that folder, which also clears
  the files in it. The menu bar app starts `agent-balancer` only after the same test of the file
  its path resolves to, and shows the refusal and its fix when that test fails. It does not check
  the folders above the one that holds the file `claude` resolves to, such as
  `~/.local/share/claude`, a program `claude` starts by name, such as node or security, or the
  `claude` that a line from `agent-balancer pick` or `agent-balancer run --print-command` starts,
  which your shell finds on its own PATH; the shell command type -a claude lists each one in the
  order your shell tries them.
- With safe mode off (`probe.safeMode` set to false), your hooks run in every probe the tool
  starts: in `agent-balancer refresh`, in `agent-balancer pick` and in the first check that
  `agent-balancer login` runs after it saves a token. Safe mode is on by default.

## Where tokens live

A token account uses a setup-token that you make yourself with `claude setup-token`. The token
lives only in `~/.agent-balancer/tokens/<label>.json` and in that label's launch files under
`~/.agent-balancer/launch/`, which carry it to a session. Both are mode 0600 in folders with mode
0700, both folders are marked as excluded from backups, and `agent-balancer doctor` warns when the
data folder sits inside a known sync folder, such as iCloud Drive or Dropbox. A token file whose
access list lets another user or group in is not used, a token folder with such a list is
refused, and `agent-balancer doctor` names each with the command that clears it. A write cut
off part way can leave a temporary copy in those folders until the next `agent-balancer remove`,
replace or launch file cleanup deletes it; `agent-balancer doctor` counts any that are left. A
lock, an append-only flag, an access list or a folder mode on the folder or on the copy can keep
the write and that cleanup from deleting it. Then `agent-balancer pick`, `agent-balancer run` and
`agent-balancer login` name the copy by its path with the commands that clear what keeps it,
`agent-balancer refresh` says that it left one, and `agent-balancer doctor` names it and exits 1.
Run the commands it names, then `agent-balancer refresh`, which deletes the copy. A write that
stops before its first byte leaves an empty file, which they name as empty with the same commands;
it holds no token, so `agent-balancer refresh` and `agent-balancer doctor` say nothing of it. When
`agent-balancer refresh` cannot run that cleanup, as while another command holds its lock, it says
why and names each copy that is still there.

- A leaked token can make model requests on that subscription for up to a year. Treat the folder
  like a password store.
- `agent-balancer login <label>` again replaces the token and rewrites that label's launch files.
  Every `agent-balancer login <label>` of a token account first deletes the label's stored
  reading, so that the reading its first check saves comes from the new token alone, also after
  a restore from a backup that brought the reading back without the token file.
  `agent-balancer remove <label>` deletes the token file and the stored reading, and deletes the
  label's launch files except one a session may still read, which stays with no token in it.
  A launch file that another account's recent pick left under the label, such as a pick made
  before a login account was renamed away from it, stays as it is while its bytes are the bytes a
  pick under the label writes. Its values are compared with every token the tool holds and with
  the shape of a token, so a token pasted into one of them stops it too. When such a file may hold a token, such as
  one changed by hand, it stops before it changes anything and names the file and the length of a
  pick's lease: run `agent-balancer remove <label>` again once that pick's lease ends, and the file
  then goes with the label's own launch files.
  When an access list, a folder mode or a lock keeps it from checking the token file, a launch file
  of the label or their folders, or from saving the lease file, it stops before it deletes anything
  and names that folder or file and the commands that let it go on, the one that unlocks a locked
  entry first. The check of the lease file's folder may leave an empty file there, which the text
  names, and a refusal that check can see never comes after the token file is deleted. When a lock,
  an access list or a folder mode keeps it from deleting the token file or clearing a launch file,
  it stops, keeps the token file and the account, and names the commands that let it finish. When
  the registry cannot be saved after the token file is deleted, as while another folder account's
  folder is wider than 0700, it says that the token file was deleted and the account was kept. The
  account's open picks still count then. When the lease file cannot be saved after the registry
  save, such as on a full disk, it says that the account was removed, that its open picks stay in
  the lease file until they end on their own within the lease time, and that while no account has
  taken the label, a rerun of `agent-balancer remove <label>` drops them sooner. A stored reading
  it cannot delete, as in a `state/readings` folder at 0500, stops it before it deletes anything,
  and one still there once the token file is deleted stops it the same way. Run the commands it
  names, then run `agent-balancer remove <label>` again. The Manage accounts window shows its
  whole text. Those commands cannot clear a lock that a program set on a file or folder whose
  access list keeps you from reading its attributes.
- The tool treats a launch file or a token file that it cannot check, such as one whose access
  list keeps it from reading the file's attributes, as one that may hold a token.
  `agent-balancer login <label>` stops before the sign-in when it cannot check, rewrite or delete
  a launch file of the label. When one turns so during the sign-in, or a temporary file a write
  left cannot be deleted then, it saves the token, names each such file by its path, says that it
  may keep a token, names the commands that let the tool check, rewrite or delete it, and exits 1.
  When `agent-balancer pick` or `agent-balancer run <label>` stops after it wrote a launch file
  and cannot check or delete that file, its error names the file and the commands that let the
  tool check or delete it, and the tool deletes the file later, once it can.
  `agent-balancer add <label>` refuses a label whose token file it cannot check, as it refuses one
  from an earlier account that it can see. `agent-balancer status` warns about a launch file that a
  live session names and the tool cannot check. `agent-balancer doctor` counts each launch file it
  cannot check, names each label's launch folder it cannot check or list, whose files it then
  cannot all count, and exits 1.
- No manual check has confirmed whether a new token ends the old one, or found a way to cancel
  one: none is documented. So a replaced or leaked token may keep working until its year ends,
  and after every replace and every remove the tool prints that the old token may keep working
  until its year ends.
- The tool estimates a token's end as 365 days after it was saved and warns 14 days before.
- You decide whether storing a setup-token fits your Claude terms. The folder kind works
  without any stored token.

## Limits

- A home folder whose path holds a character other than letters, digits, dots, hyphens and
  underscores works with `agent-balancer run` and a launcher's pick, but typed picks and folder
  accounts do not work there. Move the data to a plainer path to use them.
- The tool's checks are advisory against code that runs as you. A process that runs as your
  user can edit the files in `~/.agent-balancer/`.
- Token path: a chat that can run `agent-balancer pick` learns the path of a file that holds a
  token and can read it, and a token session can print its own token. The tool does not prevent
  this.
- To narrow it, paste deny rules like these into your own Claude Code settings. The tool never
  writes them:

  ```json
  {
    "permissions": {
      "deny": [
        "Read(~/.agent-balancer/tokens/**)",
        "Read(~/.agent-balancer/launch/**)"
      ]
    }
  }
  ```

- Deny rules narrow that path; they do not close it. Treat a chat with shell access as able to
  use every account.
- The tool refuses to turn sharing on or off for a chat that it can recognize. It looks for the
  mark Claude Code leaves in the shells of a chat, and for Claude Code, Codex or Antigravity among
  the programs that started the command. It knows no other chat program, such as an editor's own
  agent. It cannot stop a chat with shell access that works around this on purpose. Such a chat runs
  as you. It can detach from its own program and type the label itself, act under the app's name,
  click in the app by controlling your screen, or make the link with no command at all.
  `agent-balancer verify <label>` and `agent-balancer doctor` name a sessions link that the tool did
  not list.
- A terminal inside the Claude, Codex or Antigravity app counts as a chat, so sharing is refused
  there. Use a Terminal window or Manage accounts.
- A chat that moved between two sharing accounts is seen on the new one from its first start hook or
  shell command. Until then it does not stop you from turning sharing off there. It can go on
  counting for the account it left for as long as it is open. The menu then shows it there, and
  for that account turning sharing off, `agent-balancer remove <label>` and
  `agent-balancer unlink <label>` wait for it.
- A reading is one probe. A launch that starts seconds after another can land on the same
  account. A short lease on each pick counts that launch's expected use, so an account near its
  limit is not handed out again seconds later. It counts until the account is read again, because
  the last reading cannot show what that launch used, and after 10 minutes the next pick reads the
  account again. A pick that looks at no Claude account, such as `agent-balancer pick --engine codex`,
  starts no reading, so it counts the lease until you refresh that account. A launcher that leaves out every account
  but one gets that account again, until the account's own limits stop it. That holds for a main
  account too, so several launches on one reading can fill its five-hour window.

## Where claude must be

- The tool looks for `claude` only at `~/.local/bin/claude`, `/opt/homebrew/bin/claude` and
  `/usr/local/bin/claude`, never at a path from its own files. If yours is elsewhere, link it into
  `~/.local/bin`. That file, its real target's folder outside Homebrew's bin folders, and
  `~/.local/bin` if used, must be owned by you or root and not writable by group or others, access
  lists included.
- Keep a script of your own out of `~/.local/bin/claude`, and start the real `claude` in it by its
  full path. The tool starts that file for its own checks, so a script there that asks the tool
  for a pick starts the tool again. When 8 copies of the tool are already above a check, the check
  fails and says so.
- Its files are mode 0600 and its folders are mode 0700.

## Uninstall

1. If you pasted the status line setting into your own Claude Code settings, remove it yourself.
   The tool never wrote it and does not remove it, and once the tool is gone its command fails
   after every reply and blanks your status line.
2. Take the tool out of Claude Code and Codex. Run `claude mcp remove --scope user agent-balancer`,
   once more for each folder account with CLAUDE_CONFIG_DIR set to its folder in front, because each
   folder account keeps its own list of servers. Delete the `[mcp_servers.agent-balancer]` block from
   `~/.codex/config.toml` if you added it. Delete the link `~/.claude/skills/agent-balancer`, only
   that link: deleting `~/.claude/skills` would take your other skills with it.
3. Open App Settings, which the gear in the title bar of Manage accounts or Command-comma there
   opens, and turn off Open at login. Then choose Quit agent-balancer.
4. `agent-balancer uninstall` lists what the tool made as counts and removes its own files after you
   type the word uninstall at its prompt in your own terminal. A launch file a session may still
   read stays, with no token in it. When it keeps launch files, its last line tells you to wait, run
   `agent-balancer uninstall` again and only then do steps 5 and 6. Account folders stay, with the
   chats in them, and so do their logins. It removes each link it still lists in them that points
   where it made it point. A folder account you removed earlier is no longer listed, so its links
   stay: run `agent-balancer unlink <label>` before you remove a folder account. Only the link to
   shared sessions goes when you remove the account, unless the tool says that it stays. An account
   that still shares gets its own `sessions/` folder back, and nothing is removed while a session
   runs on it, so close its sessions first. A chat that runs on an account with other links loses
   its shared settings, hooks and instructions when they go. The listing says so before it asks, so
   end those chats first. Folder trust that the tool copied stays with Claude Code; the steps under
   Trust a folder once take it back.
5. Drag the app to the Trash.
6. `brew uninstall agent-balancer`.

Tokens may keep working until their year ends: uninstalling does not cancel them.

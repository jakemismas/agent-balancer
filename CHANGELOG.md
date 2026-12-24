# Changelog

## 1.6.1

- The status line shows 0.0% for the week or 5-hour window of the next account when that window has
  reset, as the choice of the next account counts it. Its "h old" mark counts the age of that
  account's readings plus the time since the status was saved, where it counted only the time since
  the save. The mark shows when that age is more than two hours.
- Status, the status line and the menu name no next account while the claude program is refused,
  because `pick` refuses every account then. They name an account whose only problem is a failed
  usage check when its stored reading is younger than the age limit and none of its windows has
  reset, as a pick already does. An account whose sign-in was refused, or whose reading is old,
  stays out.
- In the menu, a Codex account at its limit shows "Limited until" and its reset time on its row, and
  the menu no longer names it as the account that expires soonest. The row of a Codex account whose
  end date has passed says "Account ended" and no longer tells you to refresh.
- The running chats of a login account that you renamed stay counted under its new label.
- An engine refresh that you start from the menu and that fails, times out or is rejected right
  after a setup failure keeps its own red line, and the next read of the settings no longer clears
  it.
- When several picks start at the same moment, a pick no longer asks an account for an early check
  because of a launch that ended before another pick saved a newer reading of that account.
- A pick reason, a limit event and the warning of a limited Fable window that name a reset exactly
  seven days from today now say the date, such as "Limited until Dec 30.", as `status` does, where
  the weekday alone read as today.
- A pick that checked no account because a reply carried no 5-hour usage now ends its reason with
  the step: if the plan has no 5-hour limit, run `agent-balancer status`. `pick` names
  `agent-balancer login <label>` when it leaves out a token account that has no saved token.
- When a main account shares its email with another account, `status` shows the duplicate login
  error on the other account only, and its text says that the main account stays. The refusal of
  `add` and `config set <label> email` for an address that another account has says that a pick
  leaves out every account that shares its email with another, unless it is a main account.
- `doctor` names more of what keeps an account out of a pick. It names two accounts that share one
  email only when a pick leaves an account out: a main account stays, and an account of another
  engine does not count. It names a lock file that is a folder or a link, that another user owns, or
  whose mode does not let you read and write it. While `state/token-rejections.json` cannot be read,
  `doctor` no longer says that a token was rejected. `doctor`, `status` and the menu then name
  `agent-balancer refresh --force` only when you have a token account. For a folder below
  `accounts/` that belongs to no account, `doctor` names `uninstall` beside `remove` as the command
  that leaves one.
- When the default folder's settings carry a key, a key helper, an address or a credential name,
  `doctor` names the settings file and the names of those settings, never a value. `status`, `init`
  and `verify` warn in more exact words about the same settings.
- `refresh` no longer exits 1 only because an account has no recorded email.
- `login` saves no token when the output of `claude setup-token` holds only a part of a token, for
  example one that the terminal cut at a line break. It says so and names `agent-balancer login
  <label> --paste`.
- `verify`, `unlink` and `share-sessions` say "No account is labelled ..." and name `agent-balancer
  status` for a label that no account has, where they said "No folder account". For a Codex, login
  or token account they, and `link`, say which kind it is and that the command is for a Claude Code
  folder account only. A plain `link` now names the one cause and the cure when the default Claude
  Code folder cannot be searched, as `link --repair` did.
- `signin-check` says "another account is signed in here" when `claude auth status` finds another
  account signed in in the account's own folder, and says "account ended" for an ended account where
  it advised a sign-in. `run` refuses a Codex account whose end date has passed with "account
  ended", as it does for a Claude Code account, also when the date is saved while the run waits. For
  both it names the command that clears the date.
- When an `agent-balancer uninstall` ends while `refresh` or `signin-check` checks the accounts, or
  before `status` builds the status, the command writes nothing into the data folder after it, also
  when the folders of your folder accounts stay there. Only a save in the very moment of the
  uninstall can still leave a file. No further check starts, an account whose check was cut off
  shows "not checked" in `refresh`, and `signin-check` says that the setup was removed and exits 1.
  A refresh before the first setup still says "Setup has not run."
- When you remove an account while `refresh` checks it, the check saves nothing more for it: no
  reading, no history and no record of a refused token.
- The detection of a plan with no 5-hour limit reads the history the same way in `pick` and
  `status`, so one file gives one answer even when a 5-hour window line dated later stands earlier
  in it. The read skips lines of other accounts without decoding them and goes back at most 100,000
  lines of a file. The detection counts a weekly rise of exactly 10 points, keeps its count across a
  rejected sign-in, and follows a login account through a rename, for its history lines, the start
  of its advice and the check of its last line.
- For a pool account that the tool detected as having no 5-hour limit, Manage accounts reminds you
  under Add main role that the main role gives the account its 5-hour guard back, so it leaves picks
  until a reading shows a 5-hour window, and shows the command that keeps it in picks.
- After a plan change on a main account that still has `no-limit` set, `config set` no longer says
  that the main account keeps its 5-hour guard; it says that the setting leaves it without one. The
  line after an email change on a main account says that it keeps its guard.
- `config set <label> plan <plan>` names `agent-balancer refresh` to read the account again. `config
  show` gives the default beside `schemaVersion`, `sharedSource`, `probe.safeMode` and
  `refresh.backgroundMinutes`, and the `no-limit` line names the stored reading when it holds a
  5-hour window, and also stands under a Codex or Antigravity account on which you set it. `config
  set --help` wraps its paragraphs at the screen width.
- The guide now says that a changed hook stops login and token accounts and each folder account that
  shares the settings. It says that a Fable pick reads the Fable meter again when that reading is a
  day old, when the Fable limit has reset, or when weekly use has risen by 5 points, and not within
  10 minutes of the last Fable check. It says that a refresh of a folder account whose settings are
  not shared starts no usage check but still makes the sign-in check, and `refresh` words its line
  that way. It says that `history` still answers for a removed account until the history retention
  ends, and that `events` still answers with the newest event of a removed account after that.

## 1.6.0

- Manage accounts sets up a folder account with no Terminal. The Add sheet opens on Folder and asks
  for the email. Share settings, and Repair on the account's panel, list what the tool will do and
  change nothing until you press yes. A list that changed in between changes nothing, and the app
  says so. Sign in runs in the app too. `init` and a token account's sign-in still run in Terminal.
- When you change a hook in your default settings, the banner in the menu has a Review hooks button.
  It lists the hooks added and removed and records them only on your yes. With a setting that
  switches hooks off, or a settings file that the tool cannot read, there is no button and the
  banner names the cause. Share settings and Review hooks refuse when a program that the tool
  recognizes started the app. They cannot stop one that works around the check on purpose.
- The menu app can apply a link plan after your yes in Manage accounts. A dry run of `link <label>`,
  `link <label> --repair` and `link --accept-source-change` that has something to apply ends with
  `Plan digest:` and 64 hex digits, and the new option `--plan-digest` applies that plan and no
  other. The tool counts a digest only when the menu app started it and no Claude Code, Codex or
  Antigravity program is above it. A terminal still asks for the typed answer, and `--yes` still
  fails.
- The end date in Manage accounts is a date field with arrows and no calendar. One click on the
  close button or Command-W saves the date and closes the window. Typing today, or stepping the
  field to it, saves today. A day before today, such as a part-typed year, saves nothing, and the
  window says "Pick today or a later day." An end date edit ends safely. An emptied part saves
  nothing and the field shows the stored date again. Quitting the app while you type saves the date
  first, waiting at most 10 seconds. An edit that waited for a running command saves the date you
  left the field on. The known issues of 1.3.0 about picking today and about Escape in the calendar
  are gone with the calendar.
- The Next launch section reads the model, then `Account:` and the name, for example `All models
  Account: personal`. A long name is cut at its end. It also names an account whose 5-hour, weekly
  or Fable window has just reset, where it left the account out for up to an hour or a day. The next
  Fable account, in `status` too, no longer skips an account for an old Fable reading, because a
  Fable pick reads it again first.
- A limit of a Claude Code account whose end has passed reads "reset Mon 12:43 PM, not read since"
  where it said "until" and a time, in the menu, in Manage accounts and in `status`. From 15 minutes
  on, the title of a menu with only Claude Code accounts names the age of the oldest reading.
  `status --line` ends with the hours since the save once the status is more than two hours old.
- Manage accounts takes a changed plan. The Plan row shows both plans, for example "max_20x, now
  max_5x", with an Accept new plan button that runs `config set <label> plan <plan>` only after you
  confirm, and the sign-in check that follows ends inside the 120 seconds that the app allows. After
  a check that read no plan, `config set <label> plan none` forgets the recorded plan.
- New: `agent-balancer run <label> --report-limit [-- <program arguments>]` reads the account's
  usage once when the program ends and prints one line on standard error: `limit: hit <label>
  <window> resets <time> (program exit <status>)`, `limit: none ...` or `limit: unknown ...:
  <reason>`. The exit status is 75 when a limit is hit, otherwise the program's own.
- Commands that accept something now refuse when a Claude Code, Codex or Antigravity program runs
  them: `config set`, `config set-main`, `config clear-main`, `remove`, `link`, `unlink`, `login`,
  `logout`, `init` and `uninstall`. Before, only the chat's own variable stopped them, so a program
  that did not pass it on could change an account's role or limits, or remove an account. Your own
  terminal still works.
- The tool's interface number is now 5. `config set <label> plan <plan>` and the `--dry-run` and
  `--plan-digest` forms of `link` need it, so a 1.6.0 app with an older tool shows its update notice
  for these calls. Upgrade the tool and the app together.
- Several commands now exit 1 where they exited 0. `refresh` exits 1 when its sign-in check fails or
  the service refuses the sign-in, as with `login_rejected`, but not for a changed plan, which waits
  in the row for you. For an account with no recorded email it exits 1 only when it also tries to
  read the usage. `doctor` exits 1 for a token account with no saved token or a rejected one.
  `pick --exclude` refuses a label that no account holds. `history` and `events` refuse one only
  when nothing is stored under it, and `--since` refuses a loose time such as February 30.
- A Codex account is no longer left out of a pick for 45 minutes of each hour. A stored Codex
  reading serves a pick for 75 minutes with the default settings, where it served 15, and is read
  again as soon as one of its windows has reset. After you update Codex into the tested version
  window, a plain `refresh` reads the account again. `events` lists the limits that a Codex run
  wrote.
- A launch counts against its account until the account is read again, not only for 10 minutes.
  Before, a second burst of workers 10 to 15 minutes after the first could go to an account that was
  already full.
- A pick no longer runs out its time on one bad check. A sign-in check that hangs costs only its own
  account, and a pick waits at most 10 seconds for each sign-in check before the usage checks, and
  at most 10 seconds for all of them once it holds the lock. A pick stays within 90 seconds, so keep
  a command timeout of 90 seconds or more. A Mac that sleeps during a pick no longer ends it with
  "no account has room".
- A refused pick says why. When every check failed, the answer is "No account could be checked." and
  not "No account has room." A refusal for a full 5-hour window names the open picks and says to try
  again in a few minutes only when they cause it, and a long refusal keeps every account up to 2000
  characters. A script that compares a whole pick text must match its start.
- Fable launches pick the right account. A failed daily Fable check asks again after 10 minutes, not
  a day later. So when the week alone resets and that check fails, a full Fable limit reads as free
  for about 10 minutes, not for a day. To stop the daily check, set `fable.probe` to false in
  `config.json`. `refresh --force` still does not read the Fable meter sooner than its daily check,
  because each reading costs money.
- `link` now also links your personal `rules` folder when the default folder has one, and its dry
  run lists it. `verify` and `doctor` warn when a linked folder account lacks it, and the account
  stays in every pick. Run `agent-balancer link <label>` to add it. `link --repair` keeps the
  `rules` link when the `rules` item of the default folder exists but cannot be used, and drops it
  only when the source is gone. The guide now says that MCP servers do not carry over to a folder
  account.
- `refresh` reads no usage in a folder account whose settings are not linked or whose links are
  broken, and the trust copy takes no trust from one, because Claude Code would run there with its
  own defaults and a start can delete chats older than 30 days. `refresh` still checks the sign-in
  there, keeps the stored numbers and says that the settings are not shared. A broken shared link on
  two folder accounts shows on the row of each.
- A settings file that Claude Code reads differently from the tool stops every pick. This covers a
  comma before a closing brace or bracket and a second `hooks`, `env`, `disableAllHooks` or
  `apiKeyHelper` key. The banner names the file and says to fix it and run `agent-balancer doctor`.
  A `settings.json` that is a link to nothing, or a folder, gets a text of its own cause, and so
  does a `hooks` key that is not an object of event lists, in `run`, `verify` and the menu banner
  too.
- While the default settings carry an API key or key helper, the status names no next account and
  `verify` exits 1 with `key_in_settings`. A banner points to `agent-balancer doctor`, unless
  another fault of the same settings needs the banner. Before, every launch skipped all accounts
  while the menu showed healthy rows.
- A failed check no longer blames your sign-in. A renewal held by another Claude Code process, a
  proxy answer and a full disk show as "Check failed" with a fixed sentence, and a plan that has
  ended names the plan and points to the billing page. An old failed check no longer undoes a newer
  one.
- A sign-in check that runs out of time while Claude Code renews the sign-in no longer signs the
  account out. A browser sign-in that ends with an error says "The sign-in did not finish" and
  suggests the internet connection, where it said "Login rejected". A signed-out main account shows
  `claude auth login`, not a bare `claude`. A sign-in notice for an end that came sooner than the
  one you were told of is recorded, so the app does not post it again at each start.
- A weekly reset that Claude moves to another day shows the new day when a pick reads it. A late
  reply for a window that has already reset no longer fills the new window.
- Folder accounts keep working after you move your default `settings.json`, `CLAUDE.md` or a skills
  folder into a dotfiles folder and link it back. A linked folder account whose folder you moved is
  named as missing in `status`, `pick` and `run`. After a move to a Mac whose home folder has
  another name, `link --repair`, `unlink`, `remove` and `uninstall` find the old links.
- The menu no longer looks normal while the tool cannot work. An unreadable `config.json` shows a
  banner with a red mark and the first line of the error. While no account is listed, a missing
  `agent-balancer` shows the install steps of the guide behind one Copy button. With accounts
  listed, a banner names the places where the app looked. A status file from a newer tool says to
  update the app.
- The menu app checks at least once a minute whether a refresh is due. A failed refresh is tried
  again 5 and 10 minutes later, so rows no longer say "Check failed" for up to an hour. Refresh
  starts no second refresh, also while a click on an engine's refresh button runs. The red line of a
  failed engine click ends when a later click on that engine works, and the failure of a full
  refresh stays until a full refresh clears it.
- An account in error shows its own error in its panel, and a row whose use is at the limit says
  Limited. A Remove sheet, a Share sessions question or a review closes when another program removes
  the account, and the bar says so. For an account with a problem, the Warning level row of its
  details names its state behind a red mark, where it said None. The reserve row says whether weekly
  use is under the line, or not under it by the margin and held for you.
- Manage accounts shows a command that it asks you to run whole: it wraps to the next line. A long
  refusal fits the smallest window, and the list above it scrolls. A refused Share settings or
  review shows the refused items. The menu row of an account with no 5-hour use reported no longer
  has a Copy button that named nothing. On a main account that showed no 5-hour window in 7 days of
  readings, its help tag says since when, and to set the limit in Manage accounts.
- Keyboard and mouse work as you expect. Command-comma opens App Settings while Manage accounts is
  in front. Manage accounts no longer opens with the end date field active, so an arrow key cannot
  change a date. Escape closes a help popover only with no Command, Option or Control held. A help
  mark, the gear or Open at login acts on the first click while another app is in front.
- VoiceOver says "Set up agent-balancer" when a refresh ends before setup, says "3 steps shown for
  <label>" on Show steps, and reads the usage page button as "Open usage page". A reset of another
  engine reads as past. The tip mark reads at 4.5 to 1 in both looks.
- `add` and `config set <label> email` refuse an email that another account already has, ignoring
  case, or one with white space or a hidden character. `add --kind folder` over the folder of a
  removed account looks first and says that the earlier chats are used again. `login --paste` asks
  for at least 100 characters.
- `remove` stops when a renamed account's launch file may hold a token that the tool knows, and a
  sign-in that waited while its account was removed no longer saves a token into the new account. A
  Codex or Antigravity read that still waits for its turn when an uninstall takes the data folder
  away no longer makes the folder again. When `uninstall` keeps launch files, its last line says to
  run it again before you delete the app and run `brew uninstall`.
- `run` keeps your own file mask in a session. Ctrl-C reaches a `run` session whose input is a pipe
  or a file, once, and no process of the session is left. A script of your own named `claude` in
  `~/.local/bin` that asks for a pick no longer makes the tool start itself without end.
- A `config.json` that you edit by hand no longer stops every command when a key is missing from the
  `probe` or `refresh` section, or the margin from a reserve. The missing key takes its default. A
  mistyped key still stops the command, and so does a missing one that has no default, such as an
  account's label or the points of a reserve. The text names its path and never its value. `config
  show` lists every saved setting, most of them with their default.
- A file of the tool that has the Locked box (`chflags uchg`) set no longer ends a pick or a save
  with no cause. The text names the file and the command that clears the flag, and `doctor` names
  each such file before a pick fails. A `.DS_Store` file in the probe folder no longer stops every
  usage check.
- Codex accounts get plainer answers. `config set-main` and `config set <label> email` refuse an
  account of another engine. A Codex account that is signed out shows `signed_out` only while a
  reading would still count, and one whose reading is too old or whose folder cannot be used shows
  why in `status`. `doctor` says to update Codex when it is older than the tested versions. A Codex
  account at or past the limit setting shows as limited in `status`, with its window and reset time.
- Error texts name the cause and the fix. A sign-in check whose answer is not JSON and an
  unknown-option refusal use fixed words and never repeat the program's own output. A failed usage
  check repeats at most a short result word or an HTTP status number from it. A token pasted into
  the wrong place of a command line is not printed back. A write that a folder refuses names the
  folder and `chmod 700`, and a full disk is named. `verify` names the cause when
  the default settings file cannot be searched, is over 1 MiB or cannot be opened, with `chmod -N`,
  `chmod u+x` or `chflags nouchg` where they apply. A `claude` program or a `.local/bin` folder that
  group can write gets `chmod go-w <path>`. A missing `claude` or `codex` shows its install step
  once and whole, an unknown label points to `agent-balancer status`, and a wrong-account text names
  one command. `signin-check` shows the later sign-in end on your own day, `link` names the real
  cause when the default folder's settings file cannot be used, and a `config.json` that is not
  valid JSON no longer promises a backup. `unlink` on a full disk says that the links are already
  removed and that the same command finishes the job, and it rebuilds the status. A log file that
  exists and refuses a write is named, not its folder. A folder account that is not linked says
  which command to run in the `run` error and the pick row. A `claude` that you own and that lost
  its execute bit names `chmod u+x`, and `link --repair` gives one cure when the default folder
  cannot be searched.
- The docs say what the tool does. `docs/ARCHITECTURE.md` lists places where a Claude-only fact
  stays in generic code, and sentences of the architecture page and of code comments that
  overstated, such as `chmod -h -N` for a list entry that may be a link, are corrected. `add --kind
  login` says that a login account comes from `agent-balancer init`. The README says that the app is
  not notarized.
- You need no step before you return to 1.5.0. It does not know the `rules` link of a folder account
  and goes on working with the account, also when the link leads nowhere; only its own `unlink`
  leaves that link behind, which does no harm. The test of the upgrade found that 1.5.0 reads the
  files that 1.6.0 wrote, and that its `uninstall` keeps launch files younger than 10 minutes, as it
  says. The one exception is an event log that still holds a Codex limit line that 1.5.0 wrote
  itself, with the window named seven_day or five_hour: 1.5.0 moves that log aside and starts a new
  one, and nothing is lost. Going back ignores the stored fields that 1.5.0 does not know, so the
  next Fable pick may pay for one more Fable check. The guide says where an older event log sits
  after the return.
- A pool account whose plan has no 5-hour limit ranks by its weekly reset with no command typed. The
  tool decides it each time from the stored readings: at least 12 full readings over at least 3 days
  with no 5-hour window, while the week's use rose by 10 points or more. The first reading with a
  window, a new sign-in, another account key or a changed plan ends it at once, and the stored
  window of an account that had one goes only while another account still shows one at its last
  check. The command `agent-balancer config set <label> no-limit none` says the plan has the limit
  and the tool never guesses, `agent-balancer config set <label> no-limit auto` hands the decision
  back, and `agent-balancer config set <label> no-limit five_hour` still sets it. The main account
  keeps its guard. The menu says No 5-hour limit with a help tag, Manage accounts says Detected,
  `status` prints a line, and `agent-balancer status --json` has a noLimitDetected list. A pool
  account no longer gets the advice or the Set no 5-hour limit button.

## 1.5.0

- Chats on different accounts can now list each other and exchange messages. `agent-balancer
  share-sessions <label> on` lets a folder account use the default folder's sessions folder, and
  `off` ends it. Any chat on that account, on your login account, on a token account and on any
  other account that shares can then send instructions to any of the others. This includes a chat
  that skips permission prompts, so sharing is off until you turn it on. At a terminal the command
  says so and asks for the label. It refuses a chat it can recognize, but it cannot stop one that
  works around the check on purpose. It changes nothing while a session runs on the account, which
  it names. A finished background session counts here too while its process still runs. When a
  session record cannot be read, it changes nothing either, and `agent-balancer doctor` names the
  record. The account's own sessions folder is kept and comes back with `off`. A broken link is a
  warning, and the account stays in every pick. `unlink`, `remove` and `uninstall` take the link out
  too.
- Manage accounts can share a folder account's sessions, with no terminal. The account's panel has a
  Shared sessions row that says On, Off or Broken, or Not known when the tool cannot tell. The row
  has a Share sessions button, Stop sharing while it is on, and both while it is broken. Each click
  opens one sheet and changes nothing until you confirm. The Share sessions sheet says who can then
  send instructions to each other: any chat on the account, on your login account, on a token
  account and on any other account that shares, including a chat that skips permission prompts. The
  Stop sharing sheet says which chats still reach each other while another account shares. Both
  sheets name the account's running sessions and ask you to close them first, because nothing
  changes while one runs; the bar at the bottom then shows which. When sharing is broken, Share
  sessions repairs it and Stop sharing gives it up. Removing an account also ends its sharing, and
  the Remove sheet says so. With an older command line tool, the bar tells you to update it.
- After you remove a folder account, the tool says that the folder that stays holds the account's
  chats and that deleting it deletes them for good. It used to name only the login and the links,
  and an `unlink` that no longer works by then. Manage accounts shows the same answer in its
  bottom bar.
- If you share sessions, turn sharing off before you return to 1.4.0. That version does not know the
  link, so it counts each shared session once for every account that shares. It also forgets the
  link when it saves its own links. The account then shares until you delete the link yourself.
- Trust a project folder once, and your other Claude Code accounts can honor it. Claude Code keeps
  one list of trusted folders for your login account and your token accounts, and one for each
  folder account. After you added a folder account, it asked you again for each project you already
  trust, and from version 2.1.281 on a background session in such a project asked for the trust
  first, or ended with `Workspace not trusted` where nobody could answer. `agent-balancer run` now
  copies the trust you gave a folder on one account to the account it starts. On a terminal it says
  in one line what it copied or why it could not, except for a folder whose trust is never copied,
  or when no other account has a list that can be asked. When one has, each `run` asks Claude Code
  about the folder first, which usually takes under 2 seconds. For a session you start another way,
  also with the line that `agent-balancer run --print-command` prints, run `agent-balancer trust
  ensure <label>` in the folder first. A launcher can do the same between a pick and a launch: exit
  code 0 means that the account trusts the folder, and `docs/CONTRACT.md` says what to do on exit
  code 1. The tool copies trust only when Claude Code itself reports, in the same run, that another
  of your accounts trusts that folder, and Claude Code records it. When none of your accounts trusts
  the folder, the tool records nothing, and Claude Code asks you if it needs to. A trusted folder
  above does not count for the tool, and it never copies trust for your home folder. Claude Code
  keeps your "don't ask again" answers in the project's own folder, so they count on every account
  that trusts the folder. To take trust back, remove it on every account: `docs/GUIDE.md` says how,
  and why one account is not enough. This works with Claude Code 2.1.353 and later 2.1 versions.
  With any other version the tool copies nothing and says so. With a newer one, a folder that the
  account already trusts goes on working. `add` and `doctor` no longer ask you to open `claude` once
  in each project folder. The tool leaves empty lock files, `~/.agent-balancer/locks/trust-*.lock`,
  that an older version's `uninstall` does not delete: delete them by hand if you return to 1.4.0
  and uninstall there.
- The Add an account sheet in Manage accounts shows a folder account's setup as complete once its
  settings are shared and its sign-in is confirmed: every step then has a check mark. The sheet used
  to end with a fourth step, to trust each project in Terminal, that never read done.
- The skill file now has the trust step: before a `claude --bg` or `claude -p` launch, it tells your
  Claude to run `agent-balancer trust ensure <label>` in the folder the session starts in.
- The menu says why an account has no five-hour meter, and Manage accounts can set a plan as having
  no five-hour limit. In the meter's place the menu shows `No 5-hour use reported`, or `No 5-hour
  limit` once you set it, and Manage accounts says `No 5-hour use reported` too for an account whose
  week was read. An account with the setting shows the meter again while its reading still holds a
  five-hour window, because the tool counts that window. When the tool advises `no-limit five_hour`
  for a pool account, Manage accounts shows a Set no 5-hour limit button that runs it, and the
  account then ranks by its weekly reset like the others. In the menu the advice is now a Copy
  button on that line, not a row of its own. Both wait until the account's week was read. The main
  account keeps the command to copy, because the setting lifts the guard on its five-hour use. While
  the setting is on, a line under Add main role says that the main role would have no such guard and
  shows the command that puts it back. The tip of Add main role now says that the role turns the
  account's Fable launches off unless you allowed them. An account with no five-hour window used to
  look as if a reading was missing, and only a command in a terminal could say that its plan has no
  limit.
- When Claude resets an account's limit before its usual time, the tool now takes the new numbers.
  It used to keep the highest use it had read until the old reset time, for up to 7 days, so the
  menu and `agent-balancer status` showed a full account that had room, and every pick sent new
  chats to your other accounts. One low reading can also be a mistake, so the lower use counts once
  two readings in a row, at least five minutes apart, show less than before. With the default
  refresh interval, the new numbers show within about two hours of the reset while the app runs. To
  see them sooner, run `agent-balancer refresh --force`, wait five minutes and run it again. The
  Fable meter is read about once a day. When only the Fable limit is reset, the new number can take
  up to two days, and `refresh --force` does not read it sooner. After an early reset of the week,
  the old Fable use goes too, unless the week's use fell only a little. When it goes, the next
  refresh reads the Fable meter again without waiting for its daily probe. Picks for a Fable model
  also no longer skip an unused account for days after Claude gave its week a new reset time.
- A main account with no Fable setting now takes no Fable launch. It used to take them. It also
  takes no pick that names no model, or a model the tool cannot place, because that session can
  start on a Fable model. So such a pick finds no account (exit 2) more often when your other
  accounts are full. To allow them again, run `agent-balancer config set <label> fable-launches
  true`. The same command with `true` or `false` works for each Claude Code account. `config show`
  prints the setting, with (default) while unset, and `config set-main` says so when the new main
  account has none.
- A running `agent-balancer mcp` server keeps the version it started with. After the upgrade,
  restart each chat or client that uses it.
- After an account recovers from an error or an end, the events record also says what happened to
  the limit the error hid: `limit_cleared` or `limited` right after `recovered`. `state/picks.log`
  and `logs/agent-balancer.log` move to one older copy (`picks.log.1`, `agent-balancer.log.1`) at 1
  MiB, replacing the copy there, and keep a line another command writes during the move; `uninstall`
  removes the copies and `doctor` checks them. An older version's `uninstall` leaves these
  copies: delete them by hand if you return to 1.4.0 and uninstall there.
- `pick`, `run`, a Codex `run` and every command that changes an account answer a held pick lock
  with one text, `pick busy: another command is picking or changing accounts. Try again in a
  moment.` (exit 1), in place of `pick busy` and `Another pick is running. Try again in a moment.`;
  a match on `pick busy` still works. The contract, the orchestrators page and the skill say to wait
  10 seconds and pick again, for up to 5 minutes. `pick` reads the default folder's settings and
  each folder account's links again just before it decides, so an edit made while its probes ran
  keeps out every account the edit refuses. A stored reading counts only when its source is one a
  reader writes (`probe`, `app_server`, `usage_command`), so a hand-made `estimate` reading no
  longer makes a pool account look free; when a refresh of any engine replaces such a file, the log
  notes it once.
- While a refresh error shows, the menu's title says when the refresh failed instead of "Updated
  just now". A usage bar turns red at `picker.limitedAtPercent` when that is below 95, where the
  tool counts the account as limited. With the default of 95 nothing changes. `status --json` and
  `state/status.json` add `settings.limitedAtPercent`, the `picker.limitedAtPercent` setting.
- When a refresh fails, the menu now shows the line of the account that failed. It could show the
  line of an account that was read well. `agent-balancer run` now checks the settings and a folder
  account's links again after it waits for another command. It starts nothing when a link no longer
  holds, or when the settings file was edited meanwhile and neither `agent-balancer doctor` nor a
  pick has read the edit yet. The skill and the orchestrators page now give the exact text of a busy
  pick, and the Python example on that page waits 10 seconds and picks again, for up to 5 minutes,
  in place of ending at the first busy answer. The release check also refuses a workflow that gives
  the install step a shell of its own, which could let a failed install pass.
- `doctor`, `refresh`, `pick` and the menu no longer report `Login rejected` for a signed-in account
  when the program that started them passed no user name. Claude Code answers "signed out" when
  `USER` is missing from its environment. The tool used to pass `USER` on only when its own caller
  had it. Every program the tool starts now gets `USER` and `LOGNAME` from your Mac's user record,
  whatever the caller passes. An account that is signed out for real still reads `Login rejected`.
  If your own program starts `claude` from a recipe and has no `USER`, set it to your user name.
- A launcher that excludes every account but one is no longer refused because of its own earlier
  picks. Each pick reserves part of an account's week for a few minutes, so that picks spread over
  your accounts, and `pick --caller launcher` used to count those reservations even when `--exclude`
  left a single account. An editor that reopened several chats at once could then hear that no
  account has room. The account's own limits still apply, and picks with two or more accounts left
  count reservations as before. This also holds when the one account left is your main account, so
  several launches on one reading can fill its five-hour window. A pick of another engine only, such
  as `--engine codex`, still counts its reservations. A refresh that finds the same use in the same
  window now moves the time shown for that reading, in `status --json` and in Manage accounts; it
  used to keep the older time, so an account looked unread after a check that worked. One lower
  reply in the same window still changes neither the value nor its time.
- "Rewind code to here" works again in an editor chat that a launcher starts from a pick. An editor
  turns file checkpoints on with one environment variable,
  `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING`. `pick --caller launcher` and the MCP `pick` no longer
  list that name in `unsetEnv`, and the launcher texts now say to keep it. Every other
  `CLAUDE_CODE_*` name but `CLAUDE_CODE_CHILD_SESSION` is still removed, and `run`, the sign-ins and
  the probes still drop this one. Edits made in a chat that ran without checkpoints cannot be
  rewound. The text of the MCP `pick` also tells a launcher to set `USER` when its environment has
  none.
- When accounts share their Claude Code sessions, `status` and the menu count each session once. A
  background session counts for the account where its job runs, and a finished one counts for no
  account, even while its process still runs. A chat counts for the account that holds it. A chat
  that you moved between accounts is held by both, so it can count for the account it left. A chat
  you open again from a finished background session counts as in use; it was missing before. `status
  --json` says for each folder account whether it shares its sessions (`sessionsShared`), and null
  when the tool cannot tell. A broken sharing link is a warning and never keeps the account out of a
  pick. The tool interface is now 4.
- A lock the tool lets go is free at once, even while the tool is starting another program, so a
  command that needs it next no longer waits for that start.
- Tests that take a lock again right after it is let go now wait as the tool does, so a busy machine
  fails them far less often.
- The release run installs the formula it built from a local tap, runs `brew test` and removes it
  before it attests anything; when that fails, no release or tag is made. The release check holds
  the release run's install step to its exact commands and refuses a condition on Attest, so a
  release cannot attest or publish an archive whose install, checks or `brew test` failed.
- The release guide pins a shipped changelog entry in the change that starts the next release, not
  in a change of its own, and shows the pin on the three lines the format lint accepts. Step 1 of
  Cut a release now says when to change a moved changelog line: only when it is wrong under the new
  heading. The section After the flip is gone: it named the release in flight, so each version
  change had to edit it, and most of its steps stand in Cut a release and Update the tap. Its checks
  for an install from the tap, the attestation among them, are now the last step of Update the tap,
  and Cut a release says that the final release runs from the same commit as its prerelease.

## 1.4.0

- The README covers each engine and its status, picking across engines, the MCP server, the status
  line and privacy. Its reading-time test allows four minutes, up from two.
- The main account's reserve line fails closed at its edges. A main account whose reserve list has
  no points is no longer picked at zero use: `pick` refuses it with the reserve reason, and `status`
  shows `launchAllowed` as false for it. With no known weekly reset, the line is the lowest point of
  the list. It used to be the first point, which in a hand-edited list can be the highest line. Grid
  tests pin the pick's other boundaries.
- The docs say what the commands print. `docs/CONTRACT.md` and `docs/ORCHESTRATORS.md` say that
  `pick --dry-run` returns no recipe, with `env`, `args`, `launchPrefix`, `launchArgs` and
  `unsetEnv` null, that `status` and `signin-check` exit 1 with a busy line when another command
  holds the history lock, that a window's `usedPercent` and `readAt` can be null, that an account
  with no reading has an empty `windows` list, and that `reserve.daysLeft` can be negative and
  `readingsAge` is 0 for a reading stamped in the future. The orchestrator examples handle a timeout
  and a null `usedPercent`. The uninstall steps in the README and the guide say to turn off Open at
  login first. Tests check these rows against the code.
- The menu ages an account row by the status file's own age as well as the row's stored reading age,
  so a stale row dims and shows how long ago it was read even when the tool has stopped rewriting
  the status file. The menu also reads a status file whose `next` entries have no `reason`. It used
  to count the stored reading age alone, so a stalled writer kept a row looking fresh, and it failed
  to read such a file.
- The writer that saves the tool's files refuses to append to or lock a file that has another hard
  link, and tells you to move the file aside in Terminal. It repeats a write an interrupt cut short,
  syncs the folder after each file replace, sets each folder it creates to 0700 whatever the umask,
  and refuses a file name with a NUL byte. It used to write through a linked file, fail on an
  interrupted write, and let the umask narrow a new folder's mode.
- The gate scripts report what they skip and reject bad input. `scripts/check-safety.sh` and
  `scripts/check-readme.sh` print `banned-strings: list absent, skipped` when the local list is
  missing, and `scripts/check.sh` prints the number of skipped tests. `scripts/release-notes.sh`
  fails when an entry holds more than 120,000 characters, counted as characters in every locale.
  `scripts/build-app.sh` fails when it cannot read the version, and `scripts/package-release.sh`
  requires the first line of the packaged tool's `--version` to equal the release version. They used
  to skip the list without a word, build as version 0.0.0 and accept any output that held the
  version.
- Open at login shows "Approve Open at login in System Settings." under its checkbox when the system
  still waits for your approval, and a refresh clears an old Open at login error and reads the
  system's state again. The app stops retrying a sign-in notice for an account you removed. It used
  to keep an old error until the next change and keep the notice of a removed account.
- The architecture guide gains a module map: each folder of `Sources/`, its job, what it depends on
  and what uses it. CONTRIBUTING.md has a "Working in the code" section on how to run one test
  suite, how the tests are laid out and the no-screen rules, and `llms.txt` links both. Two outdated
  code comments are corrected, and a few more say where the safety scan and the lock order apply.
- The menu, the `pick` end of day, the end date check and the Manage window's end date field read
  the end day in one time zone, the system's, and a running process follows a zone change at its
  next read. A Manage window that is already open keeps the zone it opened with. The app used to
  read the system zone once, so after a zone change it kept the old day while a new `pick` used the
  new one.
- The safety scan catches more. `scripts/check-safety.sh` matches imports of Security, Network,
  WebKit and XCTest however they are spaced or led by a keyword, stream and socket calls, the
  `execl`, `fork`, `vfork` and `forkpty` calls, `NSAppleScript`, a shell named in the runner, and
  the `--bare` and `--safe-mode` flags outside the files that refuse them. Only the two runner files
  that build a child can name the process type, and each `Process` there must set its environment
  within 8 lines. The scan fails on any whole token-shaped literal in Sources or Tests, so three
  tests build theirs at run time, and a sign-in check test no longer falls through to a `claude` on
  the host. CONTRIBUTING.md lists the rules. The scan used to miss these and to exempt the whole
  runner folder.
- Each duplicated helper has one home: the ISO 8601 reader, the pick lock guard, the one-decimal
  percent format, the tool error text lookup and the window display names, which the menu and Manage
  both read from `WindowName`. Four members only tests used moved to test support, the meter order
  lives on `MetersModel.ordered`, three test files are renamed to match their suites, and the
  private refresh recorder is named for what it stores. The change keeps behavior.
- The docs check now reads `skill/agent-balancer/SKILL.md`, `docs/CONTRACT.md` and `llms.txt` as
  well as the README and the guide, flags on a wrapped command line included. It fails, and names
  the file, when a command or flag they show is not in `--help`.
- The engine types and the engine table that other vendors use are in place. A stored account or
  reading can carry an optional `engine` field, and a file without it reads as `claude`. Golden
  files pin the current `pick`, `status`, `refresh`, `doctor` and `run` output.
- `refresh` and `signin-check` share one end earlier than the menu's timeout, so the status is still
  rebuilt, and a sign-in check cut short by that end says so. `refresh`, `pick` and `signin-check`
  end their `claude` child processes on SIGTERM. `refresh` and `pick` warn when the status could not
  be rebuilt because another command holds its lock, and `pick --json` adds a `warnings` list only
  in that case.
- The big files for tokens, launch files, messages, the refresher, status rejections and the menu
  format are split into files in the same folders. Behavior does not change.
- `docs/ARCHITECTURE.md` opens with a start-here index: a short map, a table of the sections to read
  for each kind of change, and an index of the binding contracts.
- Date and time text in the menu, the Manage window and the CLI comes from one shared formatter, and
  every place that reads an end date uses one shared `yyyy-MM-dd` day reader. What you see does not
  change.
- Claude Code runs through the provider layer, and one function builds the runner that every command
  uses. Output does not change.
- `doctor` no longer prints the plan tier, `config show` prints it only with `--emails`, and a plan
  change's issue text names no plan. The safety scan now fails on the file names of vendor sign-ins
  and on vendor log, transcript and endpoint names in the sources.
- `pick --engine <engine>` and `pick --task <name>` choose across engines, and `config set
  task.<name> a,b` sets the engines a task may use. `status --json` gains `engines` and `tasks` once
  an account of another engine exists. Plain `pick` output does not change, and the tool interface
  number rises from 2 to 3.
- The Manage window's view model file is split into four files in the same folder. Behavior does not
  change.
- `agent-balancer add <label> --engine codex` adds your Codex account; `refresh` reads its 5-hour
  and weekly usage through `codex app-server`, and `status` shows a row for it. A Codex read that
  fails or does not match the expected shape leaves no reading, so the account is not picked.
- `pick --engine codex`, or `--task` with a task that lists codex, can return a Codex account with
  its recipe, and `run <label>` starts Codex in your terminal and reads its usage again when the
  session ends. A Claude run and a Claude recipe no longer pass along an ambient `CODEX_HOME`, and a
  task that lists claude and codex skips Claude, with its reason, when only Claude is refused.
- The README, guide, contract, orchestrator page and `llms.txt` say the tool is for your own
  accounts with no pooling and no rollover, and name each engine's documented source. They say Grok
  is not supported yet, and why. The guide adds an optional handoff template that you fill in by
  hand.
- With a Codex account added, the menu groups accounts by engine, each section with its meters and
  how long ago it was read. "Expiring soon" names up to two accounts whose weekly limit resets
  within a day with at least 20% left, each in its own terms, such as "Codex work: 60% of this week
  resets in 5 h". A Codex account that cannot be read shows why and the command that fixes it, and
  one malformed engine entry no longer hides the other engines. A Claude-only setup looks as before.
- `agent-balancer mcp` serves `status` and `pick` to an MCP client such as Claude Code or Codex over
  stdio: `status` answers with the bytes of `status --json --cached`, and `pick` is the same pick as
  the CLI as a launcher, with the same lease and log line. The server never runs a recipe, and it
  frees each pick's child processes once it answers, so a long session keeps finding accounts. `mcp
  --print-config` prints the setup line for Claude Code and the config block for Codex, and writes
  nothing.
- `agent-balancer add <label> --engine codex --kind folder` makes a Codex account in a folder the
  tool creates under its own data folder, and `agent-balancer login <label>` and `logout <label>`
  run Codex's own login and logout there; a typed pick or `run --print-command` sets `CODEX_HOME` in
  its line. `agent-balancer remove` signs the account out first, deletes `config.toml` only while it
  holds exactly the line the tool wrote, keeps any other file and names the folder, and keeps the
  account with exit 1 when Codex does not sign it out. `refresh` and `status` tell a signed-out
  folder account to run `agent-balancer login <label>`, and `pick` leaves out a folder account whose
  folder cannot be used.
- An account whose last day has no local midnight, such as 2026-03-29 in the Azores or Beirut, now
  ends when that day is over instead of an hour into the next one, and the pick, the status and the
  menu agree on the moment.
- A data file, a Codex or probe reply, a session record or an MCP request nested hundreds of levels
  deep no longer ends the CLI, the menu app or the MCP server; it reads as one that does not parse,
  and caller settings say they are nested too deeply. The tool writes UTF-8; a file saved as UTF-16
  now reads as not valid JSON.
- The menu's refresh error line cuts token-shaped text as the Manage accounts bar does: both read a
  failed command's first line through one rule. A token in a refused tool's path shows as
  `[redacted]` there; every other line reads as before.
- Upkeep, which `pick` and `refresh` run, now deletes a temporary file a stopped write left in the
  data folder, `state/`, `backups/`, `logs/`, `locks/` or a Codex account's folder once it is a
  minute old and no write holds it; each write locks its temporary file until the file is in place,
  so upkeep never takes the file of a write still running. Upkeep keeps the newest 5 damaged-event
  copies and config backups and deletes older ones, and never deletes a file with another hard link.
- Antigravity, not verified with a real account yet, stays off unless you turn it on; it then takes
  your one free personal account but reads nothing, not even on a click, until a tested agy version
  is recorded, and `status` shows `no_tested_version` with `agent-balancer doctor`. Signed-out rows
  of every engine name a command that runs.
- `remove` moves a Codex folder account's `config.toml` to a new random name before it deletes it,
  so a `config.toml` another program saves at that moment stays; a file that fails the check moves
  back, and when another file took its name meanwhile, or it cannot move back, it stays under the
  random name, which `remove` names. `doctor` names each folder in the data folder's `engines/codex`
  whose name can be a label and that no account uses, with the steps to sign it out with Codex or
  delete it, and never opens anything in it; it also checks the modes and access lists of `engines`,
  `engines/codex` and each Codex folder account's folder.
- CLI tests no longer hang on a busy Mac: the test helper reads a command's output and errors
  together and feeds its input as the command reads it, and a command still running at its deadline
  fails its test with what it printed.
- The guide says that resuming a Claude Code session on another of your accounts is untested, what
  Claude Code's documentation says about it, and that agent-balancer never moves a running task to
  another account. It also says that a login account and token accounts share one folder and its
  session history.
- `agent-balancer status --line` prints one short line from the saved status for your own Claude
  Code status line; the guide shows the setting to paste yourself, how to keep your own line when
  the command fails, and to remove the setting when you uninstall. A saved use of -0 shows as 0.0%.
- A launcher that picks through `agent-balancer mcp` gets in `unsetEnv` every account home variable
  the recipe does not set, `CODEX_HOME` included, and every credential and sign-in name the tool
  lists by name, whatever the server's own environment holds; it used to get such a name only when
  the server's environment held it, and an MCP client may start the server with almost none. Every
  text a launcher reads now also has it remove each name of the protected families its own
  environment holds, every `ANTHROPIC_*` name, every `CLAUDE_CODE_*` name but
  `CLAUDE_CODE_CHILD_SESSION`, and every `CLAUDE_BG_*`, `CLAUDE_BRIDGE_*`, `CLAUDE_RUNNER_*`,
  `CCR_*` and `CLAUDE_LOCAL_OAUTH_*` name, since `unsetEnv` names a member of those families that
  the tool does not list by name only when the environment `pick` runs in holds it. `codex` starts
  only with the engine table's app-server command and the tool's own requests. A Codex or
  Antigravity read that waits for another read of the same account stops waiting at the command's
  end and reports a timeout, and a Codex read waits as long as the other read can last, from
  `probe.timeoutSeconds`, where it used to wait a fixed 70 seconds. The terminate signal ends the
  tool's child programs before it waits for a write in progress, and a child that outlives even the
  kill signal is left running after two more seconds and read as a timeout, so it cannot hang a
  command or the MCP server. Upkeep keeps an empty temporary file in a Codex account's folder, since
  no byte shows that the tool made it. The menu app and the MCP server follow a change of the Mac's
  time zone without a restart.
- The MCP `status` tool's answer leaves out each account's email and plan name and the names of
  running sessions, because an MCP answer goes into the client's model context and so to that
  client's vendor. `agent-balancer status` prints them as before.
- `agent-balancer run` gives the session your terminal as soon as it starts and takes it back when
  the session ends, so a program that sets the terminal's mode at start no longer stops before it
  draws, and Ctrl-C and Ctrl-\ reach the session. With input from a pipe or a file, or with `run` in
  the background, the start is as before. Ctrl-Z is not supported inside a session started by `run`.

## 1.3.0

- The app's accent follows the copper icon. The usage bars, the main mark, the selected row, the
  primary buttons and the chosen options draw in flat copper, one copper under white text, and the
  bars and marks a lighter copper in dark mode and a darker one in light mode. A status shows as a
  mark in the system's convention, an amber filled triangle for a warning, a red filled octagon for
  a limit near or reached or an error, or a green or red dot, beside words in the system's label
  colors, and a warning or critical usage bar shows its mark beside its percentage. VoiceOver reads
  a mark as warning, near limit (a critical bar below 100 percent), limit reached or error, unless
  the words beside it already say so. VoiceOver reads each usage bar once, and an error says its
  title once, not again at the start of its text. A row greyed for a stale reading dims its text
  only; its bars, dots, marks and main mark keep full strength. The README pictures and the design
  reference show the new look.
- `config set <label> no-limit five_hour` says an account's plan has no 5-hour limit, and
  `no-limit none` takes it back. While the account's stored reading has no 5-hour window, `pick`
  and the status's `next` judge it on its weekly use: it ranks with the accounts that have a
  5-hour window, a main account can be picked while its reserve line allows, and none of its
  reasons says `5-hour use unknown.` A 5-hour window in its reading still counts as before.
  While it is set, `status` prints a `no-limit: five_hour` line under the account's row,
  `status --json` adds `noLimit` to the row and `config show` lists it. A new email on a `login`
  or `folder` account clears it in the same save and says so, and no command sets it from a
  reading. Such an account used to be judged as one with no 5-hour reading: last among pool
  accounts, and never picked as the main account.
- The test that two accounts are probed at the same time no longer times the refresh. The fake
  `claude` holds each probe until the test lets it go, and the test lets both go once both wait,
  so the probes overlap on any machine and a refresh that runs them one after the other still
  fails it. It used to require the whole refresh to end within 1.9 seconds, which a loaded machine
  could outlast, and the second probe to start within the first one's one-second run.
- The three `remove` race tests wait, for at most two minutes, until the waiting `remove` has read
  the account and come to the pick lock the test holds, which its open of the lock file shows, and
  fail with a message that names that wait when it does not come. They used to sleep two seconds
  and count on the `remove` having read the account by then, so on a loaded machine a `remove`
  that read the account after the test changed it failed the test.
- The status lock race test takes the status lock with retries for up to two minutes, where it
  allowed one second, and saves its new reading once both competing rebuilds wait on the lock,
  where it slept half a second, so a loaded machine no longer fails it and a rebuild that reads
  the last state before it takes the lock still does.
- The test that `pick` ranks a token account by the same end rules as a login account runs a pair
  of rules again when the local day changes while the pair runs, and a pick that chooses no
  account or the other one prints its label and reason. An end date of today set before midnight
  counts as ended after it, so a slow run that crossed midnight saw both accounts end and no
  account chosen.
- Tests set their time zone for their own task, so one suite no longer changes another's
  reading.
- The README check refuses a scene source the README pictures are drawn from that holds a
  character other than printable ASCII or a tab, and names the file and each such line, so a name
  written in another script, with or without a leading hyphen, no longer slips past its word and
  address rules, which read ASCII only.
- The architecture layout has a row for each of `scripts/check-release.sh`,
  `scripts/release-version.sh` and `scripts/release-notes.sh`, and CONTRIBUTING.md, the layout and
  the header of `scripts/check.sh` name every step of the gate in the order it runs them, the
  release check included. The install smoke in `docs/RELEASING.md` shows what the dry run prints
  (the full path of each file it made, the formula's `file://` URL and the checksums) and names
  each file by its path in the later steps, and the Update the tap example shows the full paths,
  then the checksum lines, as the Package step prints them.
- The quick start and the install section of `docs/GUIDE.md` tap `jakemismas/tap` and trust the
  one formula with `brew trust --formula jakemismas/tap/agent-balancer` before they install it,
  and say why: Homebrew 7 refuses a formula from a tap you have not trusted, except to install or
  upgrade it by its full name, so `brew info` after the tap, or an upgrade by short name of a
  formula never trusted, could fail. The guide says the upgrade line works once the formula is
  trusted.
- The release workflow stops before it packages anything, and again just before it publishes,
  when the tag `v<version>` already exists on origin at a commit other than the one the run builds,
  and its error names the tag. `gh release create` used to keep such a tag, so the release, its
  notes and its source archives would sit on that other commit. The release check now also fails
  when the Publish step gains an `if:`, passes `--verify-tag` or drops the `v` from
  `gh release create "v$VERSION"`, when a step runs `git push`, and when another line names the
  tag, such as a check that stops unless the tag is already on origin; it reads the workflow's text
  only. Each case of the drifted-file test now also expects the check's error to name the text it
  changed.
- The make-public steps of `docs/RELEASING.md` name no commit count, which went stale with each
  change: step 3 checks that `main` holds no merge commit. Step 6 sets the `main` ruleset Active.
  For an organization, step 7 names a GitHub App that the organization owns, installed on this
  repository only, with write access to contents only; keeps its private key in a deployment
  environment that only the release job, run from `main` with the maintainer's approval, can read;
  says to change the release workflow before adding the second ruleset; and says to check the
  first ruleset again after a move.
- A launch file or a token file that the tool cannot check, such as one whose access list denies
  you `readattr`, counts as one that may hold a token. When `pick` or `run` stops after it wrote a
  launch file, such as when its lease save fails or `claude` cannot be started, and cannot check or
  delete that file, its error names the file and the `chmod` and `chflags` commands that let the
  tool check or delete it, after the error that stopped it, then says to run your own command
  again and that upkeep deletes the file later; the file used to stay, with the token in it, and
  nothing said so. `docs/CONTRACT.md` and `docs/ORCHESTRATORS.md` now say that a `pick` that exits
  1 leaves a launch file only when its error names it, which a caller never uses. `login` goes on
  past each launch file its rewrite cannot check, rewrite or delete, such as one that turned
  unreadable or locked while you signed in, names each one by its path, and each temporary file of
  the writer's it could not delete, with the commands that clear each cause, and exits 1. It used
  to stop at the first launch file it could not rewrite, and to exit 0 while a file it could not
  check, read or delete, or a temporary file, kept the old token. `status` warns
  `launch_file_unchecked` on an account whose live session names such a launch file, and `doctor`
  says so of the session, counts on its `launch files` line each such launch file it can list or
  that a session names, names each label's launch folder it cannot check, such as one at 0755 or
  one whose access list denies you `list`, and exits 1, where both called the file gone with
  `launch_file_missing` and `doctor` counted 0 for such a folder. `add` refuses a label whose token
  file it cannot check, or whose token folder it cannot list, search or check, as it refuses one
  whose token file it can see, and names the commands that let the tool check it.
- A Fable probe that shows the stored Fable use again, in the same window, now gives the Fable
  reading its own read time and weekly use, so `pick --model fable` no longer refuses the account as
  `Fable reading is stale, refresh failed.` from a day after the first Fable reading while each new
  probe confirms the use. A lower use in the same window still never lowers the stored use, and
  leaves the read time as it was. The architecture document says which time the Fable age counts
  from.
- The architecture document's error table and test plan state the duplicate warning's rule as the
  tool applies it: with no 5-hour reset still ahead on one side, as on an idle account or one whose
  plan has no 5-hour limit, equal weekly reset times alone raise `possible_duplicate`. They used to
  say both reset times had to match.
- `pick` with no `--model`, or with a name it cannot place as Fable or not, such as `default` or
  `best`, now skips every account set with `fable.allowLaunches: false`, the main account included,
  and its reason says `Model unknown, so Fable room not checked.` A name with `opus`, `sonnet` or
  `haiku` in it is judged as before. Such a pick used to return an account set to refuse Fable
  launches, whose session could then run a Fable model. The contract, the orchestrator page and the
  skill now say to start `claude` with the same `--model` you give `pick`.
- `verify`, `pick` and `run` now refuse a folder account whose listed link still points at the
  target `link` recorded while the default folder's item resolves elsewhere, as after you point the
  default folder's `settings.json` link at another file, and `status` shows the account's shared
  link as broken. The reason names `agent-balancer link --repair <label>`, which links the new
  target. Such an account used to read the old file while the hook check read the new one. A
  default folder item that no longer resolves, or that the tool cannot check, as when its access
  list denies reading its attributes, now fails the account too, with a text that names the item
  and its fix.
- `pick` now decides on the registry as saved once it holds the pick lock, so a `config set-main`,
  `config clear-main` or `config set` saved while its probes ran or while it waited for the lock
  counts: an account made the main account meanwhile is held to its reserve line. An account whose
  key, kind or email changed meanwhile is still skipped as
  `the account changed while the pick waited`, and an account added meanwhile is neither probed nor
  judged by that pick. Such a pick used to judge each account by the registry it read before its
  probes. With no registry saved by then, as after an `uninstall` that ran meanwhile, or with one it
  cannot read, `pick` exits 1 and writes no launch file and no lease.
- The probe folder cleanup no longer removes the folder of a probe that is still running, whatever
  the clock did: each probe holds a lock on its folder while it runs, and the cleanup keeps any
  folder whose lock it cannot take. Launch file upkeep, and that cleanup for a folder no probe
  holds, judge ages at the earlier of the clock and the newest time the tool recorded, its latest
  lease or stored reading, never a time a file's metadata holds. So the first pass after the clock
  moved forward keeps the launch file of a pick whose session has not started yet, and once the
  tool records a later time, ages count from that time; a clock that moved back is used as it is.
  `docs/ARCHITECTURE.md` says how both treat each.
- When a write stops and cannot delete its temporary file, as in a folder with an append-only flag,
  one whose access list denies you `delete_child`, or one that passes on an entry that denies you
  `delete`, its error names the file by its path, says that it may hold the token, or that it is
  empty when the write stopped before its first byte, and names the `chflags` and `chmod` commands
  that let the tool delete it. `pick`, `run` and `login` print that error whole and exit 1, where
  they said only that they could not write the file and left it in silence. `refresh` names each
  such file that may hold a token and that its upkeep could not delete, and `doctor` names each one
  with those commands and exits 1, where it said that `refresh` deletes them and exited 0. When its
  upkeep does not run, as while another command holds the pick lock or when `state/leases.json`
  cannot be read, `refresh` says so and why, where it said nothing, and names each such file that
  is still there.
- `status`, `pick` and `run` say that the token file cannot be checked, and name the token folder
  and its fix, when you cannot search that folder, where they said `No token saved`. `login` reports
  a token file it could not check at the save as replaced: it prints how many launch files it
  rewrote and that the old token may keep working, and records `token_replaced`, where it reported a
  first save.
- Every number in `config.json` has an upper bound as well as a lower one, so a hand edit can no
  longer crash the menu app: a span is at most one week (10080 minutes or 604800 seconds, the range
  `config set` takes for the refresh interval), a count of days at most 36500, and a percent at
  most 100. A command that reads the config stops on a value past its bound, with a message that
  names the field and the range, and docs/ARCHITECTURE.md 7.1 lists every range. The menu app works
  out its refresh interval and stale bound in arithmetic that cannot overflow, and reads a percent
  in the status file that is not a finite number from 0 to 100 as missing. A session record whose
  `pid` is a boolean or not a whole number counts as a record without a pid, which still protects
  the launch files it names.
- The personal-data scrub redacts the whole name of your own home folder when it holds a space,
  an address whose local part holds letters outside ASCII, and an address at a bare host name with
  no dot after the `@`. Each pick reason goes through the same scrub before `state/picks.log`
  keeps it.
- A HOME that is not an absolute path, or that has a `..` segment, stops every command and the
  menu app with a message that names HOME, before they read or write anything, and the render
  flags check HOME by the same rule. A relative HOME used to move the data folder with the folder
  you ran the command from, and a `..` segment could move it through a link. An unset or empty
  HOME falls back to the home folder the user database names, checked by the same rule; it used to
  follow `CFFIXED_USER_HOME`, which can name a folder under the current one.
- A `refresh` that the menu ends after its 300 second timeout now keeps a token account's
  rejection that a finished probe found, also when that probe's status rebuild had not finished:
  `refresh` writes the rejection to `state/token-rejections.json` as the probe answers, and the
  terminate signal waits for that write, so `pick` and `run` keep the token out. A reading that a
  working probe stored still shows at the next rebuild, and another error is still lost until the
  account's next probe. A Fable probe whose rejection the status could not record is no longer
  counted as tried, so the next `refresh` runs it again. Such a rejection used to be lost, and
  `pick` and `run` accepted a token whose sign-in failed.
- A probe's result now counts only for the account it was made for. A `pick` or `refresh` that
  probed an account while it was renamed, or removed and added again, no longer records that probe
  for the account now under its label: a rejection of the old account no longer makes `pick` skip
  the new account as `login rejected`, and a working probe of the old account cannot end the
  rejection of a new token whose first check failed, so `run` still refuses that token.
- A `claude` lookup that a system policy stops, such as a sandbox profile or privacy protection, now
  says so and names no `chmod -N`, which could not clear it. A folder of yours whose mode keeps you
  out now names `chmod u+x`, and an entry whose owner the tool cannot read names your own `chmod -N`
  for when it is yours, where both named none. No refusal names a `chmod -N` for your home folder,
  which would also drop the entry macOS keeps there, however a path spells it, nor any command for a
  link that leads there; it says to check the home's list with `ls -led ~` instead, or, when you
  cannot read the home's attributes, why neither `ls -led ~` nor `chmod -a` works there. A link
  whose own list denies you `read` says that no chmod can clear that list, and a stop that a flag or
  another owner may keep from every command of yours says so. The rights that pass the access list
  check are reading, running, listing, searching, reading its attributes or list, and `synchronize`,
  which the 1.1.0 entry left out. Tests now set each rights bit alone on the binary and on
  `~/.local/bin`, and pin a locked entry whose attributes you cannot read.
- `pick` and `pick --dry-run` now refuse a `claude` the runner refuses before any sign-in check or
  probe, for every kind of account, and exit 1 with the whole refusal. A login or folder account
  used to be skipped with the refusal cut at 200 characters, and a dry run named an account. Every
  `chmod -N` the binary checks name now says that it drops every entry of that access list, and a
  folder of root's that others can write, with its sticky bit off, gets `sudo chmod go-w`. The menu
  bar card and the Manage accounts window show a refusal of the command line tool and its fix
  instead of "not found". The README names the real target's folder among what must be owned by you
  or root, and the guide says why a group-writable umask gets each new cask or npm version refused
  until `chmod -R go-w` runs on its folder.
- The architecture now states what the `claude` binary checks leave unjudged: the path found is
  started, so a link swapped after the check runs another program; the folder of a link the lookup
  follows and the folders above the real target's folder are not judged; a program `claude` starts
  by name, such as `node` or `security`, is found on `PATH` unchecked; and the line that `pick` and
  `run --print-command` hand out runs the `claude` your shell finds, which the threat table no
  longer counts as covered. It also says why the menu app judges no folder of the command line tool.
  Tests pin that `pick` and `run --print-command` go on when no binary of the fixed list exists, and
  that the native installer, a Homebrew cask and an npm install pass.
- `remove` now stops before it deletes anything when the folder checks refuse `launch/` or the
  label's launch folder, such as a `launch/` you cannot search or a label folder that is a link or
  wider than 0700, so a folder account keeps its links, and when the lease file cannot be saved, so
  a refusal that check can see no longer comes after the token file is deleted. That check may
  leave an empty file in `state/`, which its text names. A stop before the registry save, after a
  folder account's links were forgotten, says so and that `agent-balancer link <label>` records them
  again. The stop for a launch file `remove` cannot overwrite or delete names the `chflags` and
  `chmod` commands that let a rerun clear it, and a file it cannot overwrite stops it whatever it
  holds. Each of the writer's folder refusals that names a `chmod` names `chflags nouchg,nouappnd`
  first, but for two that a lock never meets (an append-only flag can meet one of them), so the
  commands for a locked folder no longer fail with Operation not permitted. The Manage accounts
  window shows a `remove` stop whole instead of cutting it at 240 characters. The architecture and
  the guide say what `remove` does in each case, and that no command it names clears a lock a
  program set on an entry whose access list denies you `readattr`.
- Every name check now anchors its pattern at the very start and end of the name, so a name that
  ends in a line break or a carriage return no longer passes as the name before it: a caller's
  `env` name, a `launch.envNames` or `launch.settingsKeys` entry, a name in the default folder's
  settings `env`, an inherited name a launcher recipe unsets, `--model`, `events --type` and a
  window name in a probe reply. A config that lists such a name fails every command that loads
  it, and `--model` with one exits 1; on some systems both used to pass. A probe entry whose
  window name fails the check still has its usage and reset time checked, so a bad value there
  fails the reply as `check_failed`, where it used to pass; one with good values is still dropped
  and the reply still parses. A stored reading drops a window whose name fails the check when it
  loads. A `jobs/` folder whose name is too long for a job id still keeps the launch files it
  names from upkeep. The architecture states each pattern in its anchored form.
- `launch.envNames` and a caller's `env` never take `SSLKEYLOGFILE`, `JAVA_TOOL_OPTIONS`,
  `JDK_JAVA_OPTIONS`, `_JAVA_OPTIONS` or any `OPENSSL_*` name, or a `CLAUDE_*` name outside the
  protected group that the installed `claude` uses to start a program, name a folder or file its
  hooks, plugins, mods, skills or memory load from or write to, change permissions, route
  requests, join another session or bill a project, or whose use a byte search of it could not
  settle, such as `CLAUDE_DEV_MODS_DIR`, `CLAUDE_PTY_HOST_EXEC`, `CLAUDE_REMOTE_WORKFLOW_SCRIPT`
  and the `CLAUDE_PLUGIN_*` family. A config that lists one, which used to load, now fails every
  command that loads it. `CLAUDE_ROLE`, `CLAUDE_CLIENT` and names of your own still pass, and the
  architecture lists every refused name and says why the other `CLAUDE_*` names pass.
- The two typed strings follow one rule: `launchArgs` now takes only a launch file path that
  passes the folder pattern, as `launchPrefix` does. Under a data folder whose path holds a
  space, `$(` or a letter outside ASCII, a typed `pick` of a `login` or `token` account and
  `run --print-command` of one, which used to go ahead, now refuse and exit 1, as for a `folder`
  account. By then they may have written the probe's readings, the status, events and lock
  files, but never a lease, a launch file or a `picks.log` line. `run` without the flag still
  passes the launch file path to `claude` as one argument and starts it there. `pick` without
  `--json` prints `launchPrefix` and `launchArgs` exactly as the JSON answer holds them, so the
  prefix no longer shows in an extra pair of quotes. Outside a chat shell, `run --print-command`
  refuses an argument that holds a newline, a tab or another control or non-display character
  before it writes anything, where it used to print it in `$'...'` form; `run` without the flag
  still passes such an argument to `claude`.
- One rule judges a `CLAUDE_CODE_` name the tool does not list, whatever its length, in your shell
  and in the default folder's settings `env`: a name that holds `SIMPLE`, `SAFE`, `RESTRICT` or
  `HOOKS` may switch hooks off, except six names that `claude` 2.1.332 reads for something that
  leaves hooks on, such as `CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS` and
  `CLAUDE_CODE_SIMPLE_SYSTEM_PROMPT`. A typed `pick` or `run --print-command` from a shell that
  holds one of the six now gets a line, and the refusal names the variable. A worded name outside
  the six in the settings `env`, such as `CLAUDE_CODE_DISABLE_PERMISSION_PROMPT_NOTIFY_HOOKS`, which
  stops the permission prompt's Notification hooks, skipped no account unless it was a listed name;
  it now refuses as hooks off every account that reads that file, as `disableAllHooks` does: every
  `login` and `token` account, and each linked `folder` account that shares it. A pick, a launcher's
  included, chooses none of them and exits 2 when no other account is left. The scan reads a
  settings `env` name of any length, so a credential name over 64 characters there counts as
  `key_in_settings` too. The settings verdict that `run` and `link <label>` read moves to a new
  schema, so after the update each refuses once with "Settings changed since the last check" until
  `agent-balancer doctor` or another reader runs.
- A `login` whose new token's first check works now ends the rejection of the token it replaced at
  the next status rebuild that saves the state, also when the first check's own rebuild was skipped,
  saved no state or failed. The replaced token's rejection, when dated ahead of the clock, used to
  keep the account out until the clock passed its time. A token account's rejections and stored
  readings keep the stamp of the token file they were for, so a rejection of the new token found
  after that check still keeps it out, whatever the clock read. A `state/token-rejections.json` that
  cannot be read is no longer written over by the next rebuild: it keeps every token account out of
  `pick` and `run`, and `run`'s refusal, `status` and `doctor` name it with its fix.
- An email change on a `login` or `folder` account that the registry save refuses, a token save in
  `login` whose token file write fails once it deleted the label's stored reading, and a `remove`
  whose lease or registry save fails after that delete, now run the status rebuild with that reading
  marked as dropped before they exit 1, so `events` no longer shows a `limit_cleared` for a limit
  that did not clear. The architecture says what such a change keeps.
- A stored reading that its delete leaves in place, as in a `state/readings` folder at 0500, on a
  locked reading file or under an access list entry that denies delete, now stops the command with a
  text that names the readings folder and its fix. `config set <label> email <new>`, `config set
  <label> label <new>`, `add` and `init`, which went on as if the reading were gone and exited 0,
  now save nothing and exit 1, and so does the token save in `login` when the delete fails after the
  sign-in, so the old reading never judges the new email, label, token or account. `remove`, which
  exited 0 and left the reading, now exits 1 before it deletes the registry entry, says what it
  deleted and kept, and finishes on a rerun once the reading can be deleted. A missing reading, and
  an entry that is not a regular file of yours, such as a link, still count as deleted.
- `config set <label> label <new>` now moves the account's reading and copies its open leases to the
  new label before it saves the registry, so a rename whose lease file cannot be written, as with
  `state` at 0500, saves no new label and exits 1 with `The label was not changed.`, where it saved
  the rename and left the open picks counting for the old label. A rename that the registry save
  refuses keeps the account and its leases under the old label, with no reading. When the old
  label's lease entries cannot be dropped after the save, it exits 1 with a text that says the label
  changed and names those entries in `state/leases.json`, and every open pick still counts for the
  new label. The architecture states the order and what each failure leaves.
- `remove <old label>` after a rename now leaves the launch file of the renamed `login` account's
  recent pick under that label as the pick wrote it, byte for byte, whatever kind of account it
  removes, so that pending session still starts. Before, a `token` account's remove turned the file
  into a tombstone and a `folder` account's deleted it. While such a file holds anything but the
  bytes the tool writes, such as a repeated key, another text encoding, a credential name or the
  removed token, `remove` stops before it changes anything and names the file. `remove`'s read-back,
  a token save and `uninstall` now take a file for a tombstone only when its bytes are exactly what
  the tool writes for one, and a token save clears a file that only reads as one or as a file
  without a token instead of leaving it.
- `uninstall`'s texts for a folder of the tool's that is wider than 0700, cannot be opened or
  searched, or has an access list that lets another user or group in now say to run
  `chflags nouchg,nouappnd` on the folder first if it is locked, since a lock keeps `chmod` from
  changing it. Its closing text names each temporary file it could not delete by its path, so no
  command passes through a link where a label's folder belongs. The architecture document now
  states the cases its named commands do not clear: an append-only flag on a token, temporary or
  launch file or on the folder that holds one, which `chflags -h nouappnd` clears, and an entry of
  another user's, which only that user or an administrator can change.
- When `uninstall`, or another command that takes the pick lock, cannot open or make the lock
  file, its text names `locks/` or the lock file and the commands that clear the cause: on
  `locks/`, `chflags nouchg,nouappnd`, `chmod -N` and `chmod 700` when the lock file is missing and
  cannot be made there or you cannot search `locks/`; on the lock file, the `chflags` that clears
  its flag, `chmod -N` and `chmod 600`, or `chmod -h -N` when it cannot be checked.
- A text for a file or folder the tool cannot check no longer says to run plain `chmod -N` when
  `chmod -h -N` says Permission denied. On a link whose own access list denies you `read`, that
  command changed the access list of what the link points to, which can be outside
  `~/.agent-balancer`, and the refusal stayed. Each such text names `chmod -h -N`, which acts on
  the entry itself, and ends by saying that where it says Permission denied the entry's own access
  list keeps you out too and it may be a link, so no command named there clears that list. A text
  for a file the tool checked is a regular file of yours names plain `chmod -N` on that file. A text
  that names a label's launch files by the pattern `l-*.json`, `doctor`'s among them, names each
  command with `-h`, since the pattern may match a link. `login` waits up to 30 seconds for the pick
  lock before it saves a new token; when another command holds the lock longer during a sign-in,
  `login` stops before the save and says the new token was not saved. `verify` prints a folder
  account's refusal once, not twice.
- For contributors: code that is not about Claude Code no longer spells Claude-only facts. The
  test of a binary, the window lengths, the probe's arguments, Claude Code's variable names, the
  account kind families, the token and sign-in time limits and the scrubber's secret prefixes
  each have one named place, and every command, file, text and JSON field stays the same.
- For contributors: the new panel and window tests put no window on screen and take no focus. The
  menu panel is ordered in, made key and ordered out through a presenter every caller must pass, the
  Manage window, the Dock icon and app activation come only from calls the app passes in, and the
  panel height tests lay the panel out without showing it. A test fails when a test source, a string
  interpolation included, calls a method that orders a window in, makes it key or main, changes its
  visibility or full screen, activates or hides the app, changes its activation policy, makes a
  status item, runs a modal or a sheet, opens a file panel or a pop-up menu, or asks the workspace
  to open something, and when a test names the app's real Manage window or Dock calls, builds the
  app's delegate or its live panel presenter, or makes its menu bar item.
- For contributors: CI's check job may run for up to 60 minutes, up from 20, and the release
  check fails when that limit is not 60 minutes. The release workflow's job, which runs the same
  check before it packages, may run for up to 90 minutes, up from 45; no check pins that limit.
  The Manage accounts end date tests drive real windows through every way an edit ends: they take
  about 8 minutes on a recent Mac and 15 minutes or more on CI's runners, where 20 minutes stopped
  the check before they finished.
- The tile icon keeps its two eyes and its chevrons at small sizes: below 64 points the app draws
  each eye at least 2 points across and each chevron at least 1.25 points thick, so the menu header
  and the Manage accounts window's title show the eyes the desktop icon has. From 64 points the
  drawing is the design file's own.
- The menu is a borderless panel under the app's menu bar icon, drawn on one surface, the system's
  Liquid Glass on macOS 26 and later and the system's menu material on macOS 14 and 15, in one
  rounded shape with the system's shadow: 15-point continuous corners on macOS 26 and later, as on
  the system's Battery and Wi-Fi menus, and the 10-point continuous corner of macOS 14's Control
  Center menus on macOS 14 and 15. The icon shows as pressed while the menu is open, and the menu
  closes on a second click on the icon, a click elsewhere, Escape, another app or Space and opening
  Manage accounts. Each time it opens, it starts at the top of its list, as the system's menus do.
  Choosing Manage accounts in the menu, or pressing Command-comma while the menu is open, opens the
  Manage accounts window in front, or brings it to the front, restored, when it is already open or
  minimized. The app makes that window only when it is asked for, so no window appears at launch or
  at login, and the app has no Settings menu item; App Settings opens from a gear in Manage
  accounts' title bar. The Manage accounts window draws on the standard window background, with its
  groups on it and no box or fill of the app's own. Its Remove buttons, in the window and in the
  confirm sheet, draw their label in red, in the neutral outline of the set-up Copy buttons, on
  every macOS version, with no bezel, because red on the system's bordered button reads under 2:1 in
  dark mode and macOS 14 drew it without red: the system red in dark mode, and in light mode the
  darker increased-contrast red of Apple's color guidelines, because the plain red reads under 3:1
  on the window on macOS 14. Outlined buttons dim while pressed and show the system focus ring when
  Keyboard navigation is on. The menu and the window follow light and dark mode, with the system's
  label colors and separator. Each section of the menu is set off by a thin separator, as in the
  system's own menus, and Next launch has a bold header in the primary label color; the account
  settings sit in groups under titles in the same style, with no grouped form behind them. No fill,
  border or shadow of the app's own is drawn behind them, and apart from the icon no gradient is
  drawn in the menu or the window: every bar, button and mark is one flat color. The copper bars and
  marks keep 3:1 contrast or more, with 3 percent to spare, against the menu panel measured over a
  real backdrop and the window, in light and dark mode, and the text on a copper fill keeps 4.5:1.
  The main, pool and ends-soon badges are text alone.
- While a refresh runs, the refresh arrow in the menu's header turns, for a refresh the timer starts
  too, and when the refresh ends the arrow stops and the time of the update fades in; with Reduce
  Motion on, the arrow pulses instead. While the menu is shown, VoiceOver says Refreshing, then
  Updated or Refresh failed.
  The menu used to add a Refreshing... row under its header while a refresh ran, which changed its
  height.
- A usage bar in its amber warning color is darker in light mode, so it stands out at 3:1 or more
  against its track and the measured light backgrounds.
- When `disableAllHooks` or a hooks-off name in the default folder's settings `env` switches hooks
  off, the `settings_changed` text of `status`, `doctor`, `pick`, `run`, `verify`, `link <label>`
  and the menu banner names that setting, says that it is set in `~/.claude/settings.json`, in its
  `env` key for a name, and says to remove it, then run `agent-balancer doctor`. It never names
  `link --accept-source-change`, since recording the hooks again cannot switch them back on, and
  that command now exits 1 with the text and records nothing while hooks are off, where it used to
  record them and leave the status changed. `doctor`, and `link --accept-source-change` when it
  finds nothing to accept, now pass what they read to the status, so once the setting is gone
  either one clears the text from `status` and the menu. Every other cause of `settings_changed`
  keeps its text.
- `remove` drops an account's open picks from the lease file only once the registry save is done,
  so a registry save that refuses, as while another folder account's folder is wider than 0700,
  keeps the account with its picks still counted, and its text says what was deleted and kept and
  to run `remove` again. A lease save that fails after the registry save says that the account was
  removed, that its picks stay in `~/.agent-balancer/state/leases.json` until they end on their own
  within the lease time, and that a rerun of `remove <label>` drops them sooner while no account
  has taken the label; for a `folder` account it says that the folder stays with its login and
  links. A remove that finds another account under the label at its registry save keeps that entry
  and says to check it with `status` first. A rename that the registry refuses names each copy it
  could not take back after the refusal. `config set` on an account whose `accountKey` another
  account shares now exits 1 and changes nothing, where it exited 0 and could treat the change as
  a rename onto the other account. The architecture says that a refused save that drops a reading
  can record a second `limited` for the same limit.
- On macOS 27 the menu opened as an empty strip, and 1.2.0 does the same there, because the height
  the app measured for the menu never reached its window. On macOS 14 it opened at one fixed height
  whatever it held, and cut off a taller menu. The menu now opens at its content's height, up to
  75% of the visible height of the screen it opens on. It scrolls only past that, and shows no
  scroll bar while it fits. It takes the screen of its own window each time it opens, and resizes
  when the displays change.
- The menu's Next launch section lists one row per pick: the account's label, with what it is next
  for at the trailing edge, "All models" or "Fable", or "All models and Fable" when one account is
  next for both. A pick with no account reads "No account has room", and when neither has one the
  section holds just that row. The picker's reason no longer shows in the menu; `pick` and
  `status` print what they printed before.
- A pool account's end badge shows its warning triangle only from 3 days before its end date and
  once that date has passed, where it showed one always, and shows the year when the end is a year
  or more away, for example "ENDS DEC 10, 2027"; the Manage accounts list shows the year the same
  way. An account marked ending soon, with no date, shows the triangle only once it has ended.
- In the Manage accounts window, when an end date edit ends, by closing the window with its close
  button or Command-W, by moving to another control or by switching to another window or app, the
  date the field shows once the edit ends is saved at once, digits still being typed included, and a
  part emptied with Delete comes back as it was; a date typed after a click on the field used to be
  saved only at the next close. A part-typed year or a date before today saves nothing, and the
  field goes back to the saved date, where today's date could be saved in its place. An edit that
  ends while another command runs, such as a sign-in, is saved when that command finishes. On a
  daylight saving day that skips midnight the field shows the saved date, where it showed today.
  Quitting the app while a date is being typed saves nothing, as before.
- The ? beside a label in the Manage accounts window and its Add sheet opens a small popover with
  its sentences on a click, or on Space when keyboard navigation reaches it, where a click did
  nothing. Hovering still shows them as a help tag, and in the Manage accounts window now also while
  another app is in front. VoiceOver reads it as a More info button, then the sentences.
- Known issue in the Manage accounts window: picking today in the end date's calendar keeps the
  saved date (to end an account today, type the date).
- Known issue: On macOS 14 and 15, Escape in the end date's calendar can leave the Manage
  accounts window not answering clicks until you switch to another app and back; later versions
  have not been checked. Close the calendar with Tab or a click.
- Escape closes the popover of a ? while it shows, where the popover stayed open on macOS 14.
- Manage accounts is drawn on one background. Its groups, each under its title, sit on the
  window background with room between them, with no grouped form behind them, and the selected
  account keeps its copper highlight. Each account's heading has an Open usage page button, which
  opens claude.ai's usage page in your browser, where the browser shows the account signed in to
  it. A gear at the right end of the title bar, named "App settings" for VoiceOver, opens App
  Settings, a small window with Show Fable meter and Open at login that closes with Manage
  accounts.
- `scripts/capture-readme.sh` makes the README pictures from a capture build of the app with made-up
  accounts, over a made-up backdrop, and `scripts/render-views.sh` no longer writes them; a full run
  also refreshes the design reference's pictures in `design/screenshots/`, so both sets show the
  running app. The capture refuses any home it did not just make, and the README check and the
  safety scan read `scripts/readme-fixture.sh`.
- Each account row shows a "5 hours" meter with its percentage used and its reset time whenever the
  account has a five-hour reading, with the same tones, marks, contrast and VoiceOver reading as the
  other meters; an account set with `config set <label> no-limit five_hour` shows none. The reset
  line under the meters names the five-hour and the weekly reset on one line, for example "5 hours
  resets 5:00 PM" beside "All models resets Fri 9:00 AM".
- When an account's readings span seven days or more and none carried a five-hour window, its row,
  the Manage accounts window and `status` suggest
  `agent-balancer config set <label> no-limit five_hour`, with a Copy button in the app. Nothing
  sets it for you. History is pruned to `history.retentionDays` at most once a day, so a short
  retention can keep the suggestion from showing.
- The Fable meter is hidden by default. "Show Fable meter" in App Settings, or
  `agent-balancer config set menu.showFable true`, shows it again without a restart; `config show`
  lists the setting. The picker's Fable choice and the Next launch Fable row work either way.
- `agent-balancer --version` prints a second line, `interface 2`, and the menu app reads that number
  at launch and before each command to know which commands the tool has. When the command line tool
  is out of date for the app, the menu and App Settings show one notice, "The command
  line tool is out of date. Update it to use every feature:", then `brew upgrade agent-balancer`
  with a Copy button and a line naming both versions and interfaces, and Show Fable meter stays off
  until the tool is updated. A newer tool, or a failed sign-in, is never shown as out of date. When
  a current tool does not accept a command, the menu, the Manage accounts bar and App Settings say
  so, offer
  `agent-balancer doctor` with a Copy button and name both versions. Turning on Show Fable meter
  with an older tool used to show the tool's raw usage text.
- Sign-in warnings start from the earliest end Claude Code documents: `claude auth status --text`
  gives a login's end as a range, and the JSON form gives only the later date, from which login and
  folder accounts were warned 7 days before. A row now shows a notice from 14 days before the
  earliest end, a warning from 3 days and an error once the sign-in has ended, for login, folder and
  token accounts alike, with the exact command to run (`claude auth login` or
  `agent-balancer login <label>`) and a Copy button. The app posts one macOS notification when an
  account first reaches a warning or an error, and none again until the account signs in again, even
  when a later check reads only the later date. It re-checks every sign-in end once a day with the
  new `agent-balancer signin-check`, which runs only `claude auth status`, tries again an hour after
  a check fails, and never runs it during its own refresh. `signin-check` says when a check could
  not be made, keeps the stored state as from an earlier check and exits 1; a signed-out account is
  reported as signed out. The app writes no file for its notices: the new
  `agent-balancer signin-noted <label> --ends-at <instant>` records the sign-in a notice was given
  for.
- `status --json` and `status.json` list every stored usage window of each account with its name,
  percentage used, reset time, reading time and source, including windows the menu does not show;
  the sign-in end, level and command as `signIn` (with `notifiedEndsAt`); the five-hour suggestion;
  and the Fable setting as `settings.showFable`. `docs/CONTRACT.md` documents each field, and
  existing fields keep their names and meanings; `docs/ORCHESTRATORS.md` shows one read for an
  orchestrator. `status` prints the five-hour suggestion under its row. The `login_expiring` warning
  and event follow the earliest documented end, one event per end day.
- `config set refresh.backgroundMinutes` or `config set menu.showFable` with an extra word after the
  value prints the usage line and exits 1, where it answered that no account had that label.
- VoiceOver reads each Copy button for a command by what the command does, for example "Copy the
  command that sets no five-hour limit for work", where it read only "Copy command".
- VoiceOver names the account on each row's Show steps button, for example "Show steps for pool-c"
  and then "Hide steps for pool-c", so the buttons of different rows can be told apart; the button
  still shows "Show steps".
- The menu ends in one section of actions, as the system's menus do: Refresh now (Command-R),
  Add account... (Command-N), Manage accounts... (Command-comma) and Quit agent-balancer
  (Command-Q). Add account... opens Manage accounts with its Add sheet. Open at login is in App
  Settings and Open usage page in each account's heading in Manage accounts, and neither is in
  the menu. The menu is wider, so a reset line that names both the
  five-hour and the weekly reset stays on one line and the usage bars are longer. Every bar ends
  at the same point, a small gap before a right-aligned percentage column as wide as the longest
  value. Every Next launch row, "No account has room" included, uses the primary label color,
  as its header does. There is more room between accounts and between an account's lines, and
  each separator has the room around it that the system's own menus give theirs. The menu used to
  split its actions into two sections, with Open at login as a checkmark item, and to wrap a long
  reset line onto a second line.
- After a refresh, the menu shows what changed: a row whose values changed sharpens from a brief
  blur, its changed percentages and reset times roll to their new values, and its bars slide to
  their new lengths. Rows and values that did not change stay still, and nothing moves for a
  change made while the menu was closed. With Reduce Motion on, changed values cross-fade in place
  instead, with no movement or blur. Values used to change in place with no sign of what changed.
- Before the first account is registered, the menu shows one setup step instead of a red error:
  register the signed-in account, with `agent-balancer init` and a Copy button. Manage accounts
  shows the same step, alone in its details. Once an account is registered, neither shows any
  setup, and it does not come back while an account is left, whatever its kind, role or sign-in;
  Add account... adds more accounts. When `config.json` can be read, the accounts it registers
  decide, whatever the status file lists: the setup shows as soon as the last account is removed,
  in place of any rows an older status file still lists, and never once `init` has registered an
  account, while Manage accounts says it is reading accounts until the status file lists them.
  Without a `config.json` that reads, the app counts the accounts the status file lists, and a
  status file that is missing or cannot be read beside a `config.json` counts as holding them, so
  a failed read never shows the setup. With the tool missing or refused, the menu keeps its tool
  card while Manage accounts shows the setup. Refresh now before setup no longer shows a red error
  line or announces a failed refresh. Before `init` the plus button in Manage accounts is off and
  the Add sheet does not open, and Add account... in the menu opens Manage accounts on the setup.
  The menu used to offer only `agent-balancer init` to copy, a refresh before setup showed the red
  error "Setup has not run", and Manage accounts said only "No accounts yet. Use the plus button."
- Manage accounts shows the selected account's details in five titled groups on the window
  background: Account (label, kind, role, the main account's reserve line, email and plan), Usage
  (the 5-hour, weekly and Fable windows, whatever the menu's Fable setting, and every other window
  the status holds, each with its bar, percentage used and reset time, then whether a limit holds
  the account and until when, the sessions in use, and when it was last checked), Sign-in (its
  state, when the sign-in expires, the later end when Claude Code gives a range, its warning level
  and the command that fixes it with a Copy button), Warnings (every warning the account carries,
  each in its own words) and Details (the end date, shown in words for a login account, the 5-hour
  no-limit setting and a folder's path). A value the status lacks reads as words, such as "Not
  known", never as a blank, and VoiceOver reads each group's title and then each row as one
  element, for example "Weekly all models, 42 percent used, resets Monday 9 AM". An ended account
  whose sign-in has no warning reads "Account ended" as its warning level, never "None", and an
  account whose sign-in was rejected before its end was read reads as an error with the command
  that signs it in again. A long sign-in state, such as "Signed out since" a day and time, wraps
  onto a second line rather than being cut at the window's smallest width. The details used to
  show the sign-in state, the role badge, the email and plan, a token's expiry and a folder's
  path and links, with no usage or kind.
- Add main role, on a pool account's Role row in Manage accounts, gives the account the main
  role: it runs `agent-balancer config set-main <label>`, which adds the role and its reserve and
  never moves it, so other main accounts keep theirs, and it asks for no typed label. Its tip
  says so: "Gives this account the main role and its reserve. Other main accounts keep theirs."
  The window reads the status again first and runs nothing for an account that is gone or main
  already. Taking the role off stays in Terminal: a main account's Role row shows "To remove the
  main role, run this in Terminal." and `agent-balancer config clear-main <label>` with a Copy
  button, and the window never runs it. Linking, unlinking and removing a main account stay in
  Terminal too. Giving an account the main role used to need Terminal.
- Open Manage accounts, the menu's fix for an account signed out, with no token or not linked,
  opens the window with that account's Sign-in group scrolled toward the top, as far as the details
  scroll, and VoiceOver on its title, so the fix is in view however much comes before it.
- The README is shorter and opens with one sentence on what the tool does and who it is for; the
  rules on where `claude` must be and the file modes moved to the guide, and the FAQ links the
  orchestrator page. A new `llms.txt` gives AI search tools the project's summary, its main
  commands and its docs. docs/ORCHESTRATORS.md now opens with the whole path, start to finish:
  read `agent-balancer status --json --cached`, pick with `agent-balancer pick --json`, and launch
  with the recipe the pick returns; `agent-balancer run` stays a command for a person.
- The Manage window's "On" end date now starts at today, however long the app has been running.

## 1.2.0

- The folder that holds the `claude` binary's real target counts too. Every command that would
  start `claude` refuses a binary whose real target sits in a folder that is not owned by you or
  root, that group or others can write, or whose access list lets another user or group change
  it, as it refuses `~/.local/bin`; Homebrew's bin folders stay unchecked. The refusal names that
  folder and, where running it clears the refusal, `chmod go-w` or `chmod -N` on it, after the
  `chflags` that clears a lock, and `doctor` prints it and exits 1. Before, that folder at mode
  0777 or with an `everyone allow add_file,delete_child` entry left `doctor` at exit 0. `pick` and
  `run --print-command` refuse every binary these checks refuse, with the same text, before they
  write a launch file, where they used to hand out a token account's launch file for it. The menu
  bar app refuses the command line tool when its access list lets another user or group change it
  or its lookup stops, as the runner does for `claude`, where it used to test only the owner and
  the mode.
- The test that each pass of the menu app's file loop tells the Manage window to read `status.json`
  now steps the running loop one pass at a time and waits on no timer or deadline, so a busy CI
  runner no longer fails it. It used to give two timed passes 300 seconds, which a runner busy with
  the rest of the suite could outlast.
- The release guide's tag ruleset step matches what GitHub allows. The ruleset, set to Active,
  restricts moving and deleting `v*` tags, with the maintainer's own account as the only bypass, and
  leaves creating one to write access: the release workflow creates the tag with a token of the
  GitHub Actions app, which GitHub refuses as a bypass actor whoever owns the repository, so a
  creation rule blocks it. For an organization, the step says what restricting creation takes: a
  GitHub App of the maintainer's own, installed on the organization, as the bypass of a second
  ruleset that restricts only creating `v*` tags, and a change to the release workflow so it creates
  the tag with that app's token, which needs a secret the release check refuses. It used to say the
  ruleset limits creating, moving and deleting `v*` tags to the release workflow and the maintainer.
  The release check now fails when the workflow stops creating the tag through `gh release create`
  or the guide stops naming it.
- The tests pin each shipped changelog entry, not only 1.0.0, to the byte count and SHA-256 of its
  notes at its release. Once the version is past an entry, its notes must equal the pin, so a line
  left in a shipped entry at a version change fails the checks; while the version equals it, the
  notes must start with the pinned text, so an edit inside that text, or a pin of other text, fails
  at once. Step 1 of "Cut a release" in `docs/RELEASING.md` says to move every line added since the
  last release under the new heading, unchanged and in order, and to leave the shipped entry as it
  was at its release. Step 3, which ships a release, gives commands that print the pin and stop when
  the tag or the entry is missing, and the tests refuse the SHA-256 of no notes as a pin. "After the
  flip" says to replace the 1.2.0 pin after the 1.2.0 release.

## 1.1.0

- The packaging run's checks give the same answer on an input of any length. Under pipefail, a pipe
  into a reader that stops early failed when the reader cut its writer off, so a long input could
  make a run say the archive lacks a file it holds, or pass a formula with a build step or a tool
  that links a library outside the system. `scripts/check-safety.sh` now fails a script under
  `scripts/` that sets pipefail and pipes into a reader that can stop early, such as `grep -q`,
  `grep -m` or `head`, and names the file, the line and the fix.
- A newer push to a pull request cancels CI's run still in progress for that pull request's older
  commit. A re-run does not cancel the run in progress: it waits for it, and a newer push cancels
  it. A run started with Run workflow has a group of its own, so it never cancels, or is cancelled
  by, another run. The release check fails when the check job's time limit is not 20 minutes, the
  install job has no limit under 360 minutes, a job sets its own concurrency, another workflow is
  also named ci, or CI's name, concurrency group or rule for cancelling changes.
- Access lists count as much as modes. A file or folder the tool makes under `~/.agent-balancer` no
  longer keeps an entry from its folder that lets another user or group in: the writer clears such a
  list on every file and folder it makes there, before anything is written to it, and on a lock file
  or a log each time it opens one; the files the `--render` flag writes into its own folder have
  such a list cleared too. A folder of the tool's whose access list lets another user or group in,
  or cannot be read, is refused like one wider than 0700, with a message that names it and
  `chmod -N`; an entry that keeps you from reading the list, one that denies you `readsecurity` or
  `readattr`, makes a list that cannot be read. Every refusal of a folder now names it and its fix
  by what is there: a mode, a list, a link, a file or another user's folder, and a folder account's
  folder gets the same text in every command that uses it. A token file with such a list is not
  private, so its account is not `ok`, picked or run, and its status row says the file may be
  readable by others; a refused token folder gives its refusal and fix in `status`, `pick` and
  `run`. Before `login` starts the sign-in or reads a pasted token, it runs the checks of every
  later step of the run, the token save, the rules of its config save with every folder account's
  folders, the first check and the status rebuild, from one plan per step that the step itself runs
  under, and writes nothing that changes the account: each folder those steps write in must take a
  new file that you can then read, write, add lines to and delete and whose list you can read; each
  file they replace or delete must be one you may delete and not locked with `chflags`; each file
  they read must open. A refusal names the file or folder and its fix (`chmod -N`, then `chmod 600`
  for a file you cannot read, or `chflags nouchg` for a locked file), so it never drops a new token,
  and a `login` that ends before a token is saved leaves the account as it was; when the check
  cannot delete the empty file it made to test a folder, the refusal names that file too. A change
  made during the sign-in that still stops the save says the new token was not saved and to run
  `login` again once the change is fixed. Once the token is saved, a step that fails says so and
  names `refresh` once its fix has run, never a new sign-in, except for a new token the service
  rejects, whose text says to run `refresh` once and `login` only if the service rejects it again. A
  folder account's `login` checks the plan save it makes after the sign-in, its lock included, and
  the status rebuild that records the sign-in, before it starts `claude`. `uninstall` checks every
  folder of the tool's before it removes anything and refuses one that fails the folder checks, by
  its access list or its mode, with the folder and its fix, where it used to leave the files of a
  `state/` or `backups/` folder it was refused and report success; it now also deletes
  `state/token-rejections.json`, which it used to leave, keeping the data folder. `doctor` names
  every folder of the tool's that the checks refuse, by its list or its mode, that cannot be opened,
  searched or checked, or that is a link, a file or another user's folder, and each file of the
  tool's whose list lets another user or group in or cannot be read, `state/token-rejections.json`
  and the writer's temporary files among them, with the commands that clear it (a label's launch
  files by their folder); it reads what is in a folder refused for its list or its mode in the same
  run, and exits 1. Its count of temporary files that may hold a token leaves out an empty one,
  which holds none. An entry that only denies, or only allows you, changes nothing while you can
  read the list, and a volume that keeps no access lists counts as having none. The Manage window's
  token tip says the token is used only while no other user can read its file. Before, the checks
  read modes only, so an inheritable `everyone allow read` entry on `tokens/` gave a new 0600 token
  file an entry that lets every local user read it, while `status` said `ok` and `doctor` said
  nothing.
- `remove` stops and exits 1 before it deletes anything when it cannot check the token file or a
  launch file of the label, such as one whose access list denies you `readattr`, or cannot list or
  search the token folder or the label's launch folder, and says that nothing was deleted. It
  checks the launch files again at its read-back, and stops before the account goes when it cannot
  delete the token file, such as a locked one. It used to delete the account and exit 0 while a
  launch file it could not check, or a token file it could not check or delete, kept the token, and
  counted such a launch file among the entries the tool did not make. A token folder that the
  folder checks refuse, such as a link, now also stops it before anything is deleted, and each of
  these stops keeps the label's leases, so a rerun still keeps a recent pick's launch file as a
  tombstone. Each text names the folder or the file and the `chmod` or `chflags` commands that let
  the tool check or delete it again, and a rerun after them goes on from there.
- Access lists count for the `claude` binary too. Every command that would start `claude` refuses
  a binary whose real target, links followed, has an access list entry that lets another user or
  group change it, inherited or not, as it refuses one that group or others can write, and
  `~/.local/bin` the same way when the binary sits there: an allow entry that gives any right other
  than reading, running, listing, searching and reading its attributes or list, a right that
  `chmod` cannot name or `ls -le` does not show included. An entry for you alone and a deny entry
  change nothing, and a list you cannot read is refused. A lookup of the binary that an entry or a
  mode stops, such as a folder you cannot search, is refused too, where it used to be skipped, and
  the refusal names the folder or entry where it stops. Each refusal names a fix only where running
  it clears the refusal: `chmod -N` on the binary's real target or on the folder, after the
  `chflags` that clears a lock. `doctor` prints the refusal and exits 1. Before, the check read
  modes only, so an `everyone allow write,append` entry on `~/.local/bin/claude` left `doctor` at
  exit 0, while `chmod go+w` on the same file made it exit 1.

## 1.0.0

- Add the release: `scripts/package-release.sh` (app zip, CLI archive, checksums and the filled
  formula), the formula template `packaging/agent-balancer.rb` that installs the prebuilt tool,
  the `release` workflow, a CI job that installs the formula from a local tap, and
  `docs/RELEASING.md`. The README and the architecture document now call the app ad hoc signed and
  not notarized.

- Add the Swift package with the `Core` library and the `agent-balancer` command, which prints its
  version.
- Add `scripts/check.sh` (typecheck, format lint, tests, safety scan, secret scan) and
  `scripts/check-safety.sh`.
- Add the leak-test harness and the safety script tests.
- Add CI on `macos-26`, Dependabot for GitHub Actions and Swift, and the gitleaks configuration.
- Add `docs/ARCHITECTURE.md`, README, LICENSE and SECURITY.
- Add `init`, `doctor`, `config` (`show`, `validate`, `set-main`, `clear-main`, `set`) and
  `link --accept-source-change`. They keep the account registry for the login account in
  `~/.agent-balancer/`, read login state with `claude auth status`, and record the default
  folder's hook fingerprint.
- Add the safe `claude` runner (fixed search list, ownership checks, allowlisted child
  environment, timeout, output cap) and the scrubber for captured output.
- Add the no-follow reader and writer, the fake `claude` and recorded auth fixtures for tests.
- Add `refresh [--label <label>] [--force]`: a one-turn probe per `login` and `token` account that
  stores each reading (percent from 0 to 100, source `probe`) under `~/.agent-balancer/state/`,
  with a lock per account, a fresh probe folder per probe and a Fable probe once a day.
  Add the `fable` and `picker.maxReadingAgeMinutes` settings, stream fixtures for the probe and
  the token file path builder.
- Bound a probe's reset time to its window (5 hours, 7 days or 31 days from the probe, with
  5 minutes of slack) and fail the reading when it is outside that range. Bound dates read from
  `auth status`, let a stored far-future reset be replaced by the next valid reading, and keep one
  bad stored value from erasing an account's reading. Record the measured cost and time of the
  Fable probe check as the source of the `fable.probeBudgetUsd` and `fable.probeTimeoutSeconds`
  defaults.
- Add `pick [--model <name>] [--settings <json>] [--full-login] [--caller typed|launcher]
  [--exclude <label>] [--dry-run] [--json]`: refreshes stale readings within
  `picker.deadlineSeconds`, then under the pick lock picks the account, writes a launch file
  (mode 0600, holding the token for a token account) and a lease, and logs one line. It answers
  with the launch recipe for a typed line or a launcher, and exits 2 when no account is eligible.
  A recipe that cannot be typed safely is refused before any file or lease is written.
- Add `status [--json]`, `events [--json]` and `history [--json]`. A status rebuild under
  `locks/history.lock` writes `state/status.json`, the numbered events record
  (`state/events.jsonl`) and a per-account readings history, and keeps `state/current.json`
  unchanged when the events cannot be saved so the transitions are detected again. Add in-use
  session counts from live session records and launch file upkeep. `pick` never reads the events
  record or `current.json`.
- Add token accounts: `add <label>` (kind `token`, optional `--email`, `--ends` and
  `--ending-soon`), `login <label>` (runs `claude setup-token` and keeps the token without showing
  it, or reads a pasted token from input) and `remove <label>`. A token lives in
  `tokens/<label>.json`, written by one atomic rename. A replace rewrites the label's launch files
  under the pick lock, and `remove` overwrites a launch file that a session still names with no
  token. Both print that the old token may keep working until its year ends; whether a new token
  ends the old one is not yet known.
- Estimate a token's end as 365 days after it was saved, show it as `loginExpiresAt` with source
  `estimate`, and warn with `login_expiring` 14 days before, once per expiry date. Warn with
  `possible_duplicate` when two accounts share both reset times, checked after every probe of a
  token account.
- Refuse an `--ends` date that is not a real day, and refuse a past date in `add` and
  `config set ends`.
- `remove` keeps a launch file that a session names or that a recent pick returned as a tombstone
  whose token variable is `invalid`, reads every remaining launch file back before it deletes the
  token file, deletes the writer's leftover temporary files, and finishes on a rerun even when the
  account entry is gone. `doctor` lists a token file that has no account. A replace never revives
  a tombstone and never leaves the old token in a launch file that does not parse.
- `pick` skips a token account whose token file does not parse, also with `--dry-run`, and
  `refresh` never probes one. A token file that is missing, not private or does not parse shows
  `token_missing` with one text, "No token saved. Run `agent-balancer login <label>` in Terminal.",
  also after a `refresh`.
- `remove`, a token replace and launch file upkeep delete the temporary files a write killed
  before its rename leaves in `tokens/` and the launch folders, and `doctor` counts any that are
  left. `login` writes no token file once a `remove` has dropped the account, `add` refuses a label
  whose token file outlived its account, and `login --paste` refuses to read when the terminal
  cannot hide the input.
- `config set <label> label <new>` refuses on a token account, and on a folder account, whose
  folder is named for the label, and writes nothing.
- Add `run <label> [--print-command] [-- <claude arguments>]`: starts Claude Code on one account
  with a lease and one launch file, the checks of `pick` without the reading check, the terminal
  attached and the person's environment minus the protected group. `--settings <launch file>` comes
  before the person's arguments; a `--settings` of their own and a first argument that is a
  `claude` command name are refused before anything is written. `run` never opens the default
  folder's settings file: `init`, `doctor`, `pick`, `verify` and `link --accept-source-change` save a
  verdict with the file's stamp, and `run` refuses when it is missing or older than the file.
  `--print-command` prints the launch line and applies the ambient and inherited token or key rules
  as a typed `pick` does. A chat shell gets the line to type in your own terminal and exit 1, with
  or without `--print-command`, and nothing is written.
- Saving the hook record refuses when `links.json` cannot be decoded, so the link list is never
  dropped.
- Add `uninstall`: lists the tool's files as counts, then removes them after the typed word. A
  launch file that a session record names, an open lease holds or that is younger than the lease
  window is overwritten with a token-free tombstone and kept. Listed links go only while they are
  still the symlink the tool made.
- Extend `doctor` with the launch file count, the age of the oldest and a warning for a data
  folder in a synced location.
- Add `skill/agent-balancer/SKILL.md` and `docs/CONTRACT.md`, the public contract for callers.
- Add folder accounts: `add --kind folder`, `link <label>` (a dry run, then typed approval),
  `link --repair`, `unlink`, `link --accept-source-change [--all]`, `verify <label> [--no-reading]`,
  `login <label>` and `login <label> --browser` for a folder, and the folder recipe
  (`CLAUDE_CONFIG_DIR` in `env` and `launchPrefix`). A folder must be linked, or `pick` skips it
  with the reason `not linked` and `status` shows `not_linked`. `pick` and `run` verify a folder
  before every recipe, `status` fills `linked` and `configDir`, in-use counts the sessions in a
  folder's own `sessions/`, and a typed `pick` offers a prefix-less account only where the
  caller's own folder is shown to be the default one.
- Fail closed for folder accounts: a sign-in that does not report its own folder, or reports
  one that cannot be matched, is refused by `pick`, `run`, `login` and `verify`; a `[redacted]`
  marker stands only for text inside one path segment. The config validator refuses a folder
  that is a link, is wider than 0700 or is not owned by the user. `verify` fails on a shared
  source that appeared after `link`, and `link --repair` adds it. Changes to `links.json` take a
  lock and refuse, writing nothing, when part of the file cannot be decoded, including a hook
  record with a malformed hash; `link --accept-source-change` replaces that record and keeps the
  links. A `[redacted]` marker in the label segment of a reported folder matches only when the
  scrubber turns the account's own label into exactly that segment: a label of 32 or more
  characters that the entropy rule redacts, or one that holds the token prefix. `uninstall` clears
  the links listed in `links.json`.
- Require an interactive terminal to apply `link`, `link --repair`, `link --accept-source-change`
  and `unlink`: standard input that is a pipe is refused before the prompt, nothing changes, and
  `--dry-run` needs no interactive terminal, though it still refuses inside a Claude Code chat
  shell. These commands now refuse, writing nothing, when the account's
  links changed after the list was shown, and `link --accept-source-change` does the same for the
  hook record. Repair refusals and the broken-link text name the item to fix, the save-time error
  for an unusable folder names the fix, the links record refusal lists every step, and `login`
  for a folder exits 1 on a different account, when the folder cannot be confirmed as its own, or
  when the sign-in reports no email for an account with an expected one.
- Add the menu bar app `AgentBalancerBar` (window-style `MenuBarExtra`, no Dock icon): header with
  the next launch and next Fable choice, one row per account with two meters and the reset time,
  error and warning rows with Show steps and Copy, one banner for `settings_changed`, empty and
  first-run states, Refresh now, Open usage page and Open at login. It reads `state/status.json`,
  runs `agent-balancer refresh` at launch when the file is missing or old and then on a timer, runs
  `status --cached` every 60 seconds, and writes no file. Add `scripts/build-app.sh` (bundle, icon
  and ad hoc signature without Xcode) and `scripts/render-views.sh` (light and dark pictures of each
  view in `build/renders/`).
- Add the Manage accounts window to `AgentBalancerBar` (menu item with Command-comma, and the fix
  action on a `login_rejected`, `token_missing` or `not_linked` row). It lists every account with
  its sign-in and end state, shows a token panel, a folder panel and a read-only login panel, and
  has an Add sheet and a Remove sheet that asks for the label typed back. Every change is one
  `agent-balancer` command from six shapes (`add`, `add --kind folder`, `remove`,
  `config set <label> ends|ending-soon`, `login <label>`, `login <label> --browser`); the window
  never runs `link`, `unlink`, `config set-main`, `config clear-main` or `--paste`, and shows the
  command with a Copy button where one of those is needed. A token account's Sign in shows the
  command to copy because `claude setup-token` does not finish without a terminal. The window
  turns itself off, with a one-line reason, when the app's environment carries the chat-shell
  variable, and shows the Dock icon only while it is open. `status.json` is read for `kind`,
  `fullLogin`, `linked`, `stateSince`, `planTier` and the token expiry. `scripts/render-views.sh`
  also draws the window and both sheets.
- Keep removing the main account as typed consent in a terminal: `remove <label>` of a main
  account exits 1 and changes nothing when standard input is not a terminal, and checks the role
  again under the pick lock before it deletes anything; it stops, keeping the entry, when the label
  now names another account than the one it checked. Every command that saves `config.json` now
  saves it under the pick lock: `config set` (every field), `config set-main`,
  `config clear-main` and `init` join `add`, `login`, `remove` and `refresh`. The Manage accounts
  window reads `status.json` again before each change and runs `remove` only for an account still
  listed as a pool account; otherwise it shows the Terminal command.
- An account keeps one end marker: `config set <label> ends <date>` clears the ending-soon flag,
  `ending-soon true` clears the date, and `ends none` clears both, each in one save. `add` refuses
  `--ends` with `--ending-soon`. So every end change from the window is one command, and a failed
  one leaves the markers as they were.
- In the Manage accounts window, a folder account counts as signed in only on evidence: it is linked
  and its row carries the plan tier, which `status.json` holds only from a check that placed the
  expected account's sign-in in the folder (never from one that found another account or could not
  place it) and not while the last check or probe says `login_rejected`, `check_failed` or
  `wrong_account`. Each folder row carries `signInCheck`, what its last sign-in check saw
  (`signed_in`, `signed_out`, `other_account`, `not_confirmed`), because the row's one error code
  can hide it. A folder another account is signed in to reads "Signed in as another account" with a
  red dot in the list and the panel alike, whatever code the row shows, with the tool's own step and
  no Sign in. A folder signed in where the check could not place it, or a linked one placed and
  doubted since while its row does not show `login_rejected`, reads "Sign-in not confirmed" with no
  Sign in, which `login --browser` would refuse. The panel of the first says the last sign-in check
  could not confirm the sign-in in this folder, whatever code the row shows, or gives the row's own
  error when that says the sign-in reported no email. A new folder after
  `add --kind folder` or `link`, or one last seen logged out, shows "Not signed in" (or "Signed
  out") and offers Sign in once it is linked and its expected email passes the plain-email rule
  `login --browser` applies (one rule for both; otherwise the panel says why), and the Add sheet's
  steps follow. A folder row with no `signInCheck` key, from a status written before the field,
  that shows `check_failed` or a code that can hide a doubt reads "Sign-in not confirmed" with no
  Sign in when it is linked, and "Not signed in" with its link step when it is not. An ended
  folder keeps its sign-in line, its list row's line ends with "ended Nov 1" once its end date has
  passed and with "ended" otherwise, and its panel shows the row's `account_ended` error along
  with any sign-in problem it reads as. A token account counts as signed in only while its
  row has no code, and a login account only by the plan tier its row carries from a check of its
  current email, with no code or under `plan_changed` or `duplicate_login`: an ended one reads "Ended Nov 1" in the list, or "Ended" when no end date has
  passed, and one with any other code but `login_rejected`, `token_missing` or `wrong_account`
  reads "Sign-in not confirmed", each with a red dot and the row's own error as the panel's
  reason. `login <label> --browser` on a folder that
  is already signed in records that sign-in before it refuses, and the window's bar shows its error
  or "Signed in." line rather than its advice. Remove runs only for the kind and email its sheet
  named.
  The window reads `status.json` again when it becomes key and every 5 seconds while it is open.
  Both sheets keep Cancel and Esc off while their command runs. The token panel shows its sign-in
  command on its own line and says the token file is under `~/.agent-balancer`; the folder panel
  shows the plan tier and copies a folder path made from the label; "On" has a tip to set only a
  date you know; list rows keep the end state when signed out; each Copy button names what it
  copies. The window shows when a signed-out account was first seen signed out, labels its fields,
  choices and date picker for VoiceOver, and shows the account's own end date.
- The menu and the window pass every text from `status.json` through the display-safe pass. The
  render flags `--render` and `--iconset` write only into a folder under the current folder's
  `build/`, written without `..`, with no link and no `.claude` or `.agent-balancer` folder (in any
  case) on its path below the current folder, and outside the home's `.claude` and
  `.agent-balancer`; any other folder exits 1 and writes nothing. A HOME that is set but empty,
  is not an absolute path, or has a `..` segment stops every render. The home must be a folder and
  its `.claude` and `.agent-balancer` missing or a folder: a link to nothing (or a loop, a file, or
  a link to a file) there exits 1 before anything is made. The folder is opened once and every file
  is written relative to it after the home's tool folders are read again, so a folder swapped for a
  link, or a tool folder that comes to name it, part way stops the run.
  `scripts/build-app.sh` refuses a written Info.plist that declares a scripting, URL, service,
  document or extension key.
- Write the final README: the pitch, the three pictures, requirements (with where Claude Code must
  be installed for the tool to find it), install (with the four steps that open the unsigned app on
  macOS 14), first five minutes, how it picks, how it works, what it does not do, privacy, where
  tokens live, limits and uninstall. Add `CONTRIBUTING.md` (tools, build and check, the safety
  rules the scan enforces, issue first, landing, license). Add the README pictures in
  `docs/media/`, which `scripts/render-views.sh` draws from three status documents of made-up
  accounts in states the status writer can produce; the script builds the app and the CLI and
  copies only the pictures its own run drew. Add `scripts/check-readme.sh`, run by
  `scripts/check.sh` and `scripts/render-views.sh`. It fails on any character in the README other
  than printable ASCII and tabs. It reads every inline code span of the README and every line of a
  fenced code block except a `json` block, with a leading `$ ` or `% ` prompt dropped. A fence must
  close before the list item that holds it ends: a line that is not blank and is indented less than
  the opening fence ends it, and the check fails on a fence that ends there or at the end of the
  file without closing. A `json` block must parse as JSON, and each key and each string of the
  parsed value is read as a later part of a chain, so a key that appears twice is read with its
  last value only. It cuts each span or line into parts at `&&`, `||`, `;`, `&` and
  `|` (a `|` before a flag is a choice in a usage line) and reads each `$(...)` or backtick
  substitution as a part of its own. The first part must start with `agent-balancer`, `claude`,
  `brew`, `gh` or `mkdir`, or be one word naming a path, file or key. In every part but a `claude`,
  `brew`, `gh` or `mkdir` line, each word `agent-balancer`, and a path to it that starts the part,
  begins a command whose subcommand and flags must be in its `--help`. No code span may run across
  a line break, no `code`, `pre`, `kbd`, `samp` or `tt` HTML tag may be used, and no flag may sit
  in plain text, where `agent-balancer` followed by spaces or tabs and a word fails unless that
  word is on the check's word list. Each local file that an inline link or picture, or a `src` or
  `srcset` attribute, names must exist. The pictures may carry no compressed chunk, and their
  metadata chunks must hold no absolute path of two or more parts (also right after a URL's scheme
  and host), home path (`~/`, `~user/` or `$HOME/`), address outside example.com, org id or token.
  The scene sources the pictures are drawn from must name accounts only by the labels `main`,
  `personal`, `lab`, `spare-a` and `spare-b`, every word with a letter in their strings and
  comments, lowercased and ISO times aside, must be a label or on the check's word list, and they
  must hold only those labels' example.com addresses, each with at most one leading hyphen, and
  the fixture's paths. When the local banned-string list is present, the check also fails on a
  banned string in the pictures' metadata or the scene sources. The leak test now also runs its
  shapes over every chunk of the README pictures but their pixel data, compressed text inflated,
  and over those scene sources. The safety scan now also reads the Markdown files at the top of
  the repository for addresses, org ids and attribution phrases. The other render scenes now use
  the five labels too, and the Manage window scenes date the link check by the status file's time,
  as the window does.
- Refuse every save to `links.json`, writing nothing, when its `schemaVersion` is not 1, such as a
  file a newer version wrote: the message says to move `links.json` aside, record the hooks again
  with `agent-balancer link --accept-source-change` and run `agent-balancer link <label>` again for
  each folder account. `uninstall` still deletes such a file, and removes none of the links it
  lists, since it cannot read them.
- A sign-in check counts only for the account and email it was made for. `state/current.json`
  keeps a digest of the account key and the lowercased email of each check, never the email.
  After the email changes, by `config set <label> email`, by an edit of `config.json` or by
  `remove` and `add` of the label, the row has no plan tier, no expiry from a check and no
  `signed_in` until a check of the new email, so the Manage accounts window shows no "Signed in"
  and no finished Add step 3 for such a folder. `link <label>`, once its links are made, and
  `config set <label> email <new>` check the folder or login account as `status` does, so
  the window reads what the folder holds. Only a check that placed the expected account's
  sign-in in its own folder, for its current email, records the expected plan (in `refresh`,
  folder `login` and, after a new email, `config set <label> email`), the expiry and the
  ending-soon plan drop. A probe's `login_rejected`, a Fable
  probe's too, stays until a probe works with a reading newer than the latest one the status had
  seen, or until `login` completes a new sign-in, and a check that sees only the old sign-in
  leaves it: while it stands, `login <label>` and
  `login <label> --browser` sign the folder in again instead of refusing it as already signed
  in, and a run that cannot show a new sign-in exits 1 with `login_rejected`. While a probe's
  `login_rejected` stands for a token account and the status has seen its latest reading (only
  a probe that works stores a newer one), `pick` skips it as `login rejected` and `run <label>`
  refuses it, even on a fresh reading. A `signInCheck` of another type in `status.json` reads as
  no check, and the menu and the window still load the rest of the status.
- In the Manage accounts window, ended token and login rows read "Ended Nov 1" in the list,
  or "Ended" when no end date has passed, and an ended folder's line ends with "ended Nov 1"
  once its end date has passed and with "ended" before then. A signed-in token with no end set
  reads "N days left", "1 day left" or "Less than a day left" until its estimated end, then
  "Signed in", never "Expired". An ended folder that its last check placed, with a doubt since,
  says its sign-in may have been rejected and gives
  `agent-balancer login <label> --browser`; one that reads as another account's, or that its
  last check could not place, shows that problem and then that it has ended. A linked folder
  row with no `signInCheck` key, as an earlier version wrote it, reads "Sign-in not
  confirmed" under `check_failed` too, and one that is not linked, under `check_failed` or a
  code that can hide a doubt, reads "Not signed in" with its link step and Sign in off. A login
  row with `plan_changed` or `duplicate_login` counts its plan tier as sign-in evidence, as a
  folder row does. A login account's `wrong_account` step,
  in the menu and the window, and its `login_rejected` steps in the menu say to run `claude` and
  sign in again, never to relabel a folder or to run `agent-balancer login`, which refuses a
  login account, and its menu row has no Open Manage accounts action. A folder whose expected
  email fails the
  plain-email rule shows `agent-balancer config set <label> email <address>` with Copy, and
  Add step 3 gives the same reason.
- In the Manage accounts window, editing the end date runs one
  `config set <label> ends <date>` when the edit ends (the date picker loses focus or goes away,
  the window closes or stops being key, or another account is selected), for the date it ended
  on, so a date part way through an edit, today included, is never saved. After a token
  account's `login`, the bar shows how it ended (the saved token and its first check, or the
  tool's `Error` line), not its opening line. The Remove sheet closes when `remove` fails,
  such as when another `remove` got there first, and the bar shows the tool's text. Once
  management is off, as when the CLI goes missing while the Add sheet is open, the sheet says
  why Add is off in place of an earlier run's error. The shared-settings tip reads "Approve
  linking in Terminal: agent-balancer link <label>".
- The Manage window renders draw a finished folder Add sheet with its Label and Email fields
  off, as the live sheet does, show no plan tier on the folder render's signed-out folder, and
  add `manage-email-note`, the panel's note for an email `login --browser` will not pass to
  `claude`. The README check lets a scene source hold a made-up account's address with one
  leading hyphen, for that render. `scripts/build-app.sh` and `scripts/render-views.sh` take
  the checkout's real path, so both run from a checkout opened through a link.
- Every `refresh` checks the sign-in of each login and folder account whose probe did not fail
  (the check spends no usage), and probes again an account whose sign-in a probe found
  rejected, as the status records it, even when its reading is fresh; every other fresh
  reading is kept without a plain probe unless you pass `--force`. So after you sign back in,
  the next refresh, such as Refresh now in the menu or its timer, clears "Login rejected"
  without waiting for the reading to age, unless its probe fails or another command records the
  account's rejection after that probe. A plan already recorded for an account stays as it is,
  and a check that sees another plan shows `plan_changed`, as `status` does.
- Security audit (2026-11-15). The pre-release security audit fixed these. The email scrubber
  reads text in one pass, so a long line can no longer stall a command. The environment that
  `run`, `login` and a launcher give `claude` now leaves out every Claude Code variable but the
  chat marker, and every name the installed `claude` reads to find a stored login, a credential
  store, a token file or a sign-in endpoint, such as `CLAUDE_SECURESTORAGE_CONFIG_DIR`. A typed
  `pick` or `run --print-command` refuses while a variable that chooses the stored login, switches
  hooks off or points `claude` at another settings source (`CLAUDE_CODE_MANAGED_SETTINGS_PATH`,
  `CLAUDE_CODE_REMOTE_SETTINGS_PATH`) is set, and answers background only under any credential
  variable, not just the three key names. The default folder's settings are checked for
  credential names only, so a harmless name such as `CLAUDE_CODE_SUBAGENT_MODEL` skips no
  account, while a key helper, a credential name or `CLAUDE_CONFIG_DIR` there skips every account,
  and a name there that switches hooks off refuses every account as hooks off. Caller settings take
  only `env` and `crossSessionInbound`, never a key that runs a command or switches hooks off, and
  the config's two launch lists are checked when the config loads and again at pick time; names
  of your own such as `CLAUDE_ROLE` and `CLAUDE_CLIENT` are allowed. Every launch file sets
  `disableAllHooks` to false. An unreadable lease file stops a pick instead of reading as no
  picks. A login or folder account with no recorded email fails its checks, a pool account that
  shares another account's email is skipped, and a sign-in is checked again before and after each
  probe and under the pick lock. A token's rejection survives a damaged status file. `run`
  refuses the options that switch hooks off or start the session somewhere else, and `init`,
  `uninstall` and `login --paste` need an interactive terminal. A token account whose reset times
  match the main account's gets a `possible_duplicate` warning and is still offered.
- `pick` skips the main account while its stored reading has no 5-hour window; when nothing
  earlier refuses it, the reason is `No 5-hour reading, which the main account needs.` A pool
  account without one is still judged on its weekly use but ranks after every account that has
  one, and when it is eligible, its reason ends with `5-hour use unknown.`
- `config set <label> email <new>` on a `login` or `folder` account deletes the label's stored
  reading when the new email differs from the stored one in more than letter case, and every
  token save of `login` deletes it before the first check, a first save included, such as after a
  restore from a backup that brought the reading back without the token file. So a main account is
  not judged on the old subscription's use or weekly reset. The email change, the token save, the
  rename, `add` and `init` hold the label's probe lock while they move or delete its reading: a
  probe already under way saves its reading first and the command deletes or moves that one too.
  After an email change, a rename, `add` or `init`, a probe that a `pick` or `refresh` began from
  the registry as it was before the change runs no probe; after a token save, a waiting probe reads
  the new token. `remove` takes only the pick lock, so a probe under way can still save a reading
  under the removed label, which `add`, `init` or a rerun of `remove` deletes. The same email again
  keeps the reading. The command's own rebuild records no `limit_cleared` for the reading it
  deletes, as `remove` records none; another rebuild that runs during the command's sign-in check
  or first probe can still record one, and so can the next rebuild after a change that stopped
  once it had deleted the reading, such as an email change that the registry save refuses, which
  keeps the email and the plan.
- The email change also forgets the recorded plan in the same write. Its own check, or else the
  next `refresh` or folder `login`, records the new sign-in's plan once it places that sign-in, so
  no check reports `plan_changed` against the old plan. An ending-soon plan drop that a check of
  the old email marked goes with that email, so `status` no longer shows such an account as ended
  while `pick` uses it. The same email again records no plan.
- After a login account's email changes, by `config set` or by a hand edit of `config.json`, the
  Manage window no longer reads it as "Signed in" until a check places the new email's sign-in. A
  check made for the old email whose command saves its result after the change records nothing, so
  it no longer clears the new email's `wrong_account`.
- `config set <label> label <new>` on a `login` account moves the account's stored reading and
  its open leases to the new label once the registry is saved, and leaves no reading under the old
  one, so the account is judged by its own newest reading or by none, a rename back included, and
  a pick made before the rename counts for it. A rename that the registry save refuses moves
  nothing. A launch file such a pick wrote stays under the old label while its lease is open: a
  token saved later under that label is never written into it, and `remove` of that label keeps it
  as a tombstone while the lease is open, unless the account removed there is a `folder` account,
  whose remove deletes it unless a session record names it or the session records cannot be read
  cleanly. `pick` and `run` read the registry again under the pick lock and skip or refuse an
  account that it no longer holds under its label, so a pick that began before a rename never
  judges the renamed account by a reading of the account added under its old label.
  `history --json` lists an account's lines by its key, so they follow a rename and another
  account's lines under the same label never show; a history file that the reader refuses stops
  only the listings whose lines it may hold, those of the account under its label and of the
  login account, and every other listing goes on. `add` and `init` delete a reading another
  account left under the label, so an account added under a label starts with no reading.
- A token save writes the new token only into the label's launch files that already carry a token,
  so a launch file with no token, such as a renamed login account's, never gains one.
- CI's check job stops after 20 minutes.
- A probe reply whose usage value for a window is above 1, as the client reports once use runs
  past a window's cap, counts as full use of that window (100 percent) instead of failing as
  `check_failed`, so its other windows are read. A full `five_hour` or `seven_day` window shows the
  account as `limited` until that window resets; a full Fable window, read while `fable.probe` is
  on, gives the `fable_limited` warning, so only Fable picks skip the account; any other window
  changes no state. A negative or non-number value, minus infinity included, still fails the
  whole reading, with the text `Check failed: the probe gave a usage value that is negative or not
  a number.`; a number too large to read, such as `1e999`, leaves its reply line unread, as any
  line that does not parse.
- A Fable probe still running when its `pick` rebuilds the status, or when its command's process
  ends, no longer counts as tried, so it stays due for the next Fable pick, and for the next
  `refresh` once a day has passed since the last one counted, instead of waiting a day. A probe of a
  pick that is still running at the deadline and ends with an auth error before the pick's status
  rebuild is recorded as the account's `login_rejected`, also when the pick ends `pick busy`, and
  when it ends so before the pick decides, the pick skips the account as `login rejected`: the pick
  reads its own probes' results and other commands' recorded rejections after its sign-in checks
  under the pick lock. `refresh` records what each account's probes found in the status as that
  account's refresh ends, before it lets that account's probe lock go, so a refresh that the menu
  ends after its 300 second timeout keeps what its finished probes found, except a result whose own
  rebuild was skipped, saved no `state/current.json` or failed, which only the refresh's last
  rebuild would record, and one whose own rebuild had not finished when the menu ended the
  refresh. The menu's end stops the last rebuild, so both are lost from the status, though a
  reading a working probe stored shows at the next rebuild and a token account's rejection that
  its own rebuild recorded still keeps the token out; any other error waits for the account's
  next probe.
- A probe's rejection of a sign-in is dated no earlier than the latest reading the status had
  seen, also when its rebuild reads an older reading or none, and while it stands no status
  rebuild moves that time back. A working probe ends it through a stored reading newer than that
  time, and through its own reading time only when the rebuild cannot read the stored reading. So
  an older working probe whose rebuild lands late after a clock step, an older reading after the
  clock was set back before a rejection recorded with no usable reading, and a reading file put
  back in an older form no longer end a newer rejection, and `pick` and `run` keep the token out
  until a probe that works stores a reading newer than the rejection. A `login` that saves a new
  token ends a probe's rejection recorded before its first check once that check works, also when
  the rejection is dated ahead of the clock, in the status rebuild that records the check; when
  that rebuild is skipped at its 30 second wait for the history lock, saves no
  `state/current.json` or fails, a rejection dated ahead of the clock stands until another such
  `login` or a stored reading newer than it. The architecture document names the routes that
  remain.
- A login account's "Login rejected" text, and `login`'s refusal of a login account, say to run
  `agent-balancer refresh` after you sign in again, not `agent-balancer doctor`, which records no
  sign-in check and so left the error in place. `refresh` records the check and probes again an
  account whose sign-in a probe found rejected.
- `uninstall`'s refusal of a folder that cannot be opened or searched names `chmod -N <folder>`
  and then `chmod 700 <folder>`, since `chmod 700` leaves an access list in place, and its
  refusal of a folder that `lstat` cannot check, which may be a link, names `chmod -h -N <folder>`,
  or `chmod -N <folder>` if that says Permission denied, and then `chmod -h 700 <folder>`. The
  texts for token files and temporary files that could not be checked or deleted name
  `chmod -h -N` and `chmod -h 700` on the folders that hold them and `chmod -h -N` on each file,
  or `chmod -N` where that says Permission denied, with `chflags -h nouchg` first on one that is
  locked, and a launch file that `uninstall` cannot clear, such as one whose access list denies
  its owner `delete`, stops it with a text that names the same commands on each label's launch
  folder that is not a link and on each file directly in it, instead of only a rerun. `-h` makes
  `chmod` act on a link itself, not on what it points to, and plain `chmod -N` clears a list that
  denies its owner `read`, where `chmod -h -N`, which opens the entry, cannot. Naming only the
  label folders that are not a link keeps every command off a folder that a link there points to.
  An entry where a label's launch folder belongs that `lstat` cannot check, such as a folder whose
  access list denies its owner `readattr`, gets its own line in the listing and the closing text
  instead of being called a link, a file or another user's folder.
- The Manage window's ending-soon tip gives its two rules in two sentences. A pick whose chosen
  account's weekly window has no reset time says `resets an unknown time` instead of a made-up
  date. `docs/CONTRACT.md` names a token account's `login` among the commands that probe, and
  section 10.1 of the architecture doc says that the status document's `next` keeps the main
  account's probe-source rule.
- The menu panel redraws as the status changes on macOS 14, where it kept the content it read at
  launch, such as the setup card or an old label and meters, until the app restarted. A refresh
  that failed because setup had not run, such as the launch refresh before `init`, stops showing
  its error at the first read that finds a valid `config.json`, with no new refresh; any other
  failed refresh shows its error until the next refresh.
- The README is short and opens with what the tool is for, in the words people search with, and one
  picture of the menu in a healthy state below a strip of menu bar. A three-point "How it works",
  a quick start whose install commands name the real tap and work when copied, a real
  `agent-balancer status` example, a caption under each picture, a short FAQ and a Details section
  on where `claude` must be and the file modes follow. The rest moves to `docs/GUIDE.md`: the first
  open of the app, the first run, how the pick works, what the tool does not do, privacy, where
  tokens live, its limits and uninstall. `docs/ORCHESTRATORS.md` shows a script or orchestrator
  picking an account with `pick --json`, launching on its recipe, handling exit 2 and installing
  the skill, and `docs/RELEASING.md` holds a draft repository description and topic list for the
  public flip. The README check reads the guide too and takes a `text` block only as status output
  for the made-up accounts, and the render draws the menu panel over a plain backdrop, where its
  flat stand-in for the panel material used to carry the peach of the design's desktop picture.

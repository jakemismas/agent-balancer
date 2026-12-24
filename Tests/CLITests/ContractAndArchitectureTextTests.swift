import Foundation
import Testing

@testable import Core

/// Sentences of docs/CONTRACT.md and docs/ARCHITECTURE.md that state what the code does: which
/// commands probe, what the status document's `next` sets aside, and what `uninstall` says about
/// an access list.
@Suite struct ContractAndArchitectureTextTests {
    /// A doc with the line breaks and indents of its wrapped paragraphs collapsed to single
    /// spaces.
    static func prose(_ relative: String) throws -> String {
        try String(contentsOf: Support.root.appendingPathComponent(relative), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The part of the architecture doc from `start` up to the next heading at `level` or above.
    static func section(_ start: String, level: String) throws -> String {
        let doc = try String(
            contentsOf: Support.root.appendingPathComponent("docs/ARCHITECTURE.md"),
            encoding: .utf8)
        let from = try #require(doc.range(of: "\n" + start + "\n"))
        let rest = doc[from.upperBound...]
        let end = rest.range(of: "\n" + level + " ")?.lowerBound ?? rest.endIndex
        return rest[..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Only a launcher that leaves one account stops counting its earlier picks (CONTRACT.md); a
    /// typed caller keeps counting them, so the `--exclude` row of the orchestrator page says so.
    @Test func theExcludeRowNamesTheLauncherCallerForTheLeasesSentence() throws {
        let page = try Self.prose("docs/ORCHESTRATORS.md")
        let start = try #require(page.range(of: "| `--exclude <label>` |"))
        let rest = page[start.upperBound...]
        let row = String(rest[..<(rest.range(of: " |")?.lowerBound ?? rest.endIndex)])
        #expect(
            row.contains(
                "With `--caller launcher`, when your labels leave one account, your earlier picks no longer count against it."
            ))
        #expect(
            row.contains(
                "A typed caller keeps counting them, so start only as many workers as the account can hold."
            ))
        #expect(!row.contains("When your labels leave one account"))
    }

    /// A removed login account's launch files keep the token variable, set to `invalid`, and the
    /// doc says why: a session that reads one fails to sign in and never falls back to the stored
    /// login of the default folder.
    @Test func architectureSaysWhyARemovedAccountsLaunchFilesHoldTheLiteralInvalid() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        #expect(
            doc.contains(
                "token variable set to the literal `invalid` and no other secret: a session that reads it fails to sign in instead of falling back to the stored login"
            ))
        #expect(
            doc.contains(
                "so a session of a token account that reads it fails to sign in instead of falling back to the stored login of the default folder, which is another account."
            ))
    }

    @Test func theContractNamesEveryCommandThatProbes() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("Only `refresh`, `pick` and a token account's `login` probe."))
        #expect(!contract.contains("Only `refresh` and `pick` probe."))
        let callers = try Self.section("## 16. The contract callers use", level: "##")
        #expect(callers.contains("(only `refresh`, `pick` and a token account's `login` probe)"))
        #expect(!callers.contains("(only `refresh` and `pick` probe)"))
    }

    @Test func sectionEightSaysWhySkippingAJobFolderOfAnotherShapeIsSafe() throws {
        let sessions = try Self.section("## 8. In-use detection", level: "##")
        #expect(
            sessions.contains(
                "is not a job record, and skipping it is safe when a session names it: a session that names a job by its `jobId` of another shape makes the pass unclean."
            ))
        #expect(
            sessions.contains(
                "A job record with no `jobId` that names a launch file is a known limit"))
    }

    /// Nothing reads the status a probe's reply carries, so the text names only the two use
    /// windows as what marks an account limited.
    @Test func theLimitedRuleNamesTheUseWindowsAndNoProbeStatus() throws {
        let states = try Self.section("## 9. Errors and states", level: "##")
        let status = try Self.section("### 10.1 `agent-balancer status --json`", level: "###")
        #expect(
            states.contains("| `limited` | weekly or 5-hour use at or above `limitedAtPercent`;"))
        #expect(status.contains("of the windows at or over `limitedAtPercent`, the one with"))
        for text in [states, status] {
            #expect(!text.contains("probe status"))
            #expect(!text.contains("rejected status"))
        }
        // The probe's own row and its reading rule agree: the reply's status is not read.
        let probe = try Self.prose("docs/ARCHITECTURE.md")
        #expect(probe.contains("`rate_limit_event.rate_limit_info`: `unifiedWindows.five_hour`"))
        #expect(probe.contains("the reply's own `status` is not read"))
    }

    /// The contract lists every reason `refresh` probes a fresh reading again and the one account
    /// it leaves out, the guide gives the day only to `refresh`, and the placeholder is named.
    @Test func theRefreshRulesAndTheFableDayAreWordedAsTheCodeActs() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "`refresh` also probes again an account whose five-hour or weekly reset time has passed, or whose sign-in a probe found rejected"
            ))
        #expect(
            contract.contains(
                "It does not probe an account whose last day is over, and prints `<label>: not read: the account has ended` for it, unless you name it with `--label`."
            ))
        #expect(
            contract.contains(
                "and the error text names the command, with `<label>` for the account's label."))
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(!guide.contains("the new number can take about a day"))
        #expect(
            guide.contains(
                "`agent-balancer refresh` shows the new number only on its daily Fable read"))
        #expect(
            !guide.contains(
                "A Fable pick reads it again about 10 minutes after the last Fable probe."))
        #expect(
            guide.contains(
                "A Fable pick reads it again when that reading is a day old, the Fable limit has reset or your weekly use has risen by 5 points, but not within 10 minutes of the last Fable probe."
            ))
    }

    /// A removed account keeps its readings and events, so `--label` still finds them.
    @Test func theGuideAndTheContractSayThatARemovedAccountsLinesStayReadable() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        let contract = try Self.prose("docs/CONTRACT.md")
        let sentence =
            "`agent-balancer history --label <label>` and `agent-balancer events --label <label>` still answer for an account that you removed, because the tool keeps its readings and events until the history retention ends; they refuse only a label that no account and no stored line holds."
        #expect(guide.contains(sentence))
        #expect(contract.contains(sentence))
    }

    /// The guide names every kind of account that a changed hook stops, and says what a refresh
    /// starts in a folder account that is not shared: no usage check, but the sign-in check.
    @Test func theGuideSaysWhoStopsAndWhatARefreshStartsInAnUnsharedFolder() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(!guide.contains("every folder account stops until you accept the hooks"))
        #expect(
            guide.contains(
                "every account, login, token and folder, stops until you accept the hooks as they are."
            ))
        #expect(
            !guide.contains("It starts nothing in a folder account whose settings are not linked"))
        #expect(
            guide.contains(
                "It starts no usage check in a folder account whose settings are not linked or whose links are broken"
            ))
        #expect(guide.contains("still makes the free sign-in check there"))
        #expect(!Messages.notSharedNoCheck("fb").contains("no check started"))
        #expect(Messages.notSharedNoCheck("fb").contains("so no usage check started"))
        #expect(Messages.notSharedNoCheck("fb", .broken("x")).contains("so no usage check started"))
    }

    /// The sign-in check runs with no proxy names whatever `probe.passProxyEnv` says, and the page
    /// says so instead of promising them to it.
    @Test func theProxyNamesGoToTheProbeOnlyAndTheArchitectureSaysSo() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        #expect(
            doc.contains(
                "and only to the probe, never to the `auth status` sign-in check, which never gets them"
            ))
        let reader = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/Readers/AuthStatusReader.swift"), encoding: .utf8)
        #expect(!reader.contains("passProxyEnv"))
    }

    /// The scan skips a name of another shape because it looks for none, not because `claude`
    /// ignores such a name, and the fix for a list entry that can be a link names `-h`.
    @Test func theOverstatedLinesOfTheLaunchSectionsAreWorded() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        #expect(!doc.contains("is no variable `claude` reads"))
        #expect(doc.contains("every name it looks for has that shape"))
        #expect(
            doc.contains("`chmod -N` for a list entry, or `chmod -h -N` on one that can be a link"))
        #expect(
            doc.contains(
                "The read-back stop starts with the writer's refusal of the file it could not write, then names these commands."
            ))
        #expect(
            doc.contains(
                "When that refusal is a full disk, the text says that no lock or permission command helps and that space must be freed first."
            ))
    }

    @Test func theArchitectureNamesEachPlaceWhereAClaudeOnlyFactStaysInGenericCode() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        for phrase in [
            "Claude-only facts that stay in generic code, each in one named place:",
            "`Scrubber.secretPrefixes` spells the prefix of a Claude Code token",
            "`Config.defaultSharedSource` spells Claude Code's default config folder, `~/.claude`;",
            "`ToolContext.defaultClaudeFolder` spells it as a folder;",
            "`TokenCapture` spells the shape of a setup-token, `sk-ant-oat`, two digits and a dash;",
            "`FolderPaths.innerFolderName` spells the `.claude` folder inside a folder account;",
            "`FolderPaths.mayHoldChats` spells `projects/`, the folder where Claude Code keeps each project's chats;",
            "`RenderOutput.toolFolders` lists `.claude` among the home folders a render may not write into.",
            "the generic session code takes the config folder variable from `ProtectedEnv.configDirVariable`.",
        ] {
            #expect(doc.contains(phrase), "\(phrase)")
        }
        // Each named place still holds its fact, so the paragraph stays true.
        #expect(Scrubber.secretPrefixes == ["sk-" + "ant-"])
        #expect(Config.defaultSharedSource == "~/.claude")
        #expect(FolderPaths.innerFolderName == ".claude")
        #expect(RenderOutput.toolFolders.contains(".claude"))
    }

    @Test func sectionTenOneSaysNextCountsLeasesAndSetsAsideTheAgeRuleAndKeepsTheProbeSourceRule()
        throws
    {
        let status = try Self.section("### 10.1 `agent-balancer status --json`", level: "###")
        #expect(
            status.contains(
                "computed with the picker rules and the open leases, as `pick` counts them, but without the age rule of `picker.maxReadingAgeMinutes`, the main account's included,"
            ))
        #expect(
            status.contains(
                "The main account's probe-source rule stays: a main account whose reading is not a probe reading is not picked for `next`."
            ))
        #expect(!status.contains("without the main account's probe-source and age rules"))
    }

    @Test func theUninstallSectionSaysAnAccessListCanStopAStep() throws {
        let uninstall = try Self.section("## 12. Install, update, uninstall", level: "##")
        let tokens = TokenPaths.folderName
        let launch = LaunchFiles.folder
        for phrase in [
            "how many entries in `\(launch)/` where a label's folder belongs `lstat` cannot check, such as a label's folder whose access list denies its owner",
            "says to run `chmod -h -N` on each entry there, then run `agent-balancer uninstall` again.",
            "Such an entry may be a link with an access list of its own, and `-h` makes `chmod` act on the link itself, not on the folder it points to.",
            "`chmod -h -N` opens the entry, so it says Permission denied where the access list also denies its owner `read` (`list` on a folder), or its mode denies its owner `read`; the text then names `chmod -h 600` or `chmod -h 700` for the mode, and plain `chmod -N` for a list only where `readlink` shows the entry is no link, since plain `chmod -N` would act on what a link points to.",
            "an entry `lstat` cannot check, or a folder wider than 0700 or one the user cannot open or search, such as one at 0600 or one whose access list denies its owner `list` or `search`)",
            "`chmod 700` on a folder wider than 0700, `chmod -N` and then `chmod 700` on one that cannot be opened or searched, each after `chflags nouchg,nouappnd` on the folder if it is locked, since a lock or an append-only flag keeps `chmod` from changing it, or, on an entry `lstat` cannot check, such as one whose access list denies its owner `readattr`, `chmod -h -N` and then `chmod -h 700`.",
            "`chmod -N` removes an access list, which `chmod 700` leaves in place.",
            "For a folder it cannot open or check, whose flags it cannot read, it always names `chflags nouchg,nouappnd` first, with `-h` for the one it cannot check, if it is locked.",
            "A folder wider than 0700 or one that cannot be opened or searched is one `lstat` showed as a real folder, never a link, so its commands need no `-h`, and plain `chmod -N` clears its list without opening it.",
            "An entry `lstat` cannot check may be a link, so `-h` makes each command act on the link itself; `-N` comes first because `chmod -h 700` fails as long as `lstat` cannot check the entry.",
            "`chmod -h -N` opens the entry, so where the entry's own access list also denies its owner `read`, or its mode does, it says Permission denied. The text names `chmod -h 600` or `chmod -h 700` for the mode, and the only `chmod` that clears such a list without opening the entry is plain `chmod -N`, which acts on what a link points to, so the text names it only where `readlink` shows the entry is no link.",
            "A link whose own list denies its owner `read` stays refused until whoever set that list clears it, or it is moved aside; each rerun stops with the same text.",
            "An append-only flag (`chflags uappnd`) on a token, temporary or launch file, or on `\(tokens)/` or a label's folder that holds one, keeps the file from being deleted, and the `chflags -h nouchg` that the closing texts of steps 1 to 3 name does not clear it: run `chflags -h nouappnd` on that file or folder, then run `agent-balancer uninstall` again.",
            "An entry of another user's that `lstat` cannot check gets the same commands, which only that user or an administrator can run on it: have that user or an administrator run them, or move the entry out of `~/.agent-balancer`, then run `agent-balancer uninstall` again.",
            "When it cannot take the pick lock after the typed word, it removes nothing and exits 1.",
            "When the lock file is missing and cannot be made in `locks/`, as a lock, an access list or a mode on `locks/` makes it, the text names the lock file and `locks/` and says to run `chflags nouchg,nouappnd`, then `chmod -N`, then `chmod 700` on `locks/`.",
            "A data folder in a home the user cannot search cannot be checked either, and no command on the data folder reaches it until the home can be searched again.",
            "When one does, or a launch file cannot be overwritten with a tombstone, `uninstall` stops with exit 1 and deletes no token file and nothing after it, and its text says, on each label's folder in `\(launch)/` that is not a link, to run `chmod -h -N` and `chmod -h 700`, and `chmod -h -N` on each file directly in it, with `chflags -h nouchg` first on any of them that is locked.",
            "That clears a folder that is not writable, a lock, and an access list that denies the owner, set on a file or a folder or inherited from the folder, unless that list also denies the owner `read` (above), so a rerun gets past this step;",
            "a temporary file that a failed tombstone write could not delete is counted in step 3 with its own text,",
            "a label's folder that cannot be searched is refused on the rerun with its own text, as above.",
            "Those label folders passed the folder checks, so `chmod -h -N` opens them, and a link where a label's folder belongs is counted on its own, so no command the text names acts on the folder a link points to or on the files in it.",
            "A shell glob such as `\(launch)/*/*` goes through such a link, and `-h` keeps a command only on the last part of its path, so run the commands on each folder the text names, not through such a glob.",
            "A launch file's name that `lstat` cannot check, such as a file whose access list denies its owner `readattr` or one in a label's folder that stopped being searchable after the check, counts as one that does.",
            "A link, a file, another user's folder or an entry `lstat` cannot check where a label's folder belongs, and a folder named like a label only in other letter case, are never followed or opened:",
            "A token file that cannot be deleted, such as in a `\(tokens)/` folder that is not writable or whose access list denies its owner `delete_child`, or one that is locked, still holds its token,",
            "a token file's name that `lstat` cannot check, such as a file whose access list denies its owner `readattr`, may hold one",
            "the closing text says to run `chmod -h -N` and `chmod -h 700` on `\(tokens)/`, and `chmod -h -N` on each token file in it, with `chflags -h nouchg` first on any of them that is locked,",
            "such as in a folder whose access list denies its owner `delete_child`, or `lstat` cannot check it, such as one whose access list denies its owner `readattr`, it is counted on its own,",
            "the closing text names each such file by its path, in `\(tokens)/` or a label's folder in `\(launch)/` that is not a link, and says to run `chmod -h -N` and `chmod -h 700` on each folder that holds one, and `chmod -h -N` on each of these files, with `chflags -h nouchg` first on any of them that is locked,",
            "or a link, a file, another user's folder or an entry `lstat` cannot check where a label's folder belongs in `\(launch)/`), after the closing text says so.",
            "It never follows a link, opens a file, enters another user's folder or opens an entry `lstat` cannot check where a label's folder belongs in `\(launch)/`,",
        ] {
            #expect(uninstall.contains(phrase), "\(phrase)")
        }
        for phrase in [
            "such as in a label's folder that stopped being searchable",
            "and `chmod -N` on it when it has an access list",
            "deletes no token file and nothing after it, so a rerun can finish.",
            "that has an access list",
            "so a rerun can finish",
            "or `chmod -h -N` and then `chmod -h 700` on one that cannot be opened or searched",
            "writable and to run `chmod -h -N` on",
            "such as a file whose access list denies its owner or",
            "such as a file whose access list denies its owner,",
            "such as one whose access list denies its owner,",
            "or `chmod -N` where that says Permission denied",
            "or `chmod -N` if that says Permission denied",
            "plain `chmod -N` does not open the entry and clears that list",
        ] {
            #expect(!uninstall.contains(phrase), "\(phrase)")
        }
    }

    @Test func theArchitectureSaysWhatARefreshOrALoginWhoseRebuildDidNotSaveLeaves() throws {
        let sections: [(start: String, level: String, phrases: [String])] = [
            (
                "## 4. Architecture and module map", "##",
                [
                    "so a rebuild that reads a reading made with the token the label has now ends a rejection of an earlier one, such as the one a token that `login` saves replaced once its first check works, also when that check's own rebuild saved no `state/current.json` (4A.5)."
                ]
            ),
            (
                "### 4A.4 The token kind", "###",
                [
                    "When the first check works, its reading, which carries the stamp of the new token file, ends a probe's rejection of the token it replaced, whatever the reading times, at the first status rebuild that saves `state/current.json`, the check's own or a later one (4A.5)."
                ]
            ),
            (
                "### 4A.5 Checks per kind at pick time (fail closed)", "###",
                [
                    "in the status rebuild that records that check, or, when that rebuild is skipped at its 30 second wait for the history lock, saves no `state/current.json` or fails, at the first later rebuild that saves the file.",
                    "A rejection of the token the label has now, recorded after the first check by any probe, keeps that token's stamp and stands, whatever the clock read.",
                    "a `login` with a new token whose first check works brings the account back at the next rebuild that saves `state/current.json`.",
                ]
            ),
            (
                "### 6.1 Sources, cheapest first", "###",
                [
                    "a negative or non-number value, minus infinity included, in any window with a valid name, is `check_failed`, and a number too large to read leaves its line unread, 6.2)"
                ]
            ),
            (
                "### 6.2 The probe", "###",
                [
                    "Everything else is discarded unread, a line that does not parse as JSON included, such as one with a number too large to read."
                ]
            ),
            (
                "### 6.3 Cache and age", "###",
                [
                    "A `refresh` holds a label's probe lock from a registry check it makes once it has the lock until it has saved its reading and run the status rebuild that records it (6.4)"
                ]
            ),
            (
                "### 6.4 Refresh cadence and daily cost", "###",
                [
                    "and once more at its end with the sign-in checks and each result whose own rebuild did not finish with `state/current.json` saved (section 13), so a refresh that the menu ends after its 300 second timeout keeps what its finished probes found, unless such a rebuild was skipped at its 30 second wait for the history lock, saved no `state/current.json` or failed, or the menu ended the refresh after a probe finished but before that probe's own rebuild did. A token account's rejection it keeps in those cases too: as the probe answers, before that rebuild, `refresh` writes the rejection to `state/token-rejections.json` (section 13), dated as the rebuild would date it, and the terminate signal the menu sends waits until that write is done, then ends the process.",
                    "The menu's end stops the process, so the last rebuild does not run, and those results are lost from the status: a reading that a working probe stored shows at the next rebuild, a token account's rejection still keeps the token out, since `refresh` wrote it apart from `state/current.json`, and any other error is lost until the account's next probe.",
                    "A failed plain probe leaves the reading as old as it was, so the next refresh probes the account again; a Fable probe whose own rebuild had not finished is not counted as tried (6.3), nor is one whose rejection its own rebuild did not save in `state/current.json`, so the next refresh runs it again, while any other whose own rebuild was skipped or saved no `state/current.json` was counted and runs again once a day has passed. Until then `pick` and `run` judge the account as they did before that probe, except that a token account's kept rejection keeps the token out.",
                ]
            ),
            (
                "## 11. Menu bar", "##",
                [
                    "or, for a token account, until `login` saves a new token whose first check works and a rebuild then saves `state/current.json` (4A.5), or until `login` completes a new sign-in"
                ]
            ),
        ]
        for item in sections {
            let text = try Self.section(item.start, level: item.level)
            for phrase in item.phrases {
                #expect(text.contains(phrase), "\(item.start): \(phrase)")
            }
        }
        let tokenRow = try Self.section(
            "### 4A.5 Checks per kind at pick time (fail closed)", level: "###")
        #expect(!tokenRow.contains("the rejection was of the token it replaced, and"))
        let refresh = try Self.section("### 6.4 Refresh cadence and daily cost", level: "###")
        #expect(!refresh.contains("unless such a rebuild could not save that file."))
    }

    /// The menu reads `config.json` through the tool's own load, and the architecture names the
    /// wait that follows a setup: one minute after `init`, the next timed refresh with no status.
    @Test func theArchitectureSaysTheMenuLoadsTheConfigAndNamesTheWaitAfterSetup() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        #expect(doc.contains("It loads `config.json` with the schema and value checks of the tool"))
        #expect(!doc.contains("it takes whether the file is there, how many"))
        #expect(
            doc.contains(
                "After `init` with the app open, the account row reads \"Reading accounts\" for at most a minute"
            ))
        #expect(doc.contains("A `config.json` that loads with no status file starts no refresh"))
        let reader = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Sources/Core/ViewModels/StatusSnapshot.swift"), encoding: .utf8)
        #expect(reader.contains("which it\n/// loads with the tool's own schema and value checks"))
    }

    @Test func theDocsStateTheRuleForAModelThePickCannotPlace() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("so `pick` skips every account set to refuse Fable launches"))
        let rules = try Self.section("### 7.2 Rules, in order", level: "###")
        #expect(rules.contains("Model unknown, so Fable room not checked."))
        let pick = try Self.section("### 10.2 `agent-balancer pick --json`", level: "###")
        #expect(!pick.contains("(treated as all-models only)"))
    }

    /// Every doc states the one default the code applies: with no `fable` key the main account
    /// takes no Fable launch and a pool account may.
    @Test func theDocsStateOneDefaultForFableLaunches() throws {
        let config = try Self.section("### 7.1 Config", level: "###")
        #expect(
            config.contains("absent means off on the main account and allowed on a pool account"))
        #expect(!config.contains("absent means allowed"))
        #expect(
            config.contains(
                "`config set <label> fable-launches true|false` writes it on a Claude Code account, `config show` prints it under each Claude Code account with ` (default)` while the key is absent, and `init` and `config set-main` write no key."
            ))
        let rules = try Self.section("### 7.2 Rules, in order", level: "###")
        #expect(
            rules.contains(
                "Skip any account whose Fable launches are off: `fable.allowLaunches: false`, or no `fable` key on the main account (7.1). For a model the tool cannot place, also skip any account whose Fable launches are off"
            ))
        let status = try Self.section("### 10.1 `agent-balancer status --json`", level: "###")
        #expect(
            status.contains(
                "can also differ on an account whose Fable launches are off (`fable.allowLaunches: false`, or the main account with no `fable` key; 7.2 rule 4)."
            ))
        let pick = try Self.section("### 10.2 `agent-balancer pick --json`", level: "###")
        #expect(
            pick.contains(
                "pick skips every account whose Fable launches are off (`fable.allowLaunches: false`, or the main account with no `fable` key)"
            ))
        let command = "`agent-balancer config set <label> fable-launches true`"
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "The main account refuses Fable launches unless \(command) allows them, and a pool account takes them unless set to `false`. Upgrade note: a main account with no `fable` key in `config.json` used to take Fable launches."
            ))
        let orchestrators = try Self.prose("docs/ORCHESTRATORS.md")
        #expect(
            orchestrators.contains("The main account refuses them unless \(command) allows them."))
        let skill = try Self.prose("skill/agent-balancer/SKILL.md")
        #expect(skill.contains("The main account refuses them unless the user ran \(command)."))
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "The main account refuses Fable launches until you allow them with \(command) in your own terminal"
            ))
        #expect(
            guide.contains("A pool account takes Fable launches unless you set it to refuse them"))
        #expect(
            guide.contains(
                "While an account refuses them, `agent-balancer pick` also skips it for a launch that names no model, or a model name it cannot place, since such a session may run a Fable model. The next account in the menu and in `agent-balancer status` is judged for a model other than Fable, so it can be an account that a pick with no model skips: name your model with `agent-balancer pick --model <model>`."
            ))
    }

    @Test func theDuplicateRowStatesTheRuleTheToolApplies() throws {
        let errors = try Self.section("## 9. Errors and states", level: "##")
        #expect(
            errors.contains("and whose 5-hour reset time does too when both have one still ahead"))
        #expect(!errors.contains("weekly and 5-hour reset times both equal"))
        let token = try Self.section("### 4A.4 The token kind", level: "###")
        #expect(token.contains("when both accounts have one still ahead"))
    }

    @Test func theFableAgeCountsFromTheLastProbeThatShowedTheStoredUse() throws {
        let budgets = try Self.section(
            "### 7.4 Two budgets per account: the Fable reading and its fallback", level: "###")
        #expect(
            budgets.contains(
                "Both count from the last Fable probe whose reply showed the stored use or a higher one. That reply gives the reading its own `readAt` and `weeklyUsedPercentAtRead`, also when it names another reset time while the stored one holds (6.3)"
            ))
        let cache = try Self.section("### 6.3 Cache and age", level: "###")
        #expect(
            cache.contains(
                "The Fable reading follows the same rule, and the Fable age rule counts from its `readAt` (7.4)."
            ))
    }

    @Test func theDocsSayWhenOpenLeasesDoNotCountAndWhenAReadTimeMoves() throws {
        let rules = try Self.section("### 7.2 Rules, in order", level: "###")
        #expect(
            rules.contains(
                "When `--exclude` leaves out at least one of the accounts a `--caller launcher` pick judges and exactly one stays, open leases add nothing to that one"
            ))
        #expect(
            rules.contains(
                "The run room covers one worker. When a launcher's exclusions leave only the main account, open leases do not count (rule 7)"
            ))
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "When your labels leave a `--caller launcher` pick exactly one of the accounts it judges, open leases do not count against that account. Its own limits still do."
            ))
        #expect(
            contract.contains(
                "This holds for a main account too, so several workers started on one reading can fill its 5-hour window. A pick that judges no Claude Code account, such as `--engine codex`, follows the same rule for the accounts it judges."
            ))
        #expect(
            contract.contains(
                "ISO 8601 time a reading last showed that window's value, so a refresh that finds the same use in the same window moves it."
            ))
        let cache = try Self.section("### 6.3 Cache and age", level: "###")
        #expect(
            cache.contains("One lower value changes neither the stored value nor its `readAt`"))
    }

    /// The gap, the fall and the refresh interval the documents name are the ones the code uses.
    @Test func theDocsSayWhatTheToolDoesAfterAnEarlyResetAndHowLongItTakes() throws {
        let gap = Int(ReadingMerge.earlyResetGap)
        #expect(gap == 5 * 60)
        let cache = try Self.section("### 6.3 Cache and age", level: "###")
        for phrase in [
            "Less use than the stored value, at least \(gap) seconds after `lowerSince`: the reading replaces the window as a whole",
            "Less use, but sooner: `lowerSince` keeps the time of the first one",
            "The stored use or more: `lowerSince` goes, and the merge rule applies.",
            "The rule is the same for every window, and `refresh --force` follows it too. Neither this rule nor the merge rule holds for a Codex or Antigravity account: a new reading there replaces the stored windows at once.",
            "An early reset of the week that drops the Fable reading takes it out (7.4).",
            "The entries of one reply were read at one moment, so they never count as two readings.",
            "The two low readings need not show the same use, only less than the stored one.",
            "When the new use reaches the stored use before two readings have shown less, the tool does not see the reset",
            "the reset itself can lie before `notBefore` and not between the two times.",
        ] {
            #expect(cache.contains(phrase), "\(phrase)")
        }
        #expect(!cache.contains("stored use never goes down"))
        let budgets = try Self.section(
            "### 7.4 Two budgets per account: the Fable reading and its fallback", level: "###")
        for phrase in [
            "A second lower Fable reply in a row replaces the reading (the early reset rule of 6.3).",
            "at least \(Int(ReadingMerge.earlyResetFall)) points less than the stored weekly use, or less than half of it, or does not name the stored weekly reset time.",
            "How much of the week was used when that Fable reading was taken does not matter.",
            "The fallback below takes its place, counted from the use of the new week.",
            "When that probe fails, a Fable pick has the guaranteed room of the fallback",
            "When it resets only the week and that probe fails, the guaranteed room can be too high until the next Fable probe, which a Fable pick runs 10 minutes later.",
            "The low readings of the week do not count for it: two lower Fable replies in a row replace it, as they replace any other Fable reading.",
        ] {
            #expect(budgets.contains(phrase), "\(phrase)")
        }
        #expect(!budgets.contains("stored use never goes down"))
        let probes = try Self.section("### 4A.6 Readings and in-use under each kind", level: "###")
        for phrase in [
            "An early reset of the week that drops the Fable reading makes one due at once (7.4), without waiting for the day or for the 10 minutes.",
            "`refresh` runs one once a day by that count, one 5 minutes after a held low reply, and one more after an early reset of the week that drops the Fable reading.",
        ] {
            #expect(probes.contains(phrase), "\(phrase)")
        }
        // The estimate also stands in after an early reset, not only before a first reading.
        let menu = try Self.section("## 11. Menu bar", level: "##")
        #expect(menu.contains("With no Fable reading (7.4): a hatched span"))
        #expect(MenuTips.fableMeter.contains("With no reading, the dashed span"))
        let minutes = RefreshSettings().backgroundMinutes
        let guide = try Self.prose("docs/GUIDE.md")
        for phrase in [
            "every pick keep the old numbers until two readings in a row, at least five minutes apart, show less use than before. Then the numbers of the second one count.",
            "The two can differ, so a small dip and then one wrong reading can still show a full account as free, until the next reading.",
            "With the default refresh interval of \(minutes) minutes, the new numbers show within about two hours of the reset while the app runs.",
            "run `agent-balancer refresh --force`, wait five minutes and run it again.",
            "When only the Fable limit is reset, `agent-balancer refresh` shows the new number only on its daily Fable read, and `agent-balancer refresh --force` does not read it sooner.",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
    }

    @Test func ruleSevenSaysThePickDecidesOnTheRegistryAsSavedUnderTheLock() throws {
        let rules = try Self.section("### 7.2 Rules, in order", level: "###")
        #expect(
            rules.contains(
                "Once it holds the lock, `pick` reads the registry again and decides on it as saved then, not as it read it before its probes"
            ))
        #expect(
            rules.contains("An account added meanwhile is neither probed nor judged in that pick"))
    }

    @Test func theDriftChecksListALinkWhoseDefaultFolderItemMoved() throws {
        let drift = try Self.section("### 5.7 Drift checks that fail closed", level: "###")
        #expect(
            drift.contains(
                "1. every link is still a symlink to the recorded target, and the default folder's item, while it exists, still resolves to that target;"
            ))
        #expect(
            drift.contains(
                "Check 1 resolves the default folder's item of each listed link, following its links as `link` does, by path and metadata only, and opens no shared file."
            ))
    }

    @Test func theDriftChecksNameADefaultFolderItemThatNoLongerResolvesOrCannotBeChecked() throws {
        let drift = try Self.section("### 5.7 Drift checks that fail closed", level: "###")
        #expect(
            drift.contains(
                "the account fails with \"The default folder's <name> no longer resolves. Fix it there first, then run `agent-balancer link --repair <label>` in Terminal.\""
            ))
        #expect(
            drift.contains(
                "the account fails with \"The default folder's <name> cannot be checked, so the tool cannot tell where it resolves.\""
            ))
    }

    @Test func ruleSevenSaysAPickWithNoRegistrySavedUnderTheLockDecidesNothing() throws {
        let rules = try Self.section("### 7.2 Rules, in order", level: "###")
        #expect(
            rules.contains(
                "With no registry saved when `pick` takes the lock, as after an `uninstall` that ran meanwhile, it decides nothing: it exits 1"
            ))
    }

    @Test func theContractsUninstallExitStatusNamesAnEntryItCannotCheck() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "or leaves unopened an entry that may hold one: one named like a token file or a launch folder in other letter case, or a link, a file, another user's folder or an entry it cannot check where a label's launch folder belongs."
            ))
    }

    /// The file layout of section 4: the fenced block under its heading.
    static func layout() throws -> String {
        let doc = try String(
            contentsOf: Support.root.appendingPathComponent("docs/ARCHITECTURE.md"),
            encoding: .utf8)
        let heading = try #require(doc.range(of: "\n## 4. Architecture and module map\n"))
        let open = try #require(doc.range(of: "\n```\n", range: heading.upperBound..<doc.endIndex))
        let close = try #require(doc.range(of: "\n```\n", range: open.upperBound..<doc.endIndex))
        return String(doc[open.upperBound..<close.lowerBound])
    }

    /// The row of the layout that starts with `path`, its wrapped lines joined by single spaces.
    static func layoutRow(_ path: String) throws -> String {
        let lines = try layout().split(separator: "\n").map(String.init)
        let first = try #require(lines.firstIndex { $0.hasPrefix("  \(path) ") }, "\(path)")
        let rest = lines[(first + 1)...].prefix { $0.hasPrefix("   ") }
        return ([lines[first]] + rest).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The layout names every script under scripts/, and each release script has a row that
    /// says what it does.
    @Test func theLayoutNamesEveryScript() throws {
        let layout = try Self.layout()
        let scripts = try FileManager.default.contentsOfDirectory(
            atPath: Support.root.appendingPathComponent("scripts").path)
        #expect(scripts.count >= 9)
        for name in scripts.sorted() {
            #expect(layout.contains("scripts/\(name)"), "\(name)")
        }
        for (script, says) in [
            ("scripts/check-release.sh", "the release check:"),
            ("scripts/release-version.sh", "the release version rules"),
            ("scripts/release-notes.sh", "prints the release notes of a version"),
        ] {
            let row = try Self.layoutRow(script)
            #expect(row.contains(says), "\(script): \(row)")
        }
    }

    @Test func sectionsSixTwoElevenAndFourteenStateWhatTheBinaryChecksLeaveUnjudged() throws {
        let probe = try Self.section("### 6.2 The probe", level: "###")
        for phrase in [
            "a link swapped between the check and the start runs another program",
            "up to the first folder that root owns and others cannot write, are not judged",
            "point it at another file that passes these tests",
            "is found on the child's `PATH` with none of these checks",
            "which the tool does not check",
        ] {
            #expect(probe.contains(phrase), "\(phrase)")
        }
        let threats = try Self.section("## 14. Threat model", level: "##")
        #expect(threats.contains("so for that line this threat is not mitigated"))
        #expect(!threats.contains("refuse such a binary before they write a launch file; `doctor`"))
        let menu = try Self.section("## 11. Menu bar", level: "##")
        #expect(menu.contains("would stop no one they do not already let in"))
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("not the one your typed line or your launcher starts"))
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(guide.contains("which your shell finds on its own PATH"))
    }

    @Test func theGuideSaysWhereAnOlderEventLogIsAfterAReturnToTheEarlierVersion() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(guide.contains("`~/.agent-balancer/state/events-damaged-*.jsonl`"))
        #expect(guide.contains("If you go back to version 1.5.0"))
    }

    @Test func theDocsSayWhatTheBinaryChecksNameAndThatADryRunChecksTheBinaryToo() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        for phrase in [
            "names what it refuses and, where one is known, the command that clears it",
            "each new version of a Homebrew cask or npm install of `claude` comes in a new folder",
            "until you run chmod -R go-w on that folder, which also clears the files in it",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("A dry run refuses a `claude` the tool refuses, as a pick does."))
        let pick = try Self.section("### 10.2 `agent-balancer pick --json`", level: "###")
        #expect(pick.contains("it refuses a `claude` the runner refuses as a pick does"))
        let orchestrators = try Self.prose("docs/ORCHESTRATORS.md")
        #expect(
            orchestrators.contains("It still refuses a `claude` the tool refuses, as a pick does"))
        let probe = try Self.section("### 6.2 The probe", level: "###")
        for phrase in [
            "every bit counts but `read` (`list`), `execute` (`search`), `readattr`, `readextattr`, `readsecurity` and `synchronize`",
            "a system policy, such as a sandbox profile",
            "`chmod u+x`", "never names a `chmod -N` for your home folder",
            "drops every entry of its access list",
            "before their sign-in checks and probes, a dry run included",
            "It tells the home from another entry by device and inode",
            "one that leads to your home folder gets no command at all",
            "It names none, and says why,", "`sudo chmod -R go-w` on that folder clears both",
        ] {
            #expect(probe.contains(phrase), "\(phrase)")
        }
    }

    @Test func theArchitectureStatesEveryNamePatternAnchored() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        for pattern in [
            CallerSettings.envNamePattern, #"\A/([A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+\z"#,
            #"\A[a-z0-9][a-z0-9-]{0,31}\z"#, #"\A[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,63}\z"#,
        ] {
            #expect(doc.contains("`\(pattern)`"), "\(pattern)")
        }
        for old in [
            "^[A-Z][A-Z0-9_]{0,63}$", "^/([A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+$",
            "^[a-z0-9][a-z0-9-]{0,31}$", #"^[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,63}$"#,
        ] {
            #expect(!doc.contains(old), "\(old)")
        }
    }

    /// The `CLAUDE_*` bullet of 4A.2 lists exactly the names and families the code refuses.
    @Test func sectionFourA2ListsTheNeverAllowedNamesTheCodeRefuses() throws {
        let recipe = try Self.section("### 4A.2 The launch recipe", level: "###")
        for prefix in CallerSettings.forbiddenEnvPrefixes {
            #expect(recipe.contains("`\(prefix)`"), "\(prefix)")
        }
        for name in ["SSLKEYLOGFILE", "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS"] {
            #expect(CallerSettings.forbiddenEnvNames.contains(name), "\(name)")
            #expect(recipe.contains("`\(name)`"), "\(name)")
        }
        let start = try #require(
            recipe.range(
                of: "The `CLAUDE_*` names outside the protected group that are never allowed"))
        let end = try #require(
            recipe.range(of: "`claude` uses these", range: start.upperBound..<recipe.endIndex))
        let quoted = recipe[start.upperBound..<end.lowerBound]
            .split(separator: "`", omittingEmptySubsequences: false).enumerated()
            .filter { $0.offset % 2 == 1 }.map { String($0.element) }
        let listed = Set(quoted.filter { $0.hasPrefix("CLAUDE_") })
        let refused = ProtectedEnv.launchRefusedNames.union(
            ProtectedEnv.launchRefusedPrefixes.map { $0 + "*" })
        #expect(listed == refused)
        #expect(recipe.contains("`CLAUDE_ROLE` and `CLAUDE_CLIENT` are not in the binary at all."))
    }

    @Test func sectionFourA2StatesOneShapeForEveryTypedString() throws {
        let recipe = try Self.section("### 4A.2 The launch recipe", level: "###")
        for phrase in [
            "Both strings take only paths that pass the pattern of 5.2",
            "`pick` without `--json` prints both strings exactly as the JSON answer holds them.",
            "The printed line holds only plain or single-quoted arguments",
        ] {
            #expect(recipe.contains(phrase), "\(phrase)")
        }
    }

    @Test func sectionFourA3NamesTheWordsAndEveryNameThatLeavesHooksOn() throws {
        let ambient = try Self.section("### 4A.3 The ambient rule", level: "###")
        for name in ProtectedEnv.hooksStayOnNames.sorted() {
            #expect(ambient.contains("`\(name)`"), "\(name)")
        }
        for word in ["SIMPLE", "SAFE", "RESTRICT", "HOOKS"] {
            #expect(ambient.contains("`\(word)`"), "\(word)")
        }
        #expect(ambient.contains("The same rule judges the default folder's settings `env`"))
        #expect(!ambient.contains("by its exact spelling"))
    }

    /// A launcher's fixed list names the other engines' home variables and every listed credential
    /// and sign-in name whatever the environment of the pick holds, which for the MCP pick is the
    /// server's. The launcher removes the protected families its own environment holds as well,
    /// so the rule still reads from the caller's environment, and a family name no list holds is
    /// the stated limit.
    @Test func sectionFourA3SaysTheLaunchersFixedListNeverDependsOnAnEnvironment() throws {
        let ambient = try Self.section("### 4A.3 The ambient rule", level: "###")
        for name in ChildEnvironment.strippedNames(for: EngineTable.claude) {
            #expect(ambient.contains("`\(name)`"), "\(name)")
        }
        for phrase in [
            "`CLAUDE_PID`, the home variable of every other engine, `CODEX_HOME` (6.2)",
            "(`ProtectedEnv.credentialNames` and `loginLocationNames`) and `CLAUDE_ENV_FILE`",
            "It never depends on an environment",
            "each name of the protected families its own environment holds",
            "or `CLAUDE_CODE_*` name the caller's environment holds reaches the child",
            "That is an accepted limit",
        ] {
            #expect(ambient.contains(phrase), "\(phrase)")
        }
        #expect(!ambient.contains("then each home variable of another engine it holds"))
        #expect(!ambient.contains("(for the MCP `pick`, the server's)"))
    }

    /// The launcher rows of 6.2 and the contract name the same list: every home variable and
    /// every listed credential and sign-in name, whatever any environment holds, never a key a
    /// Claude child keeps.
    @Test func theLauncherSentencesOfSixTwoAndTheContractNameTheWholeList() throws {
        let rows = try Self.section("### 6.2 The probe", level: "###")
        #expect(
            rows.contains(
                "a `claude` recipe names the home variable of every other engine (`CODEX_HOME`) and every credential and sign-in name the code lists by name, whatever any environment holds, and never names the five keys"
            ))
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "A `claude` recipe keeps all five of those keys too, and its `unsetEnv` also names `CODEX_HOME` and every credential and sign-in name the tool lists by name, whatever any environment holds."
            ))
        #expect(!contract.contains("`CODEX_HOME` when your environment holds it"))
        #expect(
            contract.contains(
                "but any other family name only when the environment `pick` runs in holds it"))
    }

    /// Every text a launcher reads has it remove the protected families its own environment
    /// holds beside `unsetEnv`, and names each family as `ProtectedEnv` holds it, since the list
    /// can name only the names the code knows and the MCP pick runs in the server's environment.
    @Test func everyTextALauncherReadsRemovesTheProtectedFamiliesToo() throws {
        let families =
            [
                "`\(ProtectedEnv.anthropicPrefix)*`",
                "`\(ProtectedEnv.codePrefix)*` name but `\(ProtectedEnv.childSessionVariable)`",
            ] + ProtectedEnv.plumbingPrefixes.map { "`\($0)*`" }
        let instruction = "minus every name in `unsetEnv`"
        let rule = instruction + " and each name of the protected families"
        for file in [
            "docs/ORCHESTRATORS.md", "docs/CONTRACT.md", "docs/ARCHITECTURE.md",
            "skill/agent-balancer/SKILL.md",
        ] {
            let text = try Self.prose(file)
            let all = text.components(separatedBy: instruction).count - 1
            let ruled = text.components(separatedBy: rule).count - 1
            #expect(all >= 1 && ruled == all, "\(file): \(ruled) of \(all)")
            for family in families { #expect(text.contains(family), "\(file): \(family)") }
        }
        let tool = try #require(MCPTool.pick.definition["description"] as? String)
        let said = "minus every name in unsetEnv and each name of the protected families"
        #expect(tool.contains(said))
        #expect(tool.contains(MCPTool.families))
        #expect(tool.contains("names a family name the tool does not list by name only when"))
        for prefix in [ProtectedEnv.anthropicPrefix, ProtectedEnv.codePrefix]
            + ProtectedEnv.plumbingPrefixes + [ProtectedEnv.childSessionVariable]
        {
            #expect(tool.contains(prefix), "\(prefix)")
        }
    }

    /// Claude Code calls a signed-in account signed out without `USER`. A child the tool starts
    /// gets it from the user record, and a launcher starts `claude` itself, so its texts say so.
    @Test func theDocsSayWhereAChildAndALaunchersClaudeGetTheUserName() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "Other names, such as `GEMINI_API_KEY`, pass, but `USER` and `LOGNAME` hold your own user name, whatever your environment says."
            ))
        let rule =
            "When your environment has no `USER`, or an empty one, set it to your user name: without it, Claude Code calls a signed-in account signed out."
        // The guide says it at step 3 and again in Launch Claude Code.
        for (file, copies) in [
            ("docs/CONTRACT.md", 1), ("docs/ORCHESTRATORS.md", 2),
            ("skill/agent-balancer/SKILL.md", 1),
        ] {
            let found = try Self.prose(file).components(separatedBy: rule).count - 1
            #expect(found == copies, "\(file)")
        }
        let tool = try #require(MCPTool.pick.definition["description"] as? String)
        #expect(
            tool.contains(
                "with args after your own flags. " + rule.replacingOccurrences(of: "`", with: "")))
        let callers = try Self.section("## 16. The contract callers use", level: "##")
        #expect(callers.contains(rule))
        let launcher = try Self.section("### 5.2 The orchestrator launch line", level: "###")
        #expect(
            launcher.contains(
                "When that environment has no `USER`, or an empty one, it sets `USER` to the user's own name: without it, Claude Code calls a signed-in account signed out."
            ))
    }
}

extension ContractAndArchitectureTextTests {
    /// Every text a launcher reads keeps the two names an editor sets, says why, and says what the
    /// editor's entry point may do to managed settings. The entry point is for an editor's chat
    /// only: a worker that inherits it loses it, and so does the Python example, which starts one.
    @Test func everyTextALauncherReadsKeepsTheNamesAnEditorSets() throws {
        let marker = ProtectedEnv.childSessionVariable
        let kept = ProtectedEnv.checkpointVariable
        let entry = ProtectedEnv.entryPointVariable
        let editor = ProtectedEnv.editorEntryPoint
        let settings = "managed settings of an organization may not load"
        for file in [
            "docs/ORCHESTRATORS.md", "docs/CONTRACT.md", "docs/ARCHITECTURE.md",
            "skill/agent-balancer/SKILL.md",
        ] {
            let text = try Self.prose(file)
            #expect(
                text.contains(
                    "name but `\(marker)`, `\(kept)` and, for an editor's chat, `\(entry)` with the exact value `\(editor)`, and every"
                ), "\(file)")
            #expect(!text.contains("name but `\(marker)` and"), "\(file)")
            #expect(!text.contains("name but `\(marker)`, `\(kept)` and `"), "\(file)")
            #expect(text.contains("\"Rewind code\" fails in"), "\(file)")
            #expect(text.contains("a script had started it"), "\(file)")
            #expect(text.contains("documentation says that the session picker"), "\(file)")
            #expect(text.contains("also when `unsetEnv` does not name it"), "\(file)")
            #expect(text.contains("shell of an editor's chat"), "\(file)")
            #expect(text.contains("own value decides"), "\(file)")
            #expect(text.contains(settings), "\(file)")
            #expect(text.contains("as in a chat that the editor starts by itself"), "\(file)")
        }
        for file in ["docs/ORCHESTRATORS.md", "docs/CONTRACT.md"] {
            let text = try Self.prose(file)
            for sentence in [
                "`unsetEnv` never names it.",
                "Keep `\(entry)` only in a chat that you start for the editor, as its process wrapper does, and only with the exact value `\(editor)`.",
                "`unsetEnv` names it when the environment `pick` runs in holds any other value.",
                "Your own value decides: when it is exactly `\(editor)`, keep it in an editor's chat even when `unsetEnv` names it.",
                "Remove it from a worker of your own, also when `unsetEnv` does not name it",
            ] {
                #expect(text.contains(sentence), "\(file): \(sentence)")
            }
        }
        let tool = try #require(MCPTool.pick.definition["description"] as? String)
        #expect(
            tool.contains(
                "and never \(kept), without which an editor's chat cannot rewind code, nor \(entry) with the exact value \(editor)."
            ))
        for sentence in [
            "Keep \(entry) only with that value and only in a chat you start for the editor, even when unsetEnv names it: your own value decides, not this server's.",
            "Without it, Claude Code records the chat as if a script had started it, and its documentation says that the session picker leaves such a chat out.",
            "Remove it from a worker of your own, also when unsetEnv does not name it: the shell of an editor's chat can hand it down.",
        ] {
            #expect(tool.contains(sentence), "\(sentence)")
        }
        #expect(tool.contains(settings))
        #expect(tool.contains("as in a chat that the editor starts by itself"))
        #expect(
            MCPTool.families.contains(
                "name but \(marker), \(kept) and, for an editor's chat, \(entry) with the exact value \(editor), and every"
            ))
        let page = try Self.prose("docs/ORCHESTRATORS.md")
        #expect(page.contains("KEEP = (\"\(marker)\", \"\(kept)\")"))
        #expect(page.contains("The example starts a worker, so it removes `\(entry)`"))
        let rule = try Self.section("### 4A.3 The ambient rule", level: "###")
        #expect(
            rule.contains(
                "so `run`, the sign-ins and the probes drop them, and no launch file or caller's settings may carry them"
            ))
        #expect(rule.contains("Nobody has checked this with managed settings."))
        #expect(
            rule.contains(
                "On Claude Code 2.1.355, in three runs of two chats each, the picker listed exactly the chats that carry the exact value and none that lack it."
            ))
        #expect(rule.contains("On Claude Code 2.1.354 and one folder account, a chat with"))
        #expect(
            rule.contains(
                "except the marker, the checkpoint switch and the entry point with the exact value `\(editor)`, that the environment the pick runs in holds"
            ))
        // The opt-out goes with the family, which is a limit the section states.
        let optOut = "CLAUDE_CODE_DISABLE_FILE_CHECKPOINTING"
        #expect(Recipe.unsetNames(env: [:], ambient: [optOut: "1"]).contains(optOut))
        #expect(rule.contains("`\(optOut)`, is not kept"))
        #expect(rule.contains("the `env` of `settings.json` in the account's folder"))
    }

    /// No line of the sources names a command for when `chmod -h -N` says Permission denied: the
    /// only `chmod` that clears such a list without opening the entry, plain `chmod -N`, acts on
    /// what a link points to.
    @Test func noSourceLineNamesACommandForWhenChmodHNSaysPermissionDenied() throws {
        let dir = Support.root.appendingPathComponent("Sources")
        let walker = try #require(FileManager.default.enumerator(atPath: dir.path))
        var scanned = 0
        for case let path as String in walker where path.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
            scanned += 1
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated() where line.contains("that says Permission denied")
            {
                Issue.record("\(path):\(number + 1)")
            }
        }
        #expect(scanned > 50)
    }

    /// No line of the sources names a `chmod` or `chflags` on a glob without `-h`: a glob may
    /// match a link, and without `-h` the command acts on what the link points to.
    @Test func noSourceLineNamesAChmodOrChflagsOnAGlobWithoutH() throws {
        let dir = Support.root.appendingPathComponent("Sources")
        let walker = try #require(FileManager.default.enumerator(atPath: dir.path))
        var scanned = 0
        for case let path as String in walker where path.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
            scanned += 1
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
            {
                let spans = line.split(separator: "`", omittingEmptySubsequences: false)
                    .enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
                for span in spans
                where (span.hasPrefix("chmod ") || span.hasPrefix("chflags "))
                    && span.contains("*") && !span.contains(" -h ")
                {
                    Issue.record("\(path):\(number + 1): \(span)")
                }
            }
        }
        #expect(scanned > 50)
    }

    /// Both release builds read the strings of what they built and refuse test code.
    @Test(arguments: ["swiftpm-testing-helper", "AGENT_BALANCER_TEST_X"])
    func noReleaseHoldsTestCode(name: String) throws {
        let (status, printed, ran) = try CaptureGuardTests.buildApp(holding: "made up " + name)
        #expect(status == 1 && !ran, "\(printed)")
        #expect(printed.contains("the app binary holds test code of a debug build"), "\(printed)")

        let dir = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("tool")
        let check = try ReleaseScriptTests.packagingLines(
            from: #"strings -a "$CLI_BIN""#, to: "fi")
        for (text, refused) in [("made up " + name, true), ("made up text", false)] {
            try text.write(to: tool, atomically: true, encoding: .utf8)
            let out = try ReleaseScriptTests.runPackagingCheck(
                #"STAGE="$1" CLI_BIN="$1/tool""# + "\n" + check, in: dir)
            let said = String(decoding: out.stderr, as: UTF8.self)
            #expect(out.status == (refused ? 1 : 0), "\(said)")
            #expect(said.contains("the tool holds test code of a debug build") == refused)
        }
    }

    /// Every test variable (`AGENT_BALANCER_TEST_` name) is named inside `#if DEBUG`, so a release
    /// build reads no such variable. A new name is caught here too. So is the test run's own
    /// program, where the walk over the tool's parents ends in a debug build: a release walks on.
    @Test func everyTestVariableIsReadOnlyInADebugBuild() throws {
        let names = ["AGENT_BALANCER_TEST_", "swiftpm-testing-helper"]
        let dir = Support.root.appendingPathComponent("Sources")
        let walker = try #require(FileManager.default.enumerator(atPath: dir.path))
        var found: [String] = []
        for case let path as String in walker where path.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
            // Whether each open `#if` branch is the debug one.
            var debug: [Bool] = []
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
            {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#if ") {
                    debug.append(trimmed == "#if DEBUG")
                } else if trimmed.hasPrefix("#else") {
                    if !debug.isEmpty { debug[debug.count - 1] = false }
                } else if trimmed.hasPrefix("#endif") {
                    _ = debug.popLast()
                } else if names.contains(where: { line.contains($0) }) {
                    found.append(String(trimmed.split(separator: "\"").dropFirst().first ?? ""))
                    if !debug.contains(true) { Issue.record("\(path):\(number + 1)") }
                }
            }
        }
        #expect(
            found.sorted() == [
                "/swiftpm-testing-helper",
                "AGENT_BALANCER_TEST_AGY_WINDOW", "AGENT_BALANCER_TEST_DEADLINE_SECONDS",
                "AGENT_BALANCER_TEST_FAIL_LEASE_DROP", "AGENT_BALANCER_TEST_PICK_SPENT_SECONDS",
                "AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS",
            ])
    }
}

extension ContractAndArchitectureTextTests {
    /// The data folder upkeep of 4A.6 names the folders it sweeps, the lock and the age that tell
    /// a write in progress and the count of copies it keeps as the code has them, and 10.3 and
    /// section 13 give the same count. The Codex folder texts name the one file upkeep deletes
    /// there.
    @Test func sectionFourA6StatesWhatTheDataFolderUpkeepDeletes() throws {
        let upkeep = try Self.section("### 4A.6 Readings and in-use under each kind", level: "###")
        let seconds = Int(Upkeep.temporaryInUseSeconds)
        let kept = Upkeep.copiesKept
        for phrase in [
            "the pass deletes a file only when it takes that lock without waiting",
            "A held lock keeps the file at any age",
            "A volume that refuses locks keeps every such file",
            "at least \(seconds) seconds before the time the pass judges ages at",
            "to the full precision of the file's time",
            "stays until that time is \(seconds) seconds past it",
            "keeps the newest \(kept) damaged-event copies", "the newest \(kept) config backups",
            "are the start of the `config.toml` text the tool writes there",
            "An empty one stays too, since no byte shows whose it is",
            "and each folder in `engines/codex/` whose name can be a label",
            "a Codex folder account's folder, and also one no account uses, where the pass takes such a file of the tool's and nothing else",
            "for damaged-event copies follows their random tag",
            "or a file with another hard link, is neither followed, counted nor deleted",
            "a folder of the pass that is a link is not opened",
        ] {
            #expect(upkeep.contains(phrase), "\(phrase)")
        }
        let exception =
            "The one exception is a temporary file that a stopped write of `config.toml` left"
        let codex = try Self.section("### Codex", level: "###")
        #expect(codex.contains(exception))
        #expect(try Self.prose("docs/CONTRACT.md").contains(exception))
        for folders in Upkeep.temporaryFolders where !folders.isEmpty {
            #expect(upkeep.contains("`\(folders.joined(separator: "/"))/`"), "\(folders)")
        }
        let events = try Self.section("### 10.3 `agent-balancer events --json`", level: "###")
        #expect(events.contains("Upkeep keeps the newest \(kept) such copies"))
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        #expect(layout.contains("upkeep keeps the newest \(kept) (4A.6)"))
        #expect(layout.contains("past the newest \(kept), each by its writer's name shape"))
        #expect(
            layout.contains(
                "each folder in `engines/codex/` whose name can be a label, one no account uses included"
            ))
    }

    /// Section 13 says every lock is let go by unlocking its handle before closing it, which
    /// `PathsTests` shows for a lock file, a write and upkeep while children start.
    @Test func sectionThirteenSaysEveryLockIsUnlockedBeforeItsHandleCloses() throws {
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        for phrase in [
            "Every lock the tool takes, on a lock file in `locks/`, a probe folder or a write's temporary file, is let go by unlocking its handle before closing it.",
            "A child that another thread is starting holds a copy of every open handle until its program starts, so it cannot keep a lock the tool let go.",
        ] {
            #expect(layout.contains(phrase), "\(phrase)")
        }
    }

    /// The menu's title after a failed refresh and the bar tone rule, as the docs state them,
    /// beside the code they describe.
    @Test func theDocsStateTheFailedRefreshTitleAndTheToneRuleTheCodeFollows() throws {
        let menu = try Self.section("## 11. Menu bar", level: "##")
        #expect(
            menu.contains(
                "shows its error until the next refresh, and the title says `Refresh failed <time> ago` in place of `Updated <time> ago` until then."
            ))
        #expect(
            menu.contains(
                "A usage bar turns critical at the lower of 95 percent and `picker.limitedAtPercent`, which the app reads from the status's `settings.limitedAtPercent` (95 when the field is missing or outside 1 to 100), so a bar is critical wherever `status` counts its window as limited, and warning from 80 percent below that; with the setting at 80 or less no bar shows a warning."
            ))
        #expect(
            menu.contains(
                "This holds for the 5-hour, weekly and other engines' bars in the menu and the bars in Manage accounts; the Fable bar stays normal."
            ))
        let status = try Self.section("### 10.1 `agent-balancer status --json`", level: "###")
        #expect(
            status.contains(
                #""settings": { "limitedAtPercent": 95, "maxReadingAgeMinutes": 15, "showFable": false }"#
            ))
        #expect(
            status.contains(
                #"`settings` is `{ "limitedAtPercent": <number>, "maxReadingAgeMinutes": <number>, "showFable": <boolean> }`: the `picker.limitedAtPercent` key of `config.json` (7.1), 95 when the key is missing, the `picker.maxReadingAgeMinutes` key, 15 when the key is missing, and the `menu.showFable` key, false when the key is missing."#
            ))
        let contract = try Self.prose("docs/CONTRACT.md")
        for sentence in [
            "`settings.limitedAtPercent` is the `picker.limitedAtPercent` setting: an account whose weekly or 5-hour use is at or above it counts as limited.",
            "The menu turns a usage bar critical at it or at 95, whichever is lower, and warning from 80 below that, so a setting of 80 or less leaves no warning band.",
            "The Fable bar keeps its own look.",
            "A status without the field, or with a value outside 1 to 100, reads as 95.",
        ] {
            #expect(contract.contains(sentence), "\(sentence)")
        }
        let orchestrators = try Self.prose("docs/ORCHESTRATORS.md")
        #expect(
            orchestrators.contains(
                "`limitedAtPercent` is the `picker.limitedAtPercent` setting: an account whose weekly or 5-hour use is at or above it counts as limited, and the menu turns a usage bar critical at it or at 95, whichever is lower."
            ))
        // The code the sentences describe.
        #expect(PickerSettings().limitedAtPercent == 95)
        #expect(SnapshotSettings.limitedAt(nil) == 95 && SnapshotSettings.limitedAt(0) == 95)
        #expect(SnapshotSettings.limitedAt(101) == 95 && SnapshotSettings.limitedAt(1) == 1)
        #expect(MenuBuilder.tone(84.9, limitedAt: 85) == .warn)
        #expect(MenuBuilder.tone(85, limitedAt: 85) == .crit)
        #expect(MenuBuilder.tone(94.9, limitedAt: 100) == .warn)
        #expect(MenuBuilder.tone(95, limitedAt: 100) == .crit)
        #expect(MenuBuilder.tone(79.9, limitedAt: 80) == .normal)
        #expect(MenuBuilder.tone(80, limitedAt: 80) == .crit)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let status1 = StatusSnapshot.parse(
            Data(
                #"{ "schemaVersion": 1, "generatedAt": "2027-01-15T08:00:00Z", "accounts": [ { "label": "main", "role": "main", "state": "ok" } ] }"#
                    .utf8))
        for (failed, title) in [
            (now.addingTimeInterval(-720), "Refresh failed 12 min ago"),
            (nil, "Updated just now"),
        ] {
            let screen = MenuBuilder.screen(
                MenuInputs(
                    configExists: true, cliFound: true, cliTried: [], status: status1, now: now,
                    backgroundMinutes: 60, refreshFailedAt: failed))
            guard case .accounts(let a) = screen else {
                Issue.record("no accounts screen")
                continue
            }
            #expect(a.updatedText == title)
        }
    }
}

extension ContractAndArchitectureTextTests {
    /// Both docs say a recovery is followed by the limit the error hid, and what to read when an
    /// older version hid it. The layout says the current state keeps that limit through the error.
    @Test func bothDocsSayARecoveryIsFollowedByTheLimitTheErrorHid() throws {
        let sentence =
            "A `recovered` is followed, in the same rebuild, by the `limited` or `limit_cleared` the error hid, so the label's last limit event says whether it is limited. It is the one case of two state events for one account in one rebuild. A limit that moves to another window or reset time, with or without an error between, writes no event and keeps its start time: `status --json` names the limit it has now."
        let older =
            "A limit that version 1.4.0 or earlier hid behind an error can end with `recovered` alone: after an upgrade, read `status --json` once the error is over."
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("so a repeat changes nothing. " + sentence))
        #expect(contract.contains("read `status --json` after either. " + older))
        let events = try Self.section("### 10.3 `agent-balancer events --json`", level: "###")
        #expect(events.contains("then `login_expiring`. " + sentence))
        #expect(events.contains(sentence + " " + older))
        // Readings go on without showing some changes, so the last one can be newer than the change.
        #expect(
            events.contains(
                "as the readings are frequent. But a change can lie before `notBefore` when readings go on without showing it. That holds for a change that an error hides, such as the `limited` or `limit_cleared` right after a `recovered`, for a `limit_cleared` after an early reset (6.3), and for a change that only a check of the sign-in or the settings finds, such as a `plan_changed` or `settings_changed` error or the `recovered` that ends it. `refresh` looks at the plan only after it records its new reading, so a plan change that it finds can lie before the reading of that same refresh."
            ))
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        #expect(
            layout.contains(
                "each label's current state, error code and since times and the limit it held while in error or ended,"
            ))
    }

    /// A status rebuild writes events for Claude Code accounts alone. A Codex account's limit is
    /// recorded only after its `run`, so its last event can be older than its reading.
    @Test func theContractSaysWhenACodexAccountGetsALimitEvent() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        for phrase in [
            "and a `limit_cleared` event when the read after a later `run` shows it open. `refresh` records neither.",
            "`status --json` names the limit it has now. All this holds for Claude Code accounts. A Codex account gets a limit event only when an `agent-balancer run` of it ends, so its last one can be old: read `engines.codex.accounts[]` in `status --json` instead.",
        ] {
            #expect(contract.contains(phrase), "\(phrase)")
        }
    }

    /// Each log's row says it moves to its one copy at 1 MiB, the cap the code holds, and the
    /// uninstall steps name both copies.
    @Test func theLayoutSaysEachLogMovesToItsOneCopyAtOneMebibyte() throws {
        #expect(NoFollowWriter.logCap == 1_048_576)
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        for phrase in [
            "no line for a dry run; at 1 MiB it moves to `state/picks.log.1`, replacing the copy there",
            "scrubbed lines from the status rebuild; at 1 MiB it moves to `logs/agent-balancer.log.1`, replacing the copy there",
        ] {
            #expect(layout.contains(phrase), "\(phrase)")
        }
        #expect(!layout.contains("rotation at 1 MB"))
        let uninstall = try Self.section("## 12. Install, update, uninstall", level: "##")
        for phrase in [
            "`picks.log` and its copy `picks.log.1`,",
            "`logs/`: `agent-balancer.log` and its copy `agent-balancer.log.1`,",
        ] {
            #expect(uninstall.contains(phrase), "\(phrase)")
        }
        let map = try Self.prose("docs/ARCHITECTURE.md")
        #expect(
            map.contains(
                "(its `LogRotation.swift` extension holds the one rename that moves a full log to its older copy)"
            ))
    }

    /// The changelog entry that names the copies says that an older version's `uninstall` does not
    /// know them.
    @Test func theChangelogSaysAnOlderUninstallLeavesTheLogCopies() throws {
        let entries = try ReadmeTests.read("CHANGELOG.md").components(separatedBy: "\n- ")
            .map(ReadmeTests.flat)
        let words =
            "An older version's `uninstall` leaves these copies: delete them by hand if you return to 1.4.0 and uninstall there."
        #expect(entries.contains { $0.contains("`picks.log.1`") && $0.contains(words) })
    }

    /// The tool log's row says how long lines written without the history lock keep it past the
    /// cap, and the threat model names what the move of a log leaves open.
    @Test func theDocsSayWhenTheToolLogPassesTheCapAndWhatTheMoveLeavesOpen() throws {
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        #expect(
            layout.contains(
                "replacing the copy there; lines written without the history lock, such as a skipped or failed rebuild's, can take it past 1 MiB until the next rebuild that loads the config moves it"
            ))
        let threats = try Self.section("## 14. Threat model", level: "##")
        #expect(
            threats.contains(
                "and the move of a full log to its older copy checks the log and the copy right before its rename, so an entry put at either name in between is moved or replaced, never followed."
            ))
    }

    /// The threat model names each reader of a program's output that comes before the token pass.
    @Test func theThreatModelNamesEachReaderBeforeTheTokenPass() throws {
        let threats = try Self.section("## 14. Threat model", level: "##")
        for phrase in [
            "Three readers look at the output before that pass. `TokenCapture` takes the new token",
            "`ClaudeRunner.trustReport` takes the trusted value",
            "`ChildExchange` parses each line of a Codex read or of the exchange that records trust to find the answers it waits for, and only those answers go on to the pass.",
        ] {
            #expect(threats.contains(phrase), "\(phrase)")
        }
    }
}

extension ContractAndArchitectureTextTests {
    /// Sections 5.1 and 14, the contract and the guide: the texts that say who can reach whom.
    static func sharingTexts() throws -> (
        folders: String, threats: String, contract: String, guide: String
    ) {
        (
            try section("### 5.1 Folder layout", level: "###"),
            try section("## 14. Threat model", level: "##"),
            try prose("docs/CONTRACT.md"), try prose("docs/GUIDE.md")
        )
    }

    /// Every document that describes sharing holds the sentence a person agrees to, word for word
    /// as the window's sheet says it, and what stays when one account stops while another shares.
    /// The sentence names the login account and the token accounts, which have no switch.
    @Test func theDocsHoldTheSentenceAPersonAgreesToBeforeSharing() throws {
        let agreed =
            "Any chat on lab, on your login account, on a token account and on any other account that shares can then send instructions to any of the others. This includes a chat that skips permission prompts."
        #expect(
            ManageBuilder.sharingSheet(SharingDraft(label: "lab", on: true), accounts: []).text
                == agreed)
        let stays =
            "Chats on your login account, your token accounts and any other account that shares still reach each other."
        let docs = try Self.sharingTexts()
        for (name, text) in [
            ("5.1", docs.folders), ("contract", docs.contract), ("guide", docs.guide),
        ] {
            #expect(text.contains("\"" + agreed + "\""), "\(name)")
            #expect(text.contains("\"" + stays + "\""), "\(name)")
            #expect(!text.contains("Any chat on an account that shares sessions"), "\(name)")
        }
        for text in [docs.folders, docs.contract] {
            #expect(text.contains("with \"can now\" in place of \"can then\""))
        }
        #expect(
            docs.folders.contains(
                "The link leads to the folder that the `login` account and every `token` account use, and these have no switch of their own."
            ))
    }

    /// The contract names both forms of the command, its exit codes and what stops it, the three
    /// commands that take the link out too, and the calls the app keeps from an older tool.
    @Test func theContractStatesTheCommandThatSharesSessions() throws {
        let contract = try Self.sharingTexts().contract
        for phrase in [
            "agent-balancer share-sessions <label> on agent-balancer share-sessions <label> off",
            "`share-sessions` is for a person too, in their own terminal or with Share sessions and Stop sharing in Manage accounts.",
            "- **Exit 0:** sharing is on or off, as asked, whether or not it was before.",
            "- **Exit 1:** refused, or not finished. Standard error says why. Nothing was changed, unless the text says what was.",
            "- **Exit 64:** a wrong argument, such as a setting that is neither `on` nor `off`.",
            "in a Claude Code chat shell, and when a program that it recognizes as Claude Code, Codex or Antigravity started it, directly or through a program that still runs above it;",
            "when it cannot see which programs started it;",
            "without a terminal, unless the menu app started it;",
            "- for a label that is no Claude Code folder account; - while that account's folder is missing or the tool refuses it (the text names the fix);",
            "for `on`, while the default folder has no `sessions` folder that it can share, or what is at the account's `sessions` is neither a folder nor the tool's own link;",
            // The text on `unlink` and `remove` counts on these two being the last.
            "- while a session runs on the account or may run on it, or a session record cannot be read; - while `links.json` cannot be read. The text names each session",
            "`off` also exits 1 when the account's `sessions` is a link that `links.json` does not list, or one that took the place of the tool's: it names that link and leaves it, and the account shares until the person ends its chats and deletes the link.",
            "`unlink` and `remove` take the link of an account that shares out and put its own `sessions` folder back, so both refuse in the last two cases too.",
            "`uninstall` does the same and refuses while a session runs on such an account or may; a record that it cannot read does not stop it.",
            "It also stops `share-sessions` and the `remove` of a Claude Code folder account. `share-sessions <label> off` never says that an account does not share from a file it cannot read.",
            "When the whole file cannot be read, the text also says to end the chats of each account that shares, delete its `sessions` link and rename its earlier folder back to `sessions`, since the tool no longer knows that link once the file is moved aside.",
            "the Fable meter setting, the daily sign-in check, the record of a sign-in notice, Share sessions and Stop sharing in Manage accounts (interface 4), and Share settings, Review hooks, Accept hooks and Accept new plan in Manage accounts (interface 5). Its other calls run as before.",
            "Unless `accounts[].sessionsShared` is false for the account, the list may also hold sessions of other accounts. A session you find there does not show where the launch landed, and the list of another account leaves out that account's background sessions, so list in the environment the session was started with.",
        ] {
            #expect(contract.contains(phrase), "\(phrase)")
        }
    }

    /// The documents say what the check of the caller stops and name the ways past it. None says
    /// that no chat or program can do it, or that the tool refuses for the app, which never passes
    /// the chat-shell variable on.
    @Test func theDocsSayWhatTheCheckOfTheCallerStopsAndWhatItDoesNot() throws {
        let docs = try Self.sharingTexts()
        let orchestrators = try Self.prose("docs/ORCHESTRATORS.md")
        for phrase in [
            Messages.startedByChat, Messages.callerUnknown, Messages.needsPersonOrApp,
            "This stops a chat that it can recognize and that runs the command in the ordinary way, also through a hook, an MCP server or a background job that is still below the chat's program.",
            "It is advisory against code that runs as the user, and a chat that works around it on purpose is not stopped.",
            "It detaches the command, drops the variable, gives it a terminal of its own and types the label.",
            "It starts the tool, detached, from a program of its own whose path ends like the app's.",
            "The typed label stops only the simple form of both.",
            "It opens the app without the variable and clicks by controlling the screen.",
            "It runs no command: it makes the link itself, and can list it in `links.json` too. While `links.json` lists no sessions link for the account, `verify` and `doctor` name one that is there, and `unlink` and `uninstall` say nothing of it. `share-sessions <label> off` and `remove` name such a link and leave it.",
            "That check is the only one on this route, because the app starts the tool without the variable.",
            "An app opened from a chat without the variable, or a chat that controls the screen, is not detected.",
            "`share-sessions <label> on|off` (of a folder account, after one confirmation)",
            "`link --accept-source-change`, `share-sessions`, `uninstall`,",
            "refuse to run in a chat shell, which stops a Claude Code chat that keeps its environment,",
            "The tool knows no other chat program, such as an editor's own agent.",
        ] {
            #expect(docs.folders.contains(phrase), "\(phrase)")
        }
        #expect(!docs.folders.contains("so a chat cannot type the label"))
        for phrase in [
            "This is advisory: a chat that drops the variable, detaches and types into a terminal of its own passes every one of these checks (5.1)",
            "an account's sessions can be shared with no command at all, by a link made in its folder by hand, and while `links.json` lists none for the account, `verify` and `doctor` name it, and `unlink` and `uninstall` say nothing of it;",
            "| T29 | A chat that was misled, or one that skips permission prompts, sends instructions to chats on other accounts through a shared `sessions/` folder |",
            "| Sharing is off until a person turns it on for one account (T13 and T16 name the ways around that),",
            "The tool neither reads nor filters messages.",
        ] {
            #expect(docs.threats.contains(phrase), "\(phrase)")
        }
        #expect(
            docs.contract.contains(
                "It is a guard against a chat that acts in the ordinary way, not a security boundary."
            ))
        for phrase in [
            "The tool refuses to turn sharing on or off for a chat that it can recognize.",
            "among the programs that started the command. It knows no other chat program, such as an editor's own agent.",
            "It cannot stop a chat with shell access that works around this on purpose.",
            "or make the link with no command at all.",
            "`agent-balancer verify <label>` and `agent-balancer doctor` name a sessions link that the tool did not list.",
        ] {
            #expect(docs.guide.contains(phrase), "\(phrase)")
        }
        #expect(
            orchestrators.contains(
                "Your program never turns it on: the command is for a person. The tool refuses a chat that it can recognize, and the [limits](GUIDE.md#limits) say what it cannot stop."
            ))
        // The names 5.1 lists are the ones the code looks for.
        for name in ["claude", "claude.exe", "codex", "agy", "antigravity"] {
            #expect(docs.folders.contains("`\(name)`"), "\(name)")
            #expect(ConsentCaller.isChatProgram("/made/up/" + name), "\(name)")
        }
        for path in ["codex-x", "claude/versions/1", "claude.app/x", "codex.app/x"] {
            #expect(ConsentCaller.isChatProgram("/made/up/" + path), "\(path)")
        }
        for name in ["codex-", "claude/versions/", "claude.app", "codex.app", "antigravity.app"] {
            #expect(docs.folders.contains("`\(name)`"), "\(name)")
        }
        for text in [docs.folders, docs.threats, docs.contract, docs.guide, orchestrators] {
            let words = text.lowercased()
            for wide in [
                "refuses anyway", "chat can never", "no chat can", "only you can", "verified app",
                "cannot turn that on", "cannot turn it on",
            ] {
                #expect(!words.contains(wide), "\(wide)")
            }
        }
    }

    /// The documents name the versions with which a message was seen to arrive or wait, and all
    /// four cases, as Claude Code's own rule. In one case its documentation says something else than
    /// was seen, and they say both. They name the setting that keeps every message out.
    @Test func theDocsSayWhichMessagesClaudeCodeHolds() throws {
        let docs = try Self.sharingTexts()
        for phrase in [
            "In checks with 2.1.353 and 2.1.354, a message from a chat that skips permission prompts to one that asks was held for a person's approval there, and expired when nobody gave it.",
            "Between two chats that both ask, or both skip, it was delivered. From one that asks to one that skips it was delivered too, although Claude Code's documentation says that it is held there. Auto mode counts as one that asks.",
            "That documentation also says (`code.claude.com/docs/en/cross-session-messaging`):",
            "A held one expires after five minutes unless a setting says otherwise. In a background session with no terminal attached, that time starts only when a person attaches.",
            "`accept` takes every message, `hold` shows a notice only, and `refuse` keeps every message out.",
        ] {
            #expect(docs.folders.contains(phrase), "\(phrase)")
        }
        // The threat row names what gets through, not only what is held.
        #expect(
            docs.threats.contains(
                "until a person approves it there. In checks with 2.1.353 and 2.1.354, one from a chat that asks to a chat that skips prompts was delivered, although Claude Code's documentation says that it is held there, and so was one between two that skip, so a misled chat can reach a chat that skips prompts and nobody is asked."
            ))
        for phrase in [
            "This was seen with versions 2.1.353 and 2.1.354:",
            "| asks for permission | asks for permission | Delivered |",
            "| skips permission prompts | skips permission prompts | Delivered |",
            "| skips permission prompts | asks for permission | Held until you approve it there. It expires when nobody does |",
            "| asks for permission | skips permission prompts | Delivered, although Claude Code's documentation says that it is held |",
            "Auto mode counts as a chat that asks.",
            "A held one expires after five minutes unless you change that. In a background session with no terminal attached, the five minutes start only when you attach.",
            "A message never answers a permission question,",
            "accept takes every message, hold shows you a notice only, and refuse keeps every message out.",
        ] {
            #expect(docs.guide.contains(phrase), "\(phrase)")
        }
        let orchestrators = try Self.prose("docs/ORCHESTRATORS.md")
        for phrase in [
            "Its documentation says that a background session keeps the message until a person attaches a terminal, and that it also holds one from a session that asks to one that skips.",
            "In checks with Claude Code 2.1.353 and 2.1.354 it held only the first kind. So start both in the same permission mode.",
        ] {
            #expect(orchestrators.contains(phrase), "\(phrase)")
        }
    }

    /// Section 8 states when Claude Code makes the folder that shows where a session runs, which
    /// sessions a change waits for, and the limit that follows. A finished background session whose
    /// process still runs is one of them, and `on` waits for each live session in the folder that
    /// moves. The other sections point there, and the contract and the guide say it too.
    @Test func theDocsSayWhichAccountsAChangeToSharingWaitsFor() throws {
        let sessions = try Self.section("## 8. In-use detection", level: "##")
        for phrase in [
            "With Claude Code 2.1.354 it was there from the chat's first start hook, before the chat's own record, and with no start hook from its first shell command. A chat with neither had none.",
            "A background session whose job runs on one account may run only there.",
            "Any other session may run on each account that holds it or cannot be checked, on each that has a running job of it, and, while none holds it, on every account that shares the folder.",
            "So a chat that only another account holds stops nothing, except for `on` as said below. The change also waits for a background session whose job has ended while its process still runs (`SessionsSnapshot.ended`), on each account whose `jobs/` has that job, because a new message goes on in that same process. Such a session still counts for no account, so a refusal can name a session while the status shows none in use.",
            "Each time `on` looks, it also reads that folder on its own. Every live session listed there stops it, whichever account holds it, and so does a record there that cannot be read: another account can lead into the folder by a link made by hand. `off` moves no record of a running session, so only the rule above applies to it.",
            "A job in the state `blocked` has not ended, also when its process is gone. So a background session that left such a job behind and has finished on its new account counts for the account it left, until its process ends.",
            "by the entry's `jobId` (the `jobs/<jobId>/` folder), and only that job says where the session runs and whether it ended.",
            "never counts once its job is finished, stopped, failed or similar on every account that has it.",
            "a chat that moved between two sharing accounts is seen on the new one from its first start hook or shell command there.",
        ] {
            #expect(sessions.contains(phrase), "\(phrase)")
        }
        #expect(!sessions.contains("In a shared folder that is every chat"))
        let docs = try Self.sharingTexts()
        for phrase in [
            "- A session runs on the account or may run on it (`LiveSession.mayRun`, section 8), a background session whose job has ended there still has its process, or a session record cannot be read. For `on`, each live session listed in the account's own folder counts too, since that folder is about to move.",
            "take the link out too and put the account's own folder back. Each refuses for the same sessions as `off` (section 8), `uninstall` also for an account whose link is gone but whose own folder goes back.",
        ] {
            #expect(docs.folders.contains(phrase), "\(phrase)")
        }
        #expect(
            try Self.section("### 4A.4 The token kind", level: "###").contains(
                "A session that `off` waits for (section 8), a session record that cannot be read or a `links.json` that cannot be read stops it there,"
            ))
        // Above the text on `unlink` and `remove`, this would read as its "last two cases".
        #expect(
            docs.contract.contains(
                "a record that it cannot read does not stop it. A finished background session counts as running until its process ends, although the status no longer shows it. For `on`, every live session listed in the account's own `sessions` folder counts as running on the account."
            ))
        for phrase in [
            "A background session that has finished can keep its process for a while. It stops the change too, although the menu does not count it.",
            "A chat that moved between two sharing accounts is seen on the new one from its first start hook or shell command.",
            "Until then it does not stop you from turning sharing off there. It can go on counting for the account it left for as long as it is open. The menu then shows it there, and for that account turning sharing off, `agent-balancer remove <label>` and `agent-balancer unlink <label>` wait for it.",
            "Your accounts share one settings file, so a value there counts for every chat on every account. To keep messages out of one project's chats only, set hold or refuse in that project's `.claude/settings.local.json`.",
        ] {
            #expect(docs.guide.contains(phrase), "\(phrase)")
        }
    }

    /// The cut of an issue line has one home, Shared.issueLimit.
    @Test func noCommandWritesTheIssueLimitAsALiteral() throws {
        let dir = Support.root.appendingPathComponent("Sources/agent-balancer/Commands")
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path)
        where name.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            #expect(!text.contains("limit: 1200"), "\(name)")
        }
    }

    /// One record that cannot be read stops a change to sharing for the accounts that read its folder. The documents say
    /// that `doctor` names it, in the words that it prints.
    @Test func theDocsSayThatDoctorNamesEachRecordItCannotRead() throws {
        let said = "sessions: these records could not be read, so in-use is unknown: "
        #expect(
            try Self.prose("Sources/agent-balancer/Commands/Doctor.swift").contains(
                "\"" + said + "\\(places).\", limit: Shared.issueLimit"))
        let sessions = try Self.section("## 8. In-use detection", level: "##")
        for phrase in [
            "`doctor` then names each record, or each folder it could not list or check, once and with its account: \"\(said)`jobs/1a2b3c4d` of 'work'.\" A record of the default folder reads \"of the default folder\". The names pass the scrub, and the line is cut at 1,200 characters.",
            "One such record stops `share-sessions`, `unlink` and `remove` for those accounts and for the default folder, since `on` joins it, and makes the in-use count of those accounts unknown. The accounts of every other folder keep their counts.",
            "The name of such a folder is the one id of another shape that the tool prints: `doctor` names the folder, cut at \(Display.defaultLimit) characters.",
        ] {
            #expect(sessions.contains(phrase), "\(phrase)")
        }
        #expect(
            try Self.sharingTexts().guide.contains(
                "When the tool says that a session record cannot be read, `agent-balancer doctor` names the record."
            ))
    }

    /// `run` looks at the chat shell variable and never at the programs above it, so a script
    /// started below a chat program can still use `run <label> --report-limit`.
    @Test func theContractSaysRunLooksOnlyAtTheChatShellVariable() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "Inside a Claude Code chat shell, each of them refuses before it starts a session or changes anything. Below a Claude Code, Codex or Antigravity program that the tool recognizes, `uninstall`, `remove`, `login` and `link` refuse too, but `run` does not look at the programs above it."
            ))
        let old =
            "and below a Claude Code, Codex or Antigravity program that the tool recognizes, each of them refuses"
        #expect(!contract.contains(old))
    }

    /// Without a terminal, plain `run` ends on a terminate or hangup signal only after the program
    /// ends, and the program never gets the signal; `--report-limit` ends both at once.
    @Test func theContractSaysWhenPlainRunWithoutATerminalEndsOnASignal() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "With no terminal, plain `run` ends on a terminate or hangup signal only after the program has ended, and the program does not receive the signal; with `--report-limit` both end at once."
            ))
    }

    /// Only `run --report-limit` ends the program on a terminate or hangup signal. Plain `run` leaves
    /// the program to the terminal's own hangup, and the pages say so.
    @Test func theContractLimitsTheNeverOutlivesSentenceToReportLimit() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "the lease and the terminal's hand-over are those of `run` without the option; its signals are not, see below."
            ))
        #expect(
            contract.contains(
                "With `--report-limit` the program never outlives `agent-balancer`:"
            ))
        #expect(
            contract.contains(
                "Plain `run` does not end the program on that signal: it leaves the program to the terminal's own hangup."
            ))
        #expect(!contract.contains("but it never outlives `agent-balancer`"))
        let architecture = try Self.prose("docs/ARCHITECTURE.md")
        #expect(
            architecture.contains(
                "with `--report-limit`, a terminate or hangup signal ends `claude` and what it started before it ends the tool (`LimitReport.swift`); plain `run` leaves `claude` to the terminal's own hangup."
            ))
    }

    /// The tool stops a `claude` that starts it again, and the guide and the design say so.
    @Test func theGuideAndTheDesignSayWhatHappensWhenClaudeStartsTheToolAgain() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "Keep a script of your own out of `~/.local/bin/claude`, and start the real `claude` in it by its full path. The tool starts that file for its own checks, so a script there that asks the tool for a pick starts the tool again. When 8 copies of the tool are already above a check, the check fails and says so."
            ))
        let architecture = try Self.prose("docs/ARCHITECTURE.md")
        #expect(
            architecture.contains(
                "At 8 or more the check fails with `check_failed` and starts nothing, because a `claude` that starts the tool again would otherwise nest without end."
            ))
    }

    /// A first item in the default folder after `link` stops every linked folder account until
    /// each one is repaired, and the guide says so for every shared item, not for skills only.
    @Test func theGuideNamesEverySharedItemThatStopsFolderAccountsWhenItIsNew() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "If the default folder had no `CLAUDE.md` file, skills folder, agents folder or commands folder when you ran `agent-balancer link`, and you make one later, every linked folder account stops, because a chat there would start without your new instructions."
            ))
        #expect(
            guide.contains(
                "For each folder account, run `agent-balancer link --repair <label>` in your own terminal, or press Repair on its panel in Manage accounts. Until then `agent-balancer pick` skips it"
            ))
        #expect(!guide.contains("If `~/.claude/skills` did not exist when you ran"))
    }

    /// `status` shows the last check of the default settings and never reads the file.
    @Test func theGuideSaysStatusShowsTheLastCheckOfTheSettingsAndWhatClearsRun() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "`agent-balancer status` and the menu show the result of the last check of your default settings and never read the file."
            ))
        #expect(
            guide.contains(
                "until `agent-balancer doctor`, `agent-balancer verify` or `agent-balancer pick` has checked the file again."
            ))
    }

    /// A sign-in that has ended stays a warning until Claude Code rejects the login, so a working
    /// account is not taken out of picks.
    @Test func theGuideSaysAnEndedSignInStaysAWarningUntilClaudeCodeRejectsIt() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "After the end, the row stays a warning until Claude Code rejects the login, then it shows an error."
            ))
        #expect(
            guide.contains("a warning from 3 days before. After the end"))
        let old = "a warning from 3 days before and an error once the sign-in has ended"
        #expect(!guide.contains(old))
    }

    /// `sessionsShared` is null when the tool cannot say whether an account shares. Each text on the
    /// field says so, so no caller reads null as not shared while the chats are in reach.
    @Test func eachTextOnTheFieldOfSharingSaysWhatNullMeans() throws {
        let map = try Self.prose("docs/ARCHITECTURE.md")
        for phrase in [
            "It is null for `login` and `token` accounts, and when the tool cannot say: for an account whose folder the folder checks refuse while `links.json` still lists its sessions link, and for one with no listed sessions link whose `sessions` is a link all the same. The system may still follow the first link, and the chats of the second account share the sessions its link leads to until the person deletes it. Neither adds a warning. A refused folder has its own error. In a folder that passes the checks, a link that took the place of the listed one reads false, with the warning `sessions_link_broken`",
            "and \"Not known\" with Share sessions while that value is null or missing;",
            "`sessionsShared` in `status --json` says whether it does, or null when the tool cannot say (10.1).",
        ] {
            #expect(map.contains(phrase), "\(phrase)")
        }
        #expect(!map.contains("whose folder the folder checks refuse reads false"))
        #expect(
            try Self.prose("docs/CONTRACT.md").contains(
                "can message each other. False for any other folder account. Null for a login or token account, whose sessions are in the default folder, and when the tool cannot say: it refuses the account's folder while `links.json` lists a sessions link for it, or `links.json` lists none while the account's `sessions` is a link. Do not read null as not shared |"
            ))
        #expect(
            try Self.prose("docs/ORCHESTRATORS.md").contains(
                "`accounts[].sessionsShared` in `agent-balancer status --json --cached` says whether it is on (null when the tool cannot say)."
            ))
    }

    /// The login account and the token accounts use one folder, for their sessions and for their
    /// list of trusted folders. So no document gives each account a list of its own, the test plan
    /// included, since the fake `claude` keeps its lists the same way.
    @Test func theDocsSayWhichAccountsShareAListOfTrustedFolders() throws {
        for file in ["docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            #expect(
                try Self.prose(file).contains(
                    "Claude Code keeps one list of trusted folders for the login account and the token accounts, and one for each folder account."
                ), "\(file)")
        }
        #expect(
            try Self.section("## 15. Testing", level: "##").contains(
                "It answers the two trust calls too, from one list of trusted folders per configuration folder, to which its exchange adds."
            ))
    }

    /// The names a sharing account's own folder gets, what a stop part way leaves, that every
    /// command that drops the account takes the link out, and the links that stay all the same.
    @Test func theDocsSayWhatSharingChangesOnDiskAndWhatTakesItBack() throws {
        let docs = try Self.sharingTexts()
        let link = SessionsLink.folderName
        let aside = SessionsLink.asideName
        for phrase in [
            "| `\(link)/` | per account until `share-sessions <label> on`, then shared |",
            "`on` renames the account's own `\(link)/` to `\(aside)` beside it and makes the link in its place.",
            "from `\(aside)-2` on, so the newest always has the highest.",
            "Neither merges or deletes a folder or renames over another entry.",
            "so no stop leaves a link that no list names.",
            "`unlink`, `remove` and `uninstall` take the link out too and put the account's own folder back.",
            "Every new account folder starts with sharing off. A folder that kept its `\(link)` link after `remove` (4A.4) is refused when its label is added again while it may hold chats, so nobody is asked into sharing.",
            "A check that fails never refuses it.",
            "- The account's folder is missing or the folder checks refuse it. `remove` still works there (4A.4).",
            "The text names it and says to end the account's chats and delete the link, because the account shares the sessions it leads to until then. While `links.json` still has an entry for the account, the text also says to run `off` again, which then puts the account's own folder back.",
        ] {
            #expect(docs.folders.contains(phrase), "\(phrase)")
        }
        let removing = try Self.section("### 4A.4 The token kind", level: "###")
        #expect(
            removing.contains(
                "Three sessions links stay: one in an account folder that the folder checks refuse, which it only forgets, one that `links.json` does not list, and one that took the place of the tool's own link, which it forgets and leaves, so `links.json` no longer lists it either. The remove, and each stop after that, then says that the link stays and that chats in that folder still share the sessions it leads to until you end those chats and delete the link."
            ))
        #expect(!docs.folders.contains("`\(link)/`, `daemon/`"))
        #expect(!docs.folders.contains("and never touches the folder"))
        #expect(SessionsLink.asideNumber(aside + "-2") == 2)
        let drift = try Self.section("### 5.7 Drift checks that fail closed", level: "###")
        #expect(
            drift.contains(
                "The link that shares an account's sessions (5.1) is none of these checks: an account without it, or with a broken one, passes them and stays in every pick,"
            ))
        #expect(
            drift.contains(
                "it reads the names alone and runs `lstat` only on `\(link)` and on names of the form `\(aside)` and `\(aside)-<n>`."
            ))
        let errors = try Self.section("## 9. Errors and states", level: "##")
        #expect(
            errors.contains(
                "\"Session sharing is broken. To share again, press Share sessions in Manage accounts, or run `agent-balancer share-sessions spare on` in Terminal. To stop sharing and put the account's own sessions folder back, press Stop sharing, or run `agent-balancer share-sessions spare off`.\""
            ))
        let uninstall = try Self.section("## 12. Install, update, uninstall", level: "##")
        for phrase in [
            "It says how many accounts get their own `\(link)/` folder back, also where the link is gone already (step 5),",
            "So does it name each sessions link that could not be taken out, as in a locked account folder, because that link leads into the default folder's sessions until you end the account's chats and then delete it.",
            "a `\(link)` link that stays leads into the default folder's sessions until you end the account's chats and then delete it.",
            "while a session runs on an account whose sessions link is in place, or may run on it",
            "The sessions link of an account that shares goes the same way, before the others, and the account's own `\(link)/` goes back to its place (5.1).",
        ] {
            #expect(uninstall.contains(phrase), "\(phrase)")
        }
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        #expect(
            layout.contains(
                "One call moves a folder, `NoFollowWriter.moveFolder`: an account's own `\(link)/`, aside and back, in the account folder"
            ))
        for phrase in [
            "The account's own folder stays beside the link, as `\(aside)/`, and goes back when you stop sharing.",
            "Only the link to shared sessions goes when you remove the account, unless the tool says that it stays. An account that still shares gets its own `\(link)/` folder back,",
            "the Shared sessions row says Broken. The tool still picks the account.",
            "When the tool says that the link stays in the folder, end the account's chats, then delete the link yourself. Until then the folder still shares, also when you add the account again.",
            "Turn sharing off before you go back to version 1.4.0 or earlier. Those versions forget the link when they save their own links. It then stays, and the account shares, until you end its chats and delete the link yourself.",
            "`agent-balancer share-sessions <label> off` and `agent-balancer remove <label>` name such a link, and `agent-balancer unlink <label>` and `agent-balancer uninstall` say nothing of it.",
        ] {
            #expect(docs.guide.contains(phrase), "\(phrase)")
        }
        // Nobody has seen how chats do on an account whose link leads nowhere.
        #expect(!docs.guide.contains("The account still works"))
    }

    /// Section 11 says what the window shows while a change of sharing runs and once it ended: the
    /// line on the sheet, the whole answer in the bar, and that a timeout is no proof of no change.
    @Test func sectionElevenSaysWhatTheWindowShowsWhileSharingChangesAndAfter() throws {
        let menu = try Self.section("## 11. Menu bar", level: "##")
        for phrase in [
            "When one of these two worked, the bar shows every line of its answer, because the later lines say what stays,",
            "`share-sessions` and `remove` get two minutes, because each can wait 30 seconds for each of three locks, the last one after the change.",
            "\"The command timed out, so sharing may have changed. Wait for the next check, then look at the Shared sessions row.\"",
            "When `remove` takes longer, the bar says \"The command timed out, so a part of the account may be gone already. Wait for the next check. If the account is still there, remove it again, or run `agent-balancer link <label>` in Terminal to keep it.\" The part on `link` is for a folder account only, since no other kind has links.",
            "this sheet and the Remove sheet say \"Working. This can take up to two minutes.\" above the buttons,",
        ] {
            #expect(menu.contains(phrase), "\(phrase)")
        }
    }

    /// What was true of messages between accounts before they could share is gone, and the module
    /// map and the release checks name what sharing added.
    @Test func noDocumentStillSaysThatAccountsNeverReachEachOther() throws {
        let map = try Self.prose("docs/ARCHITECTURE.md")
        for old in [
            "messages between sessions do not cross config folders",
            "it can report to a session in another folder only through a file",
            "refuses on any broken or missing link,",
        ] {
            #expect(!map.contains(old), "\(old)")
        }
        for phrase in [
            "While the folder accounts of both share their sessions (5.1), the two can message each other as well;",
            "the look at the programs that started the tool (`ConsentCaller`, 5.1), which asks the kernel and reads no environment.",
            "`Run`, `ShareSessions`, `SignInCheck`,",
            "In a debug build the look at the programs above the tool (5.1) also ends at the program that runs the tests",
            "`scripts/package-release.sh` and `scripts/build-app.sh` stop when what they built holds that name or an `AGENT_BALANCER_TEST_` name.",
        ] {
            #expect(map.contains(phrase), "\(phrase)")
        }
        let orchestrators = try Self.prose("docs/ORCHESTRATORS.md")
        for phrase in [
            "Your program never runs `run`, `uninstall`, `remove`, `login`, `link` or `share-sessions`.",
            "A worker on a folder account can do so only while that account shares its sessions,",
        ] {
            #expect(orchestrators.contains(phrase), "\(phrase)")
        }
    }

    /// What a caller does after a limit hit and for a limit that `pick` cannot see, which settings
    /// can pass, and how it checks a launch.
    @Test func theContractAndTheMapSayWhatAPickCannotSeeAndHowToCheckALaunch() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        let limit =
            "After a limit hit, leave the label out of every pick until the reset time that the worker's message names."
        let opus =
            "Some plans have a limit for Opus or Sonnet alone, and `pick` cannot see it. When a worker stops with `You've hit your Opus limit`, leave that label out for this model until the reset time in the message."
        for phrase in [
            limit, opus,
            "Only `env` and `crossSessionInbound` can pass, and `crossSessionInbound` only when a person added it to `launch.settingsKeys` in config.json. A name inside `env` passes only when a person listed it under `launch.envNames`. That list starts empty, so a new setup takes no `env` name at all.",
        ] {
            #expect(contract.contains(phrase), "\(phrase)")
        }
        let check = try TrustCLITests.section("Check the launch", "CONTRACT")
        for phrase in [
            "List the sessions in the environment you started the session with",
            "For a typed line, type `launchPrefix` in front of `claude agents --json --all`.",
            "A launcher runs `claude agents --json --all` in the environment it built for `claude`, not in its own.",
            "`--all` (Claude Code 2.1.169 or later) also lists a session that has finished",
            "A `claude -p` session is on no list once it has ended, so a missing one says nothing about the account.",
        ] {
            #expect(check.contains(phrase), "\(phrase)")
        }
        let map = try Self.section(
            "### 7.4 Two budgets per account: the Fable reading and its fallback", level: "###")
        #expect(map.contains(opus))
        let launch = try Self.section("### 5.2 The orchestrator launch line", level: "###")
        #expect(launch.contains("claude agents --json --all` (Claude Code 2.1.169 or later)"))
        #expect(launch.contains("A `claude -p` session is on no list once it has ended"))
        let callers = try Self.section("## 16. The contract callers use", level: "##")
        #expect(callers.contains("claude agents --json --all` (Claude Code 2.1.169 or later)"))
        #expect(callers.contains("A `claude -p` session is on no list once it has ended"))
    }

    @Test func theArchitectureSaysDoctorFailsForAClaudeCodeThatIsTooOld() throws {
        let layout = try Self.section("## 13. Data folder layout and permissions", level: "##")
        let flat = layout.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for phrase in [
            "`doctor` reads `claude --version` and exits 1 when it is below \(ClaudeAge.oldestProbeText) with probes in safe mode",
            "or below \(ClaudeAge.oldestFolderText) when the config has a folder account",
            "Its text names `claude update` as the fix.",
        ] {
            #expect(flat.contains(phrase), "\(phrase)")
        }
    }

    @Test func theGuideSaysWhatARemovedDefaultItemDoes() throws {
        let guide = try Self.prose("docs/GUIDE.md")
        #expect(
            guide.contains(
                "If you move or remove one of those items from the default folder later, every linked folder account stops until it is back, and a repair drops the link to it, so the account needs a second repair after the item returns."
            ))
    }

    @Test func theArchitectureSaysAMovedSharedItemNeedsASecondRepair() throws {
        let doc = try Self.prose("docs/ARCHITECTURE.md")
        #expect(
            doc.contains(
                "stops every linked folder account until it is back, and a repair drops its link, so the account needs a second repair when the item returns."
            ))
    }

    @Test func theContractSaysAResponseObjectGetsNoReply() throws {
        let doc = try Self.prose("docs/CONTRACT.md")
        #expect(
            doc.contains(
                "A response object from the client that carries an id is ignored without a reply."))
    }

    @Test func thePickTablesNameDryRunModelAndPickedAt() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        let page = try Self.prose("docs/ORCHESTRATORS.md")
        for (doc, row) in [
            (
                contract,
                "| `dryRun` | boolean | Present, and true, only with `--dry-run`; absent otherwise |"
            ),
            (contract, "| `model` | string | The model you asked for. Informational |"),
            (
                contract,
                "| `pickedAt` | string | When the pick was made, as a UTC time. Informational |"
            ),
            (page, "| `dryRun` | `true` only with `--dry-run`; the key is absent otherwise |"),
            (page, "| `model` | The model you asked for. Informational |"),
            (page, "| `pickedAt` | When the pick was made, as a UTC time. Informational |"),
        ] {
            #expect(doc.contains(row), "\(row)")
        }
    }
}

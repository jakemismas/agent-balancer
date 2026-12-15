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

    @Test func theContractNamesEveryCommandThatProbes() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("Only `refresh`, `pick` and a token account's `login` probe."))
        #expect(!contract.contains("Only `refresh` and `pick` probe."))
        let callers = try Self.section("## 16. The contract callers use", level: "##")
        #expect(callers.contains("(only `refresh`, `pick` and a token account's `login` probe)"))
        #expect(!callers.contains("(only `refresh` and `pick` probe)"))
    }

    @Test func sectionTenOneSaysNextSetsAsideLeasesAndTheAgeRuleAndKeepsTheProbeSourceRule()
        throws
    {
        let status = try Self.section("### 10.1 `agent-balancer status --json`", level: "###")
        #expect(
            status.contains(
                "computed with the picker rules but without leases and without the age rule of `picker.maxReadingAgeMinutes`, the main account's included,"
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
            "`chmod -h -N` opens the entry, so it says Permission denied where the access list also denies its owner `read` (`list` on a folder); the text then names no other command and says so, since plain `chmod -N` would act on what a link points to.",
            "an entry `lstat` cannot check, or a folder wider than 0700 or one the user cannot open or search, such as one at 0600 or one whose access list denies its owner `list` or `search`)",
            "`chmod 700` on a folder wider than 0700, `chmod -N` and then `chmod 700` on one that cannot be opened or searched, each after `chflags nouchg,nouappnd` on the folder if it is locked, since a lock or an append-only flag keeps `chmod` from changing it, or, on an entry `lstat` cannot check, such as one whose access list denies its owner `readattr`, `chmod -h -N` and then `chmod -h 700`.",
            "`chmod -N` removes an access list, which `chmod 700` leaves in place.",
            "A folder wider than 0700 or one that cannot be opened or searched is one `lstat` showed as a real folder, never a link, so its commands need no `-h`, and plain `chmod -N` clears its list without opening it.",
            "An entry `lstat` cannot check may be a link, so `-h` makes each command act on the link itself; `-N` comes first because `chmod -h 700` fails as long as `lstat` cannot check the entry.",
            "`chmod -h -N` opens the entry, so where the entry's own access list also denies its owner `read` it says Permission denied, and no text names a command for that case: the only `chmod` that clears such a list without opening the entry is plain `chmod -N`, which acts on what a link points to.",
            "The text says so, and such an entry, a link or not, stays refused until whoever set that list clears it; each rerun stops with the same text.",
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

    @Test func theDocsStateTheRuleForAModelThePickCannotPlace() throws {
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(contract.contains("so `pick` skips every account set to refuse Fable launches"))
        let rules = try Self.section("### 7.2 Rules, in order", level: "###")
        #expect(rules.contains("Model unknown, so Fable room not checked."))
        let pick = try Self.section("### 10.2 `agent-balancer pick --json`", level: "###")
        #expect(!pick.contains("(treated as all-models only)"))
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
                "Both count from the last Fable probe whose reply showed the stored use: a reply with a higher use, or with the same use in the same window"
            ))
        let cache = try Self.section("### 6.3 Cache and age", level: "###")
        #expect(
            cache.contains(
                "The Fable reading also takes the `readAt` of a reply that shows its stored use in the same window"
            ))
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
                "With no registry saved by then, as after an `uninstall` that ran meanwhile, `pick` decides nothing: it exits 1"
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
}

extension ContractAndArchitectureTextTests {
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

    /// Every test variable (`AGENT_BALANCER_TEST_` name) is named inside `#if DEBUG`, so a release
    /// build reads no such variable. A new name is caught here too.
    @Test func everyTestVariableIsReadOnlyInADebugBuild() throws {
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
                } else if line.contains("AGENT_BALANCER_TEST_") {
                    found.append(String(trimmed.split(separator: "\"").dropFirst().first ?? ""))
                    if !debug.contains(true) { Issue.record("\(path):\(number + 1)") }
                }
            }
        }
        #expect(
            found.sorted() == [
                "AGENT_BALANCER_TEST_AGY_WINDOW", "AGENT_BALANCER_TEST_DEADLINE_SECONDS",
                "AGENT_BALANCER_TEST_FAIL_LEASE_DROP", "AGENT_BALANCER_TEST_STATUS_LOCK_SECONDS",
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
}

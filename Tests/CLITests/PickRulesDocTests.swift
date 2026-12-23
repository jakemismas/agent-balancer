import Foundation
import Testing

@testable import Core

/// The sentences of the docs and the skill that state what a busy pick says and what a caller
/// does then, what `pick` reads again under its lock, and which sources a stored reading may name.
@Suite struct PickRulesDocTests {
    /// The file at `relative` with its line breaks and indents collapsed to single spaces.
    static func prose(_ relative: String) throws -> String {
        try String(contentsOf: Support.root.appendingPathComponent(relative), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The part of the file at `relative` from the heading `start` up to the next heading at
    /// `level` or above, collapsed as `prose` collapses it.
    static func section(_ relative: String, _ start: String, level: String) throws -> String {
        let doc = try String(
            contentsOf: Support.root.appendingPathComponent(relative), encoding: .utf8)
        let from = try #require(doc.range(of: "\n" + start + "\n"), "\(start)")
        let rest = doc[from.upperBound...]
        let end = rest.range(of: "\n" + level + " ")?.lowerBound ?? rest.endIndex
        return rest[..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static let retryRule =
        "Exit 1 with standard error starting `Error: pick busy:`, or an MCP error text starting `pick busy:`, means another agent-balancer command held the pick lock past the 30-second wait, and no lease or launch file was written; the status records what its probes found. Wait 10 seconds and pick again with the same arguments. A command that changes an account can hold the lock while that account's check finishes, up to about 5 minutes with the default timeouts, so stop and report the text 5 minutes after the first busy answer. Report any other exit 1 text and do not retry it."

    @Test func theContractAndTheOrchestratorsPageGiveTheRetryRuleWhereCallersReadTheExit() throws {
        #expect(Messages.pickBusy.hasPrefix("pick busy: "))
        let exits = try Self.section("docs/CONTRACT.md", "### Exit codes", level: "###")
        #expect(exits.contains(Self.retryRule))
        for start in ["## Read the exit code", "## Use the MCP server"] {
            let part = try Self.section("docs/ORCHESTRATORS.md", start, level: "##")
            #expect(part.contains(Self.retryRule), "\(start)")
        }
    }

    @Test func theSkillRetriesOnlyABusyPick() throws {
        let skill = try Self.prose("skill/agent-balancer/SKILL.md")
        // The skill has the agent run the command, whose error text starts with `Error: `.
        #expect(
            skill.contains(
                "Exit 1: no pick. If standard error starts with `Error: pick busy:`, wait 10 seconds and pick again, for up to 5 minutes; otherwise report the error text and stop."
            ))
        #expect(!skill.contains("Exit 1: no pick. Report the error text and stop."))
    }

    /// Each place that says what a caller does at exit 1 agrees with the retry rule: the exit rows
    /// of the contract and the orchestrators page, the launcher's steps and the contract summary.
    @Test func everyExitOneStepRetriesABusyPickAndReportsAnyOtherError() throws {
        let row =
            "another error | Retry a `pick busy:` error as the rule below says; report any other error text. No lease was written,"
        for doc in ["docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            #expect(try Self.prose(doc).contains(row), "\(doc)")
        }
        let step =
            "Exit 1: no pick; retry a `pick busy:` error by the retry rule of `docs/CONTRACT.md` and report any other error."
        let architecture = try Self.prose("docs/ARCHITECTURE.md")
        #expect(architecture.components(separatedBy: step).count == 3)
        for doc in ["docs/ARCHITECTURE.md", "docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            let text = try Self.prose(doc)
            #expect(!text.contains("Exit 1: no pick; report the error."), "\(doc)")
            #expect(!text.contains("another error | Report the error text."), "\(doc)")
        }
    }

    @Test func theArchitectureNamesTheOneBusyText() throws {
        let rules = try Self.section(
            "docs/ARCHITECTURE.md", "### 7.2 Rules, in order", level: "###")
        // `refresh` skips its upkeep on a held lock with a text of its own and still exits 0.
        #expect(
            rules.contains(
                "else exit 1 with `\(Messages.pickBusy)`, the one text every command gives that exits 1 because the lock is held)"
            ))
        let architecture = try Self.prose("docs/ARCHITECTURE.md")
        #expect(architecture.contains("exits 1 with `Error: \(Messages.pickBusy)` on stderr"))
        #expect(architecture.contains("it says \"\(Messages.pickBusy)\""))
        for doc in ["docs/ARCHITECTURE.md", "docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            #expect(!(try Self.prose(doc)).contains("Another pick is running"), "\(doc)")
        }
    }

    /// The seconds one sign-in check of a pick may take, all of them under its lock too, and the
    /// seconds a pick waits for that lock.
    static let limits: (check: Int, lock: Int) = {
        let service = PickService(context: ToolContext(home: Support.root, ambient: [:]))
        return (Int(service.signInCheckSeconds), Int(service.lockWaitSeconds))
    }()

    @Test func theArchitectureSaysWhatPickReadsAgainUnderItsLockAndKeepsNoVerifyCache() throws {
        let rules = try Self.section(
            "docs/ARCHITECTURE.md", "### 7.2 Rules, in order", level: "###")
        for sentence in [
            "Once it holds the lock, `pick` also reads the default folder's settings verdict and each folder account's links again, just before it decides, and leaves out any account they now refuse, with the reason it would get before its probes.",
            "The probes take up to `picker.deadlineSeconds` (45 by default) and the lock wait up to 30 seconds.",
            "The second read reads the settings file once and saves its verdict for `run`, as every read of that file does, then reads the link record again for each folder account not yet left out and checks that account's links as checks 1 and 2 of 5.7 do, by path and metadata only; it starts no child process.",
            "An edit made after `pick` answers and before the caller launches is not seen; `run` refuses on its stamped verdict instead.",
            "`run` checks that verdict, and a folder account's links, again once it holds the lock.",
            "These checks run at the same time, at most \(Refresher.maxProbesAtOnce) at once. The pick waits for each one \(Self.limits.check) seconds,",
            "Under the lock, it waits for all of them, and for the read of an account that went out of date in the wait (6.3), \(Self.limits.check) seconds together, well inside the \(Self.limits.lock) seconds another pick waits.",
            "It does not end the program of a check it stopped waiting for,",
            "A lease that is no longer open still adds it until its account has a reading newer than the lease:",
        ] {
            #expect(rules.contains(sentence), "\(sentence)")
        }
        #expect(PickerSettings().deadlineSeconds == 45)
        // The waits of a pick fit in the timeout the callers are told to use. The longest way
        // through is 45 + 30 + 10 seconds, and the wait for the status lock at its end, 5 seconds
        // or, for a pick that found a sign-in rejected, 30, takes only what is left of the 90.
        let waits =
            "`pick` can refresh stale readings for up to 45 seconds, wait up to \(Self.limits.lock) seconds for the pick lock and then check sign-ins again for up to \(Self.limits.check) seconds. At its end it waits up to \(Int(PickService.statusLockWaitSeconds)) seconds for the status lock, or up to \(Int(StatusBuilder.lockWaitSeconds)) seconds when it found a sign-in rejected, and never past the \(Int(PickService.callerWaitSeconds)) seconds."
        let before = Double(45 + Self.limits.lock + Self.limits.check)
        #expect(PickService.callerWaitSeconds == 90)
        #expect(before == 85)
        for rejected in [false, true] {
            let last = PickService.statusLockWait(spent: before, foundRejectedSignIn: rejected)
            #expect(before + last == 90, "rejected \(rejected): \(last)")
            // With time to spare, the wait is the whole of its own limit.
            #expect(
                PickService.statusLockWait(spent: 50, foundRejectedSignIn: rejected)
                    == (rejected
                        ? StatusBuilder.lockWaitSeconds : PickService.statusLockWaitSeconds)
            )
            // Past the 90 seconds nothing is waited for, and no spent time gives a longer sum.
            #expect(PickService.statusLockWait(spent: 120, foundRejectedSignIn: rejected) == 0)
            for spent in stride(from: 0.0, through: 120.0, by: 1) {
                let wait = PickService.statusLockWait(spent: spent, foundRejectedSignIn: rejected)
                #expect(spent + wait <= 90 || wait == 0, "\(spent) \(rejected)")
            }
        }
        for doc in ["docs/CONTRACT.md", "docs/ORCHESTRATORS.md"] {
            #expect(try Self.prose(doc).contains(waits), "\(doc)")
        }
        let drift = try Self.section(
            "docs/ARCHITECTURE.md", "### 5.7 Drift checks that fail closed", level: "###")
        #expect(
            drift.contains(
                "`verify <label>` runs before `pick` returns any account and before `run`."))
        let architecture = try Self.prose("docs/ARCHITECTURE.md")
        for gone in ["cached 60 seconds", "`verify` cache", "the cache above"] {
            #expect(!architecture.contains(gone), "\(gone)")
        }
    }

    /// The sources a reader writes, in the order the docs list them.
    static let readerSources = [
        ReadingSource.probe, ReadingSource.appServer, ReadingSource.usageCommand,
    ]

    @Test func theDocsAndTheCodeNameTheSameReadingSources() throws {
        #expect(Set(Self.readerSources) == ReadingSource.known)
        #expect(!ReadingSource.known.contains(ReadingSource.estimate))
        let named = Self.readerSources.map { "`\($0)`" }
        let listed = named.dropLast().joined(separator: ", ") + " or " + (named.last ?? "")
        let cache = try Self.section("docs/ARCHITECTURE.md", "### 6.3 Cache and age", level: "###")
        #expect(
            cache.contains(
                "or whose `source` is not one a reader writes (\(listed)), reads as no reading"))
        // A pick of another engine judges the stored reading and starts no read.
        #expect(
            cache.contains(
                "reads as no reading for every account, and `pick` probes a Claude Code account before it judges it."
            ))
        #expect(
            cache.contains(
                "the log gets one line, `\(ReadingStore.replacedText("<label>"))`; reading such a file logs nothing."
            ))
        let status = try Self.section(
            "docs/ARCHITECTURE.md", "### 10.1 `agent-balancer status --json`", level: "###")
        let piped = (Self.readerSources + ["none"]).map { $0 }.joined(separator: " | ")
        #expect(
            status.contains(
                "is one of `\(piped)`, and `fable.source` is one of `probe | estimate | none`."))
        #expect(status.contains("`source` is the reading's \(listed)."))
        let contract = try Self.prose("docs/CONTRACT.md")
        #expect(
            contract.contains(
                "| `accounts[].windows[].source` | string | \(listed), the source of the reading |")
        )
        for doc in ["docs/ARCHITECTURE.md", "docs/CONTRACT.md"] {
            let text = try Self.prose(doc)
            #expect(!text.contains("`probe` or `estimate`"), "\(doc)")
            #expect(!text.contains("}`. `source` is one of `probe | estimate | none`"), "\(doc)")
        }
    }

    /// The first json block of section 10.2, parsed.
    static func pickExample() throws -> [String: Any] {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("docs/ARCHITECTURE.md"),
            encoding: .utf8)
        let from = try #require(text.range(of: "### 10.2 `agent-balancer pick --json`"))
        let rest = text[from.upperBound...]
        let open = try #require(rest.range(of: "```json\n"))
        let close = try #require(rest.range(of: "\n```", range: open.upperBound..<rest.endIndex))
        let json = Data(rest[open.upperBound..<close.lowerBound].utf8)
        return try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
    }

    /// The example pick of section 10.2 is what the picker writes for the same three accounts.
    @Test(.localZone("America/Los_Angeles")) func theExampleOfAPickIsWhatThePickWrites() throws {
        let example = try Self.pickExample()
        let now = try #require(SnapshotDates.parse("2026-11-09T21:10:03Z"))
        let resets = try #require(SnapshotDates.parse("2026-11-12T02:00:00Z"))
        let week = WindowReading(usedPercent: 22, resetsAt: resets, readAt: now)
        let five = WindowReading(
            usedPercent: 5, resetsAt: now.addingTimeInterval(3_600), readAt: now)
        let reading = Reading(
            source: ReadingSource.probe, readAt: now,
            windows: [WindowName.sevenDay: week, WindowName.fiveHour: five])
        let main = Account(
            label: "main", kind: Kind.login, role: Role.main, email: "main@example.com")
        let poolA = Account(label: "pool-a", kind: Kind.token, role: Role.pool)
        let poolB = Account(label: "pool-b", kind: Kind.folder, role: Role.pool)
        let decision = Picker.decide(
            inputs: [
                PickInput(account: main, reading: reading),
                PickInput(account: poolA, reading: reading),
                PickInput(account: poolB, reading: nil, skip: "login rejected"),
            ], config: Config(), model: .fable, openLeases: [:], now: now)
        #expect(example["reason"] as? String == decision.reason)
        let shown = try #require(example["candidates"] as? [[String: Any]])
        #expect(
            shown.map { "\($0["label"] ?? ""): \($0["reason"] ?? "")" }
                == decision.candidates.map { "\($0.label): \($0.reason)" })
        let args = try #require(example["args"] as? [String])
        let file = try #require(args.last.map { URL(fileURLWithPath: $0).lastPathComponent })
        #expect(LaunchFiles.isFileName(file), "\(file)")
        let line = try #require(example["launchArgs"] as? String)
        #expect(line.contains(file), "\(line)")
    }

    @Test func theEventExampleOfALoginRejectedRowIsTheTextTheToolWrites() throws {
        let events = try Self.section(
            "docs/ARCHITECTURE.md", "### 10.3 `agent-balancer events --json`", level: "###")
        let text = Messages.folderLoginRejected("pool-b")
        #expect(events.contains("\"text\": \"\(text)\""), "\(text)")
    }
}

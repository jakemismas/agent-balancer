import Core
import Foundation
import Testing

/// The release version rules, the release notes, the output folder guard, the check that the
/// README and the release page agree with the packaging, the packaging script's checks on what it
/// made, and CI's time limits and concurrency group.
@Suite struct ReleaseScriptTests {
    static func script(_ name: String) -> URL {
        Support.root.appendingPathComponent("scripts/\(name)")
    }

    static func current() throws -> String {
        let out = try Support.run(
            script("release-version.sh"), ["current"], env: ["PATH": "/usr/bin:/bin"])
        #expect(out.status == 0)
        return String(decoding: out.stdout, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func check(_ version: String, _ pre: String) throws -> Int32 {
        try Support.run(
            script("release-version.sh"), ["check", version, pre],
            env: ["PATH": "/usr/bin:/bin"]
        ).status
    }

    @Test func currentIsTheVersionTheToolReports() throws {
        #expect(try Self.current() == Version.current)
    }

    @Test func plainVersionPassesWithPrereleaseOff() throws {
        let cur = try Self.current()
        #expect(try Self.check(cur, "false") == 0)
    }

    @Test func rcVersionPassesWithPrereleaseOn() throws {
        let cur = try Self.current()
        for n in ["1", "2", "10", "99"] {
            #expect(try Self.check("\(cur)-rc\(n)", "true") == 0, "rc\(n)")
        }
    }

    @Test func wrongPairsAndValuesFail() throws {
        let cur = try Self.current()
        let bad: [(String, String)] = [
            ("\(cur)-rc1", "false"), (cur, "true"), ("\(cur)-rcX", "true"),
            ("\(cur)-rc1abc", "true"), ("\(cur)-rc", "true"), ("\(cur)-rc0", "true"),
            ("\(cur)-rc01", "true"), ("\(cur)-rc1-x", "true"), ("\(cur)x", "false"),
            ("", "false"), ("9.9.9", "false"), ("9.9.9-rc1", "true"), (cur, "yes"),
        ]
        for (version, pre) in bad {
            #expect(try Self.check(version, pre) != 0, "\(version) \(pre)")
        }
    }

    /// The release this tree builds and the one before it. A new version changes both.
    static let release = "1.6.1"
    static let previous = "1.6.0"

    @Test func theVersionIsThisRelease() throws {
        #expect(Version.current == Self.release)
        #expect(try Self.current() == Self.release)
    }

    @Test func theChecksTakeThisReleaseAndRefuseThePreviousOne() throws {
        #expect(try Self.check(Self.release, "false") == 0)
        #expect(try Self.check("\(Self.release)-rc1", "true") == 0)
        #expect(try Self.check(Self.previous, "false") != 0)
        #expect(try Self.check("\(Self.previous)-rc2", "true") != 0)
    }

    // MARK: Release notes

    static func notes(_ version: String, changelog: String? = nil) throws -> Support.Output {
        var args = [version]
        var dir: URL?
        if let changelog {
            let d = try Support.makeTempDir()
            dir = d
            let file = d.appendingPathComponent("CHANGELOG.md")
            try changelog.write(to: file, atomically: true, encoding: .utf8)
            args.append(file.path)
        }
        defer { if let dir { try? FileManager.default.removeItem(at: dir) } }
        return try Support.run(
            script("release-notes.sh"), args, env: ["PATH": "/usr/bin:/bin", "LC_ALL": "C"])
    }

    static let sample =
        "# Changelog\n\n## 2.0.0\n\n- New thing.\n- Other thing.\n\n## 1.0.0\n\n- Old thing.\n"

    @Test func notesAreTheEntryOfThatVersion() throws {
        let out = try Self.notes("2.0.0", changelog: Self.sample)
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "- New thing.\n- Other thing.\n")
    }

    @Test func aPrereleaseTakesTheBaseVersionsEntry() throws {
        let out = try Self.notes("1.0.0-rc2", changelog: Self.sample)
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "- Old thing.\n")
    }

    @Test func aMissingOrEmptyEntryFails() throws {
        #expect(try Self.notes("3.0.0", changelog: Self.sample).status != 0)
        #expect(try Self.notes("2.0.0", changelog: "## 2.0.0\n\n\n## 1.0.0\n- x\n").status != 0)
    }

    @Test(arguments: [(119_999, true), (120_000, true), (120_001, false)])
    func anEntryPastTheReleaseBodyLimitFails(characters: Int, passes: Bool) throws {
        let body = String(repeating: "a", count: characters)
        let out = try Self.notes("2.0.0", changelog: "## 2.0.0\n\n\(body)\n\n## 1.0.0\n\n- x\n")
        #expect((out.status == 0) == passes, "\(characters)")
        #expect(out.stdout.isEmpty == !passes)
        if !passes {
            let err = String(decoding: out.stderr, as: UTF8.self)
            #expect(err.contains("over the limit"))
            #expect(err.contains("Shorten the CHANGELOG entry for this release."))
        }
    }

    @Test(arguments: [(119_999, true), (120_000, true), (120_001, false)])
    func theLimitCountsCharactersNotBytesWhenTheTextHasMultibyteOnes(
        characters: Int, passes: Bool
    ) throws {
        // 30,000 characters of two, three and four bytes, then ASCII to the count.
        let wide = String(repeating: "\u{E9}\u{2014}\u{1F600}Z", count: 7_500)
        let body = wide + String(repeating: "a", count: characters - 30_000)
        #expect(body.count == characters)
        #expect(body.utf8.count > 120_001)
        let out = try Self.notes("2.0.0", changelog: "## 2.0.0\n\n\(body)\n\n## 1.0.0\n\n- x\n")
        #expect((out.status == 0) == passes, "\(characters)")
        if !passes {
            #expect(String(decoding: out.stderr, as: UTF8.self).contains("120001 characters"))
        }
    }

    @Test func theRealChangelogHasAnEntryForTheCurrentVersion() throws {
        let out = try Self.notes(try Self.current())
        #expect(out.status == 0)
        #expect(!out.stdout.isEmpty)
    }

    @Test func theNewestChangelogEntryIsThisReleaseAboveThePreviousOne() throws {
        let text = try String(
            contentsOf: Support.root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("## ") }.map(String.init)
        #expect(Array(headings.prefix(2)) == ["## \(Self.release)", "## \(Self.previous)"])
        let out = try Self.notes(Self.release)
        #expect(out.status == 0)
        #expect(!out.stdout.isEmpty)
    }

    /// A shipped entry's notes at its release: their length in bytes and their SHA-256.
    struct Pin {
        let bytes: Int
        let sha256: String
    }

    /// Each shipped entry's notes at its last tag. None may change once the version is past it.
    static let shippedNotes = [
        "1.0.0": Pin(
            bytes: 40519,
            sha256: "ee18d094748a6553066cac0a0dc40829dc4324f04b64ef72ba92ee1d57f40771"),
        "1.1.0": Pin(
            bytes: 7615,
            sha256: "5fa489f8df83d14a5bf2bfc9da39a686d1d494cb3cd474038dd38052b8b96600"),
        "1.2.0": Pin(
            bytes: 3283,
            sha256: "cc18d3a8b29b4d63a7f5b67f2da25d72592ff99fb4cc2da1c64eb804a1cb7a27"),
        "1.3.0": Pin(
            bytes: 53090,
            sha256: "9cb1714b6d8951b523ec1cdff8eff4de743603a2015af34d965046ea0d85bb8d"),
        "1.4.0": Pin(
            bytes: 15864,
            sha256: "17df92a18c40ab70a06afad02f0e1090b1653d2b5f30020f166abc0d519c43e1"),
        "1.5.0": Pin(
            bytes: 15723,
            sha256: "be6c121d52efed6585b9a5ea915302bcb54db67489c4c03a79ea4424ec7dfdfd"),
        "1.6.0": Pin(
            bytes: 18453,
            sha256: "872c6ae05adae8dbffde8701981082d936ece3ab3d5fd16e93b1ab1a09cdacc1"),
    ]

    /// The SHA-256 of empty input, which a pipe into `shasum` prints when it read no notes.
    static let emptySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { part in
            part.allSatisfy { "0123456789".contains($0) } ? Int(part) : nil
        }
        return parts.count == 3 && values.count == 3 ? values : nil
    }

    static func sha256(_ data: Data) throws -> String {
        let sum = try Support.run(
            URL(fileURLWithPath: "/usr/bin/shasum"), ["-a", "256"], env: ["PATH": "/usr/bin:/bin"],
            stdin: data)
        #expect(sum.status == 0)
        return String(String(decoding: sum.stdout, as: UTF8.self).prefix(64))
    }

    /// An entry below the version must equal its pin; the entry at the version must start with it.
    static func pinProblems(
        _ changelog: String? = nil, current: String, pins: [String: Pin]
    ) throws -> [String] {
        guard let now = numbers(current) else { return ["\(current) is not a version"] }
        let text =
            try changelog
            ?? String(
                contentsOf: Support.root.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)
        var problems: [String] = []
        var seen: Set<String> = []
        for line in text.split(separator: "\n") where line.hasPrefix("## ") {
            let version = String(line.dropFirst(3))
            guard seen.insert(version).inserted else {
                problems.append("\(line) is there twice")
                continue
            }
            guard let entry = numbers(version) else {
                problems.append("\(line) is not a version")
                continue
            }
            if entry.lexicographicallyPrecedes(now) && pins[version] == nil {
                problems.append("\(line) shipped and has no pin")
            }
        }
        for (version, pin) in pins.sorted(by: { $0.key < $1.key }) {
            guard let entry = numbers(version) else {
                problems.append("the pin \(version) is not a version")
                continue
            }
            guard pin.bytes > 0 && pin.sha256 != emptySHA256 else {
                problems.append("the pin of \(version) holds no notes")
                continue
            }
            guard pin.sha256.count == 64, pin.sha256.allSatisfy({ "0123456789abcdef".contains($0) })
            else {
                problems.append("the pin of \(version) is not a SHA-256")
                continue
            }
            guard !now.lexicographicallyPrecedes(entry) else {
                problems.append("the pin \(version) is past \(current)")
                continue
            }
            let out = try notes(version, changelog: changelog)
            guard out.status == 0 else {
                problems.append("## \(version) is gone")
                continue
            }
            let sum = try sha256(out.stdout.prefix(pin.bytes))
            if entry.lexicographicallyPrecedes(now) {
                if out.stdout.count != pin.bytes || sum != pin.sha256 {
                    problems.append("## \(version) differs from its pin")
                }
            } else if out.stdout.count < pin.bytes || sum != pin.sha256 {
                problems.append("## \(version) no longer starts with its pin")
            }
        }
        return problems
    }

    @Test func everyShippedEntryKeepsItsTextByteForByte() throws {
        let problems = try Self.pinProblems(current: Version.current, pins: Self.shippedNotes)
        #expect(problems.isEmpty, "\(problems): see Cut a release in docs/RELEASING.md")
    }

    // Fixture entries, so the rule's tests pin text of their own and never the real file's.
    static let entry110 = "## 1.1.0\n\n- Fix one.\n- Fix two.\n"
    static let entry100 = "## 1.0.0\n\n- First.\n"

    static func log(_ entries: String...) -> String {
        "# Changelog\n\n" + entries.joined(separator: "\n")
    }

    static func pin(_ version: String, in changelog: String) throws -> Pin {
        let out = try notes(version, changelog: changelog)
        #expect(out.status == 0)
        let sum = try sha256(out.stdout)
        return Pin(bytes: out.stdout.count, sha256: sum)
    }

    static func shippedPins() throws -> [String: Pin] {
        let shipped = log(entry110, entry100)
        return try ["1.0.0": pin("1.0.0", in: shipped), "1.1.0": pin("1.1.0", in: shipped)]
    }

    @Test func theNewestEntryTakesNewLinesWhileTheVersionIsItsOwn() throws {
        let grown = Self.log(Self.entry110 + "- Fix three.\n", Self.entry100)
        let pins = try Self.shippedPins()
        #expect(try Self.pinProblems(grown, current: "1.1.0", pins: pins) == [])
    }

    @Test func theNewestEntryKeepsItsShippedTextWhileItGrows() throws {
        let pins = try Self.shippedPins()
        var other = pins
        other["1.1.0"] = pins["1.0.0"]
        let cases: [(String, [String: Pin])] = [
            (Self.log("## 1.1.0\n\n- Fix 1.\n- Fix two.\n- Fix three.\n", Self.entry100), pins),
            (Self.log("## 1.1.0\n\n- Fix one.\n- Fix three.\n- Fix two.\n", Self.entry100), pins),
            (Self.log("## 1.1.0\n\n- Fix one.\n", Self.entry100), pins),
            (Self.log(Self.entry110, Self.entry100), other),
        ]
        for (changelog, given) in cases {
            let problems = try Self.pinProblems(changelog, current: "1.1.0", pins: given)
            #expect(problems == ["## 1.1.0 no longer starts with its pin"], "\(changelog)")
        }
    }

    @Test func aLineLeftInAShippedEntryFailsOnceTheVersionIsPastIt() throws {
        let pins = try Self.shippedPins()
        let left = Self.log(
            "## 1.2.0\n\n- Fix four.\n", Self.entry110 + "- Fix three.\n", Self.entry100)
        #expect(
            try Self.pinProblems(left, current: "1.2.0", pins: pins) == [
                "## 1.1.0 differs from its pin"
            ])
        let moved = Self.log(
            "## 1.2.0\n\n- Fix three.\n- Fix four.\n", Self.entry110, Self.entry100)
        #expect(try Self.pinProblems(moved, current: "1.2.0", pins: pins) == [])
    }

    @Test func everyOtherBreakOfThePinRuleFails() throws {
        let pins = try Self.shippedPins()
        let shipped = Self.log(Self.entry110, Self.entry100)
        let moved = Self.log("## 1.2.0\n\n- Fix three.\n", Self.entry110, Self.entry100)
        let pin110 = pins["1.1.0"] ?? Pin(bytes: 0, sha256: "")
        func with(_ version: String, _ pin: Pin?) -> [String: Pin] {
            var changed = pins
            changed[version] = pin
            return changed
        }
        let entry190 = "## 1.9.0\n\n- Nine.\n"
        let entry1100 = "## 1.10.0\n\n- Ten.\n"
        let pin190 = try Self.pin("1.9.0", in: Self.log(entry190))
        // Made here from no bytes, so a wrong constant in the rule fails the case that uses it.
        let noBytesSHA256 = try Self.sha256(Data())
        // The same length as the pinned line, so only the SHA-256 tells it from the pin.
        let sameLength = Self.log(
            Self.entry110,
            Self.entry100.replacingOccurrences(
                of: "- First.", with: "- Frist."))
        #expect(sameLength.utf8.count == shipped.utf8.count)
        let cases: [(String, String, [String: Pin], [String])] = [
            (
                Self.log(Self.entry110, Self.entry100 + "- Late.\n"), "1.1.0", pins,
                ["## 1.0.0 differs from its pin"]
            ),
            (moved, "1.2.0", with("1.1.0", nil), ["## 1.1.0 shipped and has no pin"]),
            (shipped, "1.1.0", with("1.2.0", pin110), ["the pin 1.2.0 is past 1.1.0"]),
            (
                shipped, "1.1.0",
                with("1.1.0", Pin(bytes: pin110.bytes, sha256: pin110.sha256 + "  -")),
                ["the pin of 1.1.0 is not a SHA-256"]
            ),
            (
                shipped, "1.1.0",
                with("1.1.0", Pin(bytes: pin110.bytes, sha256: String(pin110.sha256.dropLast()))),
                ["the pin of 1.1.0 is not a SHA-256"]
            ),
            (
                shipped, "1.1.0",
                with("1.1.0", Pin(bytes: pin110.bytes, sha256: pin110.sha256.uppercased())),
                ["the pin of 1.1.0 is not a SHA-256"]
            ),
            (
                shipped, "1.1.0", with("1.1.0", Pin(bytes: pin110.bytes, sha256: noBytesSHA256)),
                ["the pin of 1.1.0 holds no notes"]
            ),
            (
                shipped, "1.1.0", with("1.1.0", Pin(bytes: 0, sha256: pin110.sha256)),
                ["the pin of 1.1.0 holds no notes"]
            ),
            (shipped, "1.1.0", with("v1.0.0", pins["1.0.0"]), ["the pin v1.0.0 is not a version"]),
            (sameLength, "1.1.0", pins, ["## 1.0.0 differs from its pin"]),
            (Self.log(Self.entry110), "1.1.0", pins, ["## 1.0.0 is gone"]),
            (
                Self.log(Self.entry110, Self.entry100, "## 1.0.0\n\n- Late.\n"), "1.1.0", pins,
                ["## 1.0.0 is there twice", "## 1.0.0 differs from its pin"]
            ),
            (
                Self.log("## Next\n\n- Fix three.\n", Self.entry110, Self.entry100), "1.1.0", pins,
                ["## Next is not a version"]
            ),
            (
                Self.log("## 1.1.0.x\n\n- Fix three.\n", Self.entry110, Self.entry100), "1.1.0",
                pins, ["## 1.1.0.x is not a version"]
            ),
            (
                Self.log("## +1.1.0\n\n- Fix three.\n", Self.entry110, Self.entry100), "1.1.0",
                pins, ["## +1.1.0 is not a version"]
            ),
            (
                Self.log("## 1..1.0\n\n- Fix three.\n", Self.entry110, Self.entry100), "1.1.0",
                pins, ["## 1..1.0 is not a version"]
            ),
            (shipped, "1.1", pins, ["1.1 is not a version"]),
            (Self.log(entry1100, entry190), "1.10.0", [:], ["## 1.9.0 shipped and has no pin"]),
            (
                Self.log(entry1100, entry190 + "- Late.\n"), "1.10.0", ["1.9.0": pin190],
                ["## 1.9.0 differs from its pin"]
            ),
            (Self.log(entry190), "1.9.0", ["1.10.0": pin190], ["the pin 1.10.0 is past 1.9.0"]),
        ]
        for (changelog, current, given, want) in cases {
            let problems = try Self.pinProblems(changelog, current: current, pins: given)
            #expect(problems == want, "\(want)")
        }
    }

    // MARK: Output folder guard

    static func package(out: URL, home: URL) throws -> Support.Output {
        try Support.run(
            script("package-release.sh"), ["--dry-run", "--owner", "owner", "--out", out.path],
            env: ["PATH": "/usr/bin:/bin:/opt/homebrew/bin", "HOME": home.path])
    }

    @Test func aFolderWithOtherFilesIsRefusedAndKept() throws {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let keep = dir.appendingPathComponent("keep.txt")
        try "data".write(to: keep, atomically: true, encoding: .utf8)
        let out = try Self.package(out: dir, home: dir)
        #expect(out.status != 0)
        #expect(String(decoding: out.stderr, as: UTF8.self).contains("not empty"))
        #expect(fm.fileExists(atPath: keep.path))
    }

    @Test func theHomeFolderAndTheRootAreRefused() throws {
        let fm = FileManager.default
        let home = try Support.makeTempDir()
        defer { try? fm.removeItem(at: home) }
        let keep = home.appendingPathComponent("keep.txt")
        try "data".write(to: keep, atomically: true, encoding: .utf8)
        for target in [home, URL(fileURLWithPath: "/")] {
            let out = try Self.package(out: target, home: home)
            #expect(out.status != 0, "\(target.path)")
        }
        #expect(fm.fileExists(atPath: keep.path))
    }

    @Test func theFinalOutputPrintsTheChecksums() throws {
        let text = try String(contentsOf: Self.script("package-release.sh"), encoding: .utf8)
        let tail = String(
            text[
                (text.range(of: "echo \"package-release: $VERSION\"")?.lowerBound ?? text.startIndex)...
            ])
        #expect(tail.contains("SHA256SUMS\""))
        #expect(tail.contains("sed 's/^/  /' \"$OUT/SHA256SUMS\""))
        #expect(tail.contains("formula sha256 $SHA"))
    }

    // MARK: The release guide

    static func releasingGuide() throws -> String {
        try String(
            contentsOf: Support.root.appendingPathComponent("docs/RELEASING.md"), encoding: .utf8)
    }

    /// What the packaging script's closing lines print for the folder `out`, run in bash on a
    /// SHA256SUMS whose checksums are `<SHA-256>`, with the temporary folder named as `out`.
    static func printedLines(out: String, version: String, baseURL: String, dryRun: Bool)
        throws -> [String]
    {
        let lines = try packagingText()
        let first = try #require(
            lines.firstIndex { $0.hasPrefix("echo \"package-release: $VERSION\"") })
        let dir = try Support.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "<SHA-256>  agent-balancer-\(version)-arm64.tar.gz\n<SHA-256>  AgentBalancerBar.zip\n"
            .write(to: dir.appendingPathComponent("SHA256SUMS"), atomically: true, encoding: .utf8)
        let harness =
            [
                #"OUT="$1" VERSION="$2" BASE_URL="$3" DRY="$4" SHA="<SHA-256>""#,
                #"CLI_ARCHIVE="agent-balancer-$VERSION-arm64.tar.gz" APP_ZIP="AgentBalancerBar.zip""#,
            ] + lines[first...]
        let run = try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            [
                "-c", harness.joined(separator: "\n"), "print", dir.path, version,
                baseURL.replacingOccurrences(of: out, with: dir.path), dryRun ? "1" : "0",
            ], env: ["PATH": "/usr/bin:/bin"])
        #expect(run.status == 0, "\(String(decoding: run.stderr, as: UTF8.self))")
        return String(decoding: run.stdout, as: UTF8.self)
            .replacingOccurrences(of: dir.path, with: out).split(separator: "\n").map(String.init)
    }

    /// The lines of the fenced block of `section` in docs/RELEASING.md whose first line is
    /// `first`, with the block's indent taken off.
    static func guideBlock(_ section: String, startingWith first: String) throws -> [String] {
        let text = try ReadmeTests.section(section, of: releasingGuide())
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let start = try #require(
            lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == first }, "\(section)")
        let indent = lines[start].prefix { $0 == " " }.count
        return lines[start...].prefix { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .map { String($0.dropFirst(indent)) }
    }

    /// The install smoke shows what the dry run prints for its folder, the Update the tap example
    /// what the Package step of a release run prints: full paths, then the checksum lines.
    @Test func theReleaseGuideShowsWhatThePackagingScriptPrints() throws {
        let home = "/Users/example/release"
        let smoke = try Self.guideBlock("Install smoke", startingWith: "package-release: 1.0.0")
        let dryRun = try Self.printedLines(
            out: home, version: "1.0.0", baseURL: "file://\(home)", dryRun: true)
        #expect(smoke == dryRun, "\(smoke)\n\(dryRun)")
        let checkout = "/Users/runner/work/agent-balancer/agent-balancer/build/release"
        let tap = try Self.guideBlock("Update the tap", startingWith: "package-release: 1.0.0")
        let run = try Self.printedLines(
            out: checkout, version: "1.0.0",
            baseURL: "https://github.com/<owner>/agent-balancer/releases/download/v1.0.0",
            dryRun: false)
        #expect(tap == run, "\(tap)\n\(run)")
    }

    /// The steps of the install smoke after the dry run name each file they use by its path.
    @Test func theInstallSmokeNamesEachFileByItsPath() throws {
        let smoke = ReadmeTests.flat(
            try ReadmeTests.section("Install smoke", of: Self.releasingGuide()))
        let order = [
            "scripts/package-release.sh --dry-run --out ~/release",
            "edit the `url` line of `~/release/agent-balancer.rb`",
            "`~/release/agent-balancer-<version>-arm64.tar.gz`", "`~/release/SHA256SUMS`",
            "cp ~/release/agent-balancer.rb", "Mark `~/release/AgentBalancerBar.zip` as downloaded",
        ]
        let miss = ReadmeTests.outOfOrder(order, in: smoke)
        #expect(miss == nil, "\(miss ?? "")")
    }

    /// A release run stops on a tag that already names another commit, and the guide says so.
    @Test func theGuideSaysTheRunStopsOnATagAtAnotherCommit() throws {
        let cut = ReadmeTests.flat(
            try ReadmeTests.section("Cut a release", of: Self.releasingGuide()))
        #expect(
            cut.contains(
                "the run stops before it packages anything, and again just before it publishes, when `v<version>` already exists on origin at another commit; its error names the tag."
            ))
    }

    /// The guide says when a moved changelog line may change, adds a pin in the next release's
    /// change and shows it laid out as the pins in this file, which the format lint reads. It names
    /// no release of its own, so none goes stale.
    @Test func theGuidePinsAnEntryInTheNextReleaseAndNamesNoVersion() throws {
        let guide = try Self.releasingGuide()
        // The examples use 1.0.0. Any other number names a release and goes stale.
        #expect(
            guide.matches(of: /[0-9]+\.[0-9]+\.[0-9]+/).allSatisfy { $0.output == "1.0.0" })
        let cut = ReadmeTests.flat(try ReadmeTests.section("Cut a release", of: guide))
        let order = [
            "Change a moved line only when it is wrong under the new heading: put the new version where the line names the shipped release as the current one, and correct a line that a later change made false.",
            "Add the shipped entry's pin as step 3 says. Then land all of it as one change.",
            "Pin the entry it released in the change that starts the next release (step 1), not in a change of its own",
            "A run builds the commit that `main` is at, so land nothing on `main` between the two runs.",
        ]
        let miss = ReadmeTests.outOfOrder(order, in: cut)
        #expect(miss == nil, "\(miss ?? "")")
        let source = try String(
            contentsOf: Support.root.appendingPathComponent(
                "Tests/CLITests/ReleaseScriptTests.swift"), encoding: .utf8
        ).split(separator: "\n", omittingEmptySubsequences: false)
        let pin = try #require(Self.shippedNotes[Self.previous])
        let start = try #require(source.firstIndex { $0 == "        \"\(Self.previous)\": Pin(" })
        let written = source[start..<start + 3].map {
            $0.dropFirst(8).replacingOccurrences(of: Self.previous, with: "<version>")
                .replacingOccurrences(of: "\(pin.bytes)", with: "<count>")
                .replacingOccurrences(of: pin.sha256, with: "<SHA-256>")
        }
        let shown = try Self.guideBlock(
            "Cut a release", startingWith: "\"<version>\": Pin(")
        #expect(shown == written, "\(shown)\n\(written)")
    }

    /// The make-public steps name no commit count, set the `main` ruleset Active, and give the
    /// organization path for restricting tag creation: an app the organization owns, its key in
    /// an environment only the release job reads, the workflow changed first, and the rulesets
    /// checked again after a move.
    @Test func theMakePublicStepsGiveTheOrganizationPathAndNoCommitCount() throws {
        let steps = ReadmeTests.flat(
            try ReadmeTests.section("Make the repository public", of: Self.releasingGuide()))
        #expect(steps.firstMatch(of: /[0-9]+ commits/) == nil, "\(steps)")
        let order = [
            "`git log --merges origin/main` prints nothing", "6. Add a ruleset on `main`",
            "Set its enforcement status to Active. The form starts at Disabled, and a disabled ruleset restricts nothing.",
            "7. Check that a tag ruleset",
            "a GitHub App that the organization owns, installed on this repository only, with write access to contents only.",
            "GitHub installs a private app only on the account that owns it",
            "Keep the app's private key where only the release job, run from `main` with the maintainer's approval, can read it: a secret of a deployment environment that the release job names, whose only deployment branch is `main` and whose required reviewer is the maintainer.",
            "Change the release workflow before you add the second ruleset",
            "Added first and set to Active, the Restrict creations rule blocks the release workflow at its Publish step.",
            "After a move, check the first ruleset again",
            "does not list rulesets among what moves with it", "8. Protect the tap repository",
        ]
        let miss = ReadmeTests.outOfOrder(order, in: steps)
        #expect(miss == nil, "\(miss ?? "")")
        #expect(
            steps.contains(
                "Run `scripts/check-safety.sh` and `scripts/check-readme.sh` on your Mac"))
        #expect(steps.contains("`banned-strings: list absent, skipped`"))
    }

    /// The guide holds the step that ARCHITECTURE.md promises for each release, and says what the
    /// final run does with the last candidate.
    @Test func theGuideChecksTheNameListsAndTheFinalRunAgainstItsCandidate() throws {
        let guide = ReadmeTests.flat(try Self.releasingGuide())
        for phrase in [
            "Check the name lists against the installed `claude`, by a byte search and never a run of it",
            "`Sources/Core/Env/ProtectedEnv.swift`",
            "stops when the last release candidate tag `v<version>-rcN` on origin is at another commit than the one it builds, or when no candidate tag exists",
        ] {
            #expect(guide.contains(phrase), "\(phrase)")
        }
        let architecture = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
        #expect(architecture.contains("so each release checks the names again by a byte search"))
    }

    // MARK: README and release page against the packaging

    static let files = [
        "scripts/package-release.sh", "scripts/check-release.sh", "packaging/agent-balancer.rb",
        ".github/workflows/release.yml", ".github/workflows/ci.yml", "README.md",
        "docs/RELEASING.md",
    ]

    static func copy(to dest: URL) throws {
        let fm = FileManager.default
        for file in files {
            let target = dest.appendingPathComponent(file)
            try fm.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: Support.root.appendingPathComponent(file), to: target)
        }
    }

    static func runCheck(in root: URL) throws -> Support.Output {
        try Support.run(
            root.appendingPathComponent("scripts/check-release.sh"), [root.path],
            env: ["PATH": "/usr/bin:/bin"])
    }

    @Test func theRealFilesAgree() throws {
        let out = try Self.runCheck(in: Support.root)
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
    }

    /// One change to a copy of the files, and the text that the check's error must name: what the
    /// change took out of a line the check requires, or what it put in that the check refuses.
    struct Drift: Sendable, CustomTestStringConvertible {
        let file: String
        let from: String
        let to: String
        let names: String
        var testDescription: String { "\(file): \(names)" }
    }

    static func drifts() -> [Drift] {
        let readme = "README.md"
        let guide = "docs/RELEASING.md"
        let workflow = ".github/workflows/release.yml"
        let ci = ".github/workflows/ci.yml"
        let install = "brew install jakemismas/tap/agent-balancer"
        let trust = "brew trust --formula jakemismas/tap/agent-balancer"
        let attest = "AgentBalancerBar.zip --repo jakemismas/agent-balancer"
        let create = "gh release create \"v$VERSION\""
        let publish = "      - name: Publish\n"
        let pushStep =
            "      - name: Push the tag\n"
            + "        run: git tag \"v$VERSION\" \"$SHA\" && git push origin \"v$VERSION\"\n"
        let notes = "          scripts/release-notes.sh \"$VERSION\" >/dev/null\n"
        let lsRemote =
            "          git ls-remote --exit-code origin \"refs/tags/v$VERSION\" >/dev/null\n"
        let revParse = "          git rev-parse --verify \"v$VERSION\"\n"
        let reuse = "          [ -n \"$tag_commit\" ] || exit 1\n"
        let inputsCheck =
            "          # gh release create keeps a tag that already exists, whatever commit it"
            + " names.\n          if ! tag_refs="
        let publishCheck =
            "          # A tag made at another commit while the run built stops it here, before it"
            + " publishes.\n          if ! tag_refs="
        let tagLine = "the tag check line: if ! tag_refs="
        let pinned = "checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
        let read = "permissions:\n  contents: read"
        let write = "permissions:\n  contents: write"
        func drift(_ file: String, _ from: String, _ to: String, _ names: String) -> Drift {
            Drift(file: file, from: from, to: to, names: names)
        }
        return [
            drift(
                readme, "AgentBalancerBar.zip --repo", "AgentBalancerBar.zip --rep0",
                "AgentBalancerBar.zip --repo"),
            drift(readme, install, "brew install jakemismas/tap/other", install),
            drift(
                guide, "unchanged and in order", "as they are",
                "docs/RELEASING.md lacks: unchanged and in order"),
            drift(
                guide, "shippedNotes", "the list of pins", "docs/RELEASING.md lacks: shippedNotes"),
            drift(readme, install, "brew install someone/tap/agent-balancer", install),
            drift(readme, attest, "AgentBalancerBar.zip --repo someone/agent-balancer", attest),
            drift(readme, "`AgentBalancerBar.app`", "`Other.app`", "`AgentBalancerBar.app`"),
            drift(readme, "   brew tap jakemismas/tap\n", "", "brew tap jakemismas/tap"),
            drift(readme, trust, "brew trust jakemismas/tap", trust),
            drift(
                workflow, "build/release/AgentBalancerBar.zip", "build/x.zip",
                "build/release/AgentBalancerBar.zip"),
            drift(
                workflow, "actions/attest-build-provenance@", "actions/other@",
                "actions/attest-build-provenance@"),
            drift(guide, "SHA256SUMS", "SUMS", "SHA256SUMS"),
            drift(guide, "gh release create", "gh release new", "gh release create"),
            drift(workflow, create, "gh release upload \"v$VERSION\"", create),
            drift(workflow, create, "gh release create \"$VERSION\"", create),
            drift(workflow, "--target \"$SHA\"", "--verify-tag --target \"$SHA\"", "--verify-tag"),
            drift(workflow, publish, publish + "        if: false\n", "if: false"),
            drift(workflow, publish, pushStep + publish, "git push"),
            drift(
                workflow, "          if [ \"$rc_commit\" != \"$SHA\" ]; then\n",
                "          if false; then\n", "the release candidate check line"),
            drift(workflow, notes, notes + lsRemote, "ls-remote"),
            drift(workflow, notes, notes + revParse, "v$VERSION"),
            drift(workflow, notes, notes + reuse, "tag_commit"),
            drift(
                workflow, "[ \"$tag_commit\" != \"$SHA\" ]", "[ \"$tag_commit\" = \"$SHA\" ]",
                "[ \"$tag_commit\" != \"$SHA\" ]"),
            drift(workflow, inputsCheck, inputsCheck + "x", "lacks " + tagLine),
            drift(
                workflow, publishCheck, publishCheck + "x",
                "lacks, before gh release create, " + tagLine),
            drift(
                workflow, "check \"$VERSION\" \"$PRERELEASE\"",
                "check \"$PRERELEASE\" \"$VERSION\"",
                "must keep its commands"),
            drift(
                workflow,
                "          PRERELEASE: ${{ inputs.prerelease }}\n          SHA: ${{ github.sha }}\n"
                    + "        run: |\n          # A tag",
                "          SHA: ${{ github.sha }}\n        run: |\n          # A tag",
                "lacks the line: PRERELEASE: ${{ inputs.prerelease }}"),
            drift(workflow, " --version \"$VERSION\"", "", "must keep its commands"),
            drift(
                workflow, "if: github.ref == 'refs/heads/main'", "if: true",
                "if: github.ref == 'refs/heads/main'"),
            drift(
                workflow, "git merge-base --is-ancestor", "git log",
                "git merge-base --is-ancestor"),
            drift(workflow, read, write, "permissions: contents: read"),
            drift(
                workflow, "      contents: write\n",
                "      contents: write\n      x: ${{ secrets.TAP_TOKEN }}\n", "TAP_TOKEN"),
            drift(workflow, pinned, "checkout@v4", "actions/checkout@v4"),
            drift(ci, pinned, "checkout@v4", "actions/checkout@v4"),
            drift(ci, read, write, "contents: write"),
            drift(
                "packaging/agent-balancer.rb", "class AgentBalancer < Formula",
                "class Other < Formula", "class AgentBalancer < Formula"),
            drift(
                "packaging/agent-balancer.rb", "  url \"@URL@\"\n", "  url \"@URL@/x\"\n",
                "packaging/agent-balancer.rb lacks the line:   url \"@URL@\""),
            drift(
                "packaging/agent-balancer.rb", "  url \"@URL@\"\n", "   url \"@URL@\"\n",
                "packaging/agent-balancer.rb lacks the line:   url \"@URL@\""),
        ]
    }

    @Test(arguments: drifts())
    func aDriftedFileFails(drift: Drift) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent(drift.file)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(drift.from))
        try text.replacingOccurrences(of: drift.from, with: drift.to)
            .write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(printed.contains("FAIL release: ") && printed.contains(drift.names), "\(printed)")
    }

    // Far more than a pipe holds, so a writer into a reader that stops early is always cut off.
    static func overAMegabyte(of line: String) -> String {
        String(repeating: line, count: (1 << 20) / line.utf8.count + 1)
    }

    @Test func aQuickStartFarLargerThanAPipePasses() throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent("README.md")
        var text = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(text.range(of: "\n## Quick start\n"))
        let end = try #require(text.range(of: "\n## ", range: start.upperBound..<text.endIndex))
        text.insert(
            contentsOf: Self.overAMegabyte(of: "A plain line with nothing in it to check.\n"),
            at: end.lowerBound)
        try text.write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
    }

    @Test(arguments: [
        "APP_ZIP=\"AgentBalancerBar.zip\"\n", "CLI_NAME=\"agent-balancer-$VERSION-arm64\"\n",
    ])
    func aPackagingScriptFarLargerThanAPipePasses(line: String) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent("scripts/package-release.sh")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\n" + line))
        try (text + Self.overAMegabyte(of: line)).write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
    }

    @Test func anUnpinnedActionBeforeAMegabyteOfPinnedOnesFails() throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent(".github/workflows/ci.yml")
        var text = try String(contentsOf: url, encoding: .utf8)
        let steps = try #require(text.range(of: "    steps:\n"))
        let pinned = "      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1\n"
        text.insert(
            contentsOf: "      - uses: actions/checkout@v4\n" + Self.overAMegabyte(of: pinned),
            at: steps.upperBound)
        try text.write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(
            printed.contains("FAIL release: .github/workflows/ci.yml has an action not pinned"),
            "\(printed)")
    }

    // MARK: The packaging script's checks on what it made

    static func packagingText() throws -> [String] {
        try String(contentsOf: script("package-release.sh"), encoding: .utf8)
            .components(separatedBy: "\n")
    }

    /// The lines of the packaging script from the first that starts with `start` through the next
    /// line that is `end`: one of its checks as the script runs it.
    static func packagingLines(from start: String, to end: String) throws -> String {
        let lines = try packagingText()
        let first = try #require(lines.firstIndex { $0.hasPrefix(start) }, "\(start)")
        let last = try #require(lines[first...].firstIndex(of: end), "\(end) after \(start)")
        return lines[first...last].joined(separator: "\n")
    }

    /// Runs `check` with the packaging script's shell options and `die` on the files in `dir`,
    /// which stands for the output folder. `otool` prints `dir/otool.txt`.
    static func runPackagingCheck(_ check: String, in dir: URL) throws -> Support.Output {
        let lines = try packagingText()
        let set = try #require(lines.first { $0.hasPrefix("set -") })
        let die = try #require(lines.first { $0.hasPrefix("die() ") })
        let harness = [
            set, die, #"otool() { cat "$OUT/otool.txt"; }"#,
            #"OUT="$1" CHECK="$1/check" CLI_NAME=agent-balancer-1.0.0-arm64"#,
            #"CLI_ARCHIVE="$CLI_NAME.tar.gz""#, check, "echo checked",
        ].joined(separator: "\n")
        return try Support.run(
            URL(fileURLWithPath: "/bin/bash"), ["-c", harness, "check", dir.path],
            env: ["PATH": "/usr/bin:/bin"])
    }

    /// The packaged tool's version check compares the first line of `--version` for equality.
    @Test(arguments: [
        ("1.3.0\ninterface 2", true), ("1.3.0", true), ("1.3.0-rc2\ninterface 2", false),
        ("v1.3.0\ninterface 2", false), ("1.3.01", false), ("interface 2\n1.3.0", false),
        ("", false),
    ])
    func thePackagedToolMustReportTheVersionOnItsFirstLine(printed: String, passes: Bool) throws {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("check/cli/agent-balancer-1.0.0-arm64/bin")
        try fm.createDirectory(at: tool, withIntermediateDirectories: true)
        let exe = tool.appendingPathComponent("agent-balancer")
        try "#!/bin/sh\nprintf '%s\\n' \"$PRINTED\"\n".write(
            to: exe, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let check = try Self.packagingLines(
            from: "got=",
            to:
                #"[ "$first" = "$CURRENT" ] || die "the packaged tool reports '$first', not $CURRENT""#
        )
        let lines = try Self.packagingText()
        let set = try #require(lines.first { $0.hasPrefix("set -") })
        let die = try #require(lines.first { $0.hasPrefix("die() ") })
        let harness = [
            set, die, #"CHECK="$1/check" CLI_NAME=agent-balancer-1.0.0-arm64"#, "CURRENT=1.3.0",
            check, "echo checked",
        ].joined(separator: "\n")
        let out = try Support.run(
            URL(fileURLWithPath: "/bin/bash"), ["-c", harness, "check", dir.path],
            env: ["PATH": "/usr/bin:/bin", "PRINTED": printed])
        #expect((out.status == 0) == passes, "\(printed)")
    }

    // MARK: The archives and programs the packaging script makes

    /// A program with debug symbols whose object file sits under a folder named `Users`, as a
    /// local build leaves it, at `dir/prog`.
    static func programWithBuilderPath(in dir: URL) throws -> URL {
        let home = dir.appendingPathComponent("Users/builder")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "int main(void) { return 0; }\n".write(
            to: home.appendingPathComponent("main.c"), atomically: true, encoding: .utf8)
        let cc = URL(fileURLWithPath: "/usr/bin/cc")
        let object = home.appendingPathComponent("main.o")
        let compiled = try Support.run(
            cc, ["-g", "-c", home.appendingPathComponent("main.c").path, "-o", object.path],
            env: ["PATH": "/usr/bin:/bin"])
        #expect(compiled.status == 0)
        let program = dir.appendingPathComponent("prog")
        let linked = try Support.run(
            cc, [object.path, "-o", program.path], env: ["PATH": "/usr/bin:/bin"])
        #expect(linked.status == 0)
        return program
    }

    /// The lines of `nm -a` of `program` that name a user folder.
    static func builderPathLines(_ program: URL) throws -> Int {
        let nm = try Support.run(
            URL(fileURLWithPath: "/usr/bin/nm"), ["-a", program.path],
            env: ["PATH": "/usr/bin:/bin"])
        return String(decoding: nm.stdout, as: UTF8.self).split(separator: "\n").filter {
            $0.contains("/Users/")
        }.count
    }

    /// The archives hold no AppleDouble file and no owner of the builder, and the zip unpacks
    /// with plain `unzip` into an app that still verifies.
    @Test func theArchivesTheScriptMakesHoldNoAppleDoubleFileAndNoPrivateOwner() throws {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let stage = dir.appendingPathComponent("stage")
        let folder = stage.appendingPathComponent("agent-balancer-1.0.0-arm64/bin")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let tool = folder.appendingPathComponent("agent-balancer")
        try "tool\n".write(to: tool, atomically: true, encoding: .utf8)
        let app = dir.appendingPathComponent("AgentBalancerBar.app/Contents")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let plist = app.appendingPathComponent("Info.plist")
        try "plist\n".write(to: plist, atomically: true, encoding: .utf8)
        for file in [tool, plist] {
            let marked = try Support.run(
                URL(fileURLWithPath: "/usr/bin/xattr"), ["-w", "com.example.mark", "1", file.path],
                env: ["PATH": "/usr/bin:/bin"])
            #expect(marked.status == 0)
        }
        let lines = try Self.packagingText()
        let tar = try #require(lines.first { $0.contains("tar ") && $0.contains("-czf") })
        let ditto = try #require(lines.first { $0.hasPrefix("ditto -c -k") })
        let out = dir.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let harness = [
            "set -euo pipefail",
            #"STAGE="$1/stage" OUT="$1/out" CLI_NAME=agent-balancer-1.0.0-arm64"#,
            #"CLI_ARCHIVE="$CLI_NAME.tar.gz" APP="$1/AgentBalancerBar.app" APP_ZIP=App.zip"#, tar,
            ditto,
        ].joined(separator: "\n")
        let made = try Support.run(
            URL(fileURLWithPath: "/bin/bash"), ["-c", harness, "make", dir.path],
            env: ["PATH": "/usr/bin:/bin"])
        #expect(made.status == 0, "\(String(decoding: made.stderr, as: UTF8.self))")
        // The system tar hides AppleDouble entries from a listing, so Python reads the archive.
        let listing = try Support.run(
            URL(fileURLWithPath: "/usr/bin/python3"),
            [
                "-I", "-c",
                "import sys, tarfile\nfor m in tarfile.open(sys.argv[1]): print(m.name, m.uname, m.gname)",
                out.appendingPathComponent("agent-balancer-1.0.0-arm64.tar.gz").path,
            ], env: ["PATH": "/usr/bin:/bin"])
        let rows = String(decoding: listing.stdout, as: UTF8.self).split(separator: "\n")
        #expect(rows.count == 3, "\(rows)")
        for row in rows {
            let words = row.split(separator: " ")
            #expect(words.count == 3 && words[1] == "root" && words[2] == "wheel", "\(row)")
            #expect(!words[0].split(separator: "/").contains { $0.hasPrefix("._") }, "\(row)")
        }
        let zip = try Support.run(
            URL(fileURLWithPath: "/usr/bin/unzip"),
            ["-Z1", out.appendingPathComponent("App.zip").path], env: ["PATH": "/usr/bin:/bin"])
        let names = String(decoding: zip.stdout, as: UTF8.self).split(separator: "\n")
        #expect(names.count == 3, "\(names)")
        #expect(!names.contains { $0.split(separator: "/").contains { $0.hasPrefix("._") } })
    }

    /// The packaged tool and the app lose their debug symbols, which hold the builder's folder,
    /// and are signed again after it: a signature that is stripped over fails to start.
    @Test func aProgramThePackagingStripsHoldsNoBuilderPathAndStillStarts() throws {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let program = try Self.programWithBuilderPath(in: dir)
        #expect(try Self.builderPathLines(program) > 0)
        let lines = try Self.packagingText()
        let strip = try #require(lines.first { $0.hasPrefix("strip -S") })
        let sign = try #require(
            lines.first { $0.hasPrefix("codesign --force") && $0.contains("agent-balancer") })
        let harness = [
            "set -euo pipefail",
            #"STAGE="$1" CLI_NAME=cli; mkdir -p "$STAGE/$CLI_NAME/bin""#,
            #"cp "$2" "$STAGE/$CLI_NAME/bin/agent-balancer""#, strip, sign,
        ].joined(separator: "\n")
        let stage = dir.appendingPathComponent("stage")
        let made = try Support.run(
            URL(fileURLWithPath: "/bin/bash"), ["-c", harness, "make", stage.path, program.path],
            env: ["PATH": "/usr/bin:/bin"])
        #expect(made.status == 0, "\(String(decoding: made.stderr, as: UTF8.self))")
        let stripped = stage.appendingPathComponent("cli/bin/agent-balancer")
        #expect(try Self.builderPathLines(stripped) == 0)
        let verify = try Support.run(
            URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--strict", stripped.path],
            env: ["PATH": "/usr/bin:/bin"])
        #expect(verify.status == 0)
        #expect(try Support.run(stripped, [], env: ["PATH": "/usr/bin:/bin"]).status == 0)
    }

    @Test func theAppBuildStripsItsProgramBeforeItSignsTheBundle() throws {
        let text = try String(contentsOf: Self.script("build-app.sh"), encoding: .utf8)
            .components(separatedBy: "\n")
        let strip = try #require(text.firstIndex { $0.hasPrefix("strip -S") })
        let sign = try #require(text.firstIndex { $0.hasPrefix("codesign --force") })
        #expect(strip < sign)
    }

    @Test func theFormulaTheScriptWritesIsNoTemplateAndHoldsNoPlaceholder() throws {
        let made = try Self.dryRun(.none)
        defer { try? FileManager.default.removeItem(at: made.root) }
        let formula = try String(
            contentsOf: made.out.appendingPathComponent("agent-balancer.rb"), encoding: .utf8)
        #expect(!formula.contains("Template"), "\(formula.prefix(200))")
        #expect(formula.range(of: #"@[A-Z0-9.]*@"#, options: .regularExpression) == nil)
    }

    // MARK: The app build script's version

    @Test func theAppBuildStopsWhenItCannotReadTheVersion() throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        let scripts = root.appendingPathComponent("scripts")
        let core = root.appendingPathComponent("Sources/Core")
        let bin = root.appendingPathComponent("bin")
        for dir in [scripts, core, bin] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try fm.copyItem(
            at: Self.script("build-app.sh"), to: scripts.appendingPathComponent("build-app.sh"))
        try "public enum Version { public static let current = 1 }\n".write(
            to: core.appendingPathComponent("Version.swift"), atomically: true, encoding: .utf8)
        // A swift that only records that it ran, so a missing stop shows as a marker.
        let swift = bin.appendingPathComponent("swift")
        try "#!/bin/sh\ntouch \"\(root.path)/swift-ran\"\n".write(
            to: swift, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swift.path)
        let out = try Support.run(
            scripts.appendingPathComponent("build-app.sh"), [],
            env: ["PATH": "\(bin.path):/usr/bin:/bin"])
        #expect(out.status != 0)
        #expect(
            String(decoding: out.stderr, as: UTF8.self).contains(
                "build-app: cannot read the version"))
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("swift-ran").path))
    }

    /// The formula template with `line` added to its install step, once or as more than a
    /// megabyte, and whether the check refuses it.
    @Test(arguments: [
        ("", false, false), ("    system \"make\"\n", false, true),
        ("    system \"swift\", \"build\"\n", true, true),
        ("    # swift and xcode are not needed\n", true, false),
    ])
    func theFormulaCheckRefusesABuildStepAtAnyLength(line: String, megabyte: Bool, refuses: Bool)
        throws
    {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let template = try String(
            contentsOf: Support.root.appendingPathComponent("packaging/agent-balancer.rb"),
            encoding: .utf8)
        let install = "  def install\n"
        #expect(template.contains(install))
        try template.replacingOccurrences(
            of: install, with: install + (megabyte ? Self.overAMegabyte(of: line) : line)
        ).write(
            to: dir.appendingPathComponent("agent-balancer.rb"), atomically: true, encoding: .utf8)
        let out = try Self.runPackagingCheck(
            Self.packagingLines(from: "# The formula installs the prebuilt tool", to: "fi"),
            in: dir)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == (refuses ? 1 : 0), "\(printed)")
        #expect(
            printed.contains("package-release: the formula builds from source") == refuses,
            "\(printed)")
    }

    /// A real archive that lists the tool, the skill file when `holdsSkill`, then more than a
    /// megabyte of other entries.
    @Test(arguments: [true, false])
    func theListingCheckPassesAnArchiveThatHoldsTheFilesAtAnyLength(holdsSkill: Bool) throws {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let name = "agent-balancer-1.0.0-arm64"
        let skill = "\(name)/skill/agent-balancer/SKILL.md"
        let other = "\(name)/skill/agent-balancer/" + String(repeating: "a", count: 200) + ".md"
        for file in ["\(name)/bin/agent-balancer", skill, other] {
            let url = dir.appendingPathComponent("stage/\(file)")
            try fm.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        let names = "\(name)/bin/agent-balancer\n" + (holdsSkill ? "\(skill)\n" : "")
        try (names + Self.overAMegabyte(of: other + "\n")).write(
            to: dir.appendingPathComponent("names.txt"), atomically: true, encoding: .utf8)
        let tar = try Support.run(
            URL(fileURLWithPath: "/usr/bin/tar"),
            [
                "-czf", dir.appendingPathComponent("\(name).tar.gz").path, "-C",
                dir.appendingPathComponent("stage").path, "-T",
                dir.appendingPathComponent("names.txt").path,
            ], env: ["PATH": "/usr/bin:/bin"])
        #expect(tar.status == 0, "\(String(decoding: tar.stderr, as: UTF8.self))")
        let out = try Self.runPackagingCheck(
            Self.packagingLines(from: "listing=", to: "done"), in: dir)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == (holdsSkill ? 0 : 1), "\(printed)")
        #expect(
            printed.contains("package-release: \(name).tar.gz lacks \(skill)") == !holdsSkill,
            "\(printed)")
    }

    /// The tool's library list with `line` after its first library, once or as more than a
    /// megabyte, and whether the check refuses it.
    @Test(arguments: [
        ("\t/usr/lib/libc++.1.dylib (compatibility version 1.0.0)\n", false, false),
        ("\t/opt/homebrew/lib/libextra.dylib (compatibility version 1.0.0)\n", false, true),
        ("\t/opt/homebrew/lib/libextra.dylib (compatibility version 1.0.0)\n", true, true),
        ("\t/System/Library/Frameworks/AppKit.framework/AppKit (current 1)\n", true, false),
    ])
    func theLibraryCheckRefusesALibraryOutsideTheSystemAtAnyLength(
        line: String, megabyte: Bool, refuses: Bool
    ) throws {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let first =
            "bin/agent-balancer:\n\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n"
        try (first + (megabyte ? Self.overAMegabyte(of: line) : line)).write(
            to: dir.appendingPathComponent("otool.txt"), atomically: true, encoding: .utf8)
        let out = try Self.runPackagingCheck(
            Self.packagingLines(from: "# The tool links only system libraries", to: "fi"),
            in: dir)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        let refusal = "package-release: the packaged tool links a library outside"
        #expect(out.status == (refuses ? 1 : 0), "\(printed)")
        #expect(printed.contains(refusal) == refuses, "\(printed)")
    }

    // MARK: The release run installs what it built

    static let smokeName = "Install the release formula from a local tap"
    static let smokeRefusal =
        "FAIL release: .github/workflows/release.yml must install the formula it built from a"
        + " local tap after Package and before Attest"
    static let defaultsRefusal =
        "FAIL release: .github/workflows/release.yml has a defaults: key on line "

    static func workflow(_ name: String) throws -> String {
        try String(
            contentsOf: Support.root.appendingPathComponent(".github/workflows/\(name)"),
            encoding: .utf8)
    }

    /// The step names of a workflow's job, in order.
    static func stepNames(_ workflow: String) -> [String] {
        let head = "      - name: "
        return workflow.split(separator: "\n").compactMap {
            $0.hasPrefix(head) ? String($0.dropFirst(head.count)) : nil
        }
    }

    /// The text of the step `name`, from its name line up to the next step.
    static func stepText(_ name: String, in workflow: String) throws -> String {
        let start = try #require(workflow.range(of: "      - name: \(name)\n"), "\(name)")
        let rest = workflow[start.upperBound...]
        let end = rest.range(of: "\n      - ")?.lowerBound ?? rest.endIndex
        return String(workflow[start.lowerBound..<end]) + "\n"
    }

    /// The lines of the `run: |` script of the step `name`, with the script's indent taken off.
    static func stepScript(_ name: String, in workflow: String) throws -> [String] {
        let lines = try stepText(name, in: workflow).split(
            separator: "\n", omittingEmptySubsequences: false
        ).map(String.init)
        let run = try #require(lines.firstIndex(of: "        run: |"), "\(name)")
        return lines[(run + 1)...].filter { !$0.isEmpty }.map { String($0.dropFirst(10)) }
    }

    /// The release run installs the formula it packaged, from a local tap, after Package and
    /// before Attest, runs CI's checks on it and removes it, with no permission, secret, action
    /// or condition of its own.
    @Test func theReleaseRunInstallsWhatItBuiltBetweenPackageAndAttest() throws {
        let release = try Self.workflow("release.yml")
        let names = Self.stepNames(release)
        let package = try #require(names.firstIndex(of: "Package"))
        #expect(Array(names[package...]) == ["Package", Self.smokeName, "Attest", "Publish"])
        let step = try Self.stepText(Self.smokeName, in: release)
        #expect(
            step.hasPrefix(
                "      - name: \(Self.smokeName)\n        env:\n"
                    + "          HOMEBREW_NO_AUTO_UPDATE: \"1\"\n"
                    + "          HOMEBREW_NO_INSTALL_FROM_API: \"1\"\n        run: |\n"), "\(step)")
        for word in ["uses:", "secrets", "permissions", "token", "if:", "continue-on-error"] {
            #expect(!step.contains(word), "\(word)")
        }
        let script = try Self.stepScript(Self.smokeName, in: release).joined(separator: "\n")
        let checks = try Self.stepScript(
            "Check the installed tool", in: try Self.workflow("ci.yml"))
        #expect(checks.count == 6)
        let order =
            [
                "Expected one tool archive in build/release.", "brew tap-new --no-git local/ab",
                "brew trust --formula local/ab/agent-balancer",
                "brew install local/ab/agent-balancer",
            ] + checks + ["brew uninstall local/ab/agent-balancer"]
        let miss = ReadmeTests.outOfOrder(order, in: script)
        #expect(miss == nil, "\(miss ?? "")")
    }

    /// A change that would let a release attest, publish and tag a formula it never installed.
    enum SmokeBreak: String, CaseIterable, Sendable {
        case removed, afterAttest, beforePackage, noFileURL, noInstall, noTest, noUninstall
        case skipped, mayFail, endsEarly, attestAlways, attestMayFail
        case stepShell, workflowDefaults, jobDefaults

        var setsDefaults: Bool { self == .workflowDefaults || self == .jobDefaults }
    }

    static func broken(_ workflow: String, by change: SmokeBreak) throws -> String {
        let step = try stepText(smokeName, in: workflow)
        let without = workflow.replacingOccurrences(of: step, with: "")
        let name = "      - name: \(smokeName)\n"
        let install = "          brew install local/ab/agent-balancer\n"
        let attest = "      - name: Attest\n"
        func replaced(_ line: String, by text: String) -> String {
            #expect(workflow.components(separatedBy: line).count == 2, "\(line)")
            return workflow.replacingOccurrences(of: line, with: text)
        }
        func cut(_ line: String) -> String { replaced(line, by: "") }
        switch change {
        case .removed: return without
        case .afterAttest:
            return without.replacingOccurrences(
                of: "      - name: Publish\n", with: step + "      - name: Publish\n")
        case .beforePackage:
            return without.replacingOccurrences(
                of: "      - name: Package\n", with: step + "      - name: Package\n")
        case .noFileURL: return workflow.replacingOccurrences(of: "file://", with: "")
        case .noInstall: return cut(install)
        case .noTest: return cut("          brew test local/ab/agent-balancer\n")
        case .noUninstall: return cut("          brew uninstall local/ab/agent-balancer\n")
        case .skipped:
            return workflow.replacingOccurrences(of: name, with: name + "        if: false\n")
        case .mayFail:
            return workflow.replacingOccurrences(
                of: name, with: name + "        continue-on-error: true\n")
        case .endsEarly: return replaced(install, by: "          exit 0\n" + install)
        case .attestAlways: return replaced(attest, by: attest + "        if: always()\n")
        case .attestMayFail:
            return replaced(attest, by: attest + "        continue-on-error: true\n")
        // A shell of its own runs the script without the stop on error.
        case .stepShell:
            return workflow.replacingOccurrences(of: name, with: name + "        shell: bash {0}\n")
        case .workflowDefaults:
            return replaced(
                "\njobs:\n",
                by: "\ndefaults:\n  run:\n    shell: bash {0}\n\njobs:\n")
        case .jobDefaults:
            return replaced(
                "    steps:\n",
                by: "    defaults:\n      run:\n        shell: bash {0}\n    steps:\n")
        }
    }

    @Test(arguments: SmokeBreak.allCases)
    func aReleaseRunThatCouldAttestWhatItNeverInstalledFails(change: SmokeBreak) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent(".github/workflows/release.yml")
        let text = try String(contentsOf: url, encoding: .utf8)
        let changed = try Self.broken(text, by: change)
        #expect(changed != text)
        try changed.write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        // The install step is in its place when only a defaults: key is refused.
        #expect(printed.contains(Self.smokeRefusal) != change.setsDefaults, "\(printed)")
        #expect(printed.contains(Self.defaultsRefusal) == change.setsDefaults, "\(printed)")
    }

    /// A tail such as `|| true` on any command of the install step lets that command fail and the
    /// run go on to attest, so the check matches each command line whole.
    @Test func aTailOnAnyCommandOfTheInstallStepFails() throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent(".github/workflows/release.yml")
        let text = try String(contentsOf: url, encoding: .utf8)
        let step = try Self.stepText(Self.smokeName, in: text)
        let lines = step.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let run = try #require(lines.firstIndex(of: "        run: |"))
        let commands = lines.indices.filter { index in
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            return index > run && !line.isEmpty && !line.hasPrefix("#")
        }
        for line in [
            "          brew install local/ab/agent-balancer",
            "          brew test local/ab/agent-balancer",
            "          test ! -e \"$HOME/.agent-balancer\"",
        ] {
            #expect(commands.contains { lines[$0] == line }, "\(line)")
        }
        for index in commands {
            var changed = lines
            changed[index] += " || true"
            try text.replacingOccurrences(of: step, with: changed.joined(separator: "\n"))
                .write(to: url, atomically: true, encoding: .utf8)
            let out = try Self.runCheck(in: root)
            let printed = String(decoding: out.stderr, as: UTF8.self)
            #expect(out.status == 1, "\(lines[index]): \(printed)")
            #expect(printed.contains(Self.smokeRefusal), "\(lines[index]): \(printed)")
        }
    }

    // MARK: The release workflow's SHA lines, inputs and tag check

    static let releaseFile = "FAIL release: .github/workflows/release.yml"
    static let shaLine = "          SHA: ${{ github.sha }}\n"

    /// One change to the release workflow that a copy of it with that change used to pass.
    enum WorkflowBreak: String, CaseIterable, Sendable {
        case requireNoSHA, requireRefName, inputsNoSHA, inputsRefName, publishNoSHA, publishRefName
        case draft, secondCreateStep, secondCreateInPublish
        case inputsIf, inputsContinue, inputsAfterPackage, inputsWrapped
        case swappedArguments, noPrereleaseEnv, noPrereleaseFlag
        case packageWithoutVersion, packageEnvVersion
        case noTagListAfterCreate, originMessageNamesNoTag

        var refusal: String {
            func lacks(_ step: String, _ line: String) -> String {
                "FAIL release: the \(step) step of .github/workflows/release.yml lacks the line: \(line)"
            }
            func keeps(_ step: String) -> String {
                "FAIL release: the \(step) step of .github/workflows/release.yml must keep its commands, whole and in order"
            }
            let sha = "SHA: ${{ github.sha }}"
            switch self {
            case .requireNoSHA, .requireRefName: return lacks("Require a commit on main", sha)
            case .inputsNoSHA, .inputsRefName: return lacks("Check the inputs", sha)
            case .publishNoSHA, .publishRefName: return lacks("Publish", sha)
            case .draft:
                return "FAIL release: .github/workflows/release.yml passes --draft on line "
            case .secondCreateStep, .secondCreateInPublish:
                return
                    "FAIL release: .github/workflows/release.yml runs gh release create more than once, on line "
            case .inputsIf, .inputsContinue:
                return
                    "FAIL release: the Check the inputs step of .github/workflows/release.yml has an if:, continue-on-error: or shell: key"
            case .inputsAfterPackage:
                return
                    "FAIL release: the Check the inputs step of .github/workflows/release.yml must come before the Package step"
            case .inputsWrapped, .swappedArguments: return keeps("Check the inputs")
            case .noPrereleaseEnv: return lacks("Publish", "PRERELEASE: ${{ inputs.prerelease }}")
            case .noPrereleaseFlag: return keeps("Publish")
            case .packageWithoutVersion: return keeps("Package")
            case .packageEnvVersion: return lacks("Package", "VERSION: ${{ inputs.version }}")
            case .noTagListAfterCreate:
                return
                    "the Publish step of .github/workflows/release.yml lacks, after gh release create, the tag check line: if ! tag_refs="
            case .originMessageNamesNoTag:
                return
                    "the Check the inputs step of .github/workflows/release.yml lacks the tag check line: echo"
            }
        }
    }

    static func broken(_ workflow: String, by change: WorkflowBreak) throws -> String {
        // The last step of the file already ends in a line end, which stepText adds again.
        func whole(_ name: String) throws -> String {
            let step = try stepText(name, in: workflow)
            return workflow.contains(step) ? step : String(step.dropLast())
        }
        func inStep(_ name: String, _ from: String, _ to: String) throws -> String {
            let step = try whole(name)
            #expect(step.components(separatedBy: from).count == 2, "\(name): \(from)")
            return workflow.replacingOccurrences(
                of: step, with: step.replacingOccurrences(of: from, with: to))
        }
        let ref = "          SHA: ${{ github.ref_name }}\n"
        let create = "      - name: Publish\n"
        let again =
            "      - name: Again\n        run: gh release create \"v$VERSION\" --target \"$SHA\"\n"
        switch change {
        case .requireNoSHA: return try inStep("Require a commit on main", shaLine, "")
        case .requireRefName: return try inStep("Require a commit on main", shaLine, ref)
        case .inputsNoSHA: return try inStep("Check the inputs", shaLine, "")
        case .inputsRefName: return try inStep("Check the inputs", shaLine, ref)
        case .publishNoSHA: return try inStep("Publish", shaLine, "")
        case .publishRefName: return try inStep("Publish", shaLine, ref)
        case .draft: return try inStep("Publish", "--target \"$SHA\"", "--draft --target \"$SHA\"")
        case .secondCreateStep:
            return workflow.replacingOccurrences(of: create, with: again + create)
        case .secondCreateInPublish:
            return try inStep(
                "Publish", "            build/release/agent-balancer.rb\n",
                "            build/release/agent-balancer.rb\n          gh release create \"v$VERSION\" --target \"$SHA\"\n"
            )
        case .inputsIf:
            return try inStep(
                "Check the inputs", "        env:\n", "        if: ${{ false }}\n        env:\n")
        case .inputsContinue:
            return try inStep(
                "Check the inputs", "        env:\n",
                "        continue-on-error: true\n        env:\n")
        case .inputsAfterPackage:
            let step = try stepText("Check the inputs", in: workflow)
            let next = "      - name: Install the release formula from a local tap\n"
            return workflow.replacingOccurrences(of: step, with: "")
                .replacingOccurrences(of: next, with: step + next)
        case .inputsWrapped:
            return try inStep(
                "Check the inputs", "          scripts/release-notes.sh \"$VERSION\" >/dev/null\n",
                "          if false; then\n          scripts/release-notes.sh \"$VERSION\" >/dev/null\n          fi\n"
            )
        case .swappedArguments:
            return try inStep(
                "Check the inputs", "check \"$VERSION\" \"$PRERELEASE\"",
                "check \"$PRERELEASE\" \"$VERSION\"")
        case .noPrereleaseEnv:
            return try inStep(
                "Publish", "          PRERELEASE: ${{ inputs.prerelease }}\n", "")
        case .noPrereleaseFlag:
            return try inStep(
                "Publish", "if [ \"$PRERELEASE\" = \"true\" ]; then flag=(--prerelease); fi",
                "if [ \"$PRERELEASE\" = \"false\" ]; then flag=(--prerelease); fi")
        case .packageWithoutVersion:
            return try inStep("Package", " --version \"$VERSION\"", "")
        case .packageEnvVersion:
            return try inStep(
                "Package", "VERSION: ${{ inputs.version }}", "VERSION: ${{ github.ref_name }}")
        case .noTagListAfterCreate:
            let step = try whole("Publish")
            let cut = try #require(step.range(of: "build/release/agent-balancer.rb\n"))
            return workflow.replacingOccurrences(
                of: step, with: String(step[..<cut.upperBound]))
        case .originMessageNamesNoTag:
            return try inStep(
                "Check the inputs", "Could not list the tags on origin for v$VERSION.",
                "Could not list the tags on origin.")
        }
    }

    @Test(arguments: WorkflowBreak.allCases)
    func aReleaseWorkflowThatCouldPublishOnAnotherCommitOrWithOtherInputsFails(
        change: WorkflowBreak
    ) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent(".github/workflows/release.yml")
        let text = try String(contentsOf: url, encoding: .utf8)
        let changed = try Self.broken(text, by: change)
        #expect(changed != text)
        try changed.write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(printed.contains(change.refusal), "\(change.refusal)\n\(printed)")
    }

    /// A work folder whose `origin` is a local bare repository. v1.2.3 is annotated on origin at
    /// the first commit when `tagged` is set; `head` is the second commit, the one a run builds.
    struct TagOrigin {
        var work: URL
        var first: String
        var head: String
    }

    static func tagOrigin(tagged: Bool) throws -> TagOrigin {
        let dir = try Support.makeTempDir()
        let work = dir.appendingPathComponent("work")
        let bare = dir.appendingPathComponent("origin.git")
        let env = [
            "PATH": "/usr/bin:/bin", "HOME": dir.path, "GIT_AUTHOR_NAME": "Example",
            "GIT_AUTHOR_EMAIL": "ci@example.com", "GIT_COMMITTER_NAME": "Example",
            "GIT_COMMITTER_EMAIL": "ci@example.com", "GIT_CONFIG_NOSYSTEM": "1",
        ]
        func git(_ args: [String], in folder: URL) throws -> String {
            let out = try Support.run(
                URL(fileURLWithPath: "/usr/bin/git"), ["-C", folder.path] + args, env: env)
            #expect(out.status == 0, "\(args): \(String(decoding: out.stderr, as: UTF8.self))")
            return String(decoding: out.stdout, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        _ = try git(["init", "-q", "--bare"], in: bare)
        _ = try git(["init", "-q"], in: work)
        _ = try git(["remote", "add", "origin", bare.path], in: work)
        _ = try git(["commit", "-q", "--allow-empty", "-m", "first"], in: work)
        let first = try git(["rev-parse", "HEAD"], in: work)
        _ = try git(["commit", "-q", "--allow-empty", "-m", "second"], in: work)
        let head = try git(["rev-parse", "HEAD"], in: work)
        if tagged {
            _ = try git(["tag", "-a", "-m", "tag", "v1.2.3", first], in: work)
            _ = try git(["push", "-q", "origin", "v1.2.3"], in: work)
        }
        return TagOrigin(work: work, first: first, head: head)
    }

    /// The `which`th tag check of the step `name`, as run by the workflow: nine lines from its
    /// `if ! tag_refs=` line to the `fi` of its last test, run in bash with `-e`.
    static func runTagCheck(
        step name: String, which: Int, origin: TagOrigin, sha: String, origins: String? = nil
    ) throws -> Support.Output {
        let lines = try stepScript(name, in: workflow("release.yml"))
        let starts = lines.indices.filter { lines[$0].hasPrefix("if ! tag_refs=") }
        let start = try #require(starts.indices.contains(which) ? starts[which] : nil, "\(name)")
        let block = Array(lines[start..<(start + 9)])
        #expect(block.last == "fi", "\(block)")
        if let origins {
            _ = try Support.run(
                URL(fileURLWithPath: "/usr/bin/git"),
                ["-C", origin.work.path, "remote", "set-url", "origin", origins],
                env: ["PATH": "/usr/bin:/bin", "HOME": origin.work.path])
        }
        return try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            [
                "-e", "-c", "cd \"$1\" || exit 9\n" + block.joined(separator: "\n"), "bash",
                origin.work.path,
            ],
            env: [
                "PATH": "/usr/bin:/bin", "HOME": origin.work.path, "VERSION": "1.2.3",
                "SHA": sha,
            ])
    }

    static func stderrText(_ out: Support.Output) -> String {
        String(decoding: out.stderr, as: UTF8.self)
    }

    /// The tag check of the Check the inputs step and the one before the create in the Publish
    /// step stop a run when the tag exists on origin at another commit, and pass otherwise.
    @Test(arguments: [("Check the inputs", 0), ("Publish", 0)])
    func theTagCheckBeforeTheCreateRefusesATagAtAnotherCommit(step: String, which: Int) throws {
        let tagged = try Self.tagOrigin(tagged: true)
        defer { try? FileManager.default.removeItem(at: tagged.work.deletingLastPathComponent()) }
        let refused = try Self.runTagCheck(
            step: step, which: which, origin: tagged, sha: tagged.head)
        #expect(refused.status == 1, "\(Self.stderrText(refused))")
        #expect(
            Self.stderrText(refused)
                == "Tag v1.2.3 already exists on origin at \(tagged.first), not at \(tagged.head), the commit this run builds.\n"
        )
        let same = try Self.runTagCheck(
            step: step, which: which, origin: tagged, sha: tagged.first)
        #expect(same.status == 0, "\(Self.stderrText(same))")
        let free = try Self.tagOrigin(tagged: false)
        defer { try? FileManager.default.removeItem(at: free.work.deletingLastPathComponent()) }
        let none = try Self.runTagCheck(step: step, which: which, origin: free, sha: free.head)
        #expect(none.status == 0, "\(Self.stderrText(none))")
        let gone = try Self.runTagCheck(
            step: step, which: which, origin: free, sha: free.head,
            origins: free.work.appendingPathComponent("nowhere").path)
        #expect(gone.status == 1)
        #expect(Self.stderrText(gone).contains("Could not list the tags on origin for v1.2.3.\n"))
    }

    /// After the create, the Publish step lists the tags again and fails, naming the tag, unless
    /// v<version> is on origin at the commit the run built.
    @Test func theTagCheckAfterTheCreateNamesATagThatNamesAnotherCommit() throws {
        let tagged = try Self.tagOrigin(tagged: true)
        defer { try? FileManager.default.removeItem(at: tagged.work.deletingLastPathComponent()) }
        let other = try Self.runTagCheck(
            step: "Publish", which: 1, origin: tagged, sha: tagged.head)
        #expect(other.status == 1, "\(Self.stderrText(other))")
        #expect(
            Self.stderrText(other).contains(
                "tag v1.2.3 is on origin at '\(tagged.first)', not at \(tagged.head)"))
        let mine = try Self.runTagCheck(
            step: "Publish", which: 1, origin: tagged, sha: tagged.first)
        #expect(mine.status == 0, "\(Self.stderrText(mine))")
        let free = try Self.tagOrigin(tagged: false)
        defer { try? FileManager.default.removeItem(at: free.work.deletingLastPathComponent()) }
        let missing = try Self.runTagCheck(
            step: "Publish", which: 1, origin: free, sha: free.head)
        #expect(missing.status == 1)
        #expect(Self.stderrText(missing).contains("tag v1.2.3 is on origin at ''"))
        let gone = try Self.runTagCheck(
            step: "Publish", which: 1, origin: free, sha: free.head,
            origins: free.work.appendingPathComponent("nowhere").path)
        #expect(gone.status == 1)
        #expect(Self.stderrText(gone).contains("Could not list the tags on origin for v1.2.3.\n"))
    }

    @Test func theReadmeSaysTheAppIsNotNotarizedInItsInstallStep() throws {
        let readme = try String(
            contentsOf: Support.root.appendingPathComponent("README.md"), encoding: .utf8)
        let step = try ReadmeTests.section("Quick start", of: readme)
        #expect(ReadmeTests.flat(step).contains("The app is not notarized"))
    }

    // MARK: What a dry run printed and made

    /// One change to the files that a dry run made, or to the lines it printed.
    enum MadeChange: String, CaseIterable, Sendable {
        case none, zipRenamedEverywhere, zipNamePrintedOnly, appRenamed, archiveRenamed
        case sumsRenamed, formulaRenamed, noSkill, wrongFolder, looseFile
        case sumsWrongHash, sumsLacksTheZip, formulaURL, formulaVersion, formulaSha, formulaHomepage
        case appleDoubleInArchive, appleDoubleInZip, archiveOwner, builderPathInProgram
        case formulaHeaderSaysTemplate

        var refusal: String? {
            let version = "1.2.3"
            switch self {
            case .none: return nil
            case .zipRenamedEverywhere:
                return "the dry run printed Bar.zip, which the README quick start does not name"
            case .zipNamePrintedOnly: return "the dry run printed Bar.zip, which is not in "
            case .appRenamed:
                return "the zip holds Other.app, which the README quick start does not name"
            case .archiveRenamed:
                return
                    "the dry run printed agent-balancer-1.2.3-arm.tar.gz, which docs/RELEASING.md does not name as agent-balancer-<version>-arm.tar.gz"
            case .sumsRenamed:
                return "the dry run printed CHECKSUMS, which docs/RELEASING.md does not name"
            case .formulaRenamed:
                return "the dry run printed other.rb, which docs/RELEASING.md does not name"
            case .noSkill:
                return
                    "the archive agent-balancer-\(version)-arm64.tar.gz lacks agent-balancer-\(version)-arm64/skill/agent-balancer/SKILL.md"
            case .wrongFolder, .looseFile:
                return
                    "the archive agent-balancer-\(version)-arm64.tar.gz holds an entry outside the folder agent-balancer-\(version)-arm64: "
            case .sumsWrongHash: return "SHA256SUMS does not hold the line: "
            case .sumsLacksTheZip: return "SHA256SUMS must hold exactly two lines"
            case .formulaURL: return "the formula's url is "
            case .formulaVersion: return "the formula's version is "
            case .formulaSha: return "the formula's sha256 is "
            case .formulaHomepage: return "the formula's homepage is "
            case .appleDoubleInArchive:
                return
                    "the archive agent-balancer-\(version)-arm64.tar.gz holds the AppleDouble file "
            case .appleDoubleInZip:
                return "the zip AgentBalancerBar.zip holds the AppleDouble file "
            case .archiveOwner:
                return
                    "the archive agent-balancer-\(version)-arm64.tar.gz holds entries owned by someone other than root:wheel"
            case .builderPathInProgram:
                return
                    "the program agent-balancer in agent-balancer-\(version)-arm64.tar.gz names a user folder of the builder"
            case .formulaHeaderSaysTemplate:
                return "the formula agent-balancer.rb says it is a template"
            }
        }
    }

    /// Makes the files that `package-release.sh --dry-run` makes, with fake contents, in a new
    /// folder, and the lines the script prints for them, by running the script's own closing lines.
    /// Returns the copy of the checked files, the folder and the file of printed lines.
    static func dryRun(_ change: MadeChange) throws -> (root: URL, out: URL, printed: URL) {
        let root = try Support.makeTempDir()
        try copy(to: root)
        let out = root.appendingPathComponent("made")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let version = "1.2.3"
        var zip = "AgentBalancerBar.zip"
        var app = "AgentBalancerBar.app"
        var arch = "arm64"
        var folder: String?
        var loose = false
        var noSkill = false
        var tarOwner = "--uid 0 --gid 0 --uname root --gname wheel"
        var archiveDouble = false
        var zipDouble = false
        var program = ""
        switch change {
        case .archiveOwner: tarOwner = ""
        case .appleDoubleInArchive: archiveDouble = true
        case .appleDoubleInZip: zipDouble = true
        case .builderPathInProgram:
            program = try programWithBuilderPath(in: out.deletingLastPathComponent()).path
        case .zipRenamedEverywhere: zip = "Bar.zip"
        case .appRenamed: app = "Other.app"
        case .archiveRenamed: arch = "arm"
        case .noSkill: noSkill = true
        case .wrongFolder: folder = "tool-\(version)"
        case .looseFile: loose = true
        default: break
        }
        let cli = "agent-balancer-\(version)-\(arch)"
        let archive = "\(cli).tar.gz"
        let build = [
            "set -euo pipefail",
            "out=\"$1\"; stage=\"$(mktemp -d)\"; dir=\"$stage/$2\"",
            "mkdir -p \"$dir/bin\" \"$dir/skill/agent-balancer\" \"$stage/zip/$5/Contents\"",
            "if [ -n \"$8\" ]; then cp \"$8\" \"$dir/bin/agent-balancer\"; else echo tool > \"$dir/bin/agent-balancer\"; fi",
            archiveDouble ? "xattr -w com.example.mark 1 \"$dir/bin/agent-balancer\"" : "true",
            noSkill ? "true" : "echo skill > \"$dir/skill/agent-balancer/SKILL.md\"",
            loose ? "echo x > \"$stage/loose.txt\"" : "true",
            "\(archiveDouble ? "" : "COPYFILE_DISABLE=1 ")tar \(archiveDouble ? "" : "--no-xattrs ")$7 -czf \"$out/$3\" -C \"$stage\""
                + " $(ls \"$stage\" | /usr/bin/grep -v '^zip$')",
            "echo plist > \"$stage/zip/$5/Contents/Info.plist\"",
            zipDouble ? "echo x > \"$stage/zip/$5/Contents/._Info.plist\"" : "true",
            "(cd \"$stage/zip\" && ditto -c -k --keepParent --norsrc --noextattr \"$5\" \"$out/$4\")",
            "(cd \"$out\" && shasum -a 256 \"$3\" \"$4\" > SHA256SUMS)",
            "sha=\"$(awk -v f=\"$3\" '$2 == f { print $1 }' \"$out/SHA256SUMS\")\"",
            "sed -e 's|@OWNER@|example|g' -e \"s|@URL@|file://$out/$3|g\" -e 's|@VERSION@|1.2.3|g'"
                + " -e \"s|@SHA256@|$sha|g\" \"$6\" > \"$out/agent-balancer.rb\"",
            "rm -rf \"$stage\"",
        ].joined(separator: "\n")
        let made = try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            [
                "-c", build, "make", out.path, folder ?? cli, archive, zip, app,
                root.appendingPathComponent("packaging/agent-balancer.rb").path, tarOwner, program,
            ], env: ["PATH": "/usr/bin:/bin"])
        #expect(made.status == 0, "\(String(decoding: made.stderr, as: UTF8.self))")
        let lines = try packagingText()
        let first = try #require(
            lines.firstIndex { $0.hasPrefix("echo \"package-release: $VERSION\"") })
        let harness =
            [
                #"OUT="$1" VERSION="$2" BASE_URL="file://$1" DRY=1 CLI_ARCHIVE="$3" APP_ZIP="$4""#,
                #"SHA="$(awk -v f="$CLI_ARCHIVE" '$2 == f { print $1 }' "$OUT/SHA256SUMS")""#,
            ] + lines[first...]
        let run = try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            ["-c", harness.joined(separator: "\n"), "print", out.path, version, archive, zip],
            env: ["PATH": "/usr/bin:/bin"])
        #expect(run.status == 0, "\(String(decoding: run.stderr, as: UTF8.self))")
        var printed = String(decoding: run.stdout, as: UTF8.self)
        let fm = FileManager.default
        func edit(_ name: String, _ change: (String) -> String) throws {
            let url = out.appendingPathComponent(name)
            try change(String(contentsOf: url, encoding: .utf8))
                .write(to: url, atomically: true, encoding: .utf8)
        }
        func rename(_ old: String, _ new: String) throws {
            try fm.moveItem(
                at: out.appendingPathComponent(old), to: out.appendingPathComponent(new))
            printed = printed.replacingOccurrences(of: old, with: new)
        }
        switch change {
        case .zipNamePrintedOnly:
            printed = printed.replacingOccurrences(of: zip, with: "Bar.zip")
        case .sumsRenamed: try rename("SHA256SUMS", "CHECKSUMS")
        case .formulaRenamed: try rename("agent-balancer.rb", "other.rb")
        case .sumsWrongHash:
            try edit("SHA256SUMS") {
                $0.hasPrefix("0") ? "1" + $0.dropFirst() : "0" + $0.dropFirst()
            }
        case .sumsLacksTheZip:
            try edit("SHA256SUMS") { String($0.split(separator: "\n")[0]) + "\n" }
        case .formulaURL:
            try edit("agent-balancer.rb") {
                $0.replacingOccurrences(of: ".tar.gz\"", with: ".tgz\"")
            }
        case .formulaVersion:
            try edit("agent-balancer.rb") {
                $0.replacingOccurrences(of: "version \"1.2.3\"", with: "version \"1.2.4\"")
            }
        case .formulaSha:
            try edit("agent-balancer.rb") {
                $0.replacingOccurrences(
                    of: "sha256 \"", with: "sha256 \"0000")
            }
        case .formulaHomepage:
            try edit("agent-balancer.rb") {
                $0.replacingOccurrences(of: "github.com/example/", with: "github.com/someone/")
            }
        case .formulaHeaderSaysTemplate:
            try edit("agent-balancer.rb") { "# Template for the tap formula.\n" + $0 }
        default: break
        }
        let file = root.appendingPathComponent("dry-run.txt")
        try printed.write(to: file, atomically: true, encoding: .utf8)
        return (root, out, file)
    }

    /// The check on what a dry run printed and made fails for each change, with a message that
    /// names it, and passes on files that agree with the README, the guide and the workflow.
    @Test(arguments: MadeChange.allCases)
    func aDryRunWhoseNamesOrFilesDriftFailsTheMadeCheck(change: MadeChange) throws {
        let made = try Self.dryRun(change)
        defer { try? FileManager.default.removeItem(at: made.root) }
        let out = try Support.run(
            made.root.appendingPathComponent("scripts/check-release.sh"),
            ["--made", made.printed.path, made.out.path, "--owner", "example", made.root.path],
            env: ["PATH": "/usr/bin:/bin"])
        let printed = String(decoding: out.stderr, as: UTF8.self)
        guard let refusal = change.refusal else {
            #expect(out.status == 0, "\(printed)")
            #expect(String(decoding: out.stdout, as: UTF8.self) == "check-release: ok\n")
            return
        }
        #expect(out.status == 1, "\(printed)")
        #expect(printed.contains("FAIL release: " + refusal), "\(refusal)\n\(printed)")
    }

    @Test func theCIJobRunsTheMadeCheckOnTheLinesTheDryRunPrinted() throws {
        let ci = try Self.workflow("ci.yml")
        let package = try Self.stepScript("Package the release files", in: ci)
        #expect(
            package == [
                "scripts/package-release.sh --dry-run > \"$RUNNER_TEMP/dry-run.txt\" || {",
                "  cat \"$RUNNER_TEMP/dry-run.txt\"",
                "  exit 1",
                "}",
                "cat \"$RUNNER_TEMP/dry-run.txt\"",
            ])
        let check = try Self.stepText("Check the files the dry run made", in: ci)
        #expect(
            check.hasSuffix(
                "        env:\n          OWNER: ${{ github.repository_owner }}\n"
                    + "        run: scripts/check-release.sh --made \"$RUNNER_TEMP/dry-run.txt\""
                    + " build/release --owner \"$OWNER\"\n"), "\(check)")
        let names = Self.stepNames(ci)
        let at = try #require(names.firstIndex(of: "Package the release files"))
        #expect(names[at + 1] == "Check the files the dry run made")
    }

    // MARK: The pinned gitleaks and the resolved dependency

    static func scriptText(_ name: String) throws -> String {
        try String(contentsOf: script(name), encoding: .utf8)
    }

    /// Every `swift build` and `swift test` of the check, app build and packaging scripts forces
    /// the resolved versions, so a missing or stale Package.resolved fails the run.
    @Test(arguments: ["check.sh", "build-app.sh", "package-release.sh"])
    func everySwiftBuildAndTestForcesTheResolvedVersions(name: String) throws {
        let lines = try Self.scriptText(name).split(separator: "\n").map(String.init)
        let swift = lines.filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
                && $0.range(of: #"swift (build|test)\b"#, options: .regularExpression) != nil
        }
        #expect(!swift.isEmpty, "\(name)")
        for line in swift {
            #expect(line.contains("--force-resolved-versions"), "\(name): \(line)")
        }
    }

    @Test func theCheckPrintsTheVersionOfTheGitleaksItRuns() throws {
        let text = try Self.scriptText("check.sh")
        let secrets = try #require(text.range(of: "step \"secrets\"")).upperBound
        #expect(text[secrets...].contains("gitleaks version"))
    }

    @Test(arguments: ["ci.yml", "release.yml"])
    func theWorkflowsInstallGitleaksFromThePinnedScript(file: String) throws {
        let text = try Self.workflow(file)
        #expect(!text.contains("brew install gitleaks"), "\(file)")
        let step = try Self.stepText("Install gitleaks", in: text)
        #expect(
            step == "      - name: Install gitleaks\n        run: scripts/install-gitleaks.sh\n\n"
                || step
                    == "      - name: Install gitleaks\n        run: scripts/install-gitleaks.sh\n",
            "\(step)")
        for word in ["env:", "if:", "continue-on-error", "secrets", "shell:"] {
            #expect(!step.contains(word), "\(file): \(word)")
        }
    }

    /// The install script run in a new folder with its two values set, a fake `curl` that copies
    /// `fixture` to the path named by --output, and the log of the url it was asked for.
    struct GitleaksRun {
        var status: Int32
        var stderr: String
        var urls: String
        var path: String
        var tool: Bool
    }

    static func installGitleaks(
        version: String, sha: String?, tarballOf tool: String = "#!/bin/sh\necho 8.99.0\n"
    ) throws -> GitleaksRun {
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let bin = dir.appendingPathComponent("bin")
        let temp = dir.appendingPathComponent("temp")
        let stage = dir.appendingPathComponent("stage")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        let gitleaks = stage.appendingPathComponent("gitleaks")
        try tool.write(to: gitleaks, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gitleaks.path)
        let tarball = dir.appendingPathComponent("fixture.tar.gz")
        let made = try Support.run(
            URL(fileURLWithPath: "/usr/bin/tar"),
            ["-czf", tarball.path, "-C", stage.path, "gitleaks"], env: ["PATH": "/usr/bin:/bin"])
        #expect(made.status == 0)
        let real = try shasum(of: tarball)
        let log = dir.appendingPathComponent("curl.log")
        let curl = bin.appendingPathComponent("curl")
        try [
            "#!/bin/sh", "while [ $# -gt 0 ]; do",
            "  case \"$1\" in --output) out=\"$2\"; shift ;; http*) echo \"$1\" >> \"\(log.path)\" ;; esac",
            "  shift", "done", "cp \"\(tarball.path)\" \"$out\"",
        ].joined(separator: "\n").write(to: curl, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: curl.path)
        let source = try scriptText("install-gitleaks.sh")
        let copy = dir.appendingPathComponent("install-gitleaks.sh")
        try Self.settingGitleaksValues(of: source, version: version, sha: sha ?? real)
            .write(to: copy, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
        let pathFile = dir.appendingPathComponent("github-path")
        let out = try Support.run(
            copy, [],
            env: [
                "PATH": "\(bin.path):/usr/bin:/bin", "RUNNER_TEMP": temp.path,
                "GITHUB_PATH": pathFile.path, "HOME": dir.path,
            ])
        return GitleaksRun(
            status: out.status, stderr: String(decoding: out.stderr, as: UTF8.self),
            urls: (try? String(contentsOf: log, encoding: .utf8)) ?? "",
            path: ((try? String(contentsOf: pathFile, encoding: .utf8)) ?? "")
                .replacingOccurrences(of: temp.path, with: "<temp>"),
            tool: fm.isExecutableFile(atPath: temp.appendingPathComponent("gitleaks/gitleaks").path)
        )
    }

    static func shasum(of file: URL) throws -> String {
        let out = try Support.run(
            URL(fileURLWithPath: "/usr/bin/shasum"), ["-a", "256", file.path],
            env: ["PATH": "/usr/bin:/bin"])
        return String(decoding: out.stdout, as: UTF8.self).split(separator: " ").map(String.init)[0]
    }

    /// The script with its two pinned values set to the given ones, each on its own line as in the
    /// file.
    static func settingGitleaksValues(of source: String, version: String, sha: String) throws
        -> String
    {
        var text = source
        for (name, value) in [("GITLEAKS_VERSION", version), ("GITLEAKS_SHA256", sha)] {
            let lines = text.components(separatedBy: "\n").filter { $0.hasPrefix("\(name)=\"") }
            try #require(lines.count == 1, "\(name) is set on one line")
            text = text.replacingOccurrences(of: lines[0], with: "\(name)=\"\(value)\"")
        }
        return text
    }

    @Test func theInstallScriptPinsAVersionAndAChecksumOfTheRightShape() throws {
        let source = try Self.scriptText("install-gitleaks.sh")
        func value(_ name: String) -> String {
            let line = source.components(separatedBy: "\n").first { $0.hasPrefix("\(name)=\"") }
            return (line ?? "").dropFirst(name.count + 2).dropLast().description
        }
        let version = value("GITLEAKS_VERSION")
        let sha = value("GITLEAKS_SHA256")
        #expect(
            version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
            "the version is \(version)")
        #expect(
            sha.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
            "the checksum is \(sha)")
    }

    @Test func theInstallScriptRefusesEmptyValuesBeforeItDownloadsAnything() throws {
        let source = try Self.settingGitleaksValues(
            of: try Self.scriptText("install-gitleaks.sh"), version: "", sha: "")
        let fm = FileManager.default
        let dir = try Support.makeTempDir()
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("install-gitleaks.sh")
        try source.write(to: copy, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
        let out = try Support.run(
            copy, [], env: ["PATH": "/usr/bin:/bin", "RUNNER_TEMP": dir.path])
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(
            printed.contains(
                "install-gitleaks: GITLEAKS_VERSION and GITLEAKS_SHA256 must both be set in scripts/install-gitleaks.sh"
            ), "\(printed)")
        #expect(!fm.fileExists(atPath: dir.appendingPathComponent("gitleaks").path))
    }

    @Test func theInstallScriptInstallsTheArchiveWhoseChecksumMatches() throws {
        let run = try Self.installGitleaks(version: "8.99.0", sha: nil)
        #expect(run.status == 0, "\(run.stderr)")
        #expect(
            run.urls
                == "https://github.com/gitleaks/gitleaks/releases/download/v8.99.0/gitleaks_8.99.0_darwin_arm64.tar.gz\n"
        )
        #expect(run.tool)
        #expect(run.path == "<temp>/gitleaks\n")
    }

    @Test func theInstallScriptStopsOnAChecksumThatDoesNotMatch() throws {
        let run = try Self.installGitleaks(
            version: "8.99.0", sha: String(repeating: "0", count: 64))
        #expect(run.status == 1, "\(run.stderr)")
        #expect(
            run.stderr.contains("install-gitleaks: the checksum of the download does not match"))
        #expect(!run.tool)
        #expect(run.path.isEmpty)
    }

    @Test func theInstallScriptStopsWhenTheToolReportsAnotherVersion() throws {
        let run = try Self.installGitleaks(version: "8.98.0", sha: nil)
        #expect(run.status == 1, "\(run.stderr)")
        #expect(run.stderr.contains("install-gitleaks: the tool reports 8.99.0, not 8.98.0"))
        #expect(run.path.isEmpty)
    }

    /// What one run of the install step's script did: its exit status, its errors, each call
    /// the fake `brew` received and the formula it wrote into the tap.
    struct SmokeRun {
        var status: Int32
        var stderr: String
        var calls: [String]
        var tapFormula: String?
    }

    static let fakeBrew = """
        #!/bin/bash
        printf '%s\\n' "$*" >> "$FAKE/calls.log"
        case "$1" in
          tap-new) mkdir -p "$FAKE/tap" ;;
          --repository) echo "$FAKE/tap" ;;
          --prefix) echo "$FAKE/prefix" ;;
          trust) if [ "$2" = --help ]; then [ "$FAKE_TRUST" = 1 ]; exit; fi ;;
          install)
            [ "$FAKE_INSTALL" = ok ] || exit 1
            mkdir -p "$FAKE/prefix/bin" "$FAKE/prefix/share/agent-balancer/skill/agent-balancer"
            printf '#!/bin/bash\\necho 1.0.0\\n' > "$FAKE/prefix/bin/agent-balancer"
            chmod 755 "$FAKE/prefix/bin/agent-balancer"
            : > "$FAKE/prefix/share/agent-balancer/skill/agent-balancer/SKILL.md" ;;
          info) echo 'Run `agent-balancer uninstall` in your own terminal.' ;;
          test | uninstall) ;;
          *) exit 2 ;;
        esac
        """

    /// The formula the Package step writes, from the real template, for version 1.0.0.
    static func packagedFormula() throws -> String {
        try String(
            contentsOf: Support.root.appendingPathComponent("packaging/agent-balancer.rb"),
            encoding: .utf8
        )
        .replacingOccurrences(of: "@OWNER@", with: "example")
        .replacingOccurrences(
            of: "@URL@",
            with: "https://github.com/example/agent-balancer/releases/download/1.0.0/a.tar.gz"
        )
        .replacingOccurrences(of: "@VERSION@", with: "1.0.0")
        .replacingOccurrences(of: "@SHA256@", with: String(repeating: "ab", count: 32))
    }

    /// Runs the install step's script in a checkout `work` whose build/release holds the given
    /// archives and formula, with a fake `brew` first on a PATH that holds no real Homebrew.
    static func runSmoke(
        archives: [String] = ["agent-balancer-1.0.0-arm64.tar.gz"], formula: String? = nil,
        trust: Bool = true, install: Bool = true
    ) throws -> (run: SmokeRun, work: URL, before: [String: Data], after: [String: Data]) {
        let fm = FileManager.default
        let work = try Support.makeTempDir()
        let fake = try Support.makeTempDir()
        defer { try? fm.removeItem(at: fake) }
        let release = work.appendingPathComponent("build/release")
        try fm.createDirectory(at: release, withIntermediateDirectories: true)
        for name in archives {
            try Data("archive \(name)".utf8).write(to: release.appendingPathComponent(name))
        }
        try Data("zip".utf8).write(to: release.appendingPathComponent("AgentBalancerBar.zip"))
        try (formula ?? packagedFormula()).write(
            to: release.appendingPathComponent("agent-balancer.rb"), atomically: true,
            encoding: .utf8)
        func files() throws -> [String: Data] {
            var all: [String: Data] = [:]
            for name in try fm.contentsOfDirectory(atPath: release.path) {
                all[name] = try Data(contentsOf: release.appendingPathComponent(name))
            }
            return all
        }
        let before = try files()
        let bin = fake.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.createDirectory(
            at: fake.appendingPathComponent("home"), withIntermediateDirectories: true)
        try fakeBrew.write(
            to: bin.appendingPathComponent("brew"), atomically: true, encoding: .utf8)
        try fm.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("brew").path)
        let script = try stepScript(smokeName, in: try workflow("release.yml"))
        let out = try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            ["-e", "-c", (["cd \"$1\""] + script).joined(separator: "\n"), "smoke", work.path],
            env: [
                "PATH": "\(bin.path):\(fake.path)/prefix/bin:/usr/bin:/bin",
                "HOME": fake.appendingPathComponent("home").path, "FAKE": fake.path,
                "FAKE_TRUST": trust ? "1" : "0", "FAKE_INSTALL": install ? "ok" : "fail",
            ])
        let calls =
            (try? String(
                contentsOf: fake.appendingPathComponent("calls.log"), encoding: .utf8)) ?? ""
        let run = SmokeRun(
            status: out.status, stderr: String(decoding: out.stderr, as: UTF8.self),
            calls: calls.split(separator: "\n").map(String.init),
            tapFormula: try? String(
                contentsOf: fake.appendingPathComponent("tap/Formula/agent-balancer.rb"),
                encoding: .utf8))
        return (run, work, before, try files())
    }

    static let installCalls = [
        "tap-new --no-git local/ab", "--repository local/ab", "trust --help",
        "trust --formula local/ab/agent-balancer", "install local/ab/agent-balancer", "--prefix",
        "--prefix", "test local/ab/agent-balancer", "info local/ab/agent-balancer",
        "uninstall local/ab/agent-balancer",
    ]

    /// The tap formula is the packaged one with only its url pointed at the archive in
    /// build/release, so Homebrew checks the bytes that ship; the step writes nothing there.
    @Test func theInstallStepPointsOnlyTheURLAtTheArchiveAndWritesNothingInTheBuild() throws {
        let smoke = try Self.runSmoke()
        defer { try? FileManager.default.removeItem(at: smoke.work) }
        #expect(smoke.run.status == 0, "\(smoke.run.stderr)")
        #expect(smoke.run.calls == Self.installCalls)
        let packaged = try Self.packagedFormula().components(separatedBy: "\n")
        let written = try #require(smoke.run.tapFormula).components(separatedBy: "\n")
        let url = try #require(packaged.firstIndex { $0.hasPrefix("  url \"") })
        var want = packaged
        want[url] =
            "  url \"file://\(smoke.work.path)/build/release/agent-balancer-1.0.0-arm64.tar.gz\""
        #expect(written == want)
        #expect(packaged.contains("  sha256 \"\(String(repeating: "ab", count: 32))\""))
        #expect(smoke.after == smoke.before)
    }

    @Test(
        arguments: [
            [], ["agent-balancer-1.0.0-arm64.tar.gz", "agent-balancer-1.0.1-arm64.tar.gz"],
        ] as [[String]])
    func theInstallStepStopsUnlessExactlyOneArchiveIsThere(archives: [String]) throws {
        let smoke = try Self.runSmoke(archives: archives)
        defer { try? FileManager.default.removeItem(at: smoke.work) }
        #expect(smoke.run.status == 1)
        #expect(smoke.run.stderr == "Expected one tool archive in build/release.\n")
        #expect(smoke.run.calls.isEmpty)
        #expect(smoke.after == smoke.before)
    }

    /// A template with no url line, or two, would install something other than the archive.
    @Test(arguments: [0, 2])
    func theInstallStepStopsUnlessExactlyOneLineChanges(urlLines: Int) throws {
        let packaged = try Self.packagedFormula().components(separatedBy: "\n")
        let url = try #require(packaged.firstIndex { $0.hasPrefix("  url \"") })
        var lines = packaged
        if urlLines == 0 { lines.remove(at: url) } else { lines.insert(packaged[url], at: url) }
        let smoke = try Self.runSmoke(formula: lines.joined(separator: "\n"))
        defer { try? FileManager.default.removeItem(at: smoke.work) }
        #expect(smoke.run.status == 1)
        #expect(
            smoke.run.stderr
                == "The tap formula must differ from build/release/agent-balancer.rb in its url line only.\n"
        )
        #expect(smoke.run.calls == ["tap-new --no-git local/ab", "--repository local/ab"])
    }

    /// An older Homebrew without `brew trust` installs without it; a failed install stops the
    /// step before its checks and the removal.
    @Test func theInstallStepTrustsOnlyWhereHomebrewCanAndStopsOnAFailedInstall() throws {
        let untrusted = try Self.runSmoke(trust: false)
        defer { try? FileManager.default.removeItem(at: untrusted.work) }
        #expect(untrusted.run.status == 0, "\(untrusted.run.stderr)")
        #expect(
            untrusted.run.calls
                == Self.installCalls.filter { $0 != "trust --formula local/ab/agent-balancer" })
        let failed = try Self.runSmoke(install: false)
        defer { try? FileManager.default.removeItem(at: failed.work) }
        #expect(failed.run.status != 0)
        #expect(failed.run.calls == Array(Self.installCalls.prefix(5)))
    }

    /// No workflow runs on a push: CI runs on pull requests and by hand, the release by hand.
    @Test func noWorkflowRunsOnAPush() throws {
        let ci = try Self.workflow("ci.yml")
        #expect(ci.contains("\non:\n  pull_request:\n  workflow_dispatch:\n\n"))
        let release = try Self.workflow("release.yml")
        #expect(release.contains("\non:\n  workflow_dispatch:\n    inputs:\n"))
        let folder = Support.root.appendingPathComponent(".github/workflows")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.contains("ci.yml") && files.contains("release.yml"))
        for file in files where file.hasSuffix(".yml") || file.hasSuffix(".yaml") {
            let text = try String(
                contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            #expect(text.contains("\non:\n"), "\(file)")
            #expect(text.firstMatch(of: /(?m)^on:[ \t]*[^ \t\n#]/) == nil, "\(file)")
            #expect(
                text.firstMatch(of: /(?m)^[ \t]*-?[ \t]*["']?push["']?[ \t]*(:|$)/) == nil,
                "\(file)")
        }
    }

    /// The release guide, the contributing guide and the architecture say which runs cover
    /// `main` and the release.
    @Test func theDocsSayWhichRunsCoverMainAndTheRelease() throws {
        let runs =
            "CI runs on every pull request and by hand (Run workflow); a push to `main` starts no"
            + " run, and the release run repeats the full check before it packages anything."
        let check = ReadmeTests.flat(
            try ReadmeTests.section("Check the files locally", of: Self.releasingGuide()))
        #expect(check.contains(runs))
        let contributing = ReadmeTests.flat(
            try String(
                contentsOf: Support.root.appendingPathComponent("CONTRIBUTING.md"), encoding: .utf8
            ))
        #expect(contributing.contains(runs))
        let cut = ReadmeTests.flat(
            try ReadmeTests.section("Cut a release", of: Self.releasingGuide()))
        #expect(
            cut.contains(
                "Before it attests anything, the run installs the formula it built from a local tap, pointed at the archive it will publish, runs `brew test` and removes it. When that fails, the run stops and no release or tag is made."
            ))
        let architecture = try ContractAndArchitectureTextTests.prose("docs/ARCHITECTURE.md")
        #expect(
            architecture.contains(
                "when the tag already exists on origin at another commit, and installs the packaged formula from a local tap before it attests"
            ))
    }

    // MARK: CI's time limits and concurrency

    static let ciGroup =
        "${{ github.workflow }}-${{ github.event_name }}-"
        + "${{ github.event.pull_request.number || github.run_id }}"
    static let ciCancel = "${{ github.run_attempt == '1' }}"
    static let ciConcurrency =
        "concurrency:\n  group: \(ciGroup)\n  cancel-in-progress: \(ciCancel)\n"
    static let ciConcurrencyInTheCheckJob =
        "jobs:\n  check:\n    concurrency:\n      group: \(ciGroup)\n"
        + "      cancel-in-progress: \(ciCancel)\n"
    static let ciCheckJobGroup =
        "    timeout-minutes: 90\n    concurrency:\n      group: ci-check\n"
        + "      cancel-in-progress: false\n"
    static let ciLastLine = "        run: brew uninstall local/ab/agent-balancer\n"
    static let ciLastLineAndAThirdJob =
        ciLastLine + "\n  lint:\n      runs-on: macos-26\n      concurrency: lint\n"
        + "      steps:\n        - run: true\n"
    static let lacksCheckLimit =
        "must give its check job the line timeout-minutes: 90, unquoted with no comment"
    static let lacksInstallLimit =
        "must give its install job a line timeout-minutes: N, N from 1 to 359,"
        + " unquoted with no comment"
    static let lacksGroup = "must have the top-level concurrency line group: \(ciGroup)"
    static let lacksCancel =
        "must have the top-level concurrency line cancel-in-progress: \(ciCancel)"

    @Test func theRealCIPassesWithItsGroupBeforeItsJobs() throws {
        let ci = try String(
            contentsOf: Support.root.appendingPathComponent(".github/workflows/ci.yml"),
            encoding: .utf8)
        #expect(ci.contains("\n\(Self.ciConcurrency)\njobs:\n  check:\n"))
        let out = try Self.runCheck(in: Support.root)
        #expect(out.status == 0, "\(String(decoding: out.stderr, as: UTF8.self))")
        #expect(String(decoding: out.stdout, as: UTF8.self) == "check-release: ok\n")
    }

    @Test(arguments: [
        ("    timeout-minutes: 90\n", "", ReleaseScriptTests.lacksCheckLimit),
        (
            "    timeout-minutes: 90\n", "    timeout-minutes: 89\n",
            ReleaseScriptTests.lacksCheckLimit
        ),
        (
            "    timeout-minutes: 90\n", "    timeout-minutes: 91\n",
            ReleaseScriptTests.lacksCheckLimit
        ),
        (
            "    timeout-minutes: 90\n", "    timeout-minutes: 0\n",
            ReleaseScriptTests.lacksCheckLimit
        ),
        (
            "    timeout-minutes: 90\n", "    timeout-minutes: 360\n",
            ReleaseScriptTests.lacksCheckLimit
        ),
        (
            "    timeout-minutes: 90\n", "    timeout-minutes: \"90\"\n",
            ReleaseScriptTests.lacksCheckLimit
        ),
        (
            "    timeout-minutes: 90\n    steps:\n",
            "    steps:\n      - name: Limit\n        timeout-minutes: 90\n        run: true\n",
            ReleaseScriptTests.lacksCheckLimit
        ),
        ("    timeout-minutes: 30\n", "", ReleaseScriptTests.lacksInstallLimit),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 0\n",
            ReleaseScriptTests.lacksInstallLimit
        ),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 360\n",
            ReleaseScriptTests.lacksInstallLimit
        ),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 1000\n",
            ReleaseScriptTests.lacksInstallLimit
        ),
        (
            "    timeout-minutes: 30\n    steps:\n",
            "    steps:\n      - name: Limit\n        timeout-minutes: 30\n        run: true\n",
            ReleaseScriptTests.lacksInstallLimit
        ),
        (ReleaseScriptTests.ciConcurrency, "", ReleaseScriptTests.lacksGroup),
        ("  group: \(ReleaseScriptTests.ciGroup)\n", "", ReleaseScriptTests.lacksGroup),
        ("|| github.run_id }}\n", "|| github.ref }}\n", ReleaseScriptTests.lacksGroup),
        (
            "|| github.run_id }}\n", "|| github.run_id }}-${{ github.sha }}\n",
            ReleaseScriptTests.lacksGroup
        ),
        ("\nconcurrency:\n", "\nenv:\n", ReleaseScriptTests.lacksGroup),
        (
            "\(ReleaseScriptTests.ciConcurrency)\njobs:\n  check:\n",
            ReleaseScriptTests.ciConcurrencyInTheCheckJob, ReleaseScriptTests.lacksGroup
        ),
        (
            "  cancel-in-progress: \(ReleaseScriptTests.ciCancel)\n", "",
            ReleaseScriptTests.lacksCancel
        ),
        (
            "  cancel-in-progress: \(ReleaseScriptTests.ciCancel)\n",
            "  cancel-in-progress: true\n",
            ReleaseScriptTests.lacksCancel
        ),
        (
            "  cancel-in-progress: \(ReleaseScriptTests.ciCancel)\n",
            "  cancel-in-progress: false\n",
            ReleaseScriptTests.lacksCancel
        ),
        (
            "    timeout-minutes: 90\n", ReleaseScriptTests.ciCheckJobGroup,
            "must not set concurrency in its check job"
        ),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 30\n    concurrency: ci-install\n",
            "must not set concurrency in its install job"
        ),
        (
            ReleaseScriptTests.ciLastLine, ReleaseScriptTests.ciLastLineAndAThirdJob,
            "must not set concurrency in its lint job"
        ),
        ("name: ci\n", "name: checks\n", "must have the top-level line name: ci"),
        (
            "    timeout-minutes: 30\n",
            "    timeout-minutes: 30\n    \"concurrency\": ci-install\n",
            "must not set concurrency in its install job"
        ),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 30\n    'concurrency': ci-install\n",
            "must not set concurrency in its install job"
        ),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 30\n    concurrency : ci-install\n",
            "must not set concurrency in its install job"
        ),
        (
            "    timeout-minutes: 30\n", "    timeout-minutes: 30\n    concurrency:\t ci-install\n",
            "must not set concurrency in its install job"
        ),
        (
            "    timeout-minutes: 30\n",
            "    timeout-minutes: 30\n    ? concurrency\n    : ci-install\n",
            "must not set concurrency in its install job"
        ),
        (
            "  install:\n    runs-on: macos-26\n    timeout-minutes: 30\n",
            "  install: {runs-on: macos-26, timeout-minutes: 30, concurrency: ci-install}\n",
            "must not write its install job in flow style or with an anchor"
        ),
        (
            "  install:\n    runs-on: macos-26\n    timeout-minutes: 30\n",
            "  install: &install\n    runs-on: macos-26\n    timeout-minutes: 30\n",
            "must not write its install job in flow style or with an anchor"
        ),
        (
            "  cancel-in-progress: \(ReleaseScriptTests.ciCancel)\n",
            "  cancel-in-progress: \(ReleaseScriptTests.ciCancel)\n  queue: max\n",
            "must not hold a concurrency key other than group and cancel-in-progress: queue"
        ),
        (
            ReleaseScriptTests.ciLastLine,
            ReleaseScriptTests.ciLastLine
                + "\n  extra:\n    runs-on: macos-26\n    steps:\n      - run: true\n",
            "must give its extra job a line timeout-minutes: N, N from 1 to 359,"
                + " unquoted with no comment"
        ),
    ])
    func aCIWithoutItsLimitsOrConcurrencyFails(from: String, to: String, names: String) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let url = root.appendingPathComponent(".github/workflows/ci.yml")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.components(separatedBy: from).count == 2, "once in ci.yml: \(from)")
        try text.replacingOccurrences(of: from, with: to)
            .write(to: url, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(printed.contains("FAIL release: .github/workflows/ci.yml \(names)"), "\(printed)")
    }

    // Group names ignore case, so a copy of CI under any case of its name would share CI's groups.
    @Test(arguments: [
        ("lint.yml", "name: ci\n", true), ("lint.yaml", "name: CI\n", true),
        ("lint.yml", "name: \"ci\"\n", true), ("lint.yml", "name: 'Ci' # same group\n", true),
        ("lint.yml", "name: lint\n", false), ("lint.yml", "name: ci-lint\n", false),
        ("lint.yml", "\"name\": ci\n", true), ("lint.yml", "'name': \"CI\"\n", true),
        ("lint.yml", "name : ci\n", true), ("lint.yml", "name:\tci\n", true),
        ("lint.yml", "? name\n: ci\n", true), ("lint.yaml", "name : 'Ci' # same group\n", true),
        ("lint.yml", "name: \"lint\"\n", false),
    ])
    func aSecondWorkflowNamedCIIsRefused(file: String, nameLine: String, refused: Bool) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let workflows = root.appendingPathComponent(".github/workflows")
        let ci = try String(contentsOf: workflows.appendingPathComponent("ci.yml"), encoding: .utf8)
        #expect(ci.hasPrefix("name: ci\n"))
        try ci.replacingOccurrences(of: "name: ci\n", with: nameLine)
            .write(to: workflows.appendingPathComponent(file), atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        let refusal = "FAIL release: .github/workflows/\(file) must not be named ci"
        #expect(out.status == (refused ? 1 : 0), "\(printed)")
        #expect(printed.contains(refusal) == refused, "\(printed)")
    }

    /// A workflow written as one flow mapping hides its name from a text read, so it is refused.
    @Test func aWorkflowWrittenAsOneFlowMappingIsRefused() throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        let flow = root.appendingPathComponent(".github/workflows/lint.yml")
        try "{name: ci, on: push, jobs: {}}\n".write(to: flow, atomically: true, encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(
            printed.contains(
                "FAIL release: .github/workflows/lint.yml must not be written as one flow mapping"),
            "\(printed)")
    }

    /// A folder that cannot be listed, a file that cannot be read and a read of the jobs that
    /// fails each stop the check with a message that names what it could not read.
    @Test(arguments: [
        ("folder", "cannot list .github/workflows"),
        ("file", "cannot read .github/workflows/ci.yml"),
        ("jobs", "could not read the jobs of .github/workflows/ci.yml"),
    ])
    func aWorkflowThatCannotBeReadFailsAndNamesIt(what: String, names: String) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        let fake = try Support.makeTempDir()
        let workflows = root.appendingPathComponent(".github/workflows")
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: workflows.path)
            try? fm.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: workflows.appendingPathComponent("ci.yml").path)
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: fake)
        }
        try Self.copy(to: root)
        var path = "/usr/bin:/bin"
        switch what {
        case "folder":
            try fm.setAttributes([.posixPermissions: 0o311], ofItemAtPath: workflows.path)
        case "file":
            try fm.setAttributes(
                [.posixPermissions: 0o000],
                ofItemAtPath: workflows.appendingPathComponent("ci.yml").path)
        default:
            // The read of a job's settings is the one awk call that names its key.
            let awk = fake.appendingPathComponent("awk")
            try "#!/bin/sh\ncase \"$*\" in *key=*) exit 2 ;; esac\nexec /usr/bin/awk \"$@\"\n"
                .write(to: awk, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: awk.path)
            path = "\(fake.path):/usr/bin:/bin"
        }
        let out = try Support.run(
            root.appendingPathComponent("scripts/check-release.sh"), [root.path],
            env: ["PATH": path])
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(printed.contains("FAIL release: \(names)"), "\(printed)")
        #expect(!String(decoding: out.stdout, as: UTF8.self).contains("ok"))
    }

    /// The checks of secrets, pinned actions and write permissions read a .yaml workflow too.
    @Test(arguments: [
        ("jobs:\n  s:\n    env:\n      T: ${{ secrets.TOKEN }}\n", "references a secret"),
        ("steps:\n  - uses: actions/checkout@v4\n", "has an action not pinned"),
        ("permissions:\n  contents: write\n", "grants write permissions on line"),
    ])
    func aYamlWorkflowIsReadByTheSecretPinAndWriteChecks(text: String, names: String) throws {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        defer { try? fm.removeItem(at: root) }
        try Self.copy(to: root)
        try ("name: extra\n" + text).write(
            to: root.appendingPathComponent(".github/workflows/extra.yaml"), atomically: true,
            encoding: .utf8)
        let out = try Self.runCheck(in: root)
        let printed = String(decoding: out.stderr, as: UTF8.self)
        #expect(out.status == 1, "\(printed)")
        #expect(
            printed.contains("FAIL release: .github/workflows/extra.yaml \(names)"), "\(printed)")
    }
}

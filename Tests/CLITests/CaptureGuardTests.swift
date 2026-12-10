import Foundation
import Testing

/// The checks of scripts/capture-guard.sh, which keep the README capture and its made-up homes
/// away from the real home, run in temporary folders with a stand-in for the real home; and the
/// order in which the capture script, the fixture tool and the app build run their checks.
@Suite struct CaptureGuardTests {
    static let guardFile = Support.root.appendingPathComponent("scripts/capture-guard.sh")
    static let fixtureTool = Support.root.appendingPathComponent("scripts/readme-fixture.sh")

    /// Runs `before`, then sources the guard file, then runs `body`, in /bin/bash with `T` the
    /// real path of a fresh temporary folder. Returns the exit status and what it printed.
    static func run(_ body: String, before: String = "") throws -> (
        status: Int32, out: String, err: String
    ) {
        let fm = FileManager.default
        let temp = try Support.makeTempDir()
        defer {
            // A case leaves a folder no one can list, which would stop the removal.
            let locked = temp.appendingPathComponent("run/fixtures/good/.claude/locked")
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
            try? fm.removeItem(at: temp)
        }
        let script = [
            "set -euo pipefail", #"T="$(cd "$1" && pwd -P)""#, before, #". "$2""#, body,
        ].joined(separator: "\n")
        let out = try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            ["-c", script, "guard-test", temp.path, guardFile.path], env: ["PATH": "/usr/bin:/bin"])
        return (
            out.status, String(decoding: out.stdout, as: UTF8.self),
            String(decoding: out.stderr, as: UTF8.self)
        )
    }

    /// A run folder and one fixture in it as the capture script leaves it: the run's marker and
    /// a plain fake claude.
    static let madeRun = """
        RUN="$T/run"
        MARK=0123456789abcdef0123456789abcdef
        mkdir -p "$RUN/fixtures"
        fixture() {
          mkdir -p "$1/.local/bin" "$1/.claude"
          : > "$1/.readme-capture-$MARK"
          printf '#!/bin/sh\\n' > "$1/.local/bin/claude"
          chmod 755 "$1/.local/bin/claude"
        }
        H="$RUN/fixtures/good"
        fixture "$H"
        """
    /// The stand-in for the real home, outside the run folder.
    static let standIn = #"REAL_HOME="$T/home"; mkdir -p "$REAL_HOME""#

    /// One folder handed to check_home: what changes after the run is made, and the words of the
    /// refusal, or nil when the folder passes.
    struct HomeCase: Sendable, CustomTestStringConvertible {
        let name: String
        let setup: String
        let refusal: String?
        var testDescription: String { name }
    }

    static let homeCases: [HomeCase] = [
        HomeCase(name: "a fixture this run made", setup: "", refusal: nil),
        HomeCase(
            name: "a link that stays inside the fixture",
            setup: #"ln -s "$H/.claude" "$H/.local/shared""#, refusal: nil),
        HomeCase(
            name: "the stand-in home", setup: #"fixture "$REAL_HOME"; H="$REAL_HOME""#,
            refusal: "is not in this run's fixtures folder"),
        HomeCase(
            name: "the stand-in home as a fixture of this run", setup: #"REAL_HOME="$H""#,
            refusal: "the fixture is the home folder"),
        HomeCase(
            name: "a fixture that holds the stand-in home",
            setup: #"mkdir "$H/inner"; REAL_HOME="$H/inner""#,
            refusal: "the fixture holds the home folder"),
        HomeCase(
            name: "a folder above the stand-in home", setup: #"fixture "$T"; H="$T""#,
            refusal: "is not in this run's fixtures folder"),
        HomeCase(
            name: "a folder outside the run", setup: #"fixture "$T/plain"; H="$T/plain""#,
            refusal: "is not in this run's fixtures folder"),
        HomeCase(
            name: "the fixtures folder", setup: #"fixture "$RUN/fixtures"; H="$RUN/fixtures""#,
            refusal: "is not in this run's fixtures folder"),
        HomeCase(
            name: "the run folder", setup: #"fixture "$RUN"; H="$RUN""#,
            refusal: "is not in this run's fixtures folder"),
        HomeCase(
            name: "a nested fixture", setup: #"fixture "$H/inner"; H="$H/inner""#,
            refusal: "the fixture is nested"),
        HomeCase(
            name: "a fixture named through a link",
            setup: #"ln -s "$H" "$RUN/fixtures/alias"; H="$RUN/fixtures/alias""#,
            refusal: "is not its own real path"),
        HomeCase(
            name: "a missing fixture", setup: #"H="$RUN/fixtures/missing""#,
            refusal: "cannot resolve the fixture"),
        HomeCase(
            name: "no marker", setup: #"mv "$H/.readme-capture-$MARK" "$T/""#,
            refusal: "has no marker of this run"),
        HomeCase(
            name: "the marker of another run", setup: "MARK=fedcba9876543210fedcba9876543210",
            refusal: "has no marker of this run"),
        HomeCase(
            name: "the marker a link inside the fixture",
            setup: #"""
                mv "$H/.readme-capture-$MARK" "$H/.claude/mark"
                ln -s "$H/.claude/mark" "$H/.readme-capture-$MARK"
                """#,
            refusal: "has no marker of this run"),
        HomeCase(
            name: "no fake claude", setup: #"mv "$H/.local/bin/claude" "$T/""#,
            refusal: "has no plain fake claude"),
        HomeCase(
            name: "the fake claude a link inside the fixture",
            setup: #"""
                mv "$H/.local/bin/claude" "$H/.local/claude"
                ln -s "$H/.local/claude" "$H/.local/bin/claude"
                """#,
            refusal: "has no plain fake claude"),
        HomeCase(
            name: "the fake claude a hard link to a file outside the fixture",
            setup: #"mv "$H/.local/bin/claude" "$T/claude"; ln "$T/claude" "$H/.local/bin/claude""#,
            refusal: "has no plain fake claude"),
        HomeCase(
            name: "a link out of the fixture", setup: #"ln -s "$T" "$H/.claude/out""#,
            refusal: "leads outside it"),
        HomeCase(
            name: "a link that leads nowhere", setup: #"ln -s "$H/nowhere" "$H/.claude/gone""#,
            refusal: "leads nowhere"),
        HomeCase(
            name: "a link out in a folder find cannot list",
            setup: #"""
                mkdir "$H/.claude/locked"
                ln -s "$T" "$H/.claude/locked/out"
                chmod 100 "$H/.claude/locked"
                """#,
            refusal: "cannot list every link in the fixture"),
        HomeCase(
            name: "no home to check against", setup: #"REAL_HOME="""#,
            refusal: "no home folder to check against"),
        HomeCase(
            name: "no run folder to check against", setup: #"RUN="""#,
            refusal: "no run folder to check against"),
        HomeCase(
            name: "a marker name of the wrong shape", setup: "MARK=0123",
            refusal: "no marker of this run to check against"),
        // The Mac's disk takes GOOD for good; on a disk that does not, the link stands in.
        HomeCase(
            name: "a fixture named in another case",
            setup: #"""
                [ -e "$RUN/fixtures/GOOD" ] || ln -s good "$RUN/fixtures/GOOD"
                H="$RUN/fixtures/GOOD"
                """#,
            refusal: "is not its own real path"),
        HomeCase(
            name: "the stand-in home named in another case as a fixture of this run",
            setup: #"REAL_HOME="$RUN/fixtures/GOOD""#, refusal: "the fixture is the home folder"),
    ]

    @Test(arguments: homeCases)
    func checkHomeRefusesEveryFolderButAFixtureOfThisRun(homeCase: HomeCase) throws {
        let body = [Self.madeRun, Self.standIn, homeCase.setup, #"check_home "$H""#, "echo passed"]
        let result = try Self.run(body.joined(separator: "\n"))
        if let refusal = homeCase.refusal {
            #expect(result.status == 1, "\(result.err)")
            #expect(!result.out.contains("passed"))
            #expect(result.err.contains(refusal), "\(result.err)")
        } else {
            #expect(result.status == 0 && result.out == "passed\n", "\(result.err)")
        }
    }

    /// Sourcing the guard clears REAL_HOME, RUN and MARK, so a value from the environment never
    /// reaches the checks: only a line after the source line sets one.
    @Test(arguments: [
        ("", "no home folder to check against"),
        (#"REAL_HOME="$T/home""#, "no run folder to check against"),
        (#"REAL_HOME="$T/home"; RUN="$T/run""#, "no marker of this run to check against"),
    ])
    func sourcingTheGuardClearsWhatTheEnvironmentHands(set: String, refusal: String) throws {
        let mark = "0123456789abcdef0123456789abcdef"
        let made = """
            mkdir -p "$T/run/fixtures/good/.local/bin" "$T/home"
            : > "$T/run/fixtures/good/.readme-capture-\(mark)"
            printf '#!/bin/sh\\n' > "$T/run/fixtures/good/.local/bin/claude"
            """
        let result = try Self.run(
            [made, set, #"check_home "$T/run/fixtures/good""#, "echo passed"].joined(
                separator: "\n"),
            before: #"export REAL_HOME="$T/home" RUN="$T/run" MARK=\#(mark)"#)
        #expect(result.status == 1, "\(result.err)")
        #expect(!result.out.contains("passed"))
        #expect(result.err.contains(refusal), "\(result.err)")
    }

    /// One folder handed to safe_folder: what changes first, the folder as a shell word, and the
    /// words of the refusal, or the real path it prints.
    struct PlaceCase: Sendable, CustomTestStringConvertible {
        let name: String
        let setup: String
        let folder: String
        let refusal: String?
        let printed: String?
        var testDescription: String { name }
    }

    static let placeCases: [PlaceCase] = {
        let inside = "must not be the home or inside its .claude or .agent-balancer"
        func refused(_ name: String, _ setup: String, _ folder: String, _ refusal: String)
            -> PlaceCase
        {
            PlaceCase(name: name, setup: setup, folder: folder, refusal: refusal, printed: nil)
        }
        func passed(_ name: String, _ setup: String, _ folder: String, _ printed: String)
            -> PlaceCase
        {
            PlaceCase(name: name, setup: setup, folder: folder, refusal: nil, printed: printed)
        }
        return [
            refused("a new folder in the home's .claude", "", #""$REAL_HOME/.claude/x""#, inside),
            refused(
                "two new folders in the home's .agent-balancer", "",
                #""$REAL_HOME/.agent-balancer/x/y""#, inside),
            refused("the home", "", #""$REAL_HOME""#, inside),
            refused("the home with trailing slashes", "", #""$REAL_HOME//""#, inside),
            refused(
                "the home's .claude before it exists", #"mv "$REAL_HOME/.claude" "$T/away""#,
                #""$REAL_HOME/.claude""#, inside),
            refused(
                "a new folder through a link to the home's .claude",
                #"ln -s "$REAL_HOME/.claude" "$T/to-claude""#, #""$T/to-claude/x/y""#, inside),
            refused(
                "a relative folder from inside the home's .agent-balancer",
                #"cd "$REAL_HOME/.agent-balancer""#, "x", inside),
            refused(
                "a parent part among the names still to make", "",
                #""$T/new/../home/.claude/x""#, "names . or .. or an empty part"),
            refused(
                "a link that leads nowhere on the way", #"ln -s "$T/nowhere" "$T/gone""#,
                #""$T/gone/x""#, "cannot resolve"),
            refused(
                "no home to check against", #"REAL_HOME="""#, #""$T/out""#,
                "no home folder to check against"),
            refused("the home's .claude typed .CLAUDE", "", #""$REAL_HOME/.CLAUDE""#, inside),
            refused(
                "a new folder in the home's .claude typed .Claude", "", #""$REAL_HOME/.Claude/x""#,
                inside),
            refused(
                "the home's .agent-balancer typed .AGENT-BALANCER", "",
                #""$REAL_HOME/.AGENT-BALANCER""#, inside),
            refused(
                "a .CLAUDE still to be made in the home", #"mv "$REAL_HOME/.claude" "$T/away""#,
                #""$REAL_HOME/.CLAUDE""#, inside),
            refused("the home typed in capitals", "", #""$T/HOME/.claude/x""#, inside),
            passed(
                "a new folder in the home outside its .claude", "",
                #""$REAL_HOME/build/readme-capture""#, #""$REAL_HOME/build/readme-capture""#),
            passed("a folder that exists", #"mkdir "$T/out""#, #""$T/out/""#, #""$T/out""#),
            passed(
                "new folders through a link", #"ln -s "$T" "$T/alias""#,
                #""$T/alias/new/deeper""#, #""$T/new/deeper""#),
            passed("a relative new folder", #"cd "$T""#, "new", #""$T/new""#),
            passed(
                "a .claude folder outside the home", "", #""$T/other/.claude/x""#,
                #""$T/other/.claude/x""#),
            passed(
                "a name in the home that only holds claude", "", #""$REAL_HOME/claude-notes""#,
                #""$REAL_HOME/claude-notes""#),
            // Printed as the disk spells it; a disk that tells case apart has no OUT to resolve.
            passed(
                "a folder named in another case", #"mkdir "$T/Out""#, #""$T/OUT/new""#,
                #""$(/bin/realpath "$T/OUT" 2> /dev/null || echo "$T/OUT")/new""#),
        ]
    }()

    @Test(arguments: placeCases)
    func safeFolderRefusesTheHomeAndItsDataFoldersBeforeAnythingIsMade(placeCase: PlaceCase)
        throws
    {
        let body = [
            Self.standIn, #"mkdir -p "$REAL_HOME/.claude" "$REAL_HOME/.agent-balancer""#,
            placeCase.setup, "got=\"$(safe_folder \(placeCase.folder))\" || exit 1",
            "[ \"$got\" = \(placeCase.printed ?? "\"\"") ] || { echo \"printed $got\"; exit 3; }",
            "echo passed",
        ]
        let result = try Self.run(body.joined(separator: "\n"))
        if let refusal = placeCase.refusal {
            #expect(result.status == 1, "\(result.out) \(result.err)")
            #expect(!result.out.contains("passed"))
            #expect(result.err.contains(refusal), "\(result.err)")
        } else {
            #expect(result.status == 0 && result.out == "passed\n", "\(result.out) \(result.err)")
        }
    }

    /// user_home reads the home folder from the user database by its real path, whatever HOME
    /// says.
    @Test func theRealHomeComesFromTheUserDatabaseNotFromHome() throws {
        let entry = try #require(getpwuid(getuid()))
        let listed = try #require(entry.pointee.pw_dir.map { String(cString: $0) })
        let raw = try #require(realpath(listed, nil))
        defer { free(raw) }
        let expected = String(cString: raw)
        let result = try Self.run(#"HOME="$T"; export HOME; user_home"#)
        #expect(result.status == 0, "\(result.err)")
        let same = result.out == expected + "\n"
        #expect(same, "user_home printed another folder")
    }

    /// The fixture tool stops on a folder that is already there, named directly, with a slash or
    /// through a link, and on one whose parent is missing, and writes nothing.
    @Test func theFixtureToolRefusesAFolderThatExistsAndWritesNothingInIt() throws {
        let fm = FileManager.default
        let temp = try Support.makeTempDir()
        defer { try? fm.removeItem(at: temp) }
        let existing = temp.appendingPathComponent("home")
        try fm.createDirectory(at: existing, withIntermediateDirectories: false)
        let kept = existing.appendingPathComponent("kept")
        try "kept\n".write(to: kept, atomically: false, encoding: .utf8)
        let link = temp.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: existing)
        let missing = temp.appendingPathComponent("missing")
        for folder in [
            existing.path, existing.path + "/", link.path,
            missing.appendingPathComponent("home").path,
        ] {
            let made = try Support.run(
                Self.fixtureTool, [folder, "hero"], env: ["PATH": "/usr/bin:/bin"])
            #expect(made.status != 0, "\(folder)")
            #expect(try fm.contentsOfDirectory(atPath: existing.path) == ["kept"], "\(folder)")
            #expect(try String(contentsOf: kept, encoding: .utf8) == "kept\n")
            #expect(try fm.contentsOfDirectory(atPath: temp.path).sorted() == ["home", "link"])
        }
    }

    /// A script's lines, each without its leading spaces.
    static func lines(_ script: String) throws -> [String] {
        try String(contentsOf: Support.root.appendingPathComponent(script), encoding: .utf8)
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Whether each index is found and each comes before the next.
    static func inOrder(_ indexes: [Int?]) -> Bool {
        let found = indexes.compactMap { $0 }
        return found.count == indexes.count && found == found.sorted()
            && Set(found).count == found.count
    }

    /// The capture script takes the real home from the user database once, checks the output
    /// folder before it makes any folder, and checks each fixture before it runs anything there.
    @Test func theCaptureScriptChecksTheHomeTheOutputFolderAndEachFixtureFirst() throws {
        let lines = try Self.lines("scripts/capture-readme.sh")
        #expect(lines.filter { $0.contains("REAL_HOME=") } == [Self.realHome])
        #expect(!lines.contains { $0.hasPrefix("check_home()") || $0.hasPrefix("safe_folder()") })
        let order = [
            lines.firstIndex(of: #". "$ROOT/scripts/capture-guard.sh""#),
            lines.firstIndex(of: Self.realHome),
            lines.firstIndex(of: #"OUT="$(safe_folder "$OUT")" || exit 1"#),
            lines.firstIndex { $0.hasPrefix("mkdir ") },
        ]
        #expect(Self.inOrder(order), "\(order)")
        for name in "tool typed launch".split(separator: " ") {
            let start = try #require(lines.firstIndex(of: "\(name)() {"), "\(name)")
            let body = Array(lines[start...].prefix { $0 != "}" })
            let check = body.firstIndex(of: #"check_home "$h""#)
            let runs = body.firstIndex {
                $0.contains("\"$CLI\"") || $0.contains("env -i") || $0.hasPrefix("(")
            }
            #expect(Self.inOrder([check, runs]), "\(name)")
        }
    }

    /// The fixture tool takes the real home from the user database once and checks its folder
    /// by its parent's real path before it makes anything; its first folder is made with mkdir
    /// alone, which fails on a folder that is already there.
    @Test func theFixtureToolChecksItsFolderBeforeItMakesAnything() throws {
        let lines = try Self.lines("scripts/readme-fixture.sh")
        #expect(lines.filter { $0.contains("REAL_HOME=") } == [Self.realHome])
        let place = lines.firstIndex(of: #"H="$(safe_folder "$H")" || exit 1"#)
        let made = lines.firstIndex { $0.hasPrefix("mkdir") }
        let order = [
            lines.firstIndex(of: #". "$(dirname "$0")/capture-guard.sh""#),
            lines.firstIndex(of: Self.realHome), place, made,
        ]
        #expect(Self.inOrder(order), "\(order)")
        #expect(made.map { lines[$0] } == #"mkdir "$H""#)
        #expect(!lines[..<(place ?? 0)].contains { $0.contains("$H/") || $0.contains("> \"$H") })
    }

    /// The one line of a script that sets REAL_HOME: from the user database.
    static let realHome = #"REAL_HOME="$(user_home)" || exit 1"#

    static let markers = [
        "AB_CAPTURE_", "ReadmeCapture", "readme-capture", "CGWindowListCreateImage",
    ]

    /// The app build reads the copied binary's strings and refuses capture code before the
    /// binary first runs, naming each of the capture build's markers.
    @Test func theAppBuildChecksForCaptureCodeBeforeTheBinaryFirstRuns() throws {
        let lines = try Self.lines("scripts/build-app.sh")
        let pattern = lines.firstIndex {
            $0.hasPrefix("if grep -E ") && $0.contains("build/app-strings.txt")
        }
        let refusal = lines.firstIndex(of: #"echo "the app binary holds README capture code" >&2"#)
        let order = [
            lines.firstIndex(of: #"cp -f "$BIN" "$APP/Contents/MacOS/AgentBalancerBar""#),
            lines.firstIndex(
                of: #"strings -a "$APP/Contents/MacOS/AgentBalancerBar" > build/app-strings.txt"#),
            pattern, refusal, lines.firstIndex { $0.hasPrefix(#""$BIN""#) },
        ]
        #expect(Self.inOrder(order), "\(order)")
        #expect(refusal.map { lines[$0 + 1] } == "exit 1")
        for marker in Self.markers {
            #expect(pattern.map { lines[$0].contains(marker) } == true, "\(marker)")
        }
    }

    /// Runs a copy of the app build with a fake swift whose app binary holds `text` and leaves
    /// a file behind if it ever runs. Returns the exit status, what it printed on stderr, and
    /// whether the binary ran.
    static func buildApp(holding text: String) throws -> (Int32, String, Bool) {
        let fm = FileManager.default
        let root = try Support.makeTempDir()
        let (tools, bin) = try ReadmeTests.fakeTools()
        defer {
            try? fm.removeItem(at: root)
            try? fm.removeItem(at: tools)
        }
        for file in ["scripts/build-app.sh", "Sources/Core/Version.swift"] {
            let to = root.appendingPathComponent(file)
            try fm.createDirectory(
                at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: Support.root.appendingPathComponent(file), to: to)
        }
        let ran = root.appendingPathComponent("ran")
        try ReadmeTests.writeTool(
            "#!/bin/sh\n: > \"$FAKE_RAN\"\n# \(text)\n",
            to: bin.appendingPathComponent("AgentBalancerBar"))
        let out = try Support.run(
            URL(fileURLWithPath: "/bin/bash"),
            [root.appendingPathComponent("scripts/build-app.sh").path],
            env: [
                "PATH": tools.path + ":/usr/bin:/bin", "FAKE_BIN": bin.path,
                "FAKE_LOG": root.appendingPathComponent("swift.log").path, "FAKE_RAN": ran.path,
            ])
        return (
            out.status, String(decoding: out.stderr, as: UTF8.self), fm.fileExists(atPath: ran.path)
        )
    }

    @Test(arguments: markers)
    func theAppBuildRefusesABinaryWithCaptureCodeWithoutRunningIt(marker: String) throws {
        let (status, printed, ran) = try Self.buildApp(holding: "made up " + marker)
        #expect(status == 1, "\(printed)")
        #expect(printed.contains("the app binary holds README capture code"), "\(printed)")
        #expect(!ran, "the binary ran before the check")
    }

    /// A binary without capture code gets past the check and runs.
    @Test func theAppBuildRunsABinaryWithoutCaptureCode() throws {
        let (_, printed, ran) = try Self.buildApp(holding: "made up")
        #expect(!printed.contains("README capture code"), "\(printed)")
        #expect(ran)
    }
}

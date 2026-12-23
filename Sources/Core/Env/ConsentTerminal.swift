import Foundation

/// The check that a typed consent has a person at a terminal. The check is a closure so a test can
/// stand in for a terminal; nothing in the environment or on the command line can switch it off.
public enum ConsentTerminal {
    public static let standardInputIsTerminal: @Sendable () -> Bool = {
        isatty(STDIN_FILENO) != 0
    }

    /// Throws `message` before any prompt or change when standard input is not a terminal.
    public static func require(
        isTerminal: @Sendable () -> Bool = ConsentTerminal.standardInputIsTerminal,
        message: String = Messages.terminalRequired
    ) throws {
        guard isTerminal() else { throw ToolError(message) }
    }
}

/// Which programs started the tool, as the kernel names them. A dropped variable or a changed title
/// hides none of them. This recognizes a chat that runs a command in the ordinary way, also through
/// a helper that is still under it. It is advisory against code that runs as the user: a program
/// that detaches from the chat is no longer under it, and a file can be given any name.
public enum ConsentCaller {
    public enum Found: Equatable, Sendable {
        /// A chat program is above the tool.
        case chat
        /// The menu bar app started the tool itself, and no chat program is above it.
        case menuApp
        /// Neither of the two.
        case other
        /// The kernel gave no whole answer, so a chat program may be above the tool.
        case unknown
    }

    public static func look() -> Found { judge(programs()) }

    static func judge(_ programs: [String]?) -> Found {
        guard let programs else { return .unknown }
        if programs.contains(where: isChatProgram) { return .chat }
        return programs.first.map(isMenuApp) == true ? .menuApp : .other
    }

    /// The files of the programs above the tool, nearest first, or nil when three passes gave no
    /// whole answer, as when a parent ends during each.
    static func programs(
        of start: pid_t = getpid(), parent: (pid_t) -> pid_t? = parentId,
        file: (pid_t) -> String? = programFile
    ) -> [String]? {
        for _ in 0..<3 {
            if let found = pass(from: start, parent: parent, file: file) { return found }
        }
        return nil
    }

    private static func pass(
        from start: pid_t, parent: (pid_t) -> pid_t?, file: (pid_t) -> String?
    ) -> [String]? {
        let walk = climb(from: start, parent: parent, file: file)
        return walk.whole ? walk.found : nil
    }

    /// One walk up from `start`: the programs seen, and whether it reached the top. A parent that
    /// cannot be read ends the walk with what it saw so far.
    private static func climb(
        from start: pid_t, parent: (pid_t) -> pid_t?, file: (pid_t) -> String?
    ) -> (found: [String], whole: Bool) {
        var found: [String] = []
        var child = start
        for _ in 0..<64 {
            guard let above = parent(child) else { return (found, false) }
            if above <= 1 { return (found, true) }
            // Read again: once a parent ends, its id may name another program.
            guard let path = file(above), parent(child) == above else { return (found, false) }
            #if DEBUG
                // A test gives the same answer whether a chat or a person started the test run.
                if path.hasSuffix("/swiftpm-testing-helper") { return (found, true) }
            #endif
            found.append(path)
            child = above
        }
        return (found, false)
    }

    /// How many programs above `start` are `agent-balancer`, by the last part of the program's
    /// path, so a copy kept elsewhere counts too. It never fails: when a parent cannot be read it
    /// counts what the best of three walks saw.
    static func agentBalancersAbove(
        of start: pid_t = getpid(), parent: (pid_t) -> pid_t? = parentId,
        file: (pid_t) -> String? = programFile
    ) -> Int {
        var most = 0
        for _ in 0..<3 {
            let walk = climb(from: start, parent: parent, file: file)
            let ours = walk.found.filter { $0.split(separator: "/").last == "agent-balancer" }
            most = max(most, ours.count)
            if walk.whole { break }
        }
        return most
    }

    /// Whether the program file at `path` is one of an engine's command line tool or desktop app.
    static func isChatProgram(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        return ["claude", "claude.exe", "codex", "agy", "antigravity"].contains(name)
            || name.hasPrefix("codex-")
            // An installed version is a file named by its number.
            || path.lowercased().contains("/claude/versions/")
            || parts.contains { ["claude.app", "codex.app", "antigravity.app"].contains($0) }
    }

    /// Whether `path` is the program of the menu bar app, whatever its bundle is called and
    /// wherever it is kept: a second copy may be `AgentBalancerBar 2.app`.
    static func isMenuApp(_ path: String) -> Bool {
        path.hasSuffix("/Contents/MacOS/AgentBalancerBar")
    }

    /// The parent of `pid`. This read answers for every user's program, which matters because
    /// `login`, above many terminal shells, runs as root.
    private static func parentId(_ pid: pid_t) -> pid_t? {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        let whole = MemoryLayout<kinfo_proc>.size
        var size = whole
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size == whole else {
            return nil
        }
        return info.kp_eproc.e_ppid
    }

    /// The file `pid` runs, or nil, as when an update removed that file.
    private static func programFile(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0 else { return nil }
        return String(decoding: buffer[0..<length].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

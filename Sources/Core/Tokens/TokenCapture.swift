import Foundation

/// Takes a setup-token from `claude setup-token` or from a pasted line, checks its shape and
/// stores it. The raw output of the child is read here first, before any scrubber sees it, and
/// the token goes straight into the token store. What comes back is a length and a verdict, never
/// text (docs/ARCHITECTURE.md section 4A.4).
public enum TokenCapture {
    /// What a capture did. It holds no part of the token.
    public struct Result: Equatable, Sendable {
        public let length: Int
        public let replaced: Bool
        public let launchFilesRewritten: Int
        /// Each step after the token file was saved that could not be finished.
        public var unfinished: [String] = []
    }

    static let setupTokenTimeout: TimeInterval = 300
    static let minimumLength = 50
    static let maximumLength = 400
    /// A real setup-token has 108 characters. The paste form asks for more than the 80 that one
    /// line of a narrow window holds, so a token cut at a line break is never saved.
    static let pastedMinimumLength = 100

    /// What the plain `login` says of a part of a token in the program's output. The paste form is
    /// the way out when the window cannot be wider.
    static func partInTheOutput(_ label: String) -> String {
        "This looks like part of a token, so nothing was saved. Make the window wider and run `agent-balancer login \(label)` again, or run `agent-balancer login \(label) --paste`."
    }

    static let partOfATokenMessage =
        "This looks like part of a token. A narrow window prints it on two lines: make the window wider, run `claude setup-token` again and copy it as one line. Nothing was saved."

    private static let tokenPattern = try? NSRegularExpression(
        pattern: "sk-ant-oat[0-9]{2}-[A-Za-z0-9_-]+")
    private static let terminalCodes = try? NSRegularExpression(
        pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)")

    /// Whether `value` is shaped like a setup-token: `sk-ant-oat`, two digits, a dash, then
    /// letters, digits, dashes and underscores, within sane bounds. An API key does not pass.
    static func hasTokenShape(_ value: String) -> Bool {
        guard value.count >= minimumLength, value.count <= maximumLength else { return false }
        let whole = NSRange(value.startIndex..., in: value)
        guard let pattern = tokenPattern,
            let match = pattern.firstMatch(in: value, range: whole)
        else { return false }
        return match.range == whole
    }

    /// What the child's raw output holds: a whole token, a part of one, or neither.
    enum Scan: Equatable {
        case token(String)
        case part
        case none
    }

    /// The token in the child's raw output, or nil. Terminal codes are dropped first. With more
    /// than one candidate the last well-shaped one wins, because the tool prints it last.
    static func extract(from raw: Data) -> String? {
        if case .token(let token) = scan(raw) { return token }
        return nil
    }

    /// `extract`, but a candidate that is too short to be a whole token, or that the terminal cut
    /// at a line break, comes back as `.part` so the caller can say so.
    static func scan(_ raw: Data) -> Scan {
        var text = String(decoding: raw, as: UTF8.self)
        if let codes = terminalCodes {
            text = codes.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        guard let pattern = tokenPattern else { return .none }
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            if let range = Range(match.range, in: text), hasTokenShape(String(text[range])) {
                // A candidate whose line goes on in token characters was cut by the terminal.
                if continuesOnNextLine(text, after: range.upperBound) { return .part }
                let candidate = String(text[range])
                return candidate.count >= pastedMinimumLength ? .token(candidate) : .part
            }
        }
        return .none
    }

    /// Whether the line break after `end` is followed at once by a line of token characters
    /// only, which is how a terminal wraps a token it prints.
    private static func continuesOnNextLine(_ text: String, after end: String.Index) -> Bool {
        let lines = text[end...].split(
            maxSplits: 2, omittingEmptySubsequences: false,
            whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
        guard lines.count > 1, lines[0].allSatisfy({ $0 == " " || $0 == "\t" }) else {
            return false
        }
        let line = lines[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return !line.isEmpty
            && line.allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
            }
    }

    /// The default form: runs `claude setup-token` with its output piped, takes the token from
    /// the raw output and stores it. The child's remaining output is scrubbed and dropped. A
    /// folder the save would refuse stops it before `announce` runs and before the child starts.
    public static func capture(
        context: ToolContext, label: String, runner: ClaudeRunner, announce: () -> Void = {}
    ) throws -> Result {
        try capture(
            context: context, label: label, runner: runner,
            ready: { try TokenAccounts.requireSaveable(context: context, label: label) },
            announce: announce)
    }

    /// `capture` with `ready` as the checks that run before `announce` and the child, so a
    /// refusal of any of them comes before a token exists.
    static func capture(
        context: ToolContext, label: String, runner: ClaudeRunner, ready: () throws -> Void,
        announce: () -> Void
    ) throws -> Result {
        try ready()
        let key = Self.accountKey(context: context, label: label)
        announce()
        var found: Scan = .none
        let output = try runner.runSetupToken(timeout: setupTokenTimeout) { raw in
            found = scan(raw)
        }
        guard case .token(let token) = found else {
            if output.timedOut {
                throw ToolError(
                    "No approval arrived in time. Run `agent-balancer login \(label)` again.")
            }
            if found == .part { throw ToolError(partInTheOutput(label)) }
            throw ToolError(
                "No token was found in the output of `claude setup-token`. Run `agent-balancer login \(label) --paste` instead."
            )
        }
        return try store(context: context, label: label, token: token, accountKey: key)
    }

    /// The key of the account the label stands for when the sign-in starts, so a save can tell
    /// that a `remove` and an `add` gave the label to another account meanwhile.
    private static func accountKey(context: ToolContext, label: String) -> String? {
        (try? ConfigStore(context: context).load())?.account(label)?.accountKey
    }

    /// The fallback form: reads one line from standard input, with echo off on a terminal, and
    /// stores it when it has the shape of a setup-token. The token never comes from an argument.
    /// On a terminal whose echo cannot be turned off, nothing is read and nothing is saved, and a
    /// folder the save would refuse stops it before anything is read.
    public static func pasted(context: ToolContext, label: String) throws -> Result {
        try pasted(context: context, label: label, terminal: .standardInput)
    }

    static func pasted(context: ToolContext, label: String, terminal: PasteTerminal) throws
        -> Result
    {
        try pasted(
            context: context, label: label, terminal: terminal,
            ready: { try TokenAccounts.requireSaveable(context: context, label: label) })
    }

    /// `pasted` with `ready` as the checks that run before anything is read.
    static func pasted(
        context: ToolContext, label: String, terminal: PasteTerminal, ready: () throws -> Void
    ) throws -> Result {
        try ready()
        let key = Self.accountKey(context: context, label: label)
        let line = try readHidden(prompt: "Paste the token, then press Enter: ", terminal: terminal)
        let token = (line ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasTokenShape(token) else {
            throw ToolError(
                "That is not shaped like a setup-token from `claude setup-token`. Nothing was saved."
            )
        }
        guard token.count >= pastedMinimumLength else {
            throw ToolError(partOfATokenMessage)
        }
        return try store(context: context, label: label, token: token, accountKey: key)
    }

    private static func store(
        context: ToolContext, label: String, token: String, accountKey: String?
    ) throws -> Result {
        let installed: TokenAccounts.Installed
        do {
            installed = try TokenAccounts.install(
                context: context, label: label, token: token, requireAccount: true,
                accountKey: accountKey)
        } catch let error as ToolError
            where error.message != Messages.accountGoneTokenNotSaved(label)
            && error.message != Messages.accountChangedTokenNotSaved(label)
        {
            // The checks before the sign-in passed, so the token is lost to a later change.
            throw ToolError(error.message + " " + Messages.tokenNotSaved(label), code: error.code)
        }
        return Result(
            length: token.count, replaced: installed.replaced,
            launchFilesRewritten: installed.launchFilesRewritten,
            unfinished: installed.unfinished)
    }

    /// Reads one line. On a terminal, echo goes off first; when it cannot, this throws before
    /// anything is read, so a pasted token never shows on the screen.
    private static func readHidden(prompt: String, terminal: PasteTerminal) throws -> String? {
        guard terminal.isTerminal() else { return terminal.readLine() }
        guard let saved = terminal.echoOff() else {
            throw ToolError(
                "Could not hide the input on this terminal, so nothing was read and nothing was saved."
            )
        }
        print(prompt, terminator: "")
        fflush(stdout)
        let line = terminal.readLine()
        terminal.restore(saved)
        print("")
        return line
    }
}

/// The terminal calls of the paste prompt, so a test can stand in for a terminal.
struct PasteTerminal: Sendable {
    var isTerminal: @Sendable () -> Bool
    /// Turns echo off and returns the settings to restore, or nil when echo is still on.
    var echoOff: @Sendable () -> termios?
    var restore: @Sendable (termios) -> Void
    var readLine: @Sendable () -> String?

    static var standardInput: PasteTerminal {
        PasteTerminal(
            isTerminal: { isatty(STDIN_FILENO) != 0 },
            echoOff: {
                var saved = termios()
                guard tcgetattr(STDIN_FILENO, &saved) == 0 else { return nil }
                var quiet = saved
                quiet.c_lflag &= ~tcflag_t(ECHO)
                guard tcsetattr(STDIN_FILENO, TCSANOW, &quiet) == 0 else { return nil }
                // tcsetattr succeeds when any one change applies, so read the flag back.
                var now = termios()
                guard tcgetattr(STDIN_FILENO, &now) == 0, now.c_lflag & tcflag_t(ECHO) == 0 else {
                    tcsetattr(STDIN_FILENO, TCSANOW, &saved)
                    return nil
                }
                return saved
            },
            restore: { saved in
                var settings = saved
                tcsetattr(STDIN_FILENO, TCSANOW, &settings)
                // Drops what is still unread, so the rest of a cut token never reaches the shell.
                // TCSAFLUSH would also wait for all output to be sent, which a terminal that is
                // not read keeps from ever finishing.
                tcflush(STDIN_FILENO, TCIFLUSH)
            },
            readLine: { Swift.readLine(strippingNewline: true) })
    }
}

import Foundation

/// The command line interface the app and the tool share (docs/CONTRACT.md, "The app and the
/// tool"). The tool prints its number on the second line of `--version`. A tool from before the
/// number prints none and counts as interface 1. A release that adds a verb, key or option the app
/// runs raises the number, and `needed` names the calls that need it.
public enum ToolInterface {
    /// The interface this build of the tool speaks and this build of the app needs.
    public static let current = 5
    /// The interface of a tool that prints no number: the calls the 1.3.0 rc1 app made.
    public static let unnumbered = 1
    /// The fix for an older tool: the tool's one install is Homebrew's formula.
    public static let updateCommand = "brew upgrade agent-balancer"

    /// What `agent-balancer --version` prints: the release, then the interface.
    public static var versionText: String { "\(Version.current)\ninterface \(current)" }

    /// The interface a call needs: 5 for `link` with `--dry-run` or `--plan-digest` and for
    /// `config set <label> plan <plan>`; 4 for `share-sessions`; 3 for `pick --engine`, `pick --task`, `config set task.<name>`
    /// and `refresh --engine`; 2 for `signin-check`, `signin-noted` and `config set
    /// menu.showFable`, which came with it; and 1 for every other call the app runs.
    public static func needed(_ arguments: [String]) -> Int {
        switch arguments.first {
        case "link"
        where arguments.contains {
            $0 == "--dry-run" || $0 == "--plan-digest" || $0.hasPrefix("--plan-digest=")
        }:
            return 5
        case "config"
        where arguments.count > 3 && arguments[1] == "set" && arguments[3] == "plan":
            return 5
        case "share-sessions":
            return 4
        case "pick"
        where arguments.contains {
            $0 == "--engine" || $0 == "--task" || $0.hasPrefix("--engine=")
                || $0.hasPrefix("--task=")
        }:
            return 3
        case "refresh" where arguments.contains { $0 == "--engine" || $0.hasPrefix("--engine=") }:
            return 3
        case "config"
        where arguments.count > 2 && arguments[1] == "set" && arguments[2].hasPrefix("task."):
            return 3
        case "signin-check", "signin-noted":
            return 2
        case "config"
        where arguments.count > 2 && arguments[1] == "set"
            && arguments[2] == MenuSettings.showFableKey:
            return 2
        default:
            return unnumbered
        }
    }
}

/// What `agent-balancer --version` printed: its release and its interface number.
public struct ToolVersion: Equatable, Sendable {
    /// The first line, such as `1.3.0`.
    public let release: String
    /// The number of the `interface` line, or nil when the tool printed none.
    public let interface: Int?

    public init(release: String, interface: Int?) {
        self.release = release
        self.interface = interface
    }

    /// This build's own release and interface.
    public static let app = ToolVersion(release: Version.current, interface: ToolInterface.current)

    /// The interface the tool speaks: one that prints no number speaks interface 1.
    public var speaks: Int { interface ?? ToolInterface.unnumbered }

    /// True when the tool speaks this app's interface or a later one, so it knows every call the
    /// app makes: a later number keeps every call of an earlier one.
    public var isCurrent: Bool { speaks >= ToolInterface.current }

    /// The release and interface as the notice names them, such as "1.3.0 (interface 2)".
    public var shown: String { "\(release) (interface \(speaks))" }

    /// The small line that names both versions, such as "Tool 1.3.0 (interface 1), app 1.3.0
    /// (interface 2).", or nil when the tool named no release.
    public static func versions(of tool: ToolVersion?) -> String? {
        guard let tool else { return nil }
        return "Tool \(tool.shown), app \(app.shown)."
    }

    /// Reads an answer to `--version`. Nil, so the tool is not judged, unless the run exited 0 in
    /// time with a release on its first line and any interface line can be read. A tool that
    /// prints no interface line speaks interface 1.
    public static func parse(_ output: RunOutput) -> ToolVersion? {
        guard output.status == 0, !output.timedOut else { return nil }
        let lines = output.stdout.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first, isRelease(first) else { return nil }
        guard let line = lines.dropFirst().first(where: { isInterfaceLine($0) }) else {
            return ToolVersion(release: first, interface: nil)
        }
        // A number the app cannot read could be a later interface, so the tool is not judged.
        guard let number = interfaceNumber(line) else { return nil }
        return ToolVersion(release: first, interface: number)
    }

    /// Two to four dot-separated runs of digits, then an optional suffix such as `-rc2` of letters,
    /// digits, dots and dashes; 32 characters at most.
    static func isRelease(_ text: String) -> Bool {
        guard (1...32).contains(text.count) else { return false }
        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(numbers.count), numbers.allSatisfy({ isDigits($0) }) else {
            return false
        }
        guard parts.count == 2 else { return true }
        let suffix = parts[1]
        return !suffix.isEmpty
            && suffix.unicodeScalars.allSatisfy {
                $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "-")
            }
    }

    /// True for a line that names the interface: it starts with `interface` in any case. One the
    /// app cannot read as the word and a number, such as `interfaces 2`, leaves the tool unjudged.
    static func isInterfaceLine(_ line: String) -> Bool {
        line.prefix("interface".count).lowercased() == "interface"
    }

    /// The number of an interface line, such as `interface 2`, `Interface: 3` or `interface\t3`:
    /// ASCII digits naming 1 or more, after the word and an optional colon, with white space
    /// around the colon. Nil when the line names no such number.
    static func interfaceNumber(_ line: String) -> Int? {
        guard isInterfaceLine(line) else { return nil }
        var rest = line.dropFirst("interface".count).drop { $0.isWhitespace }
        if rest.first == ":" { rest = rest.dropFirst().drop { $0.isWhitespace } }
        guard isDigits(rest), let number = Int(rest), number >= 1 else { return nil }
        return number
    }

    private static func isDigits(_ text: Substring) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }
}

/// A call the tool cannot answer: it needs a later interface than the tool speaks, or a tool not
/// known to speak this app's interface answered with its own usage text. The words never quote the
/// tool's output and compare no versions: they say what to do, then name both versions apart.
public struct ToolMismatch: Error, LocalizedError, Equatable, Sendable {
    /// What the tool's `--version` named, or nil when it named no release.
    public let tool: ToolVersion?

    public init(tool: ToolVersion?) { self.tool = tool }

    /// The notice's first line, the same in the menu and in Manage accounts.
    public static let leadText =
        "The command line tool is out of date. Update it to use every feature:"

    /// The message up to the command, for a screen that shows the command with a Copy button.
    public var lead: String { Self.leadText }

    public var command: String { ToolInterface.updateCommand }

    /// The small line under the command, such as "Tool 1.3.0 (interface 1), app 1.3.0
    /// (interface 2).", or nil when the tool named no release.
    public var detail: String? { ToolVersion.versions(of: tool) }

    /// One line, for a command's failure: what to do and the command that does it.
    public var text: String { lead + " " + command }

    public var errorDescription: String? { text }
}

/// A call that a tool at this app's interface or a later one answered with its own usage text, so
/// the tool did not accept it though it lacks no call the app makes. The words never quote that
/// text and give no upgrade advice: they say so, name the command that checks the setup, then
/// both versions.
public struct ToolRejection: Error, LocalizedError, Equatable, Sendable {
    /// What the tool's `--version` named, or nil when it named no release.
    public let tool: ToolVersion?

    public init(tool: ToolVersion?) { self.tool = tool }

    /// The first line, the same in the menu's refresh error, the Manage accounts bar and beside
    /// the Fable setting.
    public static let leadText = "The command line tool did not accept this command."
    /// The command the second line names, which a screen gives a Copy button.
    public static let doctorCommand = "agent-balancer doctor"
    public static let stepText = "Run \(doctorCommand) in Terminal for details."

    public var lead: String { Self.leadText }

    public var step: String { Self.stepText }

    public var command: String { Self.doctorCommand }

    /// The small last line, the one an out-of-date tool's notice ends with, or nil when the tool
    /// named no release.
    public var detail: String? { ToolVersion.versions(of: tool) }

    /// One line, for a screen that shows text only: the first two lines.
    public var text: String { lead + " " + step }

    public var errorDescription: String? { text }
}

/// Which file a check read: the real target's device, inode, size and modification time, so an
/// answer kept for a path stays with the binary that gave it.
struct ToolFile: Equatable, Sendable {
    let device: Int64
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanoseconds: Int

    /// The file at `path`, its links followed, or nil when it cannot be read.
    static func at(_ path: String) -> ToolFile? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return ToolFile(
            device: Int64(info.st_dev), inode: UInt64(info.st_ino), size: Int64(info.st_size),
            seconds: Int(info.st_mtimespec.tv_sec), nanoseconds: Int(info.st_mtimespec.tv_nsec))
    }
}

/// The answer of the last check, shared by every copy of a runner, so the screens can show it.
final class ToolCheckStore: @unchecked Sendable {
    private let lock = NSLock()
    private var path: String?
    private var file: ToolFile?
    private var version: ToolVersion?

    /// Keeps the answer of a check of `file` at `path` and returns the answer that stands. The
    /// next command asks again after an answer that judged nothing. Only a second check that
    /// raced a first one and judged nothing returns the answer the first one just kept, for the
    /// same file at the same path.
    @discardableResult
    func record(_ version: ToolVersion?, at path: String, file: ToolFile?) -> ToolVersion? {
        lock.lock()
        defer { lock.unlock() }
        if version == nil, path == self.path, let file, file == self.file, let kept = self.version {
            return kept
        }
        self.path = path
        self.file = file
        self.version = version
        return version
    }

    /// The answer kept for `path` while the same file is still there: a check that judged
    /// something. Nil for another file, for a file that cannot be read and after an answer that
    /// judged nothing, so each of those is asked again.
    func kept(at path: String, file: ToolFile?) -> ToolVersion? {
        lock.lock()
        defer { lock.unlock() }
        guard path == self.path, let file, file == self.file else { return nil }
        return version
    }

    /// The last answer when it was for `path`, else nil.
    func version(at path: String) -> ToolVersion? {
        lock.lock()
        defer { lock.unlock() }
        return self.path == path ? version : nil
    }
}

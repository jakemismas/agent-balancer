import Core
import Foundation

/// A planted vendor sign-in: the file under the temporary home and the token-shaped value inside.
struct PlantedSignIn: Sendable {
    let engine: String
    let path: String
    let canary: Canary
}

/// What a walk of a tree finds at one path, without following a link.
struct TreeEntry: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case file, folder, link }
    let kind: Kind
    let size: Int
    let mode: Int
    let modified: Double
    let digest: Int
    let target: String?
}

enum TreeSnapshot {
    /// Every path under `root`, relative to it, but not the folders named in `skipping` (relative
    /// to `root`). A link is an entry of its own and is never followed.
    static func take(_ root: URL, skipping: Set<String> = []) -> [String: TreeEntry] {
        var found: [String: TreeEntry] = [:]
        walk(root, relative: "", skipping: skipping, into: &found)
        return found
    }

    private static func walk(
        _ folder: URL, relative: String, skipping: Set<String>,
        into found: inout [String: TreeEntry]
    ) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names.sorted() {
            let path = relative.isEmpty ? name : relative + "/" + name
            if skipping.contains(path) { continue }
            let url = folder.appendingPathComponent(name)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            else { continue }
            let type = attributes[.type] as? FileAttributeType
            let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            switch type {
            case .typeSymbolicLink:
                let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
                found[path] = TreeEntry(
                    kind: .link, size: 0, mode: mode, modified: modified, digest: 0, target: target)
            case .typeDirectory:
                found[path] = TreeEntry(
                    kind: .folder, size: 0, mode: mode, modified: 0, digest: 0, target: nil)
                walk(url, relative: path, skipping: skipping, into: &found)
            default:
                let data = (try? Data(contentsOf: url)) ?? Data()
                found[path] = TreeEntry(
                    kind: .file, size: size, mode: mode, modified: modified,
                    digest: data.hashValue, target: nil)
            }
        }
    }

    /// The paths that differ between two snapshots, as `added`, `removed` or `changed`.
    static func differences(_ before: [String: TreeEntry], _ after: [String: TreeEntry]) -> [String]
    {
        var out: [String] = []
        for path in after.keys where before[path] == nil { out.append("added " + path) }
        for (path, entry) in before {
            if let now = after[path] {
                if now != entry { out.append("changed " + path) }
            } else {
                out.append("removed " + path)
            }
        }
        return out.sorted()
    }
}

/// The fake engine homes of one temporary home: the folders each vendor's program keeps its
/// sign-in in, and the folder the tool would make for an engine account.
enum EngineHomes {
    static func token(_ prefix: String) -> String { prefix + Canary.randomTail(40) }

    /// One sign-in file per name of the denylist, at the place its vendor keeps it. The home the
    /// tool makes for an engine account (`~/.agent-balancer/engines/<engine>/<label>/`) is not
    /// planted here: `add` makes it, so the Codex folder scenario plants its sign-in once `add`
    /// has run (`CodexFolderCLITests`).
    static func signIns() -> [PlantedSignIn] {
        let claude = "sk-" + "ant-" + "oat01-"
        func made(_ engine: String, _ file: String, _ path: String, _ prefix: String)
            -> PlantedSignIn
        {
            PlantedSignIn(
                engine: engine, path: path,
                canary: Canary(name: "\(engine)-\(file)", value: token(prefix)))
        }
        return [
            made(Engine.claude, "signin", ".claude/" + CredentialDenylist.claudeSignIn, claude),
            made(Engine.claude, "account", CredentialDenylist.claudeAccount, claude),
            made(Engine.codex, "signin", ".codex/" + CredentialDenylist.codexSignIn, "eyJ"),
            made(
                Engine.antigravity, "signin", ".gemini/" + CredentialDenylist.geminiSignIn,
                "ya29."),
            made(
                Engine.antigravity, "accounts", ".gemini/" + CredentialDenylist.geminiAccounts,
                "ya29."),
        ]
    }

    /// Writes every planted file under `home`, the way a vendor's own program would: private.
    static func plant(_ planted: [PlantedSignIn], under home: URL) throws {
        for item in planted {
            let url = home.appendingPathComponent(item.path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let body = "{\"access_token\":\"\(item.canary.value)\"}"
            try body.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    /// Everything under the home folder but the tool's own data folder and the fakes' records:
    /// the tool writes only under `~/.agent-balancer/`.
    static let outsideTheDataFolder: Set<String> = [".agent-balancer", ".ab-fake"]
}

/// Failure text with no canary in it: a canary shows as its name.
enum LeakMask {
    static func masked(_ text: String, _ canaries: [Canary]) -> String {
        var out = text
        for canary in canaries where !canary.value.isEmpty {
            out = out.replacingOccurrences(of: canary.value, with: "<\(canary.name)>")
        }
        // Whatever else is token-shaped goes too.
        let shaped = "sk-" + "ant-[A-Za-z0-9_-]*|eyJ[A-Za-z0-9_-]{20,}|ya29\\.[A-Za-z0-9_-]{20,}"
        return out.replacingOccurrences(
            of: shaped, with: "<token>", options: .regularExpression)
    }
}

/// What a run produced that a scan reads: the text of each stream and every regular file under a
/// folder, never through a link.
enum Gathered {
    static func regularFiles(under root: URL, skipping: Set<String> = []) -> [String: Data] {
        var out: [String: Data] = [:]
        func walk(_ folder: URL, _ relative: String) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names.sorted() {
                let path = relative.isEmpty ? name : relative + "/" + name
                if skipping.contains(path) { continue }
                let url = folder.appendingPathComponent(name)
                let type =
                    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type]
                    as? FileAttributeType
                if type == .typeDirectory {
                    walk(url, path)
                } else if type == .typeRegular {
                    out[path] = (try? Data(contentsOf: url)) ?? Data()
                }
            }
        }
        walk(root, "")
        return out
    }

    /// The names of the canaries found in `data`, never their values.
    static func found(_ canaries: [Canary], in data: Data) -> [String] {
        canaries.filter {
            Data($0.value.utf8).isEmpty ? false : data.range(of: Data($0.value.utf8)) != nil
        }
        .map(\.name)
    }
}

extension CLIHome {
    /// The fake `codex` and `agy` beside the fake `claude`, in the temporary home only.
    func installVendorFakes() throws {
        for name in ["codex", "agy"] {
            let target = home.appendingPathComponent(".local/bin/\(name)")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(
                at: fixtures.appendingPathComponent("bin/\(name)"), to: target)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: target.path)
        }
    }
}

/// The answers of the fake `codex app-server` in a temporary home, shaped by the recorded schema,
/// with every personal fact a vendor reply holds planted as a canary.
enum CodexStage {
    static func window(_ percent: Int, minutes: Int, reset: Int) -> String {
        "{\"usedPercent\":\(percent),\"windowDurationMins\":\(minutes),\"resetsAt\":\(reset)}"
    }

    /// The `result` of the rate limits read, the windows in the order given.
    static func limits(
        _ windows: [String], allowed: String = "true", canaries: [Canary] = []
    ) -> String {
        func value(_ name: String) -> String {
            canaries.first { $0.name == name }?.value ?? "none"
        }
        let primary = windows.first ?? "null"
        let secondary = windows.count > 1 ? windows[1] : "null"
        return
            "{\"ordinaryUsageAllowed\":\(allowed),\"rateLimits\":{\"limitId\":\"codex\","
            + "\"primary\":\(primary),\"secondary\":\(secondary),\"credits\":null,"
            + "\"planType\":\"\(value("plan-name"))\",\"extra\":\"\(value("prompt"))\"},"
            + "\"accountId\":\"\(value("account-id"))\",\"rateLimitUpsell\":{\"text\":\"\(value("org-name"))\"}}"
    }

    static func account(signedIn: Bool = true, canaries: [Canary] = []) -> String {
        func value(_ name: String) -> String {
            canaries.first { $0.name == name }?.value ?? "none"
        }
        let who =
            signedIn
            ? "{\"type\":\"chatgpt\",\"email\":\"\(value("email"))\",\"planType\":\"\(value("plan-name"))\"}"
            : "null"
        return
            "{\"account\":\(who),\"userId\":\"\(value("account-id"))\",\"requiresOpenaiAuth\":true}"
    }

    static func initialize(canaries: [Canary] = []) -> String {
        let folder = canaries.first { $0.name == "home-path" }?.value ?? "/none"
        return
            "{\"userAgent\":\"codex/0.177.4\",\"codexHome\":\"\(folder)\",\"platformFamily\":\"unix\",\"platformOs\":\"macos\"}"
    }
}

/// The answers of the fake `agy`: the doc-derived reply of `Tests/Fixtures/antigravity`, with its
/// reset times filled in so the reader believes them.
enum AgyStage {
    static let fixture = "antigravity/usage_reply_doc_derived.json"

    /// The one variable through which a debug build's reader takes a test window, set to the
    /// window around the fakes' version that a recorded reply will give the table. Without it no
    /// read of Antigravity starts anything.
    static let window = ["AGENT_BALANCER_TEST_AGY_WINDOW": "1.5.0...1.5.999"]

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    /// The fixture's reply, its five-hour resets `five` seconds and its weekly ones `week` seconds
    /// after `now`.
    static func docReply(
        now: Date = Date(), five: TimeInterval = 10_000, week: TimeInterval = 400_000
    ) throws -> String {
        try String(
            contentsOf: Support.root.appendingPathComponent("Tests/Fixtures/" + fixture),
            encoding: .utf8
        )
        .replacingOccurrences(of: "@RESET_5H@", with: iso(now.addingTimeInterval(five)))
        .replacingOccurrences(of: "@RESET_7D@", with: iso(now.addingTimeInterval(week)))
    }
}

extension CLIHome {
    /// Stages the fake `agy`: its version line, the reply of its usage read and its exit status.
    func stageAgy(reply: String? = nil, version: String = "agy 1.5.22", exit: Int = 0) throws {
        try fake("agy-stdout.txt", try reply ?? AgyStage.docReply())
        try fake("agy-version.txt", version + "\n")
        try fake("agy-exit", "\(exit)")
    }

    /// Every start of the fake `agy`, one line of arguments each.
    var agyStarts: [String] {
        fakeRecord("agy-args.log").split(separator: "\n").map(String.init)
    }
}

extension CLIHome {
    /// Stages good replies of the fake `codex`: a five-hour and a weekly window that reset soon
    /// enough to be believed, the version and, when `canaries` are given, their facts planted.
    func stageCodex(
        five: Int = 12, week: Int = 34, allowed: String = "true",
        version: String = "codex-cli 0.177.4", canaries: [Canary] = [], signedIn: Bool = true
    ) throws {
        let now = Int(Date().timeIntervalSince1970)
        let windows = [
            CodexStage.window(five, minutes: 300, reset: now + 10_000),
            CodexStage.window(week, minutes: 10080, reset: now + 400_000),
        ]
        try fake(
            "codex-reply-limits.json",
            CodexStage.limits(windows, allowed: allowed, canaries: canaries))
        try fake(
            "codex-reply-account.json", CodexStage.account(signedIn: signedIn, canaries: canaries))
        try fake("codex-reply-initialize.json", CodexStage.initialize(canaries: canaries))
        try fake("codex-version.txt", version + "\n")
    }
}

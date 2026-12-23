import Foundation

/// The two environments a child process can get (docs/ARCHITECTURE.md section 6.2).
public enum ChildEnvironment {
    /// The system folders come first: an admin group can write the Homebrew ones, so a program
    /// planted there must not shadow a system one such as `security`.
    static let fixedPathTail = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
    static let proxyNames = [
        "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE",
    ]
    static let passNames = ["USER", "LOGNAME", "LANG", "TMPDIR"]

    /// True when `folder` is the default Claude Code folder, which never gets `CLAUDE_CONFIG_DIR`.
    static func isDefaultFolder(_ folder: URL, context: ToolContext) -> Bool {
        isDefaultFolder(folder, default: context.defaultClaudeFolder)
    }

    private static func isDefaultFolder(_ folder: URL, default other: URL) -> Bool {
        func plain(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
        return folder.standardizedFileURL.path == other.standardizedFileURL.path
            || plain(folder) == plain(other)
    }

    /// The engine's own default folder, which never gets its home variable.
    static func defaultFolder(of spec: EngineSpec, context: ToolContext) -> URL? {
        switch spec.engine {
        case Engine.claude: return context.defaultClaudeFolder
        case Engine.codex: return context.home.appendingPathComponent(".codex", isDirectory: true)
        default: return nil
        }
    }

    /// The one pair a child of `spec` may get for an account folder: its home variable set to
    /// `folder`, or nothing when the engine has none or `folder` is its default.
    static func home(of spec: EngineSpec, folder: URL?, context: ToolContext) -> (
        name: String, path: String
    )? {
        guard let name = spec.homeVariable, let folder else { return nil }
        if let standard = defaultFolder(of: spec, context: context),
            isDefaultFolder(folder, default: standard)
        {
            return nil
        }
        return (name, folder.path)
    }

    /// Without `USER`, `claude auth status` calls a signed-in account signed out, so every child
    /// gets the user's own name whatever the caller has. With no user record, the caller's values
    /// stay.
    private static func setUserName(_ user: Env.UserRecord?, in env: inout [String: String]) {
        guard let user else { return }
        env["USER"] = user.name
        env["LOGNAME"] = user.name
    }

    /// Allowlist for probe and `auth status` children. Everything else is dropped, including the
    /// protected group and an ambient `CLAUDE_CONFIG_DIR`.
    public static func probe(
        context: ToolContext, programFolder: URL, configDir: URL?, passProxyEnv: Bool
    ) -> [String: String] {
        probe(
            spec: EngineTable.claude, context: context, programFolder: programFolder,
            configDir: configDir, passProxyEnv: passProxyEnv)
    }

    /// The same for the engine `spec`: the engine's home variable is the only name that is set
    /// beyond the allowlist. A test passes `user` to stand in for the user database.
    public static func probe(
        spec: EngineSpec, context: ToolContext, programFolder: URL, configDir: URL?,
        passProxyEnv: Bool, user: Env.UserRecord? = Env.userRecord()
    ) -> [String: String] {
        var env: [String: String] = [
            "PATH": programFolder.path + ":" + fixedPathTail,
            "HOME": context.home.path,
        ]
        for (name, value) in context.ambient {
            let allowed = passNames.contains(name) || name.hasPrefix("LC_")
            if allowed && !ProtectedEnv.isProtected(name) { env[name] = value }
        }
        setUserName(user, in: &env)
        if passProxyEnv {
            for name in proxyNames { if let v = context.ambient[name] { env[name] = v } }
        }
        if let home = home(of: spec, folder: configDir, context: context) {
            env[home.name] = home.path
        }
        return env
    }

    /// Names that tie the parent session's job, process or credential channel to a child, which a
    /// launched session of another account must not inherit.
    static let launchDropNames = [ProtectedEnv.jobDirVariable, ProtectedEnv.pidVariable]

    /// Every `CLAUDE_CODE_` name is dropped except these.
    static let launchPassCodeNames = [ProtectedEnv.childSessionVariable]

    static func dropsForLaunch(_ name: String) -> Bool {
        launchDropNames.contains(name)
            || (name.hasPrefix(ProtectedEnv.codePrefix) && !launchPassCodeNames.contains(name))
    }

    /// Switch for the ruling on unrelated vendor keys: true makes every list below all of
    /// `EnginePick.protectedNames` (a typed line all but `CLAUDE_CONFIG_DIR`), false keeps to the
    /// table below.
    static let stripsEveryListedName = false

    /// The one table of what each engine's child never receives from the caller, beside every
    /// engine home variable and, for Claude, the whole protected group.
    static let engineCredentialNames: [String: [String]] = [
        Engine.claude: [],
        Engine.codex: ["OPENAI_API_KEY", "CODEX_API_KEY"],
        Engine.antigravity: ["GEMINI_API_KEY", "GOOGLE_API_KEY"],
    ]

    /// Every engine's home variable: an ambient one could point a child at another account.
    static var engineHomeNames: [String] { EngineTable.specs.compactMap(\.homeVariable) }

    /// Names a child of `spec` loses before its own home variable is set: a person's launch drops
    /// them, and each recipe's `unsetEnv` names them for a launcher.
    static func strippedNames(for spec: EngineSpec, stripAll: Bool = stripsEveryListedName)
        -> [String]
    {
        if stripAll { return EnginePick.protectedNames }
        return engineHomeNames + (engineCredentialNames[spec.engine] ?? [])
    }

    /// Names that, set in the shell of a typed line for `spec`, change what its program reads: its
    /// own home variable and credential names, which a typed line cannot remove. Claude's typed
    /// line follows the ambient rule instead.
    static func typedRefusedNames(for spec: EngineSpec, stripAll: Bool = stripsEveryListedName)
        -> [String]
    {
        if stripAll {
            return EnginePick.protectedNames.filter { $0 != ProtectedEnv.configDirVariable }
        }
        return [spec.homeVariable].compactMap { $0 } + (engineCredentialNames[spec.engine] ?? [])
    }

    /// For a person's own interactive launch: the user's environment minus the protected group,
    /// with the user's own name and the terminal attached. `TERM` and `SSH_AUTH_SOCK` pass through.
    public static func person(context: ToolContext, configDir: URL?) -> [String: String] {
        person(spec: EngineTable.claude, context: context, configDir: configDir)
    }

    /// The same for the engine `spec`.
    public static func person(
        spec: EngineSpec, context: ToolContext, configDir: URL?,
        user: Env.UserRecord? = Env.userRecord()
    ) -> [String: String] {
        var env = context.ambient.filter {
            !ProtectedEnv.isProtected($0.key) && !dropsForLaunch($0.key)
        }
        for name in strippedNames(for: spec) { env[name] = nil }
        setUserName(user, in: &env)
        if let home = home(of: spec, folder: configDir, context: context) {
            env[home.name] = home.path
        }
        return env
    }
}

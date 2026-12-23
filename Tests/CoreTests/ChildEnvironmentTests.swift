import Foundation
import Testing

@testable import Core

@Suite struct ChildEnvironmentTests {
    let home = URL(fileURLWithPath: "/tmp/ab-env-home")
    let claudeDir = URL(fileURLWithPath: "/tmp/ab-env-home/.local/bin")

    func context(_ ambient: [String: String]) -> ToolContext {
        ToolContext(home: home, ambient: ambient)
    }

    var protectedAmbient: [String: String] {
        [
            "CLAUDE_CONFIG_DIR": "/elsewhere", ProtectedEnv.tokenVariable: Canaries.oauth(),
            "ANTHROPIC_API_KEY": Canaries.apiKey(), "ANTHROPIC_BASE_URL": "x",
            "CLAUDE_CODE_USE_BEDROCK": "1", "CLAUDE_CODE_USE_VERTEX": "1",
        ]
    }

    @Test func protectedGroupCoversEveryName() {
        for name in protectedAmbient.keys { #expect(ProtectedEnv.isProtected(name)) }
        #expect(!ProtectedEnv.isProtected("PATH"))
        #expect(!ProtectedEnv.isProtected("CLAUDE_CODE_CHILD_SESSION"))
    }

    @Test func theWholeClaudeCodePrefixIsProtectedExceptTheChatMarker() {
        for name in [
            "CLAUDE_CODE_GATEWAY_TOKEN", "CLAUDE_CODE_MANAGED_SETTINGS_PATH",
            "CLAUDE_CODE_ACCOUNT_UUID", "CLAUDE_CODE_SOMETHING_NEW", "ANTHROPIC_CUSTOM_HEADERS",
            "ANTHROPIC_FOUNDRY_API_KEY", "CLAUDE_ENV_FILE", "CLAUDE_CODE_SUBAGENT_MODEL",
            "ANTHROPIC_MODEL",
        ] {
            #expect(ProtectedEnv.isProtected(name), "\(name)")
        }
    }

    /// Names that carry a credential or choose the account, then names that do neither.
    static let credentialClass = [
        ProtectedEnv.tokenVariable, "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN",
        "ANTHROPIC_FOUNDRY_API_KEY", "ANTHROPIC_CUSTOM_HEADERS", "CLAUDE_CODE_OAUTH_REFRESH_TOKEN",
        "CLAUDE_CODE_OAUTH_SCOPES", "CLAUDE_CODE_API_KEY_FILE_DESCRIPTOR",
        "CLAUDE_CODE_GATEWAY_TOKEN_FILE_DESCRIPTOR", "CCR_AGENT_PROXY_TOKEN_FILE_DESCRIPTOR",
        "ANTHROPIC_BASE_URL", "ANTHROPIC_BEDROCK_BASE_URL", "CLAUDE_CODE_API_BASE_URL",
        "ANTHROPIC_PROFILE", "ANTHROPIC_CONFIG_DIR", "CLAUDE_CODE_USE_BEDROCK",
        "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_SECURESTORAGE_CONFIG_DIR",
        "CLAUDE_CODE_CUSTOM_OAUTH_URL", "CLAUDE_SESSION_INGRESS_TOKEN_FILE",
        "CLAUDE_BRIDGE_OAUTH_TOKEN", "CLAUDE_TRUSTED_DEVICE_TOKEN", "CLAUDE_BG_SESSION_CREDENTIAL",
        "USE_STAGING_OAUTH", "CLAUDE_LOCAL_OAUTH_API_BASE", "CCR_OAUTH_TOKEN_FILE",
    ]
    static let harmlessClass = [
        "CLAUDE_CODE_SUBAGENT_MODEL", "ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL",
        "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_MESSAGING_SOCKET",
        "CLAUDE_CODE_MESSAGING_TOKEN", "CLAUDE_CODE_ACCOUNT_UUID", "CLAUDE_CODE_SOMETHING_NEW",
        "CLAUDE_ENV_FILE", "CLAUDE_BG_AUTO_MEMORY_OFF", "CLAUDE_CODE_CHILD_SESSION", "PATH",
        ProtectedEnv.configDirVariable,
    ]

    @Test func onlyNamesThatCarryACredentialOrChooseTheAccountCountAsCredentials() {
        for name in Self.credentialClass {
            #expect(ProtectedEnv.carriesCredential(name), "\(name)")
            #expect(ProtectedEnv.isProtected(name), "\(name)")
        }
        for name in Self.harmlessClass {
            #expect(!ProtectedEnv.carriesCredential(name), "\(name)")
        }
    }

    @Test func hooksOffNamesAreFoundByWordsSoANewOneIsStillRefused() {
        for name in [
            "CLAUDE_CODE_SIMPLE", "CLAUDE_CODE_PERSONAL_HOOKS_OFF", "CLAUDE_CODE_RESTRICTED",
            "CLAUDE_CODE_RESTRICT_PERSONAL_CONFIG", "CLAUDE_CODE_SAFE_MODE",
            "CLAUDE_CODE_NEW_SAFE_X", "CLAUDE_CODE_DISABLE_PERMISSION_PROMPT_NOTIFY_HOOKS",
            "CLAUDE_CODE_NEW_HOOKS_X",
        ] {
            #expect(ProtectedEnv.mayDisableHooks(name), "\(name)")
        }
        for name in Self.namesThatLeaveHooksOn + ["CLAUDE_CODE_NEW_NAME_X"] {
            #expect(!ProtectedEnv.mayDisableHooks(name), "\(name)")
        }
        #expect(!ProtectedEnv.mayDisableHooks("CLAUDE_CODE_CHILD_SESSION"))
        #expect(!ProtectedEnv.mayDisableHooks("PATH"))
    }

    /// The six names claude 2.1.332 reads for something that leaves hooks on.
    static let namesThatLeaveHooksOn = [
        "CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS", "CLAUDE_CODE_RESUME_SESSIONSTART_HOOKS_WAIT_MS",
        "CLAUDE_CODE_HOOKS_SAME_THREAD", "CLAUDE_CODE_ENABLE_FUNCTION_HOOKS",
        "CLAUDE_CODE_SIMPLE_SYSTEM_PROMPT", "CLAUDE_CODE_FLEETVIEW_SIMPLE",
    ]

    /// Each of the six holds a word, so none is a dead entry, and none is a listed name or one a
    /// launcher unsets by name.
    @Test func theNamesThatLeaveHooksOnHoldAWordAndAreListedNowhereElse() {
        #expect(ProtectedEnv.hooksStayOnNames == Set(Self.namesThatLeaveHooksOn))
        let listed = Set(
            ProtectedEnv.behaviorNames + ProtectedEnv.settingsSourceNames + Recipe.unsetNames)
        #expect(ProtectedEnv.hooksStayOnNames.isDisjoint(with: listed))
        for name in ProtectedEnv.hooksStayOnNames {
            let worded = ["SIMPLE", "SAFE", "RESTRICT", "HOOKS"].contains { name.contains($0) }
            #expect(worded && name.hasPrefix(ProtectedEnv.codePrefix), "\(name)")
        }
    }

    /// A name of capitals, digits and underscores prints whole to 128 characters, the 65th and
    /// the 128th included, and is cut after that; another shape never prints as it is.
    @Test func aHooksOffNameIsShownWholeUpTo128Characters() {
        let real = "CLAUDE_CODE_DISABLE_PERMISSION_PROMPT_NOTIFY_HOOKS"
        #expect(ProtectedEnv.displayName(real) == real)
        for length in [65, 128] {
            let name = "CLAUDE_CODE_" + String(repeating: "X", count: length - 12)
            #expect(ProtectedEnv.displayName(name) == name, "\(length)")
        }
        let long = "CLAUDE_CODE_" + String(repeating: "X", count: 129 - 12)
        #expect(ProtectedEnv.displayName(long) == String(long.prefix(128)) + "...")
        #expect(
            ProtectedEnv.displayName("claude_code_" + String(repeating: "x", count: 70)).count < 70)
        #expect(ProtectedEnv.displayName("ANTHROPIC_\u{1B}]0;x") == "ANTHROPIC_\\u{1b}]0;x")
    }

    @Test func everySettingsSourceTheProgramReadsCountsAsHooksOff() {
        for name in [
            "CLAUDE_CODE_MANAGED_SETTINGS_PATH", "CLAUDE_CODE_REMOTE_SETTINGS_PATH",
            "CLAUDE_CODE_MOCK_REMOTE_SETTINGS",
        ] {
            #expect(ProtectedEnv.mayDisableHooks(name), "\(name)")
            #expect(ProtectedEnv.switchesHooksOff(name), "\(name)")
        }
        // A chat shell carries these, so they must never refuse a line.
        for name in [
            "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_SUBAGENT_MODEL",
            "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
            "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_EXECPATH", "CLAUDE_CODE_CHILD_SESSION",
            "CLAUDE_CODE_CHILD_NOTES_DIR", "CLAUDE_CODE_HOST_SHORT_TEMP_DIRS",
        ] {
            #expect(!ProtectedEnv.mayDisableHooks(name), "\(name)")
        }
        // The listed names alone, without the words; a settings file now follows the shell's rule.
        #expect(!ProtectedEnv.switchesHooksOff("CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS"))
        #expect(ProtectedEnv.switchesHooksOff("CLAUDE_CODE_SIMPLE"))
    }

    /// Login locations outside the older prefixes, and members of each plumbing family.
    static let loginLocationClass = [
        "CLAUDE_SECURESTORAGE_CONFIG_DIR", "CLAUDE_SESSION_INGRESS_TOKEN_FILE",
        "CLAUDE_TRUSTED_DEVICE_TOKEN", "CLAUDE_REMOTE_TOOLS_BRIDGE_URL", "USE_LOCAL_OAUTH",
        "USE_STAGING_OAUTH", "AGENT_PROXY_AUTH_TOKEN", "CLAUDE_LOCAL_OAUTH_API_BASE",
        "CLAUDE_LOCAL_OAUTH_CONSOLE_BASE", "CLAUDE_BG_SESSION_CREDENTIAL",
        "CLAUDE_BG_AUTH_SNAPSHOT_PATH", "CLAUDE_BG_SOCKET_TOKENS_PATH", "CLAUDE_BG_RV_AUTH",
        "CLAUDE_BRIDGE_OAUTH_TOKEN", "CLAUDE_BRIDGE_BASE_URL", "CLAUDE_BRIDGE_SESSION_INGRESS_URL",
        "CLAUDE_RUNNER_ACCOUNT_EMAIL", "CLAUDE_RUNNER_CLAUDE_BIN", "CCR_OAUTH_TOKEN_FILE",
        "CCR_SESSION_ACCOUNT_EMAIL", "CLAUDE_BG_BACKEND",
    ]

    @Test func theLoginLocationsAndPlumbingFamiliesAreProtected() {
        for name in Self.loginLocationClass {
            #expect(ProtectedEnv.isProtected(name), "\(name)")
        }
        // A name of the user's own stays usable for a caller's settings.
        for name in ["CLAUDE_ROLE", "CLAUDE_CLIENT", "CLAUDE_PROJECT_TAG", "USE_COLOR"] {
            #expect(!ProtectedEnv.isProtected(name), "\(name)")
        }
    }

    @Test func aPersonLaunchDropsTheStoredLoginFolderAndItsSiblings() {
        var ambient = Dictionary(uniqueKeysWithValues: Self.loginLocationClass.map { ($0, "x") })
        ambient["TERM"] = "xterm"
        ambient["CLAUDE_ROLE"] = "worker"
        let env = ChildEnvironment.person(context: context(ambient), configDir: nil)
        for name in Self.loginLocationClass { #expect(env[name] == nil, "\(name)") }
        #expect(env["TERM"] == "xterm")
        #expect(env["CLAUDE_ROLE"] == "worker")
        let probe = ChildEnvironment.probe(
            context: context(ambient), programFolder: claudeDir, configDir: nil, passProxyEnv: true)
        for name in Self.loginLocationClass { #expect(probe[name] == nil, "\(name)") }
    }

    @Test func probeEnvironmentIsAnAllowlist() {
        var ambient = protectedAmbient
        ambient["PATH"] = "/evil"
        ambient["USER"] = "me"
        ambient["LANG"] = "en_US.UTF-8"
        ambient["LC_ALL"] = "C"
        ambient["TMPDIR"] = "/tmp/x"
        ambient["HTTPS_PROXY"] = "http://proxy.example.com"
        ambient["AB_CANARY"] = Canaries.oauth()
        ambient["SSH_AUTH_SOCK"] = "/s"
        ambient["TERM"] = "xterm"
        let env = ChildEnvironment.probe(
            context: context(ambient), programFolder: claudeDir, configDir: nil,
            passProxyEnv: false)
        #expect(
            Set(env.keys) == ["PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR"])
        #expect(env["PATH"]!.hasPrefix(claudeDir.path + ":/usr/bin"))
        #expect(env["HOME"] == home.path)
    }

    @Test func theProbePathPutsTheSystemFoldersAheadOfHomebrewsAndTheProgramFolderFirst() {
        let env = ChildEnvironment.probe(
            context: context([:]), programFolder: claudeDir, configDir: nil, passProxyEnv: false)
        #expect(
            env["PATH"]
                == claudeDir.path
                + ":/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin")
    }

    @Test func proxyNamesPassOnlyWhenAsked() {
        let ambient = ["HTTPS_PROXY": "p", "NO_PROXY": "n", "SSL_CERT_FILE": "c"]
        let off = ChildEnvironment.probe(
            context: context(ambient), programFolder: claudeDir, configDir: nil,
            passProxyEnv: false)
        let on = ChildEnvironment.probe(
            context: context(ambient), programFolder: claudeDir, configDir: nil, passProxyEnv: true)
        #expect(off["HTTPS_PROXY"] == nil)
        #expect(on["HTTPS_PROXY"] == "p" && on["NO_PROXY"] == "n" && on["SSL_CERT_FILE"] == "c")
    }

    /// Claude Code answers "signed out" to a child without the user's name, so the caller's own
    /// values, missing, empty or another user's, never decide it.
    @Test(
        arguments: [
            [:], ["USER": "", "LOGNAME": ""], ["USER": "someone-else", "LOGNAME": "another"],
            ["LOGNAME": "another"],
        ] as [[String: String]])
    func everyChildGetsTheUsersOwnNameWhateverTheCallerPasses(ambient: [String: String]) {
        let own = NSUserName()
        for spec in EngineTable.specs {
            let probe = ChildEnvironment.probe(
                spec: spec, context: context(ambient), programFolder: claudeDir, configDir: nil,
                passProxyEnv: false)
            let person = ChildEnvironment.person(
                spec: spec, context: context(ambient), configDir: nil)
            for env in [probe, person] {
                #expect(env["USER"] == own && env["LOGNAME"] == own, "\(spec.engine)")
            }
        }
    }

    /// With no user record there is no name to set, so a child gets what the caller has and a
    /// missing name stays missing.
    @Test func withNoUserRecordTheCallersNamesPassAsTheyAre() {
        for ambient in [[:], ["USER": "pat"], ["USER": "pat", "LOGNAME": "pat"]]
            as [[String: String]]
        {
            let probe = ChildEnvironment.probe(
                spec: EngineTable.claude, context: context(ambient), programFolder: claudeDir,
                configDir: nil, passProxyEnv: false, user: nil)
            let person = ChildEnvironment.person(
                spec: EngineTable.claude, context: context(ambient), configDir: nil, user: nil)
            #expect(person == ambient)
            #expect(probe.filter { $0.key != "PATH" && $0.key != "HOME" } == ambient)
        }
    }

    @Test func configDirIsSetOnlyForANonDefaultFolder() {
        let ctx = context(["CLAUDE_CONFIG_DIR": "/ambient"])
        let other = home.appendingPathComponent("elsewhere/.claude")
        let set = ChildEnvironment.probe(
            context: ctx, programFolder: claudeDir, configDir: other, passProxyEnv: false)
        #expect(set["CLAUDE_CONFIG_DIR"] == other.path)
        let viaDefault = ChildEnvironment.probe(
            context: ctx, programFolder: claudeDir, configDir: ctx.defaultClaudeFolder,
            passProxyEnv: false)
        #expect(viaDefault["CLAUDE_CONFIG_DIR"] == nil)
        let none = ChildEnvironment.probe(
            context: ctx, programFolder: claudeDir, configDir: nil, passProxyEnv: false)
        #expect(none["CLAUDE_CONFIG_DIR"] == nil)
    }

    @Test func personLaunchKeepsTerminalAndAgentDropsProtectedGroup() {
        var ambient = protectedAmbient
        ambient["TERM"] = "xterm-256color"
        ambient["SSH_AUTH_SOCK"] = "/tmp/agent.sock"
        ambient["EDITOR"] = "vi"
        let env = ChildEnvironment.person(context: context(ambient), configDir: nil)
        #expect(env["TERM"] == "xterm-256color")
        #expect(env["SSH_AUTH_SOCK"] == "/tmp/agent.sock")
        #expect(env["EDITOR"] == "vi")
        for name in protectedAmbient.keys { #expect(env[name] == nil) }
    }

    @Test func personLaunchSetsConfigDirOnlyForNonDefault() {
        let ctx = context([:])
        let other = home.appendingPathComponent("acct/.claude")
        #expect(
            ChildEnvironment.person(context: ctx, configDir: other)["CLAUDE_CONFIG_DIR"]
                == other.path)
        #expect(
            ChildEnvironment.person(context: ctx, configDir: ctx.defaultClaudeFolder)[
                "CLAUDE_CONFIG_DIR"] == nil)
    }

    // MARK: what each engine's child receives (the table of the child-environment rule)

    static let sevenNames = [
        "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY",
        "GOOGLE_API_KEY", "XAI_API_KEY",
    ]

    /// Per engine: the listed names that still reach a person's launch, and the home variable
    /// the tool sets for a folder that is not the default.
    static let personTable: [(spec: EngineSpec, passes: Set<String>, home: String?)] = [
        (
            EngineTable.claude,
            ["OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"],
            "CLAUDE_CONFIG_DIR"
        ),
        (EngineTable.codex, ["GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"], "CODEX_HOME"),
        (
            EngineTable.specs.first { $0.engine == Engine.antigravity }!,
            ["OPENAI_API_KEY", "CODEX_API_KEY", "XAI_API_KEY"], nil
        ),
    ]

    func plantedEverything() -> [String: String] {
        var ambient = ["PATH": "/usr/bin", "USER": "me", "TERM": "xterm", "EDITOR": "vi"]
        for name in Self.sevenNames { ambient[name] = "planted" }
        for name in protectedAmbient.keys { ambient[name] = "planted" }
        ambient["ANTHROPIC_AUTH_TOKEN"] = "planted"
        return ambient
    }

    @Test(arguments: 0..<3)
    func aPersonLaunchGetsExactlyTheNamesOfTheTable(index: Int) {
        let row = Self.personTable[index]
        let ctx = context(plantedEverything())
        let base: Set<String> = ["PATH", "USER", "LOGNAME", "TERM", "EDITOR"]
        let env = ChildEnvironment.person(spec: row.spec, context: ctx, configDir: nil)
        #expect(Set(env.keys) == base.union(row.passes))
        let made = home.appendingPathComponent("acct", isDirectory: true)
        let folder = ChildEnvironment.person(spec: row.spec, context: ctx, configDir: made)
        let set = row.home.map { [$0] } ?? []
        #expect(Set(folder.keys) == base.union(row.passes).union(set))
        if let name = row.home { #expect(folder[name] == made.path) }
    }

    @Test(arguments: 0..<3)
    func aProbeGetsOnlyTheAllowlistAndItsOwnHome(index: Int) {
        let row = Self.personTable[index]
        let ctx = context(plantedEverything())
        let env = ChildEnvironment.probe(
            spec: row.spec, context: ctx, programFolder: claudeDir, configDir: nil,
            passProxyEnv: false)
        #expect(Set(env.keys) == ["PATH", "HOME", "USER", "LOGNAME"])
        let made = home.appendingPathComponent("acct", isDirectory: true)
        let folder = ChildEnvironment.probe(
            spec: row.spec, context: ctx, programFolder: claudeDir, configDir: made,
            passProxyEnv: false)
        #expect(
            Set(folder.keys)
                == Set(["PATH", "HOME", "USER", "LOGNAME"] + (row.home.map { [$0] } ?? [])))
        for name in Self.sevenNames where name != row.home {
            #expect(folder[name] == nil, "\(name)")
        }
    }

    @Test func theStripTableNamesEveryHomeVariableAndTheSwitchStripsAllSeven() {
        #expect(Set(ChildEnvironment.engineHomeNames) == ["CLAUDE_CONFIG_DIR", "CODEX_HOME"])
        for row in Self.personTable {
            let names = Set(ChildEnvironment.strippedNames(for: row.spec))
            #expect(names.isDisjoint(with: row.passes))
            #expect(names.union(row.passes) == Set(Self.sevenNames))
        }
        #expect(!ChildEnvironment.stripsEveryListedName)
        // Set, the switch makes every list all seven: each child, each recipe and each typed line,
        // where a typed line still leaves out the Claude home it cannot read.
        let six = Self.sevenNames.filter { $0 != "CLAUDE_CONFIG_DIR" }
        for spec in EngineTable.specs {
            #expect(
                ChildEnvironment.strippedNames(for: spec, stripAll: true) == Self.sevenNames,
                "\(spec.engine)")
            #expect(
                EnginePick.unsetNames(spec: spec, environment: [:], stripAll: true)
                    == Self.sevenNames, "\(spec.engine)")
            #expect(
                ChildEnvironment.typedRefusedNames(for: spec, stripAll: true) == six,
                "\(spec.engine)")
        }
        #expect(
            EnginePick.unsetNames(
                spec: EngineTable.codex, environment: ["CODEX_HOME": "/x"], stripAll: true)
                == Self.sevenNames.filter { $0 != "CODEX_HOME" })
        // The Claude recipe then lists the five keys too; its protected names already have the
        // Claude home. Neither list depends on what the environment of the pick holds.
        let planted = plantedForEveryEngine()
        let named = Self.namedClaudeNames
        for ambient in [planted, [:]] {
            #expect(
                Recipe.unsetNames(env: [:], ambient: ambient, stripAll: true)
                    == ProtectedEnv.baselineUnset + six + named)
            #expect(
                Recipe.unsetNames(env: [:], ambient: ambient)
                    == ProtectedEnv.baselineUnset + ["CODEX_HOME"] + named)
        }
        #expect(Recipe.unsetNames == ProtectedEnv.baselineUnset + ["CODEX_HOME"] + named)
    }

    /// Every credential, sign-in and shell-file name the code lists by name and a Claude child
    /// loses, beyond the fixed protected names, in name order: a launcher's list holds each
    /// whatever the environment of the pick holds.
    static let namedClaudeNames: [String] = ProtectedEnv.credentialNames
        .union(ProtectedEnv.loginLocationNames).union([ProtectedEnv.envFileVariable])
        .subtracting(ProtectedEnv.baselineUnset).sorted()

    @Test func theNamedNamesAreEveryListedCredentialAndSignInNameAndNoneOfTheFiveKeys() {
        let named = Self.namedClaudeNames
        #expect(named.count == 42)
        for name in [
            "ANTHROPIC_FOUNDRY_API_KEY", "CLAUDE_CODE_SESSION_ACCESS_TOKEN",
            "CLAUDE_BG_SESSION_CREDENTIAL", "USE_LOCAL_OAUTH", ProtectedEnv.envFileVariable,
        ] {
            #expect(named.contains(name), "\(name)")
        }
        #expect(Set(named).isDisjoint(with: Self.fiveKeys))
        let child = ChildEnvironment.person(
            context: context(Dictionary(uniqueKeysWithValues: named.map { ($0, "planted") })),
            configDir: nil)
        #expect(Set(child.keys).isDisjoint(with: named))
    }

    // MARK: one row per engine: what a person's launch, a probe and a launcher's child keep

    /// Claude's own credential names, planted beside the seven listed names.
    static let claudeCredentialNames = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", ProtectedEnv.tokenVariable,
    ]

    /// The keys of other vendors that a Claude child keeps.
    static let fiveKeys = [
        "OPENAI_API_KEY", "CODEX_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY",
    ]

    static let antigravity = EngineTable.specs.first { $0.engine == Engine.antigravity }!

    /// Per engine, of the planted names: what a person's launch keeps, the recipe's `unsetEnv`
    /// under a launcher, in order, and what the launcher's child then keeps.
    static let engineRows:
        [(spec: EngineSpec, person: Set<String>, unsetEnv: [String], launcher: Set<String>)] = [
            (
                EngineTable.claude, Set(fiveKeys),
                ProtectedEnv.baselineUnset + ["CODEX_HOME"] + namedClaudeNames, Set(fiveKeys)
            ),
            (
                EngineTable.codex, ["GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"],
                ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY"],
                Set(["GEMINI_API_KEY", "GOOGLE_API_KEY", "XAI_API_KEY"] + claudeCredentialNames)
            ),
            (
                antigravity, ["OPENAI_API_KEY", "CODEX_API_KEY", "XAI_API_KEY"],
                ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "GEMINI_API_KEY", "GOOGLE_API_KEY"],
                Set(["OPENAI_API_KEY", "CODEX_API_KEY", "XAI_API_KEY"] + claudeCredentialNames)
            ),
        ]

    func plantedForEveryEngine() -> [String: String] {
        var ambient = ["PATH": "/usr/bin", "USER": "me", "TERM": "xterm", "EDITOR": "vi"]
        for name in Self.sevenNames + Self.claudeCredentialNames { ambient[name] = "planted" }
        return ambient
    }

    /// The `unsetEnv` a launcher gets for a login account of `spec`'s engine. Antigravity has no
    /// recipe in this version, so its row is the list a pick would give it.
    func launcherUnsetEnv(_ spec: EngineSpec, context ctx: ToolContext) throws -> [String] {
        switch spec.engine {
        case Engine.claude:
            let file = home.appendingPathComponent(".agent-balancer/files/a/l-1.json")
            let account = Account(label: "a", kind: Kind.login, role: Role.pool)
            return try ClaudeProvider(context: ctx).with(launchFile: file)
                .recipe(for: account, caller: nil).unsetNames
        case Engine.codex:
            var account = Account(label: "cx", kind: Kind.login, role: Role.pool)
            account.engine = Engine.codex
            return try CodexProvider().recipe(for: account, caller: nil).unsetNames
        default:
            return EnginePick.unsetNames(spec: spec, environment: [:])
        }
    }

    @Test(arguments: 0..<3)
    func eachEngineChildKeepsExactlyItsRowOfTheTable(index: Int) throws {
        let row = Self.engineRows[index]
        let planted = plantedForEveryEngine()
        let ctx = context(planted)
        let base: Set<String> = ["PATH", "USER", "TERM", "EDITOR"]
        let listed = Set(Self.sevenNames + Self.claudeCredentialNames)
        let person = ChildEnvironment.person(spec: row.spec, context: ctx, configDir: nil)
        #expect(
            Set(person.keys) == base.union(row.person).union(["LOGNAME"]), "\(row.spec.engine)")
        #expect(listed.subtracting(person.keys) == listed.subtracting(row.person))
        let probe = ChildEnvironment.probe(
            spec: row.spec, context: ctx, programFolder: claudeDir, configDir: nil,
            passProxyEnv: false)
        #expect(Set(probe.keys) == ["PATH", "HOME", "USER", "LOGNAME"], "\(row.spec.engine)")
        // A launcher starts the program with its own environment minus `unsetEnv`.
        let unset = try launcherUnsetEnv(row.spec, context: ctx)
        #expect(unset == row.unsetEnv, "\(row.spec.engine): \(unset)")
        let kept = Set(planted.keys).subtracting(unset)
        #expect(kept == base.union(row.launcher), "\(row.spec.engine)")
        #expect(listed.subtracting(kept) == listed.subtracting(row.launcher))
    }

    @Test func aTypedLineOfEachEngineIsRefusedOnlyForItsOwnHomeAndKeys() {
        #expect(
            ChildEnvironment.typedRefusedNames(for: EngineTable.codex) == [
                "CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY",
            ])
        #expect(
            ChildEnvironment.typedRefusedNames(for: Self.antigravity) == [
                "GEMINI_API_KEY", "GOOGLE_API_KEY",
            ])
        // A test engine has no key row, so only its own home variable refuses its line.
        #expect(ChildEnvironment.typedRefusedNames(for: FakeEngine.spec("fakea")) == ["CODEX_HOME"])
    }
}

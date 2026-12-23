import Foundation

/// The tools the MCP server lists: `status` and `pick`, and no other. Neither runs a recipe or
/// writes outside the tool's own data folder, and a pick starts only the sign-in checks and usage
/// probes the `pick` command starts.
public enum MCPTool: String, CaseIterable, Sendable {
    case status
    case pick

    var summary: String {
        switch self {
        case .status:
            return
                "Every account's saved usage, sign-in state and next launch: the JSON document `agent-balancer status --json --cached` prints, without any account's email or plan name and without the names of running sessions. Starts no child process. It informs; only pick decides a launch."
        case .pick:
            return
                "Choose the account for the next launch: the pick of `agent-balancer pick --json --caller launcher` with the same inputs, run in this server's environment, with the same lease, the same picks.log line and the same JSON answer. A pick runs the same sign-in checks and usage probes that command runs, and the server never runs the recipe. Start the program the answer names with your own environment minus every name in unsetEnv and each name of the protected families your environment holds (\(Self.families)), plus every entry of env, and with args after your own flags. When your environment has no USER, or an empty one, set it to your user name: without it, Claude Code calls a signed-in account signed out. unsetEnv names a family name the tool does not list by name only when this server's environment holds it, and never \(ProtectedEnv.checkpointVariable), without which an editor's chat cannot rewind code, nor \(Self.editorEntry). Keep \(ProtectedEnv.entryPointVariable) only with that value and only in a chat you start for the editor, even when unsetEnv names it: your own value decides, not this server's. Without it, Claude Code records the chat as if a script had started it, and its documentation says that the session picker leaves such a chat out. With it, the managed settings of an organization may not load, as in a chat that the editor starts by itself. Remove it from a worker of your own, also when unsetEnv does not name it: the shell of an editor's chat can hand it down. One pick is for one launch; never reuse a recipe. A null label means nothing fits: do not launch."
        }
    }

    private static let editorEntry =
        "\(ProtectedEnv.entryPointVariable) with the exact value \(ProtectedEnv.editorEntryPoint)"

    /// The protected families a launcher removes from its own environment, named from the group
    /// itself, since `unsetEnv` can list only the names the code knows.
    static var families: String {
        let plumbing = ProtectedEnv.plumbingPrefixes
        let code = ProtectedEnv.codePrefix
        return "every \(ProtectedEnv.anthropicPrefix) name, every \(code) name but "
            + "\(ProtectedEnv.childSessionVariable), \(ProtectedEnv.checkpointVariable) and, for "
            + "an editor's chat, \(editorEntry), and every "
            + plumbing.dropLast().joined(separator: ", ") + " and " + (plumbing.last ?? "")
            + " name"
    }

    /// The tool's input schema: an object schema that names each input and takes no other.
    var inputSchema: [String: Any] {
        switch self {
        case .status:
            return ["type": "object", "properties": [String: Any](), "additionalProperties": false]
        case .pick:
            var properties: [String: Any] = [:]
            for input in PickInputs.all {
                var schema: [String: Any] = ["type": input.type, "description": input.summary]
                if input.type == "array" { schema["items"] = ["type": "string"] }
                properties[input.name] = schema
            }
            return ["type": "object", "properties": properties, "additionalProperties": false]
        }
    }

    /// The tool as `tools/list` lists it.
    var definition: [String: Any] {
        ["name": rawValue, "description": summary, "inputSchema": inputSchema]
    }
}

/// How a tool call ended.
enum MCPToolOutcome: Equatable {
    /// The arguments break the tool's input schema, so nothing ran.
    case invalid(String)
    /// The JSON the matching command prints, or, where that command exits 1, its error text.
    case answer(text: String, isError: Bool)
}

/// The two tools' work, in the server's own process.
struct MCPTools: Sendable {
    let context: ToolContext

    func call(_ tool: MCPTool, arguments: [String: Any]) -> MCPToolOutcome {
        switch tool {
        case .status: return status(arguments)
        case .pick: return pick(arguments)
        }
    }

    /// `status --json --cached` without any email, plan name or session name, from the function
    /// that command prints, so no child process starts.
    func status(_ arguments: [String: Any]) -> MCPToolOutcome {
        if let name = arguments.keys.sorted().first {
            return .invalid("status takes no input, and got \(Display.safe(name, limit: 64)).")
        }
        do {
            let text = try StatusBuilder.mcpText(of: StatusBuilder.cachedText(context: context))
            return .answer(text: text, isError: false)
        } catch {
            return .answer(text: ToolError.text(of: error), isError: true)
        }
    }

    /// `pick --json --caller launcher` with the same inputs: the same lease, the same picks.log
    /// line and the same answer. A refusal is the command's error text.
    func pick(_ arguments: [String: Any]) -> MCPToolOutcome {
        let request: PickRequest
        do {
            request = try PickInputs.request(arguments)
        } catch {
            return .invalid((error as? PickInputs.Invalid)?.reason ?? "the inputs do not parse.")
        }
        do {
            let answer = try PickService(context: context).answer(request)
            return .answer(text: try answer.jsonText(), isError: false)
        } catch {
            return .answer(text: ToolError.text(of: error), isError: true)
        }
    }
}

/// The inputs of the pick tool. Each one is the value of one `pick` flag, and `--caller` is
/// always `launcher`.
enum PickInputs {
    struct Input: Sendable {
        let name: String
        let type: String
        let summary: String
    }

    /// An input that breaks the schema, named in `reason`.
    struct Invalid: Error {
        let reason: String
    }

    static let all = [
        Input(
            name: "model", type: "string",
            summary:
                "The model the session starts with, as --model takes it; start the session with the same one."
        ),
        Input(
            name: "settings", type: "object",
            summary: "Your own settings for the session, the JSON object --settings takes."),
        Input(
            name: "fullLogin", type: "boolean",
            summary: "Offer only accounts with a full login, as --full-login does."),
        Input(
            name: "exclude", type: "array",
            summary: "Labels to leave out of this pick, as repeated --exclude flags."),
        Input(
            name: "dryRun", type: "boolean",
            summary: "Decide only, as --dry-run does: no lease, no launch file and no recipe."),
        Input(
            name: "engine", type: "string",
            summary:
                "Judge only the accounts of this engine (claude or codex), as --engine does."
        ),
        Input(
            name: "task", type: "string",
            summary: "Judge the engines a person listed for this task, as --task does."),
    ]

    static var names: [String] { all.map(\.name) }

    /// The request the inputs ask for. Throws `Invalid` for an input the schema does not name
    /// and for a value of the wrong type.
    static func request(_ arguments: [String: Any]) throws -> PickRequest {
        for name in arguments.keys.sorted() where !names.contains(name) {
            throw Invalid(reason: "pick has no input \(Display.safe(name, limit: 64)).")
        }
        return PickRequest(
            model: try string(arguments, "model"), settings: try settings(arguments),
            fullLogin: try bool(arguments, "fullLogin") ?? false, caller: .launcher,
            exclude: try strings(arguments, "exclude") ?? [],
            dryRun: try bool(arguments, "dryRun") ?? false, engine: try string(arguments, "engine"),
            task: try string(arguments, "task"))
    }

    static func string(_ arguments: [String: Any], _ name: String) throws -> String? {
        guard let value = arguments[name] else { return nil }
        guard let text = value as? String else {
            throw Invalid(reason: "\(name) must be a string.")
        }
        return text
    }

    /// A JSON boolean only: a number is refused, though Foundation would read 1 as true.
    static func bool(_ arguments: [String: Any], _ name: String) throws -> Bool? {
        guard let value = arguments[name] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw Invalid(reason: "\(name) must be true or false.")
        }
        return number.boolValue
    }

    static func strings(_ arguments: [String: Any], _ name: String) throws -> [String]? {
        guard let value = arguments[name] else { return nil }
        guard let texts = value as? [String] else {
            throw Invalid(reason: "\(name) must be a list of strings.")
        }
        return texts
    }

    /// The settings object as the text `--settings` takes; the pick checks it as it checks that.
    static func settings(_ arguments: [String: Any]) throws -> String? {
        guard let value = arguments["settings"] else { return nil }
        guard let object = value as? [String: Any],
            let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { throw Invalid(reason: "settings must be a JSON object.") }
        return String(decoding: data, as: UTF8.self)
    }
}

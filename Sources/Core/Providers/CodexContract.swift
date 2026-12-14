import Foundation

/// The wire the tool speaks to `codex app-server`: constants only. The four requests are fixed text;
/// nothing in them comes from config, a vendor file or vendor output.
public enum CodexWire {
    public static let initializeID = 1
    public static let accountID = 2
    public static let rateLimitsID = 3

    /// `initialize`, then `initialized`, then the two reads. `experimentalApi` and
    /// `requestAttestation` are required booleans and stay off. `refreshToken` is false, so the
    /// vendor's program is never asked to refresh a sign-in, and `excludeResetCreditDetails` is
    /// the flag the schema names for background usage polls. The reserve flag that lives in the
    /// same params object is never sent.
    public static var requests: [Data] {
        [
            #"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"agent_balancer","title":null,"version":"\#(Version.current)"},"capabilities":{"experimentalApi":false,"requestAttestation":false}}}"#,
            #"{"method":"initialized"}"#,
            #"{"method":"account/read","id":2,"params":{"refreshToken":false}}"#,
            #"{"method":"account/rateLimits/read","id":3,"params":{"excludeResetCreditDetails":true}}"#,
        ].map { Data($0.utf8) }
    }

    /// The window lengths in minutes, by the name a reading keeps them under. A window is matched
    /// by its length and never by its place in the reply.
    public static let windowMinutes: [Int: String] = [
        300: WindowName.fiveHour, 10080: WindowName.sevenDay,
    ]
}

/// The one door from the vendor's bytes to a `Reading`. Unknown keys are ignored. A field the
/// contract reads that is missing, mistyped or out of range makes the whole read unavailable: no
/// value is ever taken as 0. An account id, a user id, an email, a plan name and the program's
/// folder never leave this function.
enum CodexContract {
    /// What the answers of one exchange say: a reading, or why there is none. A failure names a
    /// field of the contract and never holds vendor text.
    static func read(_ output: RunOutput, now: Date) -> ReadOutcome {
        if output.timedOut { return .unavailable(.timeout) }
        if output.truncated { return .unavailable(.vendorChanged(field: "reply size")) }
        var answers: [Int: [String: Any]] = [:]
        for line in output.stdout.split(separator: "\n") {
            guard
                let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8)))
                    as? [String: Any], let id = integer(object["id"])
            else { continue }
            answers[id] = object
        }
        guard let initialized = answers[CodexWire.initializeID] else {
            return .unavailable(.vendorChanged(field: "initialize"))
        }
        guard initialized["error"] == nil, initialized["result"] is [String: Any] else {
            return .unavailable(.vendorChanged(field: "initialize"))
        }
        do {
            guard try account(answers[CodexWire.accountID]) else { return .unavailable(.signedOut) }
        } catch let drift as CodexDrift {
            return .unavailable(drift.reason)
        } catch {
            return .unavailable(.vendorChanged(field: "account/read"))
        }
        guard let limits = answers[CodexWire.rateLimitsID] else {
            return .unavailable(.vendorChanged(field: "account/rateLimits/read"))
        }
        return rateLimits(limits, now: now)
    }

    /// Whether `account/read` says an account is signed in. Only that survives.
    static func account(_ answer: [String: Any]?) throws -> Bool {
        guard let answer, answer["error"] == nil, let result = answer["result"] as? [String: Any]
        else { throw CodexDrift("account/read") }
        guard let required = result["requiresOpenaiAuth"] as? NSNumber,
            CFGetTypeID(required) == CFBooleanGetTypeID()
        else { throw CodexDrift("requiresOpenaiAuth") }
        switch result["account"] {
        case nil, is NSNull: return false
        case is [String: Any]: return true
        default: throw CodexDrift("account")
        }
    }

    static func rateLimits(_ answer: [String: Any], now: Date) -> ReadOutcome {
        func drift(_ field: String) -> ReadOutcome { .unavailable(.vendorChanged(field: field)) }
        guard answer["error"] == nil, let result = answer["result"] as? [String: Any],
            let snapshot = result["rateLimits"] as? [String: Any]
        else { return drift("rateLimits") }
        var allowed: Bool?
        switch result["ordinaryUsageAllowed"] {
        case nil, is NSNull: allowed = nil
        case let value as NSNumber where CFGetTypeID(value) == CFBooleanGetTypeID():
            allowed = value.boolValue
        default: return drift("ordinaryUsageAllowed")
        }
        var windows: [String: WindowReading] = [:]
        for key in ["primary", "secondary"] {
            switch snapshot[key] {
            case nil, is NSNull: continue
            case let raw as [String: Any]:
                do {
                    guard let found = try window(raw, now: now) else { continue }
                    // Two windows of one length cannot be told apart, so neither is trusted.
                    guard windows[found.name] == nil else { return drift(key + " length") }
                    windows[found.name] = found.reading
                } catch let issue as CodexDrift {
                    return .unavailable(issue.reason.prefixed(key))
                } catch {
                    return drift(key)
                }
            default: return drift(key)
            }
        }
        // The weekly window is the one the pick cannot do without.
        guard windows[WindowName.sevenDay] != nil else {
            return drift(WindowName.sevenDay)
        }
        var reading = Reading(
            source: ReadingSource.appServer,
            readAt: Date(timeIntervalSince1970: floor(now.timeIntervalSince1970)),
            windows: windows)
        reading.engine = Engine.codex
        reading.allowed = allowed
        return .reading(reading)
    }

    /// One window: `usedPercent` from 0 to 100, a length in minutes that is a whole number of at
    /// least 1 or null, and a reset time in Unix seconds or null. A window of a length the tool
    /// does not name is read for its shape and then dropped.
    static func window(_ raw: [String: Any], now: Date) throws -> (
        name: String, reading: WindowReading
    )? {
        guard let used = number(raw["usedPercent"]), used.isFinite, used >= 0, used <= 100 else {
            throw CodexDrift("usedPercent")
        }
        var minutes: Int?
        switch raw["windowDurationMins"] {
        case nil, is NSNull: minutes = nil
        default:
            guard let value = integer(raw["windowDurationMins"]), value >= 1 else {
                throw CodexDrift("windowDurationMins")
            }
            minutes = value
        }
        var resets: Date?
        switch raw["resetsAt"] {
        case nil, is NSNull: resets = nil
        default:
            guard let seconds = number(raw["resetsAt"]), seconds.isFinite, seconds >= 0 else {
                throw CodexDrift("resetsAt")
            }
            resets = Date(timeIntervalSince1970: seconds)
        }
        guard let minutes, let name = CodexWire.windowMinutes[minutes] else { return nil }
        let readAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        // A reset time far outside the window it belongs to would pin the window, so it fails.
        if let resets, !ResetBounds.contains(resets, window: name, readAt: readAt) {
            throw CodexDrift("resetsAt")
        }
        return (name, WindowReading(usedPercent: used, resetsAt: resets, readAt: readAt))
    }

    /// A JSON number, never a boolean.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        return number.doubleValue
    }

    /// A JSON number with no fraction that fits an `Int`.
    static func integer(_ value: Any?) -> Int? {
        guard let double = number(value), double.rounded() == double,
            abs(double) < 9_007_199_254_740_992
        else { return nil }
        return Int(double)
    }
}

extension Unavailable {
    /// The same failure, naming the window it came from.
    fileprivate func prefixed(_ place: String) -> Unavailable {
        guard case .vendorChanged(let field) = self else { return self }
        return .vendorChanged(field: place + "." + field)
    }
}

/// A reason a reply is out of contract, carried as an error inside the contract's own functions.
struct CodexDrift: Error {
    let reason: Unavailable
    init(_ field: String) { reason = .vendorChanged(field: field) }
}

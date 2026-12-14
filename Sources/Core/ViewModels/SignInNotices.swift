import Foundation

/// One macOS notification the app owes for an account whose sign-in is near its end or past it.
public struct SignInNotice: Equatable, Sendable {
    public var account: String
    /// The sign-in's notice key, the instant `signin-noted --ends-at` records.
    public var endsAt: Date
    public var title: String
    public var body: String
}

/// Shows a notice. The live one belongs to the app; the rule and its tests never touch the system.
@MainActor
public protocol SignInNotifier: AnyObject {
    func deliver(_ notice: SignInNotice)
}

/// An account's sign-in (by its notice key) that a notice was posted for in this process.
public struct PostedNotice: Hashable, Sendable {
    public var account: String
    public var endsAt: Date
}

extension SnapshotSignIn {
    /// What identifies one sign-in for notices: the later end when Claude Code documents a range,
    /// else the only end. Both of its sources agree on it, so a failed `--text` read, which moves
    /// `endsAt` to the later date, leaves it alone, and a new sign-in changes it. A sign-in with
    /// no end has no key, and no notice.
    public var noticeKey: Date? { latestEndsAt ?? endsAt }
}

public enum SignInNotices {
    /// The notices due for a status: the sign-in level reads warning or error, an end is known,
    /// the tool's record (`notifiedEndsAt`) is not the sign-in's notice key, and this process has
    /// not posted for that key. The account is named by its label, the one name every row of the
    /// status carries.
    public static func due(_ snapshot: StatusSnapshot, posted: Set<PostedNotice>) -> [SignInNotice]
    {
        var out: [SignInNotice] = []
        for a in snapshot.accounts {
            guard ConfigValidator.isValidLabel(a.label), let sign = a.signIn,
                let key = sign.noticeKey
            else { continue }
            guard sign.level == "warning" || sign.level == "error" else { continue }
            if sign.notifiedEndsAt == key { continue }
            if posted.contains(PostedNotice(account: a.label, endsAt: key)) { continue }
            out.append(
                notice(label: a.label, sign: sign, key: key, shown: SignInShown(level: sign.level)))
        }
        return out
    }

    static func notice(label: String, sign: SnapshotSignIn, key: Date, shown: SignInShown)
        -> SignInNotice
    {
        let name = Display.safe(label, limit: 64)
        let ended = shown == .error
        let day = LoginKind.shortDate(ended ? key : (sign.endsAt ?? key))
        var body = ended ? "Ended \(day)." : "Ends \(day)."
        if let command = MenuBuilder.allowedSignInCommand(sign.command, label: label) {
            body += " Run: \(command)"
        }
        return SignInNotice(
            account: label, endsAt: key,
            title: ended ? "\(name) sign-in has ended" : "\(name) sign-in ends soon", body: body)
    }
}

/// Decides and delivers. A posted notice is kept in memory, so the frequent file reads never post
/// twice, and waits as pending until the tool has been told (`signin-noted`), which is where the
/// record lives. A denied permission counts as posted.
@MainActor
public final class SignInNoticeCenter {
    private let notifier: SignInNotifier
    private var posted: Set<PostedNotice> = []
    /// Accounts whose notice is posted but not yet recorded by the tool, with the notice key it was
    /// for.
    public private(set) var pending: [String: Date] = [:]

    public init(notifier: SignInNotifier) { self.notifier = notifier }

    /// Posts what is due and returns the labels newly waiting to be recorded. Pending entries
    /// for removed accounts, whose end has moved on (signed in again) or that the tool already
    /// recorded are dropped.
    public func process(_ snapshot: StatusSnapshot) -> [String] {
        // An account the list no longer holds has nothing left to record.
        let listed = Set(snapshot.accounts.map(\.label))
        pending = pending.filter { listed.contains($0.key) }
        for a in snapshot.accounts {
            guard let end = pending[a.label] else { continue }
            if a.signIn?.noticeKey != end || a.signIn?.notifiedEndsAt == end {
                pending[a.label] = nil
            }
        }
        var fresh: [String] = []
        for notice in SignInNotices.due(snapshot, posted: posted) {
            posted.insert(PostedNotice(account: notice.account, endsAt: notice.endsAt))
            pending[notice.account] = notice.endsAt
            notifier.deliver(notice)
            fresh.append(notice.account)
        }
        return fresh
    }

    /// The tool recorded the notice for `label` at `end`. A newer sign-in's entry stays, so a
    /// record that was still in flight when the person signed in again cannot clear it.
    public func recorded(_ label: String, end: Date) {
        if pending[label] == end { pending[label] = nil }
    }
}

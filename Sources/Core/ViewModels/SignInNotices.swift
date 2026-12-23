import Foundation

/// One macOS notification the app owes for an account whose sign-in is near its end or past it.
public struct SignInNotice: Equatable, Sendable {
    public var account: String
    /// The sign-in's notice key, the instant `signin-noted --ends-at` records.
    public var endsAt: Date
    public var title: String
    public var body: String
}

/// Shows a notice and says whether macOS took it. The live one belongs to the app; the rule and
/// its tests never touch the system.
@MainActor
public protocol SignInNotifier: AnyObject {
    func deliver(_ notice: SignInNotice) async -> Bool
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
    /// not posted for that key. An ended account gets none, since signing in would not make it
    /// usable. The account is named by its label, the one name every row of the status carries.
    public static func due(
        _ snapshot: StatusSnapshot, posted: Set<PostedNotice>, now: Date = Date()
    ) -> [SignInNotice] {
        var out: [SignInNotice] = []
        for a in snapshot.accounts {
            guard a.state != "ended", ConfigValidator.isValidLabel(a.label), let sign = a.signIn,
                let key = sign.noticeKey
            else { continue }
            guard sign.level == "warning" || sign.level == "error" else { continue }
            if sign.notifiedEndsAt == key { continue }
            if posted.contains(PostedNotice(account: a.label, endsAt: key)) { continue }
            out.append(
                notice(
                    label: a.label, sign: sign, key: key, shown: SignInShown(level: sign.level),
                    now: now))
        }
        return out
    }

    static func notice(
        label: String, sign: SnapshotSignIn, key: Date, shown: SignInShown, now: Date
    ) -> SignInNotice {
        let name = Display.safe(label, limit: 64)
        let ended = shown == .error
        var parts: [String] = []
        if !ended {
            let day = SignIn.firstEndDay(sign.endsAt ?? key, source: sign.endsSource)
            parts.append("Ends \(day).")
        } else if now >= key {
            // A sign-in rejected before its end has no day it ended on.
            parts.append("Ended \(LoginKind.shortDate(key)).")
        }
        if let command = MenuBuilder.allowedSignInCommand(sign.command, label: label) {
            parts.append("Run: \(command)")
        }
        return SignInNotice(
            account: label, endsAt: key,
            title: ended ? "\(name) sign-in has ended" : "\(name) sign-in ends soon",
            body: parts.joined(separator: " "))
    }
}

/// Decides and delivers. A notice is tried once in this process, so the frequent file reads never
/// post twice, and only one that macOS took waits as pending until the tool has been told
/// (`signin-noted`), which is where the record lives. One that macOS refused is not recorded, so
/// the next start tries it again.
@MainActor
public final class SignInNoticeCenter {
    private let notifier: SignInNotifier
    private var posted: Set<PostedNotice> = []
    /// Accounts whose notice macOS took but the tool has not recorded, with the notice key it was
    /// for.
    public private(set) var pending: [String: Date] = [:]

    public init(notifier: SignInNotifier) { self.notifier = notifier }

    /// Posts what is due and returns the labels whose notice macOS took, now waiting to be
    /// recorded. It may wait for the person's answer to the permission question, so no caller
    /// holds a lock or a refresh while it runs. Pending entries for removed accounts, whose end
    /// has moved on (signed in again) or that the tool already recorded are dropped.
    public func process(_ snapshot: StatusSnapshot, now: Date = Date()) async -> [String] {
        // An account the list no longer holds has nothing left to record.
        let listed = Set(snapshot.accounts.map(\.label))
        pending = pending.filter { listed.contains($0.key) }
        for a in snapshot.accounts {
            guard let end = pending[a.label] else { continue }
            // A row that names no end says nothing about this one, so the record waits.
            if let key = a.signIn?.noticeKey, key != end { pending[a.label] = nil }
            if a.signIn?.notifiedEndsAt == end { pending[a.label] = nil }
        }
        let due = SignInNotices.due(snapshot, posted: posted, now: now)
        // Every notice is marked before the first wait, so a later read cannot post it twice.
        for notice in due {
            posted.insert(PostedNotice(account: notice.account, endsAt: notice.endsAt))
        }
        var given: [String] = []
        for notice in due where await notifier.deliver(notice) {
            pending[notice.account] = notice.endsAt
            given.append(notice.account)
        }
        return given
    }

    /// The tool recorded the notice for `label` at `end`. A newer sign-in's entry stays, so a
    /// record that was still in flight when the person signed in again cannot clear it.
    public func recorded(_ label: String, end: Date) {
        if pending[label] == end { pending[label] = nil }
    }
}

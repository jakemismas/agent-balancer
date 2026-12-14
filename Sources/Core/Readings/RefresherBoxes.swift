import Foundation

final class DuplicateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = DuplicateCheck.notRun
    var value: DuplicateCheck {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}

final class Results: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int: AccountRefresh] = [:]
    func set(_ index: Int, _ value: AccountRefresh) {
        lock.lock()
        items[index] = value
        lock.unlock()
    }
    func slots(count: Int) -> [AccountRefresh?] {
        lock.lock()
        defer { lock.unlock() }
        return (0..<count).map { items[$0] }
    }
}

/// Hands each account's index to one probe thread, starting at `first` and going on in list order
/// from the top after the last, until every account is taken or it is closed.
final class AccountQueue: @unchecked Sendable {
    private let lock = NSLock()
    private let count: Int
    private let first: Int
    private var taken = 0
    private var closed = false

    init(count: Int, first: Int) {
        self.count = count
        self.first = first
    }

    func next() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard !closed, taken < count else { return nil }
        taken += 1
        return (first + taken - 1) % count
    }

    func close() {
        lock.lock()
        closed = true
        lock.unlock()
    }
}

/// The accounts a probe began for before the refresh closed at its deadline. Once it is closed,
/// no probe begins, plain or Fable.
final class Begun: @unchecked Sendable {
    private let lock = NSLock()
    private var indexes: Set<Int> = []
    private var closed = false

    /// Notes that a probe of `index` begins, or returns false once the refresh is closed.
    func begin(_ index: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return false }
        indexes.insert(index)
        return true
    }

    func close() {
        lock.lock()
        closed = true
        lock.unlock()
    }

    func contains(_ index: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return indexes.contains(index)
    }
}

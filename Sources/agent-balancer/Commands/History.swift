import ArgumentParser
import Core
import Foundation

struct HistoryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "history", abstract: "Show each account's readings over time.")

    @Flag(name: .long, help: "Print the answer as JSON.")
    var json = false

    @Option(name: .long, help: "Only this account.")
    var label: String?

    @Option(name: .long, help: "Only readings since this time or span. The default is 24h.")
    var since: String?

    @Option(name: .long, help: "At most this many readings per account, from 1 to 1000.")
    var limit: Int?

    func run() throws {
        let context = try ToolContext.current()
        let config = try ConfigStore(context: context).loadRequired()
        let answer = try ReadingHistory(context: context).answer(
            HistoryQuery(label: label, since: since, limit: limit), config: config)
        // A label in no account and in no history file is a typo, not an empty history.
        if let label, answer.accounts.isEmpty { throw ToolError(Messages.noAccountLabelled(label)) }
        if json {
            print(String(decoding: try StatusDocument.encoder().encode(answer), as: UTF8.self))
            return
        }
        for account in answer.accounts {
            print(
                "\(Display.safe(account.label)): \(Display.count(account.readings.count, "reading"))"
            )
            for reading in account.readings {
                let week = reading.weekly?.usedPercent.map { Display.percent1($0) } ?? "n/a"
                let stamp = ISO8601DateFormatter().string(from: reading.at)
                print("  \(stamp) \(Display.safe(reading.state)) week \(week)")
            }
        }
    }
}

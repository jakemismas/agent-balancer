import Foundation

extension Display {
    /// A count with its noun in the right number: `1 reading`, `2 readings`.
    public static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)" + (number == 1 ? "" : "s")
    }
}

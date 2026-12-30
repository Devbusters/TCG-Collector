import Foundation

enum Currency: String, CaseIterable, Identifiable {
    case euro = "EUR", dollar = "USD"

    var id: Self { self }
    var symbol: String { self == .euro ? "€" : "$" }
    var name: String { self == .euro ? "Euros" : "US Dollars" }

    func format(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: rawValue).presentation(.narrow))
    }

    /// Never shows a missing price as zero.
    func format(_ cents: Int?) -> String {
        cents.map { format($0) as String } ?? "No price"
    }
}

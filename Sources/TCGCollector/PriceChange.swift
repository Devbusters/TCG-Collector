import CatalogueKit
import CollectionKit
import SwiftUI

/// How one copy's price today compares with what was paid for it, in the currency it was paid in.
struct PriceChange: Equatable {
    var paid: Int
    var now: Int
    var currency: Currency

    /// Nil without both prices.
    init?(paid: Paid?, card: CataloguedCard?, finish: String) {
        guard let paid, let currency = Currency(rawValue: paid.currency),
              let now = card?.price(finish: finish, currency: paid.currency) else { return nil }
        self.init(paid: paid.cents, now: now, currency: currency)
    }

    init(paid: Int, now: Int, currency: Currency) {
        self.paid = paid
        self.now = now
        self.currency = currency
    }

    var cents: Int { now - paid }

    /// The size of the change, as in "0,40 € (23%)". The direction is said separately.
    var amount: String {
        let money = currency.format(abs(cents)) as String
        return percentage.map { "\(money) (\($0))" } ?? money
    }

    /// Nil for a card that was free.
    var percentage: String? {
        guard paid > 0 else { return nil }
        return (Double(abs(cents)) / Double(paid)).formatted(.percent.precision(.fractionLength(0)))
    }

    var text: String {
        cents == 0 ? "No change" : "\(cents > 0 ? "Up" : "Down") \(amount)"
    }
}

/// An arrow with the difference. The arrow carries the meaning, so it doesn't rest on colour.
struct PriceChangeLabel: View {
    var change: PriceChange
    /// Shows only the percentage, for small spaces.
    var isShort = false

    var body: some View {
        HStack(spacing: 3) {
            if change.cents == 0 {
                Text("No change").foregroundStyle(.secondary)
            } else {
                Image(systemName: change.cents > 0 ? "arrow.up" : "arrow.down")
                    .foregroundStyle(change.cents > 0 ? .green : .red)
                    .fontWeight(.bold)
                Text(isShort ? change.percentage ?? change.amount : change.amount)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(change.text)
        .help("\(change.text) since you paid \(change.currency.format(change.paid) as String)")
    }
}

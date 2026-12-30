import CatalogueKit
import CollectionKit
import Foundation

enum Currency: String, CaseIterable, Identifiable {
    case euro = "EUR", dollar = "USD"

    var id: Self { self }
    var symbol: String { self == .euro ? "€" : "$" }
    var name: String { self == .euro ? "Euros" : "US Dollars" }

    func format(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.currency(code: rawValue).presentation(.narrow))
    }

    /// Reads a typed amount, with a point or a comma. Nil if it isn't clearly one.
    static func cents(from text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces).replacing(",", with: ".")
        guard text.wholeMatch(of: /\d{1,7}(\.\d{0,2})?/) != nil,
              let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return NSDecimalNumber(decimal: amount * 100).intValue
    }

    /// An amount as it would be typed.
    static func typed(_ cents: Int) -> String {
        (Decimal(cents) / 100).formatted(.number.grouping(.never).precision(.fractionLength(2)))
    }

    /// Never shows a missing price as zero.
    func format(_ cents: Int?) -> String {
        cents.map { format($0) as String } ?? "No price"
    }
}

/// What a printing sells for in one finish.
struct FinishPrice: Equatable {
    var finish: String
    var cents: Int

    /// Names the finish unless it's the usual one.
    func text(game: Game, currency: Currency) -> String {
        let price = currency.format(cents) as String
        return finish == "nonfoil" ? price : "\(price) \(game.name(ofFinish: finish).lowercased())"
    }
}

extension CataloguedCard {
    /// The price of the first finish that has one, to compare printings by.
    func firstPrice(game: Game, currency: Currency) -> FinishPrice? {
        for finish in game.finishes where printing.finishes.contains(finish.id) {
            if let cents = price(finish: finish.id, currency: currency.rawValue) {
                return FinishPrice(finish: finish.id, cents: cents)
            }
        }
        return nil
    }
}

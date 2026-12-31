import Foundation

/// Which printing a copy is. The name, set and number are kept with the collection so a card
/// can still be identified if its source changes or drops the ID.
public struct CardReference: Sendable, Equatable {
    public var game: String
    public var source: String
    public var sourceID: String
    public var name: String
    public var setCode: String
    public var setName: String
    public var collectorNumber: String

    public init(
        game: String, source: String, sourceID: String, name: String,
        setCode: String, setName: String, collectorNumber: String
    ) {
        self.game = game
        self.source = source
        self.sourceID = sourceID
        self.name = name
        self.setCode = setCode
        self.setName = setName
        self.collectorNumber = collectorNumber
    }
}

/// What one copy cost, in the currency it was bought in.
public struct Paid: Sendable, Equatable {
    public var cents: Int
    public var currency: String

    public init(cents: Int, currency: String) {
        self.cents = cents
        self.currency = currency
    }
}

/// What tells one copy of a printing from another.
public struct CopyDetails: Sendable, Equatable {
    public var finish: String
    public var condition: String
    public var language: String
    /// Nil if it isn't known.
    public var paid: Paid?
    /// The binder or box it's kept in. Empty if that isn't known.
    public var place: String

    public init(
        finish: String, condition: String, language: String, paid: Paid? = nil, place: String = ""
    ) {
        self.finish = finish
        self.condition = condition
        self.language = language
        self.paid = paid
        self.place = place
    }
}

/// Identical copies of one printing.
public struct CollectionEntry: Identifiable, Sendable, Equatable {
    public var id: Int64
    public var card: CardReference
    public var details: CopyDetails
    public var quantity: Int
    public var addedAt: Date
    public var notes: String
}

/// Copies to add to the collection, with everything known about them.
public struct NewCopies: Sendable, Equatable {
    public var card: CardReference
    public var details: CopyDetails
    public var quantity: Int
    public var addedAt: Date
    public var notes: String

    public init(
        card: CardReference, details: CopyDetails, quantity: Int, addedAt: Date, notes: String
    ) {
        self.card = card
        self.details = details
        self.quantity = quantity
        self.addedAt = addedAt
        self.notes = notes
    }
}

/// What an edit changed, so it can be undone.
public struct CollectionEdit: Sendable, Equatable {
    var before: [CollectionEntry] = []
    var after: [CollectionEntry] = []
    var touched: Set<Int64> = []

    public var isEmpty: Bool { touched.isEmpty }
    public func touches(_ id: Int64) -> Bool { touched.contains(id) }

    /// Keeps how an entry was before this edit first changed it.
    mutating func note(_ entry: CollectionEntry) {
        if touched.insert(entry.id).inserted { before.append(entry) }
    }
}

import Foundation
import GRDB
import Testing
@testable import CollectionKit

@Suite final class DeckTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tcg-tests-\(UUID())")

    deinit { try? FileManager.default.removeItem(at: folder) }

    @Test func readsArenaLists() {
        let list = DeckList("""
            About
            Name Burn

            Commander
            1 Krenko, Mob Boss (DDT) 52

            Deck
            4 Lightning Bolt (M10) 146
            2x Fire // Ice
            Sol Ring
            # a comment
            20 Mountain *F*

            Sideboard
            3 Smash to Smithereens [ORI]
            ???
            """)
        #expect(list.name == "Burn" && list.unread == ["???"])
        #expect(list.lines.map(\.name) == ["Krenko, Mob Boss", "Lightning Bolt", "Fire // Ice", "Sol Ring", "Mountain", "Smash to Smithereens"])
        #expect(list.lines.map(\.quantity) == [1, 4, 2, 1, 20, 3])
        #expect(list.lines.map(\.board) == [.commander, .main, .main, .main, .main, .side])
        #expect(list.lines[1].setCode == "m10" && list.lines[1].collectorNumber == "146")
        #expect(list.lines[5].setCode == "ori" && list.lines[5].collectorNumber == nil)
    }

    @Test func findsTheSideboardWithoutHeadings() {
        #expect(DeckList("4 Shock\r\n20 Mountain\r\n\r\n2 Negate").lines.map(\.board) == [.main, .main, .side])
        #expect(DeckList("4 Shock\nSB: 2 Negate\n1 Opt").lines.map(\.board) == [.main, .side, .main])
        #expect(DeckList("// Creatures (4)\n4 Elf\n\n// Lands\n9 Forest\n\nSideboard:\n1 Duress").lines.map(\.board) == [.main, .main, .side])
        // Gaps between groups, as the second part is too big for a sideboard.
        #expect(DeckList("4 Shock\n\n20 Mountain").lines.map(\.board) == [.main, .main])
        #expect(DeckList("1 Borrowing 100,000 Arrows\n1 +2 Mace\n1 _____").lines.map(\.name) == ["Borrowing 100,000 Arrows", "+2 Mace"])
    }

    @Test func savesTheDecksPicture() throws {
        let store = try CollectionStore(folder: folder)
        var deck = Deck(name: "Burn", cards: [.init(cardID: "bolt", name: "Bolt", board: .main, quantity: 4)])
        deck = try store.save(deck, game: "magic", source: "scryfall")
        #expect(deck.pictureCardID == nil)
        deck.pictureCardID = "bolt"
        try store.save(deck, game: "magic", source: "scryfall")
        #expect(try CollectionStore(folder: folder).decks(game: "magic", source: "scryfall").map(\.pictureCardID) == ["bolt"])
    }

    @Test func savesDecks() throws {
        let store = try CollectionStore(folder: folder)
        var deck = Deck(name: "Burn", format: "modern", cards: [
            .init(cardID: "bolt", name: "Lightning Bolt", board: .main, quantity: 3),
            .init(cardID: "bolt", name: "Lightning Bolt", board: .main, quantity: 1),
            .init(cardID: "bolt", name: "Lightning Bolt", printingID: "lea-161", board: .side, quantity: 1),
        ], createdAt: Date(timeIntervalSince1970: 1_798_000_000))
        #expect(deck.count(.main) == 4 && deck.cards.count == 2)
        deck = try store.save(deck, game: "magic", source: "scryfall")
        #expect(deck.id != 0)
        #expect(try store.decks(game: "magic", source: "scryfall") == [deck])

        var changed = deck
        changed.name = "Burn 2"
        changed.cards.removeLast()
        #expect(try store.save(changed, game: "magic", source: "scryfall").id == deck.id)
        #expect(try store.decks(game: "magic", source: "scryfall") == [changed])

        try store.deleteDeck(deck.id)
        #expect(try store.decks(game: "magic", source: "scryfall").isEmpty)
        // Undoing a removal gives it back its ID.
        #expect(try store.save(deck, game: "magic", source: "scryfall") == deck)
        #expect(try store.decks(game: "magic", source: "scryfall") == [deck])

        // Decks alone are worth a backup.
        try store.backUpIfNeeded()
        #expect(try store.backups().count == 1)
    }

    @Test func keepsPlacesApart() throws {
        let store = try CollectionStore(folder: folder)
        let bolt = CardReference(
            game: "magic", source: "scryfall", sourceID: "bolt", name: "Lightning Bolt",
            setCode: "lea", setName: "Alpha", collectorNumber: "161")
        func at(_ place: String) -> CopyDetails {
            CopyDetails(finish: "nonfoil", condition: "NM", language: "en", place: place)
        }
        for place in ["", "Box 10", "Box 2", "Box 2"] { try store.add(bolt, at(place)) }
        #expect(try store.places() == ["Box 2", "Box 10"])
        #expect(try store.entries().map(\.quantity) == [1, 1, 2])

        // Renaming a place to one that exists joins the copies.
        let ids = try store.entries().filter { $0.details.place == "Box 10" }.map(\.id)
        let edit = try store.edit(ids) { $0.details.place = "Box 2" }
        #expect(try store.entries().map(\.quantity).sorted() == [1, 3])
        try store.undo(edit)
        #expect(try store.places() == ["Box 2", "Box 10"])

        let csv = CollectionCSV.text(try store.entries(), game: .magic)
        let back = try ImportFile(Data(csv.utf8), game: .magic)
        #expect(back.lines.map(\.place) == ["", "Box 10", "Box 2"])
        let manaBox = "Name,Set code,ManaBox ID,Binder Name,Binder Type\nShock,m10,1,Boxes,binder\n"
        #expect(try ImportFile(Data(manaBox.utf8), game: .magic).lines.first?.place == "Boxes")
    }
}

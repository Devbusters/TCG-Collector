import Foundation
import Testing
@testable import CollectionKit

@Suite struct CollectionCSVTests {
    @Test func writesEveryDetail() {
        let entry = CollectionEntry(
            id: 1,
            card: CardReference(
                game: "magic", source: "scryfall", sourceID: "abc", name: "Kongming, \"Sleeping Dragon\"",
                setCode: "ptk", setName: "Portal Three Kingdoms", collectorNumber: "★7"),
            details: CopyDetails(finish: "foil", condition: "LP", language: "ja",
                                 paid: Paid(cents: 1205, currency: "EUR"), place: "Box 1"),
            quantity: 3, addedAt: Date(timeIntervalSince1970: 1_798_000_000),
            notes: "signed\r\nfrom Ana")
        #expect(CollectionCSV.text([entry], game: .magic) == """
            Quantity,Name,Set Code,Set Name,Collector Number,Finish,Condition,Language,Purchase Price,Purchase Price Currency,Date Added,Notes,Location,Game,Source,Source ID\r
            3,"Kongming, ""Sleeping Dragon""\",ptk,Portal Three Kingdoms,★7,Foil,Light Played,Japanese,12.05,EUR,2026-12-23T04:26:40Z,"signed\r
            from Ana",Box 1,magic,scryfall,abc\r

            """)
        #expect(CollectionCSV.text([], game: .magic).split(separator: "\r\n").count == 1)
    }
}

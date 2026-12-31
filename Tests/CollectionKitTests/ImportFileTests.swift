import Foundation
import Testing
@testable import CollectionKit

@Suite struct ImportFileTests {
    private func read(_ text: String) throws -> ImportFile {
        try ImportFile(Data(text.utf8), game: .magic)
    }

    @Test func readsManaBox() throws {
        let file = try read("""
            Binder Name,Binder Type,Name,Set code,Set name,Collector number,Foil,Rarity,Quantity,ManaBox ID,Scryfall ID,Purchase price,Misprint,Altered,Signed,Condition,Language,Proxy,Purchase price currency,Added\r
            Boxes,binder,"Kongming, ""Sleeping Dragon""\",PTK,Portal Three Kingdoms,7,etched,rare,2,1,ABC-1,19.4,false,true,true,light_played,pt,false,EUR,2024-09-23T12:04:15.149Z\r
            Boxes,binder,Bolt,LEA,Alpha,161,normal,rare,1,1,ABC-2,,false,false,false,near_mint,en,false,EUR,2024-09-23T12:04:15.149Z\r
            Boxes,binder,Bolt,LEA,Alpha,161,normal,rare,1,1,ABC-2,1,false,false,false,near_mint,en,true,EUR,2024-09-23T12:04:15.149Z\r

            """)
        #expect(file.origin == "ManaBox")
        #expect(file.lines.count == 2)
        let line = file.lines[0]
        #expect(line.name == "Kongming, \"Sleeping Dragon\"" && line.sourceID == "abc-1")
        #expect(line.sets == ["PTK", "Portal Three Kingdoms"] && line.collectorNumber == "7")
        #expect(line.quantity == 2 && line.finish == "etched" && line.condition == "LP" && line.language == "pt")
        #expect(line.paidCents == 1940 && line.paidCurrency == "EUR")
        #expect(line.notes == "Altered, Signed")
        #expect(abs(line.addedAt!.timeIntervalSince1970 - 1_727_093_055.149) < 0.001)
        #expect(file.lines[1].paidCents == nil)
        #expect(file.problems == [.init(line: 4, name: "Bolt", reason: "It's a proxy.")])
        #expect(file.notes.isEmpty)
    }

    @Test func translatesTheAmericanScale() throws {
        let file = try read("""
            "Count","Tradelist Count","Name","Edition","Condition","Language","Foil","Tags","Last Modified","Collector Number","Alter","Proxy","Purchase Price"
            "1","1","Bolt","lea","Lightly Played","English","","","2024-01-01 10:00:00.000000","161","False","False","5.00"
            "1","1","Bolt","lea","Played","Japanese","foil","","2024-01-01 10:00:00.000000","161","False","False","0"
            "1","1","Bolt","lea","Near Mint","Klingon","etched","","2024-01-01 10:00:00.000000","161","False","False",""
            """)
        #expect(file.origin == "Moxfield")
        #expect(file.lines.map(\.condition) == ["EX", "GD", "NM"])
        #expect(file.lines.map(\.language) == ["en", "ja", nil])
        #expect(file.lines.map(\.finish) == [nil, "foil", "etched"])
        #expect(file.lines.map(\.paidCents) == [500, nil, nil])
        #expect(file.lines[0].paidCurrency == nil)
        #expect(file.notes.count == 4)
    }

    @Test func readsLPByTheOtherConditions() throws {
        #expect(try read("Name,Condition\nA,LP\nB,NM").lines[0].condition == "EX")
        #expect(try read("Name,Condition\nA,LP\nB,EX").lines[0].condition == "LP")
        #expect(try read("Name,Condition\nA,played").lines[0].condition == "PL")
        #expect(try read("Name,Condition\nA,Damaged\nB,Good").lines[0].condition == "PO")
    }

    @Test func readsOtherSeparatorsAndLineEndings() throws {
        let file = try read("\u{FEFF}sep=;\nName;Set;Qty;Notes\rA;x;3;\"one\r\ntwo\"\rB;x;0;\n\nC;x")
        #expect(file.lines.map(\.name) == ["A", "C"])
        #expect(file.lines[0].quantity == 3 && file.lines[0].notes == "one\r\ntwo")
        #expect(file.lines.map(\.number) == [3, 7])
        #expect(file.problems.map(\.line) == [5])
    }

    @Test func refusesWhatIsNotACardList() {
        #expect(throws: ImportError.notACardList) { try read("Date,Amount\n1,2") }
        #expect(throws: ImportError.empty) { try read("") }
        #expect(throws: ImportError.empty) { try read("Name,Set\n") }
    }

    @Test func readsAmounts() {
        #expect(ImportFile.cents("19.45") == 1945 && ImportFile.cents("0.1") == 10)
        #expect(ImportFile.cents("1.234,50 €") == 123_450 && ImportFile.cents("$1,234.5") == 123_450)
        #expect(ImportFile.cents("19.4500") == 1945)
        #expect(ImportFile.cents("-1") == nil && ImportFile.cents("free") == nil)
    }

    @Test func leavesOutOtherCurrencies() throws {
        let file = try read("Name,Purchase Price,Currency\nA,5,GBP\nB,5,usd")
        #expect(file.lines.map(\.paidCents) == [nil, 500] && file.lines[1].paidCurrency == "USD")
        #expect(file.notes.count == 1)
    }

    @Test func readsItsOwnExport() throws {
        let entry = CollectionEntry(
            id: 1,
            card: CardReference(
                game: "magic", source: "scryfall", sourceID: "abc", name: "A, \"B\"",
                setCode: "lea", setName: "Alpha", collectorNumber: "★7"),
            details: CopyDetails(finish: "nonfoil", condition: "LP", language: "zht",
                                 paid: Paid(cents: 0, currency: "USD")),
            quantity: 3, addedAt: Date(timeIntervalSince1970: 1_798_000_000), notes: "one\r\ntwo")
        let file = try read(CollectionCSV.text([entry], game: .magic))
        let line = try #require(file.lines.first)
        #expect(line.sourceID == "abc" && line.name == "A, \"B\"" && line.quantity == 3)
        #expect(line.finish == "nonfoil" && line.condition == "LP" && line.language == "zht")
        #expect(line.paidCents == 0 && line.paidCurrency == "USD")
        #expect(line.addedAt == entry.addedAt && line.notes == entry.notes && file.notes.isEmpty)
    }
}

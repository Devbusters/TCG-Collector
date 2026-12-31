import Testing
@testable import TCGCollector

@Suite struct CardSymbolTests {
    @Test func splitsSymbolsFromText() {
        #expect(CardSymbol.split("{2}{w/u}, {T}: Draw.") == [
            .symbol("2"), .symbol("W/U"), .text(", "), .symbol("T"), .text(": Draw."),
        ])
        #expect(CardSymbol.split("No symbols {} here {") == [.text("No symbols {} here {")])
        #expect(CardSymbol.split("").isEmpty)
    }

    @Test func readsSymbolsAloud() {
        #expect(CardSymbol.spoken("{T}: Add {G/P}.") == " tap : Add  green or Phyrexian .")
    }
}

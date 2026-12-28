import Testing
@testable import Tea_Shop

@Suite struct MenuTests {
    @Test func knowsAssam() { #expect(Menu.prices["Assam"] == 4) }
    @Test("Every tea costs something", arguments: ["Assam", "Sencha"]) func price(tea: String) throws {
        let price = try #require(Menu.prices[tea])
        #expect(price > 0)
    }
    @Test(.disabled("sold out")) func matcha() {}
    @MainActor @Test func cartCounts() async {
        let cart = Cart()
        cart.add()
        #expect(cart.cups == 1)
    }
}

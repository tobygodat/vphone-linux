import Foundation

public enum Prices {
    public static func total(_ count: Int) -> String {
        let url = Bundle.module.url(forResource: "prices", withExtension: "json")!
        let prices = try! JSONDecoder().decode([String: Double].self, from: Data(contentsOf: url))
        return "\(count) teas cost \(prices["tea"]! * Double(count))"
    }
}

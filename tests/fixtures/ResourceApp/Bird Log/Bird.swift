import Foundation

struct Bird: Codable, Identifiable {
    let id: Int
    let name: String
    var count: Int

    static func bundled() -> [Bird] {
        guard let url = Bundle.main.url(forResource: "birds", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Bird].self, from: data)) ?? []
    }
}

enum Tip {
    static var today: String {
        let path = Bundle.main.path(forResource: "tips", ofType: "txt")
        let text = path.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        return text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "No tip"
    }
}

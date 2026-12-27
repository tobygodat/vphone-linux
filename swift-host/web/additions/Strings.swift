// The strings of the app's language, as tools/app_resources.py compiled them.
import WebFoundation

private struct Tables: Decodable {
    /// Plurals and substitutions are objects, which this engine can't choose between.
    struct Entry: Decodable {
        let text: String?
        init(from decoder: any Decoder) throws { text = try? decoder.singleValueContainer().decode(String.self) }
    }
    let tables: [String: [String: Entry]]
}

private let strings: [String: String] = {
    guard let url = Foundation.Bundle.main.url(forResource: "vphone-strings", withExtension: "json"),
          let data = try? Data(contentsOf: url), let read = try? JSONDecoder().decode(Tables.self, from: data) else { return [:] }
    return read.tables["Localizable", default: [:]].compactMapValues(\.text)
}()

func vphoneLocalized(_ key: String) -> String { strings[key] ?? key }

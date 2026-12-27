import Foundation

enum Weather {
    static func latest() async -> String {
        do {
            let request = URLRequest(url: URL(string: "https://weather.invalid/marsh")!)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return "bad status" }
            return String(decoding: data, as: UTF8.self)
        } catch let error as URLError {
            return "offline \(error.code == .cannotFindHost || error.code == .notConnectedToInternet)"
        } catch {
            return "other error"
        }
    }
}

import Foundation
import SwiftUI

struct Sailing: Decodable, Identifiable {
    let id: Int
    let route: String
    let leaves: String
    let seats: Int
}

struct Booking: Decodable {
    let code: String
}

enum FerryError: Error {
    case status(Int)
}

/// Loads sailings with async URLSession calls, notices with a completion handler and bookings with its own session.
@MainActor final class FerryStore: ObservableObject {
    @Published var sailings: [Sailing] = []
    @Published var message = "Choose a harbor"
    @Published var notice = ""

    private let api = "https://api.ferries.example/v1"
    private let booking: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 5
        return URLSession(configuration: configuration)
    }()

    func load(_ harbor: String) {
        message = "Loading \(harbor)…"
        sailings = []
        Task {
            do {
                let url = URL(string: "\(api)/sailings?harbor=\(harbor)&day=today")!
                let (data, response) = try await URLSession.shared.data(from: url)
                try check(response)
                sailings = try JSONDecoder().decode([Sailing].self, from: data)
                message = sailings.isEmpty ? "No sailings today" : "\(sailings.count) sailings"
            } catch FerryError.status(let code) {
                message = "The harbor office answered \(code)"
            } catch let error as URLError where error.code == .timedOut {
                message = "Timed out. Try again."
            } catch {
                message = "You are offline"
            }
        }
    }

    func loadNotice() {
        URLSession.shared.dataTask(with: URL(string: "\(api)/notice")!) { data, _, error in
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? "No notice"
            DispatchQueue.main.async { self.notice = text }
        }.resume()
    }

    func book(_ sailing: Sailing) {
        var request = URLRequest(url: URL(string: "\(api)/bookings")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{\"sailing\":\(sailing.id)}".utf8)
        Task {
            do {
                let (data, response) = try await booking.data(for: request)
                try check(response)
                message = "Booked \(try JSONDecoder().decode(Booking.self, from: data).code)"
            } catch {
                message = "Booking failed"
            }
        }
    }

    private nonisolated func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw FerryError.status(status) }
    }
}

@main struct FerriesApp: App {
    var body: some Scene {
        WindowGroup { FerriesView() }
    }
}

struct FerriesView: View {
    @StateObject private var store = FerryStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ferries").font(.largeTitle).bold()
            Text(store.message).foregroundStyle(.secondary)
            HStack {
                ForEach(["north", "south", "west"], id: \.self) { harbor in
                    Button(harbor.capitalized) { store.load(harbor) }
                }
            }
            ForEach(store.sailings) { sailing in
                HStack {
                    Text("\(sailing.leaves) \(sailing.route)")
                    Spacer()
                    Button("Book \(sailing.route)") { store.book(sailing) }
                        .disabled(sailing.seats == 0)
                }
            }
            Button("Show notice") { store.loadNotice() }
            Text(store.notice)
        }
        .padding()
    }
}

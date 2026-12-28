import Foundation
import SwiftUI

@main
struct LocalItem: App {
    @State private var result = "Ready"

    var body: some Scene {
        WindowGroup {
            Text(result).task {
                let data = Data([1, 3, 7])
                let provider = NSItemProvider(item: data, typeIdentifier: "public.data")
                provider.loadItem(forTypeIdentifier: "public.data") { value, error in
                    precondition(value as? Data == data && error == nil)
                }
                let item = try? await provider.loadItem(forTypeIdentifier: "public.data")
                precondition(item as? Data == data)
                let label = NSItemProvider(object: "Name")
                let text = try? await label.loadItem(forTypeIdentifier: "public.text")
                precondition(text as? String == "Name")
                do {
                    _ = try await provider.loadItem(forTypeIdentifier: "public.image")
                } catch {
                    result = "Local bytes"
                }
            }
        }
    }
}

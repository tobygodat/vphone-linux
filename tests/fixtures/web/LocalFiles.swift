import Foundation
import SwiftUI

@main struct LocalFiles: App {
    @State private var result = "Ready"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(result)
                Button("Read") {
                    let files = FileManager.default
                    precondition(URL.applicationSupportDirectory == files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
                    let file = files.temporaryDirectory.appendingPathComponent("distance")
                    let distance = Measurement(value: 15, unit: UnitLength.meters).formatted()
                    try! distance.write(to: file, atomically: true, encoding: .utf8)
                    let coordinator = NSFileCoordinator()
                    var error: NSError?
                    coordinator.coordinate(readingItemAt: file, options: .withoutChanges, error: &error) { url in
                        result = try! String(contentsOf: url, encoding: .utf8)
                    }
                    precondition(error == nil)
                    coordinator.coordinate(readingItemAt: files.temporaryDirectory, options: .forUploading, error: &error) { _ in
                        fatalError("A directory is not an archive")
                    }
                    precondition(error?.code == NSFeatureUnsupportedError)
                }
            }
        }
    }
}

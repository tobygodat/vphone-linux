import SwiftUI
import VisionKit

@main struct Scanners: App {
    @State private var status = "Checking"
    var body: some Scene {
        WindowGroup {
            Text(status).task {
                guard !VNDocumentCameraViewController.isSupported,
                      !DataScannerViewController.isSupported, !DataScannerViewController.isAvailable else { return }
                let scanner = DataScannerViewController(recognizedDataTypes: [.text(languages: ["en"]), .barcode()])
                do {
                    try scanner.startScanning()
                    status = "Started"
                } catch {
                    let image = try? await scanner.capturePhoto()
                    scanner.stopScanning()
                    if image == nil && !scanner.isScanning { status = "No scanner" }
                }
            }
        }
    }
}

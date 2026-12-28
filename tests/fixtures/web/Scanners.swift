import SwiftUI
import VisionKit

private final class Delegate: VNDocumentCameraViewControllerDelegate {
    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {}
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {}
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {}
}

@main struct Scanners: App {
    @State private var status = "Checking"
    var body: some Scene {
        WindowGroup {
            Text(status).task {
                guard !VNDocumentCameraViewController.isSupported,
                      !DataScannerViewController.isSupported, !DataScannerViewController.isAvailable else { return }
                let camera = VNDocumentCameraViewController()
                let delegate = Delegate()
                camera.delegate = delegate
                guard camera.delegate === delegate else { return }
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

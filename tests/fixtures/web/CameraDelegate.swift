import AVFoundation
import SwiftUI
import UIKit

final class CameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {}

@main struct CameraDelegate: App {
    @State private var result = "Idle"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(result)
                Button("Inspect") {
                    let camera = CameraController()
                    let delegate: any NSObjectProtocol = camera
                    precondition(delegate.isEqual(camera) && !delegate.isEqual(CameraController()))
                    precondition(delegate.hash == camera.hash && !delegate.isProxy())
                    let output = AVCaptureMetadataOutput()
                    output.setMetadataObjectsDelegate(camera, queue: .main)
                    precondition(output.metadataObjectsDelegate === camera)
                    AVCaptureDevice.requestAccess(for: .video) { allowed in
                        DispatchQueue.main.async { result = allowed ? "Allowed" : "No camera" }
                    }
                }
            }
        }
    }
}

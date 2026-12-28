import Foundation
@_spi(Resources) import AVFAudio
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

public struct AVMediaType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let video = Self(rawValue: "vide"), audio = Self(rawValue: "soun"), text = Self(rawValue: "text"), metadata = Self(rawValue: "meta")
}
public enum AVAuthorizationStatus: Int, Sendable { case notDetermined, restricted, denied, authorized }

/// There is no camera or microphone, and permission is refused, as if the person had tapped Don't Allow.
open class AVCaptureDevice: NSObject, @unchecked Sendable {
    public struct DeviceType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let builtInWideAngleCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInWideAngleCamera")
        public static let builtInUltraWideCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInUltraWideCamera")
        public static let builtInTelephotoCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInTelephotoCamera")
        public static let builtInDualCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInDualCamera")
        public static let builtInTripleCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInTripleCamera")
        public static let builtInMicrophone = Self(rawValue: "AVCaptureDeviceTypeBuiltInMicrophone")
    }
    public enum Position: Int, Sendable { case unspecified, back, front }
    public enum TorchMode: Int, Sendable { case off, on, auto }
    public enum FlashMode: Int, Sendable { case off, on, auto }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var asked: Set<AVMediaType> = []

    override init() {}
    open var localizedName: String { "" }
    open var uniqueID: String { "" }
    open var position: Position { .unspecified }
    open var hasTorch: Bool { false }
    open var hasFlash: Bool { false }
    open var torchMode = TorchMode.off
    open var videoZoomFactor: CGFloat = 1
    open var activeVideoMinFrameDuration = CMTime.invalid
    open var activeVideoMaxFrameDuration = CMTime.invalid
    open func lockForConfiguration() throws {}
    open func unlockForConfiguration() {}

    open class func `default`(for mediaType: AVMediaType) -> AVCaptureDevice? {
        _reached("AVCaptureDevice.default", "there is no camera or microphone")
        return nil
    }
    open class func `default`(_ deviceType: DeviceType, for mediaType: AVMediaType?, position: Position) -> AVCaptureDevice? {
        `default`(for: mediaType ?? .video)
    }
    open class func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        lock.withLock { asked.contains(mediaType) ? .denied : .notDetermined }
    }
    open class func requestAccess(for mediaType: AVMediaType, completionHandler: @escaping @Sendable (Bool) -> Void) {
        refuse(mediaType)
        // iOS answers away from the main thread, too.
        DispatchQueue.global().async { completionHandler(false) }
    }
    open class func requestAccess(for mediaType: AVMediaType) async -> Bool {
        refuse(mediaType)
        return false
    }
    private class func refuse(_ mediaType: AVMediaType) {
        _reached("AVCaptureDevice.requestAccess", "the camera and the microphone are refused")
        _ = lock.withLock { asked.insert(mediaType) }
    }
}

open class AVCaptureInput: NSObject, @unchecked Sendable {
    override init() {}
}
open class AVCaptureDeviceInput: AVCaptureInput, @unchecked Sendable {
    public let device: AVCaptureDevice
    public init(device: AVCaptureDevice) throws { self.device = device }
}
open class AVCaptureConnection: NSObject, @unchecked Sendable {
    override init() {}
    open var isEnabled = true
    open var videoRotationAngle: CGFloat = 0
    open var isVideoMirrored = false
}
open class AVCaptureOutput: NSObject, @unchecked Sendable {
    override init() {}
    open var connections: [AVCaptureConnection] { [] }
    open func connection(with mediaType: AVMediaType) -> AVCaptureConnection? { nil }
}

/// Keeps its inputs and outputs, and never delivers a picture.
open class AVCaptureSession: NSObject, @unchecked Sendable {
    public struct Preset: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let high = Self(rawValue: "AVCaptureSessionPresetHigh"), medium = Self(rawValue: "AVCaptureSessionPresetMedium")
        public static let low = Self(rawValue: "AVCaptureSessionPresetLow"), photo = Self(rawValue: "AVCaptureSessionPresetPhoto")
        public static let vga640x480 = Self(rawValue: "AVCaptureSessionPreset640x480"), hd1280x720 = Self(rawValue: "AVCaptureSessionPreset1280x720")
        public static let hd1920x1080 = Self(rawValue: "AVCaptureSessionPreset1920x1080"), hd4K3840x2160 = Self(rawValue: "AVCaptureSessionPreset3840x2160")
    }
    open var sessionPreset = Preset.high
    open private(set) var inputs: [AVCaptureInput] = []
    open private(set) var outputs: [AVCaptureOutput] = []
    open private(set) var isRunning = false
    public override init() {}
    open func beginConfiguration() {}
    open func commitConfiguration() {}
    open func canSetSessionPreset(_ preset: Preset) -> Bool { true }
    open func canAddInput(_ input: AVCaptureInput) -> Bool { !inputs.contains { $0 === input } }
    open func addInput(_ input: AVCaptureInput) { inputs.append(input) }
    open func removeInput(_ input: AVCaptureInput) { inputs.removeAll { $0 === input } }
    open func canAddOutput(_ output: AVCaptureOutput) -> Bool { !outputs.contains { $0 === output } }
    open func addOutput(_ output: AVCaptureOutput) { outputs.append(output) }
    open func removeOutput(_ output: AVCaptureOutput) { outputs.removeAll { $0 === output } }
    open func startRunning() {
        _reached("AVCaptureSession", "there is no camera, so no picture or code ever comes")
        isRunning = true
    }
    open func stopRunning() { isRunning = false }
}

/// Black where the camera's picture would be.
open class AVCaptureVideoPreviewLayer: CALayer, @unchecked Sendable {
    open var session: AVCaptureSession? { didSet { setNeedsDisplay() } }
    open var videoGravity = AVLayerVideoGravity.resizeAspect
    open var connection: AVCaptureConnection? { nil }
    public convenience init(session: AVCaptureSession) {
        self.init()
        self.session = session
    }
    open func transformedMetadataObject(for metadataObject: AVMetadataObject) -> AVMetadataObject? { nil }
    @_spi(Resources) open override var content: Group? { session == nil ? nil : Group(any: Color.black) }
}

open class AVMetadataObject: NSObject, @unchecked Sendable {
    public struct ObjectType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let qr = Self(rawValue: "org.iso.QRCode"), microQR = Self(rawValue: "org.iso.MicroQR"), aztec = Self(rawValue: "org.iso.Aztec")
        public static let ean8 = Self(rawValue: "org.gs1.EAN-8"), ean13 = Self(rawValue: "org.gs1.EAN-13"), upce = Self(rawValue: "org.gs1.UPC-E")
        public static let code39 = Self(rawValue: "org.iso.Code39"), code39Mod43 = Self(rawValue: "org.iso.Code39Mod43")
        public static let code93 = Self(rawValue: "com.intermec.Code93"), code128 = Self(rawValue: "org.iso.Code128")
        public static let itf14 = Self(rawValue: "org.gs1.ITF14"), interleaved2of5 = Self(rawValue: "org.ansi.Interleaved2of5")
        public static let dataMatrix = Self(rawValue: "org.iso.DataMatrix"), pdf417 = Self(rawValue: "org.iso.PDF417"), face = Self(rawValue: "face")
    }
    public let type: ObjectType
    public let bounds: CGRect
    init(type: ObjectType, bounds: CGRect) { (self.type, self.bounds) = (type, bounds) }
}
open class AVMetadataMachineReadableCodeObject: AVMetadataObject, @unchecked Sendable {
    open var stringValue: String? { nil }
    open var corners: [CGPoint] { [] }
}
public protocol AVCaptureMetadataOutputObjectsDelegate: NSObjectProtocol {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection)
}
extension AVCaptureMetadataOutputObjectsDelegate {
    public func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {}
}
open class AVCaptureMetadataOutput: AVCaptureOutput, @unchecked Sendable {
    open private(set) weak var metadataObjectsDelegate: (any AVCaptureMetadataOutputObjectsDelegate)?
    open var metadataObjectTypes: [AVMetadataObject.ObjectType]! = []
    open var availableMetadataObjectTypes: [AVMetadataObject.ObjectType] { [] }
    open var rectOfInterest = CGRect(x: 0, y: 0, width: 1, height: 1)
    public override init() {}
    open func setMetadataObjectsDelegate(_ objectsDelegate: (any AVCaptureMetadataOutputObjectsDelegate)?, queue objectsCallbackQueue: DispatchQueue?) {
        metadataObjectsDelegate = objectsDelegate
    }
}

public let kCVPixelBufferPixelFormatTypeKey = "PixelFormatType"
public let kCVPixelFormatType_32BGRA: UInt32 = 0x4247_5241
public protocol AVCaptureVideoDataOutputSampleBufferDelegate: NSObjectProtocol {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection)
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection)
}
extension AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {}
    public func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {}
}
open class AVCaptureVideoDataOutput: AVCaptureOutput, @unchecked Sendable {
    open private(set) weak var sampleBufferDelegate: (any AVCaptureVideoDataOutputSampleBufferDelegate)?
    open var alwaysDiscardsLateVideoFrames = true
    open var videoSettings: [String: Any]! = [:]
    public override init() {}
    open func setSampleBufferDelegate(_ sampleBufferDelegate: (any AVCaptureVideoDataOutputSampleBufferDelegate)?, queue sampleBufferCallbackQueue: DispatchQueue?) {
        self.sampleBufferDelegate = sampleBufferDelegate
    }
}

open class AVCapturePhotoSettings: NSObject, @unchecked Sendable {
    open var flashMode = AVCaptureDevice.FlashMode.off
    public override init() {}
}
/// No photo is ever taken. This lets the code that reads one compile.
open class AVCapturePhoto: NSObject, @unchecked Sendable {
    override init() {}
    open func fileDataRepresentation() -> Data? { nil }
}
public protocol AVCapturePhotoCaptureDelegate: NSObjectProtocol {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?)
}
extension AVCapturePhotoCaptureDelegate {
    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {}
}
open class AVCapturePhotoOutput: AVCaptureOutput, @unchecked Sendable {
    public override init() {}
    /// iOS stops an app that asks for a photo without a camera.
    open func capturePhoto(with settings: AVCapturePhotoSettings, delegate: any AVCapturePhotoCaptureDelegate) {
        _reached("AVCapturePhotoOutput.capturePhoto", "there is no camera, so no photo comes")
    }
}

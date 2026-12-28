import Foundation
@_spi(Resources) import AVFAudio
@_spi(Resources) import CoreMedia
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
        public static let builtInDualWideCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInDualWideCamera")
        public static let builtInTrueDepthCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInTrueDepthCamera")
        public static let builtInLiDARDepthCamera = Self(rawValue: "AVCaptureDeviceTypeBuiltInLiDARDepthCamera")
        public static let external = Self(rawValue: "AVCaptureDeviceTypeExternal"), continuityCamera = Self(rawValue: "AVCaptureDeviceTypeContinuityCamera")
        public static let builtInMicrophone = Self(rawValue: "AVCaptureDeviceTypeBuiltInMicrophone"), microphone = Self(rawValue: "AVCaptureDeviceTypeMicrophone")
    }
    public enum Position: Int, Sendable { case unspecified, back, front }
    public enum TorchMode: Int, Sendable { case off, on, auto }
    public enum FlashMode: Int, Sendable { case off, on, auto }
    public enum FocusMode: Int, Sendable { case locked, autoFocus, continuousAutoFocus }
    public enum AutoFocusRangeRestriction: Int, Sendable { case none, near, far }
    public enum ExposureMode: Int, Sendable { case locked, autoExpose, continuousAutoExposure, custom }
    public enum WhiteBalanceMode: Int, Sendable { case locked, autoWhiteBalance, continuousAutoWhiteBalance }

    public static let wasConnectedNotification = Notification.Name("AVCaptureDeviceWasConnectedNotification")
    public static let wasDisconnectedNotification = Notification.Name("AVCaptureDeviceWasDisconnectedNotification")
    public static let subjectAreaDidChangeNotification = Notification.Name("AVCaptureDeviceSubjectAreaDidChangeNotification")
    public static let currentExposureDuration = CMTime.invalid
    public static let currentISO: Float = .greatestFiniteMagnitude, currentLensPosition: Float = .greatestFiniteMagnitude
    public static let currentExposureTargetBias: Float = .greatestFiniteMagnitude

    /// What a camera can record. No camera is here to have one.
    open class Format: NSObject, @unchecked Sendable {
        override init() {}
        open var mediaType: AVMediaType { .video }
        open var formatDescription: CMFormatDescription { CMFormatDescription() }
        open var videoSupportedFrameRateRanges: [AVFrameRateRange] { [] }
        open var videoFieldOfView: Float { 0 }
        open var videoMaxZoomFactor: CGFloat { 1 }
        open var minISO: Float { 0 }
        open var maxISO: Float { 0 }
        open var minExposureDuration: CMTime { .invalid }
        open var maxExposureDuration: CMTime { .invalid }
        open var isVideoHDRSupported: Bool { false }
        open var isMultiCamSupported: Bool { false }
        open var supportedMaxPhotoDimensions: [CMVideoDimensions] { [] }
        open func isVideoStabilizationModeSupported(_ mode: AVCaptureVideoStabilizationMode) -> Bool { false }
    }

    /// Finds nothing, whatever the app looks for.
    open class DiscoverySession: NSObject, @unchecked Sendable {
        public init(deviceTypes: [DeviceType], mediaType: AVMediaType?, position: Position) {
            _reached("AVCaptureDevice.DiscoverySession", "there is no camera or microphone")
        }
        open var devices: [AVCaptureDevice] { [] }
        open var supportedMultiCamDeviceSets: [Set<AVCaptureDevice>] { [] }
    }

    /// The angles of a phone held upright.
    open class RotationCoordinator: NSObject, @unchecked Sendable {
        open private(set) weak var device: AVCaptureDevice?
        open private(set) weak var previewLayer: CALayer?
        public init(device: AVCaptureDevice, previewLayer: CALayer?) { (self.device, self.previewLayer) = (device, previewLayer) }
        open var videoRotationAngleForHorizonLevelPreview: CGFloat { 90 }
        open var videoRotationAngleForHorizonLevelCapture: CGFloat { 90 }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var asked: Set<AVMediaType> = []

    override init() {}
    public convenience init?(uniqueID deviceUniqueID: String) { return nil }
    open var deviceType: DeviceType { .builtInWideAngleCamera }
    open var modelID: String { "" }
    open var manufacturer: String { "" }
    open var isConnected: Bool { false }
    open var isSuspended: Bool { false }
    open var isVirtualDevice: Bool { false }
    open var constituentDevices: [AVCaptureDevice] { [] }
    open var virtualDeviceSwitchOverVideoZoomFactors: [NSNumber] { [] }
    open var formats: [Format] { [] }
    open var activeFormat = Format()
    open func hasMediaType(_ mediaType: AVMediaType) -> Bool { false }
    open var localizedName: String { "" }
    open var uniqueID: String { "" }
    open var position: Position { .unspecified }
    open var hasTorch: Bool { false }
    open var hasFlash: Bool { false }
    open var torchMode = TorchMode.off
    open var isTorchAvailable: Bool { false }
    open var isTorchActive: Bool { false }
    open var torchLevel: Float { 0 }
    open func isTorchModeSupported(_ torchMode: TorchMode) -> Bool { false }
    open func setTorchModeOn(level torchLevel: Float) throws {}

    open var focusMode = FocusMode.locked
    open var focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
    open var isFocusPointOfInterestSupported: Bool { false }
    open func isFocusModeSupported(_ focusMode: FocusMode) -> Bool { false }
    open var isAdjustingFocus: Bool { false }
    open var isSmoothAutoFocusSupported: Bool { false }
    open var isSmoothAutoFocusEnabled = false
    open var isAutoFocusRangeRestrictionSupported: Bool { false }
    open var autoFocusRangeRestriction = AutoFocusRangeRestriction.none
    /// -1 is Apple's value for a distance that isn't known.
    open var minimumFocusDistance: Int { -1 }
    open var lensPosition: Float { 0 }
    open var isLockingFocusWithCustomLensPositionSupported: Bool { false }
    open func setFocusModeLocked(lensPosition: Float, completionHandler handler: ((CMTime) -> Void)? = nil) {}
    open var isSubjectAreaChangeMonitoringEnabled = false

    open var exposureMode = ExposureMode.locked
    open var exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
    open var isExposurePointOfInterestSupported: Bool { false }
    open func isExposureModeSupported(_ exposureMode: ExposureMode) -> Bool { false }
    open var isAdjustingExposure: Bool { false }
    open var exposureDuration: CMTime { .invalid }
    open var iso: Float { 0 }
    open var lensAperture: Float { 0 }
    open var exposureTargetBias: Float { 0 }
    open var minExposureTargetBias: Float { 0 }
    open var maxExposureTargetBias: Float { 0 }
    open func setExposureTargetBias(_ bias: Float, completionHandler handler: ((CMTime) -> Void)? = nil) {}
    open func setExposureModeCustom(duration: CMTime, iso ISO: Float, completionHandler handler: ((CMTime) -> Void)? = nil) {}
    open var whiteBalanceMode = WhiteBalanceMode.locked
    open func isWhiteBalanceModeSupported(_ whiteBalanceMode: WhiteBalanceMode) -> Bool { false }
    open var isLowLightBoostSupported: Bool { false }
    open var automaticallyEnablesLowLightBoostWhenAvailable = false

    open var minAvailableVideoZoomFactor: CGFloat { 1 }
    open var maxAvailableVideoZoomFactor: CGFloat { 1 }
    open var isRampingVideoZoom: Bool { false }
    open func ramp(toVideoZoomFactor factor: CGFloat, withRate rate: Float) {}
    open func cancelVideoZoomRamp() {}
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
    open var isActive: Bool { false }
    open var videoRotationAngle: CGFloat = 0
    open func isVideoRotationAngleSupported(_ videoRotationAngle: CGFloat) -> Bool { false }
    open var isVideoMirrored = false
    open var isVideoMirroringSupported: Bool { false }
    open var automaticallyAdjustsVideoMirroring = true
    open var videoOrientation = AVCaptureVideoOrientation.portrait
    open var isVideoOrientationSupported: Bool { false }
    open var isVideoStabilizationSupported: Bool { false }
    open var preferredVideoStabilizationMode = AVCaptureVideoStabilizationMode.off
    open var activeVideoStabilizationMode: AVCaptureVideoStabilizationMode { .off }
}
public enum AVCaptureVideoOrientation: Int, Sendable { case portrait = 1, portraitUpsideDown, landscapeRight, landscapeLeft }
public enum AVCaptureVideoStabilizationMode: Int, Sendable {
    case auto = -1, off, standard, cinematic, cinematicExtended, previewOptimized, cinematicExtendedEnhanced, lowLatency
}
open class AVFrameRateRange: NSObject, @unchecked Sendable {
    override init() {}
    open var minFrameRate: Double { 0 }
    open var maxFrameRate: Double { 0 }
    open var minFrameDuration: CMTime { .invalid }
    open var maxFrameDuration: CMTime { .invalid }
}
open class AVCaptureOutput: NSObject, @unchecked Sendable {
    override init() {}
    open var connections: [AVCaptureConnection] { [] }
    open func connection(with mediaType: AVMediaType) -> AVCaptureConnection? { nil }
}

public let AVCaptureSessionInterruptionReasonKey = "AVCaptureSessionInterruptionReasonKey"
public let AVCaptureSessionErrorKey = "AVCaptureSessionErrorKey"

/// Keeps its inputs and outputs, and never delivers a picture.
open class AVCaptureSession: NSObject, @unchecked Sendable {
    public struct Preset: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let high = Self(rawValue: "AVCaptureSessionPresetHigh"), medium = Self(rawValue: "AVCaptureSessionPresetMedium")
        public static let low = Self(rawValue: "AVCaptureSessionPresetLow"), photo = Self(rawValue: "AVCaptureSessionPresetPhoto")
        public static let vga640x480 = Self(rawValue: "AVCaptureSessionPreset640x480"), hd1280x720 = Self(rawValue: "AVCaptureSessionPreset1280x720")
        public static let hd1920x1080 = Self(rawValue: "AVCaptureSessionPreset1920x1080"), hd4K3840x2160 = Self(rawValue: "AVCaptureSessionPreset3840x2160")
        public static let inputPriority = Self(rawValue: "AVCaptureSessionPresetInputPriority")
    }
    public enum InterruptionReason: Int, Sendable {
        case videoDeviceNotAvailableInBackground = 1, audioDeviceInUseByAnotherClient, videoDeviceInUseByAnotherClient
        case videoDeviceNotAvailableWithMultipleForegroundApps, videoDeviceNotAvailableDueToSystemPressure, sensitiveContentMitigationActivated
    }
    public static let wasInterruptedNotification = Notification.Name("AVCaptureSessionWasInterruptedNotification")
    public static let interruptionEndedNotification = Notification.Name("AVCaptureSessionInterruptionEndedNotification")
    public static let runtimeErrorNotification = Notification.Name("AVCaptureSessionRuntimeErrorNotification")
    public static let didStartRunningNotification = Notification.Name("AVCaptureSessionDidStartRunningNotification")
    public static let didStopRunningNotification = Notification.Name("AVCaptureSessionDidStopRunningNotification")
    open var isInterrupted: Bool { false }
    open var connections: [AVCaptureConnection] { [] }
    open var automaticallyConfiguresApplicationAudioSession = true
    open var usesApplicationAudioSession = true
    open var isMultitaskingCameraAccessSupported: Bool { false }
    open var isMultitaskingCameraAccessEnabled = false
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
    /// The part of the layer as the camera counts, from 0 to 1. Its picture lies on its side, and here it would fill the layer.
    open func captureDevicePointConverted(fromLayerPoint point: CGPoint) -> CGPoint {
        bounds.isEmpty ? .zero : CGPoint(x: point.y / bounds.height, y: 1 - point.x / bounds.width)
    }
    open func layerPointConverted(fromCaptureDevicePoint point: CGPoint) -> CGPoint { CGPoint(x: (1 - point.y) * bounds.width, y: point.x * bounds.height) }
    open func metadataOutputRectConverted(fromLayerRect rect: CGRect) -> CGRect {
        let a = captureDevicePointConverted(fromLayerPoint: CGPoint(x: rect.maxX, y: rect.minY)), b = captureDevicePointConverted(fromLayerPoint: CGPoint(x: rect.minX, y: rect.maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }
    open func layerRectConverted(fromMetadataOutputRect rect: CGRect) -> CGRect {
        let a = layerPointConverted(fromCaptureDevicePoint: CGPoint(x: rect.minX, y: rect.maxY)), b = layerPointConverted(fromCaptureDevicePoint: CGPoint(x: rect.maxX, y: rect.minY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }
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
public let kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: UInt32 = 0x3432_3066, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: UInt32 = 0x3432_3076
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

public let AVVideoCodecKey = "AVVideoCodecKey", AVVideoWidthKey = "AVVideoWidthKey", AVVideoHeightKey = "AVVideoHeightKey"
public struct AVVideoCodecType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let h264 = Self(rawValue: "avc1"), hevc = Self(rawValue: "hvc1"), jpeg = Self(rawValue: "jpeg")
    public static let proRes422 = Self(rawValue: "apcn"), proRes4444 = Self(rawValue: "ap4h")
}

open class AVCapturePhotoSettings: NSObject, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: Int64 = 0
    public let uniqueID = lock.withLock { made += 1; return made }
    public let format: [String: Any]?
    open var flashMode = AVCaptureDevice.FlashMode.off
    open var photoQualityPrioritization = AVCapturePhotoOutput.QualityPrioritization.balanced
    open var maxPhotoDimensions = CMVideoDimensions(width: 0, height: 0)
    open var isHighResolutionPhotoEnabled = false
    public override init() { format = nil }
    public init(format: [String: Any]?) { self.format = format }
    public convenience init(from photoSettings: AVCapturePhotoSettings) {
        self.init(format: photoSettings.format)
        (flashMode, photoQualityPrioritization) = (photoSettings.flashMode, photoSettings.photoQualityPrioritization)
        (maxPhotoDimensions, isHighResolutionPhotoEnabled) = (photoSettings.maxPhotoDimensions, photoSettings.isHighResolutionPhotoEnabled)
    }
}
open class AVCaptureResolvedPhotoSettings: NSObject, @unchecked Sendable {
    override init() {}
    open var uniqueID: Int64 { 0 }
    open var photoDimensions: CMVideoDimensions { CMVideoDimensions(width: 0, height: 0) }
    open var isFlashEnabled: Bool { false }
}
/// No photo is ever taken. This lets the code that reads one compile.
open class AVCapturePhoto: NSObject, @unchecked Sendable {
    override init() {}
    open var resolvedSettings: AVCaptureResolvedPhotoSettings { AVCaptureResolvedPhotoSettings() }
    open var metadata: [String: Any] { [:] }
    open var isRawPhoto: Bool { false }
    open var photoCount: Int { 0 }
    open func fileDataRepresentation() -> Data? { nil }
    open func cgImageRepresentation() -> CGImage? { nil }
}
public protocol AVCapturePhotoCaptureDelegate: NSObjectProtocol {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?)
    func photoOutput(_ output: AVCapturePhotoOutput, willBeginCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings)
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings)
    func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings)
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?)
}
extension AVCapturePhotoCaptureDelegate {
    public func photoOutput(_ output: AVCapturePhotoOutput, willBeginCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings) {}
    public func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {}
    public func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {}
    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {}
    public func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {}
}
open class AVCapturePhotoOutput: AVCaptureOutput, @unchecked Sendable {
    public enum QualityPrioritization: Int, Sendable { case speed = 1, balanced, quality }
    open var maxPhotoQualityPrioritization = QualityPrioritization.balanced
    open var maxPhotoDimensions = CMVideoDimensions(width: 0, height: 0)
    open var isHighResolutionCaptureEnabled = false
    open var availablePhotoCodecTypes: [AVVideoCodecType] { [] }
    open var supportedFlashModes: [AVCaptureDevice.FlashMode] { [] }
    open var isLivePhotoCaptureSupported: Bool { false }
    open var isLivePhotoCaptureEnabled = false
    public override init() {}
    /// iOS stops an app that asks for a photo without a camera.
    open func capturePhoto(with settings: AVCapturePhotoSettings, delegate: any AVCapturePhotoCaptureDelegate) {
        _reached("AVCapturePhotoOutput.capturePhoto", "there is no camera, so no photo comes")
    }
}

public protocol AVCaptureFileOutputRecordingDelegate: NSObjectProtocol {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection])
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: (any Error)?)
}
extension AVCaptureFileOutputRecordingDelegate {
    public func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {}
}
open class AVCaptureFileOutput: AVCaptureOutput, @unchecked Sendable {
    override init() {}
    open var outputFileURL: URL? { nil }
    open var isRecording: Bool { false }
    open var recordedDuration: CMTime { .zero }
    open var recordedFileSize: Int64 { 0 }
    open var maxRecordedDuration = CMTime.invalid
    open var maxRecordedFileSize: Int64 = 0
    /// iOS stops an app that records without a camera.
    open func startRecording(to outputFileURL: URL, recordingDelegate delegate: any AVCaptureFileOutputRecordingDelegate) {
        _reached("AVCaptureFileOutput.startRecording", "there is no camera, so nothing is recorded")
    }
    open func stopRecording() {}
}
open class AVCaptureMovieFileOutput: AVCaptureFileOutput, @unchecked Sendable {
    public override init() {}
    open var availableVideoCodecTypes: [AVVideoCodecType] { [] }
    open var movieFragmentInterval = CMTime(value: 10, timescale: 1)
    open func outputSettings(for connection: AVCaptureConnection) -> [String: Any] { [:] }
    open func setOutputSettings(_ outputSettings: [String: Any]?, for connection: AVCaptureConnection) {}
}

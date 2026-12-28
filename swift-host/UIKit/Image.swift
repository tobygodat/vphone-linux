@_spi(Resources) import SwiftUI
@_spi(Resources) import CoreGraphics
@_spi(Resources) import VPhoneAssets

/// What `#imageLiteral` makes where nothing asks for another type.
public typealias _ImageLiteralType = UIImage

/// A PNG or JPEG picture, or a symbol by name. The host reads a picture's size and shows its bytes. It never changes
/// pixels, so what would need that is missing, or stops the app with a message. What an app draws is an SVG picture.
open class UIImage: NSObject, _ExpressibleByImageLiteral, @unchecked Sendable {
    public enum Orientation: Int, Sendable { case up, down, left, right, upMirrored, downMirrored, leftMirrored, rightMirrored }
    public enum RenderingMode: Int, Sendable { case automatic, alwaysOriginal, alwaysTemplate }

    private enum Source {
        case none
        case data(Data, Format)
        case asset(CatalogImage)
        case symbol(String)
    }
    enum Format: String { case png, jpg, svg }

    private let source: Source
    private let points: CGSize
    public let scale: CGFloat
    public let imageOrientation: Orientation
    public let renderingMode: RenderingMode

    private init(_ source: Source, points: CGSize, scale: CGFloat = 1, orientation: Orientation = .up, mode: RenderingMode = .automatic) {
        (self.source, self.points, self.scale, imageOrientation, renderingMode) = (source, points, scale, orientation, mode)
    }

    public override convenience init() { self.init(.none, points: .zero) }
    public convenience init?(data: Data) { self.init(data: data, scale: 1) }

    /// Nil for bytes that are not a picture.
    public convenience init?(data: Data, scale: CGFloat) {
        guard let header = Header(data) else {
            if let format = Header.unreadable(data) {
                reportResource("UIImage(data:): the host can only read PNG and JPEG pictures, not \(format).")
            }
            return nil
        }
        let turned = [.left, .right, .leftMirrored, .rightMirrored].contains(header.orientation)
        let (width, height) = turned ? (header.height, header.width) : (header.width, header.height)
        self.init(.data(data, header.format), points: CGSize(width: Double(width) / scale, height: Double(height) / scale),
                  scale: scale, orientation: header.orientation)
    }

    public convenience init?(contentsOfFile path: String) {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let name = path.split(separator: ".").dropLast().joined(separator: ".")
        self.init(data: data, scale: name.hasSuffix("@3x") ? 3 : name.hasSuffix("@2x") ? 2 : 1)
    }

    /// A picture from the asset catalog or the app's files, or nil if there is none with this name.
    public convenience init?(named name: String) { self.init(named: name, in: nil, compatibleWith: nil) }
    public convenience init?(named name: String, in bundle: Bundle?, compatibleWith traits: UITraitCollection?) {
        guard let asset = CatalogImage(name, bundle: bundle) else { return nil }
        self.init(.asset(asset), points: asset.size, scale: 3)
    }
    /// Stops the app if there is no such picture, as Apple's does.
    public required convenience init(imageLiteralResourceName name: String) {
        let asset = CatalogImage(name, bundle: nil)
        if asset == nil { reportResource("#imageLiteral: there is no picture named \(name.debugDescription).") }
        self.init(asset.map { .asset($0) } ?? .none, points: asset?.size ?? .zero, scale: 3)
    }
    public convenience init(resource: ImageResource) {
        let asset = CatalogImage(resource)
        self.init(asset.map { .asset($0) } ?? .none, points: asset?.size ?? .zero, scale: 3)
    }

    /// The host can't tell which symbols exist, so unlike Apple's this never fails.
    public convenience init?(systemName name: String) { self.init(.symbol(name), points: .zero) }

    open var size: CGSize {
        if case .symbol(let name) = source { reportResource("UIImage(systemName: \(name.debugDescription)).size: the host does not know the size of symbols.") }
        return points
    }

    open func withRenderingMode(_ mode: RenderingMode) -> UIImage {
        UIImage(source, points: points, scale: scale, orientation: imageOrientation, mode: mode)
    }

    /// The same picture, shown as large as fits in this size. Its bytes stay those of the whole picture.
    open func preparingThumbnail(of size: CGSize) -> UIImage? {
        guard points.width > 0, points.height > 0, size.width > 0, size.height > 0 else { return nil }
        let part = min(size.width / points.width, size.height / points.height)
        return UIImage(source, points: CGSize(width: points.width * part, height: points.height * part), scale: scale, orientation: imageOrientation, mode: renderingMode)
    }
    open func byPreparingThumbnail(ofSize size: CGSize) async -> UIImage? { preparingThumbnail(of: size) }
    open func prepareThumbnail(of size: CGSize, completionHandler: @escaping @Sendable (UIImage?) -> Void) {
        let made = preparingThumbnail(of: size)
        DispatchQueue.global().async { completionHandler(made) }
    }
    open func preparingForDisplay() -> UIImage? { points == .zero ? nil : self }
    open func byPreparingForDisplay() async -> UIImage? { preparingForDisplay() }

    /// The picture before it is turned as `imageOrientation` says. Nil for a symbol.
    open var cgImage: CGImage? {
        guard case .symbol = source else {
            let data: Data? = switch source {
            case .data(let data, _): data
            case .asset(let asset): FileManager.default.contents(atPath: Bundle.main.bundlePath + "/vphone-assets/" + asset.fileShown)
            default: nil
            }
            let turned = [.left, .right, .leftMirrored, .rightMirrored].contains(imageOrientation)
            let (width, height) = (Int((points.width * scale).rounded()), Int((points.height * scale).rounded()))
            return data.map { CGImage(data: $0, width: turned ? height : width, height: turned ? width : height) }
        }
        return nil
    }
    public convenience init(cgImage: CGImage) { self.init(cgImage: cgImage, scale: 1, orientation: .up) }
    /// The picture is always drawn the way its own data says, whatever the orientation.
    public convenience init(cgImage: CGImage, scale: CGFloat, orientation: Orientation) {
        let turned = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let (width, height) = turned ? (cgImage.height, cgImage.width) : (cgImage.width, cgImage.height)
        let points = CGSize(width: Double(width) / scale, height: Double(height) / scale)
        guard let header = Header(cgImage.data) else {
            reportResource("UIImage(cgImage:): the host can only show PNG and JPEG pictures and what the app drew.")
            self.init(.none, points: points, scale: scale)
            return
        }
        self.init(.data(cgImage.data, header.format), points: points, scale: scale, orientation: orientation)
    }

    /// An animated picture is not possible here, so this is its first frame.
    public class func animatedImage(with images: [UIImage], duration: TimeInterval) -> UIImage? {
        if images.count > 1 { reportResource("UIImage.animatedImage(with:duration:): the host shows the first frame only.") }
        return images.first
    }
    open var images: [UIImage]? { nil }
    open var duration: TimeInterval { 0 }
    open override func copy() -> Any { UIImage(source, points: points, scale: scale, orientation: imageOrientation, mode: renderingMode) }

    /// The original bytes of a PNG picture.
    open func pngData() -> Data? { bytes(as: .png, "pngData()") }
    /// The original bytes of a JPEG picture, whatever the quality.
    open func jpegData(compressionQuality: CGFloat) -> Data? { bytes(as: .jpg, "jpegData(compressionQuality:)") }

    private func bytes(as wanted: Format, _ call: String) -> Data? {
        let found: (Data, String)? = switch source {
        case .none: nil
        case .data(let data, let format): (data, format.rawValue)
        case .asset(let asset):
            FileManager.default.contents(atPath: Bundle.main.bundlePath + "/vphone-assets/" + asset.fileShown).map { ($0, String(asset.fileShown.suffix(3))) }
        case .symbol: (Data(), "symbol")
        }
        guard let (data, format) = found else { return nil }
        if format == wanted.rawValue { return data }
        if format == "svg" {
            onMain { SideEffects.reached("UIImage.\(call)", "the bytes are a drawing that only this host can read, not a \(wanted == .png ? "PNG" : "JPEG") file") }
            return data
        }
        reportResource("UIImage.\(call): the host can't convert a \(format == "jpg" ? "JPEG" : format == "png" ? "PNG" : format) picture.")
        return nil
    }

    private lazy var stored: String? = {
        guard case .data(let data, let format) = source else { return nil }
        let file = fingerprint(data) + "." + format.rawValue
        try? FileManager.default.createDirectory(atPath: "vphone-assets", withIntermediateDirectories: true)
        do { try data.write(to: URL(fileURLWithPath: "vphone-assets/" + file)) }
        catch { reportResource("Cannot save a picture for the drawing: \(error)") }
        return file
    }()

    /// What SwiftUI shows.
    @MainActor var image: Image { shown(as: "image") }
    @MainActor func shown(as label: String) -> Image {
        let template = renderingMode == .alwaysTemplate
        switch source {
        case .none:
            return Image(name: label, file: Self.nothing, width: 0.01, height: 0.01, template: false)
        case .symbol(let name): return Image(systemName: name)
        case .asset(let asset):
            return Image(name: asset.name, file: asset.file, width: points.width, height: points.height,
                         template: renderingMode == .automatic ? asset.isTemplate : template)
        case .data: return Image(name: label, file: stored!, width: points.width, height: points.height, template: template)
        }
    }

    /// The smallest transparent PNG stands for an empty picture.
    private static let nothing: String = {
        let data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=")!
        return UIImage(data: data)!.stored!
    }()
}

/// 24 hexadecimal digits that differ for different pictures.
private func fingerprint(_ data: Data) -> String {
    var (a, b): (UInt64, UInt64) = (0xcbf2_9ce4_8422_2325, UInt64(data.count) &* 0x9e37_79b9_7f4a_7c15)
    for byte in data {
        a = (a ^ UInt64(byte)) &* 0x100_0000_01b3
        b = (b &+ UInt64(byte) &+ 1) &* 0xff51_afd7_ed55_8ccd
        b ^= b >> 32
    }
    func hex(_ value: UInt64, _ count: Int) -> String {
        let text = String(value, radix: 16)
        return String((String(repeating: "0", count: 16 - text.count) + text).suffix(count))
    }
    return hex(a, 16) + hex(b, 8)
}

struct Header {
    let format: UIImage.Format
    var width = 0
    var height = 0
    var orientation = UIImage.Orientation.up

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ count: Int) -> Int? {
            at >= 0 && at + count <= bytes.count ? bytes[at..<at + count].reduce(0) { $0 << 8 | Int($1) } : nil
        }
        // What `CGContext` makes.
        if data.starts(with: Array(#"<svg data-vphone="drawing""#.utf8)) {
            let numbers = String(decoding: bytes.prefix(200), as: UTF8.self).split(separator: "\"")
            func value(_ name: String) -> Int? { numbers.firstIndex { $0.hasSuffix(" \(name)=") }.flatMap { Int(numbers[$0 + 1]) } }
            guard let width = value("width"), let height = value("height") else { return nil }
            (format, self.width, self.height) = (.svg, width, height)
            return
        }
        if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) {
            guard let width = number(16, 4), let height = number(20, 4), width > 0, height > 0 else { return nil }
            (format, self.width, self.height) = (.png, width, height)
            return
        }
        guard bytes.starts(with: [0xff, 0xd8, 0xff]) else { return nil }
        format = .jpg
        var at = 2
        while let marker = number(at, 2), marker >> 8 == 0xff, let length = number(at + 2, 2), length >= 2 {
            let kind = marker & 0xff
            if kind == 0xff { at += 1; continue }
            if (0xc0...0xcf).contains(kind), ![0xc4, 0xc8, 0xcc].contains(kind) {
                guard let height = number(at + 5, 2), let width = number(at + 7, 2), width > 0, height > 0 else { return nil }
                (self.width, self.height) = (width, height)
                return
            }
            if kind == 0xe1, let turned = Self.orientation(Array(bytes[min(at + 4, bytes.count)..<min(at + 2 + length, bytes.count)])) { orientation = turned }
            at += 2 + length
        }
        return nil
    }

    /// The orientation from a photo's Exif block.
    private static func orientation(_ block: [UInt8]) -> UIImage.Orientation? {
        guard block.starts(with: Array("Exif\0\0".utf8)), block.count > 14 else { return nil }
        let tiff = Array(block.dropFirst(6))
        let isLittle = tiff[0] == 0x49
        func number(_ at: Int, _ count: Int) -> Int? {
            guard at >= 0, at + count <= tiff.count else { return nil }
            let part = tiff[at..<at + count]
            return (isLittle ? Array(part.reversed()) : Array(part)).reduce(0) { $0 << 8 | Int($1) }
        }
        guard let start = number(4, 4), let count = number(start, 2) else { return nil }
        for index in 0..<count where number(start + 2 + index * 12, 2) == 0x0112 {
            let order: [UIImage.Orientation] = [.up, .upMirrored, .down, .downMirrored, .leftMirrored, .right, .rightMirrored, .left]
            guard let value = number(start + 2 + index * 12 + 8, 2), (1...8).contains(value) else { return nil }
            return order[value - 1]
        }
        return nil
    }

    /// Formats that Apple reads and the host does not.
    static func unreadable(_ data: Data) -> String? {
        let start = [UInt8](data.prefix(12))
        func has(_ text: String, at offset: Int = 0) -> Bool { start.dropFirst(offset).starts(with: Array(text.utf8)) }
        if has("GIF8") { return "GIF" }
        if has("RIFF"), has("WEBP", at: 8) { return "WebP" }
        if has("ftyp", at: 4) { return "HEIC or AVIF" }
        if has("BM") { return "BMP" }
        if has("II*\0") || has("MM\0*") { return "TIFF" }
        return nil
    }
}

extension Image {
    public init(uiImage: UIImage) { self = uiImage.image }
    /// The picture is drawn the way its own data says. An orientation only turns its size.
    public init(_ cgImage: CGImage, scale: CGFloat, orientation: Orientation = .up, label: Text) {
        self = UIImage(cgImage: cgImage, scale: scale, orientation: orientation.turned).shown(as: label.plain)
    }
    public init(decorative cgImage: CGImage, scale: CGFloat, orientation: Orientation = .up) {
        self.init(uiImage: UIImage(cgImage: cgImage, scale: scale, orientation: orientation.turned))
    }
}

private extension Image.Orientation {
    var turned: UIImage.Orientation {
        switch self {
        case .up: .up
        case .upMirrored: .upMirrored
        case .down: .down
        case .downMirrored: .downMirrored
        case .left: .left
        case .leftMirrored: .leftMirrored
        case .right: .right
        case .rightMirrored: .rightMirrored
        }
    }
}

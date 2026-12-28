import struct SwiftUI.CGAffineTransform
import Foundation

/// A change to a picture, by Core Image's name. Colors are counted in linear light, as on Apple.
open class CIFilter: NSObject, @unchecked Sendable {
    open var name: String
    var inputs: [String: Any] = [:]
    private let kind: Kind?

    /// Nil for a name that Apple doesn't have either.
    public init?(name: String) {
        guard Kind.exists(name) else { return nil }
        (self.name, kind) = (name, Kind.known[name])
        super.init()
        setDefaults()
    }
    public convenience init?(name: String, parameters params: [String: Any]?) {
        self.init(name: name)
        for (key, value) in params ?? [:] { setValue(value, forKey: key) }
    }
    public convenience init?(name: String, withInputParameters params: [String: Any]?) { self.init(name: name, parameters: params) }
    init(builtin name: String) {
        (self.name, kind) = (name, Kind.known[name])
        super.init()
        setDefaults()
    }
    /// For an app's own filter, which gives its own `outputImage`.
    public override init() {
        (name, kind) = ("CIFilter", nil)
        super.init()
    }

    open func setDefaults() { inputs = (kind?.defaults ?? [:]).merging(inputs.filter { $0.value is CIImage }) { old, _ in old } }
    open func setValue(_ value: Any?, forKey key: String) { inputs[key] = value }
    open func value(forKey key: String) -> Any? { key == kCIOutputImageKey ? outputImage : key == "name" ? name : inputs[key] }
    open var inputKeys: [String] { Set((kind?.defaults ?? [:]).keys).union(inputs.keys).union(kind?.isSource == true ? [] : [kCIInputImageKey]).sorted() }
    open var outputKeys: [String] { [kCIOutputImageKey] }
    open var attributes: [String: Any] { [kCIAttributeFilterName: name, kCIAttributeFilterDisplayName: name] }

    /// Nil if the filter has no picture yet.
    open var outputImage: CIImage? {
        if let kind { return kind.make(self) }
        guard Kind.exists(name) else { return nil }
        guard let image = image(kCIInputImageKey) else {
            if Kind.isSource(name) { reached("CIFilter \(name)", "it makes no picture") }
            return nil
        }
        reached("CIFilter \(name)", "the picture stays as it is")
        return image
    }

    public class func filterNames(inCategory category: String?) -> [String] { Kind.known.keys.sorted() }
    public class func filterNames(inCategories categories: [String]?) -> [String] { Kind.known.keys.sorted() }
    public class func localizedName(forFilterName filterName: String) -> String? { nil }

    func image(_ key: String) -> CIImage? { inputs[key] as? CIImage }
    func color(_ key: String) -> CIColor { inputs[key] as? CIColor ?? .black }
    func vector(_ key: String) -> CIVector? { inputs[key] as? CIVector }
    func number(_ key: String) -> Double {
        switch inputs[key] {
        case let value as Double: value
        case let value as Float: Double(value)
        case let value as CGFloat: Double(value)
        case let value as Int: Double(value)
        case let value as NSNumber: value.doubleValue
        default: 0
        }
    }
}

/// What the host can do. For the rest see `others`.
struct Kind: @unchecked Sendable {
    var defaults: [String: Any] = [:]
    var isSource = false
    let make: (CIFilter) -> CIImage?

    private static func colors(_ defaults: [String: Any] = [:], _ steps: @escaping (CIFilter) -> [Step]) -> Kind {
        Kind(defaults: defaults) { filter in
            guard let image = filter.image(kCIInputImageKey) else { return nil }
            var all = steps(filter)
            // Two matrices in a row are one, which keeps what the first makes darker than black.
            if case .steps(let before, let input) = image.recipe {
                if case .matrix(let first) = before.last, case .matrix(let second) = all.first { all = before.dropLast() + [.matrix(first.then(second))] + all.dropFirst() }
                else { all = before + all }
                return CIImage(.steps(all, input))
            }
            return CIImage(.steps(all, image.recipe))
        }
    }
    private static func matrix(_ defaults: [String: Any] = [:], _ matrix: @escaping (CIFilter) -> ColorMatrix) -> Kind { colors(defaults) { [.matrix(matrix($0))] } }
    private static func blend(_ blend: Blend) -> Kind {
        Kind { filter in
            guard let top = filter.image(kCIInputImageKey) else { return nil }
            return CIImage(.blend(blend, top.recipe, filter.image(kCIInputBackgroundImageKey)?.recipe ?? .empty))
        }
    }
    private static func masked(isAlpha: Bool) -> Kind {
        Kind { filter in
            guard let top = filter.image(kCIInputImageKey), let mask = filter.image(kCIInputMaskImageKey) else { return nil }
            return CIImage(.masked(top.recipe, filter.image(kCIInputBackgroundImageKey)?.recipe ?? .empty, by: mask.recipe, isAlpha: isAlpha))
        }
    }

    static let known: [String: Kind] = {
        let white = CIColor.white, black = CIColor.black
        var all: [String: Kind] = [
            "CIQRCodeGenerator": Kind(defaults: ["inputCorrectionLevel": "M"], isSource: true) { filter in
                guard let message = filter.inputs["inputMessage"] as? Data else { return nil }
                let level = QRCode.Level(letter: filter.inputs["inputCorrectionLevel"] as? String ?? "M") ?? .medium
                guard let code = QRCode.encode([UInt8](message), level: level) else { return nil }
                let side = code.size + 2
                var values = [UInt8](repeating: 255, count: side * side * 4)
                for (y, row) in code.modules.enumerated() {
                    for (x, isDark) in row.enumerated() where isDark { for channel in 0..<3 { values[((y + 1) * side + x + 1) * 4 + channel] = 0 } }
                }
                return CIImage(.pixels(Bitmap(width: side, height: side, values: values, isSharp: true)))
            },
            "CIConstantColorGenerator": Kind(defaults: [kCIInputColorKey: CIColor.red], isSource: true) { CIImage(color: $0.color(kCIInputColorKey)) },
            "CILinearGradient": Kind(defaults: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 200, y: 200), "inputColor0": white, "inputColor1": black],
                                     isSource: true) {
                CIImage(.linear($0.vector("inputPoint0")?.cgPointValue ?? .zero, $0.vector("inputPoint1")?.cgPointValue ?? .zero, [$0.color("inputColor0").light, $0.color("inputColor1").light]))
            },
            "CIRadialGradient": Kind(defaults: ["inputCenter": CIVector(x: 150, y: 150), "inputRadius0": 5.0, "inputRadius1": 100.0, "inputColor0": white, "inputColor1": black],
                                     isSource: true) {
                CIImage(.radial($0.vector("inputCenter")?.cgPointValue ?? .zero, $0.number("inputRadius0"), $0.number("inputRadius1"),
                                [$0.color("inputColor0").light, $0.color("inputColor1").light]))
            },
            "CIColorControls": matrix([kCIInputSaturationKey: 1.0, kCIInputBrightnessKey: 0.0, kCIInputContrastKey: 1.0]) {
                let (saturation, light, contrast) = ($0.number(kCIInputSaturationKey), $0.number(kCIInputBrightnessKey), $0.number(kCIInputContrastKey))
                let mixed = (0..<3).map { row in (0..<3).map { (brightness[$0] * (1 - saturation) + (row == $0 ? saturation : 0)) * contrast } }
                return ColorMatrix(rows: mixed, add: [Double](repeating: 0.5 - contrast / 2 + light, count: 3))
            },
            "CIExposureAdjust": matrix([kCIInputEVKey: 0.0]) {
                let factor = pow(2, $0.number(kCIInputEVKey))
                return ColorMatrix(rows: [[factor, 0, 0], [0, factor, 0], [0, 0, factor]])
            },
            "CIGammaAdjust": colors(["inputPower": 1.0]) { [.gamma($0.number("inputPower"))] },
            "CIHueAdjust": matrix([kCIInputAngleKey: 0.0]) {
                // A turn around the grays, the way that keeps the brightness.
                let (c, s, w) = (cos($0.number(kCIInputAngleKey)), sin($0.number(kCIInputAngleKey)), brightness)
                return ColorMatrix(rows: [[w[0] + c * (1 - w[0]) - s * w[0], w[1] - c * w[1] - s * w[1], w[2] - c * w[2] + s * (1 - w[2])],
                                          [w[0] - c * w[0] + s * 0.1404, w[1] + c * (1 - w[1]) + s * 0.1406, w[2] - c * w[2] - s * 0.2846],
                                          [w[0] - c * w[0] - s * (1 - w[0]), w[1] - c * w[1] + s * w[1], w[2] + c * (1 - w[2]) + s * w[2]]])
            },
            "CIColorMatrix": matrix(["inputRVector": CIVector([1, 0, 0, 0]), "inputGVector": CIVector([0, 1, 0, 0]), "inputBVector": CIVector([0, 0, 1, 0]),
                                     "inputAVector": CIVector([0, 0, 0, 1]), kCIInputBiasVectorKey: CIVector([0, 0, 0, 0])]) { filter in
                let bias = filter.vector(kCIInputBiasVectorKey)
                return ColorMatrix(["inputRVector", "inputGVector", "inputBVector", "inputAVector"].enumerated().flatMap { row, key in
                    (0..<4).map { Double(filter.vector(key)?.value(at: $0) ?? 0) } + [Double(bias?.value(at: row) ?? 0)]
                })
            },
            "CIColorInvert": matrix { _ in ColorMatrix(rows: [[-1, 0, 0], [0, -1, 0], [0, 0, -1]], add: [1, 1, 1]) },
            "CITemperatureAndTint": matrix(["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)]) {
                White.matrix(from: $0.vector("inputNeutral"), to: $0.vector("inputTargetNeutral"))
            },
            "CISepiaTone": colors([kCIInputIntensityKey: 1.0]) { [.part(min(max($0.number(kCIInputIntensityKey), 0), 1), [.matrix(.gray), .curves(sepia)])] },
            "CIPhotoEffectMono": colors { _ in [.matrix(.gray), .curves([mono, mono, mono])] },
            "CIColorMonochrome": colors([kCIInputColorKey: CIColor(red: 0.6, green: 0.45, blue: 0.3), kCIInputIntensityKey: 1.0]) {
                let color = $0.color(kCIInputColorKey).light
                return [.part($0.number(kCIInputIntensityKey), [.matrix(.gray), .curves((0..<3).map { [0, color[$0], 1] })])]
            },
            "CIFalseColor": matrix(["inputColor0": CIColor(red: 0.3, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 0.9, blue: 0.8)]) {
                let (dark, light) = ($0.color("inputColor0").light, $0.color("inputColor1").light)
                return ColorMatrix(rows: (0..<3).map { row in brightness.map { $0 * (light[row] - dark[row]) } }, add: [dark[0], dark[1], dark[2]])
            },
            "CIGaussianBlur": Kind(defaults: [kCIInputRadiusKey: 10.0]) { $0.image(kCIInputImageKey)?.applyingGaussianBlur(sigma: $0.number(kCIInputRadiusKey)) },
            "CIAffineTransform": Kind { filter in
                filter.image(kCIInputImageKey)?.transformed(by: filter.inputs[kCIInputTransformKey] as? CGAffineTransform ?? filter.vector(kCIInputTransformKey)?.cgAffineTransformValue ?? .identity)
            },
            "CILanczosScaleTransform": Kind(defaults: [kCIInputScaleKey: 1.0, kCIInputAspectRatioKey: 1.0]) {
                let scale = $0.number(kCIInputScaleKey)
                return $0.image(kCIInputImageKey)?.transformed(by: CGAffineTransform(scaleX: scale * $0.number(kCIInputAspectRatioKey), y: scale))
            },
            "CICrop": Kind { filter in filter.vector("inputRectangle").map { rect in filter.image(kCIInputImageKey)?.cropped(to: rect.cgRectValue) } ?? filter.image(kCIInputImageKey) },
            "CIAffineClamp": Kind { filter in
                filter.image(kCIInputImageKey)?.transformed(by: filter.inputs[kCIInputTransformKey] as? CGAffineTransform ?? .identity).clampedToExtent()
            },
            "CIAreaAverage": Kind(defaults: [kCIInputExtentKey: CIVector([0, 0, 0, 0])]) {
                guard let image = $0.image(kCIInputImageKey), let area = $0.vector(kCIInputExtentKey)?.cgRectValue else { return nil }
                if image.recipe.sampler == nil { reached("CIFilter CIAreaAverage", "the result is empty, because the host reads no pixels from a picture file or a blur") }
                return CIImage(.average(area.isEmpty ? image.extent : area, image.recipe))
            },
            "CIBlendWithMask": masked(isAlpha: false), "CIBlendWithAlphaMask": masked(isAlpha: true),
            "CISourceOverCompositing": blend(.over), "CISourceAtopCompositing": blend(.atop), "CISourceInCompositing": blend(.in), "CISourceOutCompositing": blend(.out),
            "CIMultiplyCompositing": blend(.multiply), "CIMaximumCompositing": blend(.lighten), "CIMinimumCompositing": blend(.darken), "CILinearDodgeBlendMode": blend(.plus),
        ]
        for mode in [Blend.multiply, .screen, .overlay, .darken, .lighten, .colorDodge, .colorBurn, .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity] {
            let words = mode.rawValue.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }
            all["CI\(words.joined())BlendMode"] = blend(mode)
        }
        return all
    }()

    /// Measured on macOS: what a gray from 0 to 1 becomes.
    private static let sepia: [[Double]] = [
        [0, 0.1148, 0.1963, 0.2697, 0.3386, 0.4037, 0.4657, 0.525, 0.5823, 0.6379, 0.6922, 0.7454, 0.7978, 0.8495, 0.9006, 0.951, 1],
        [0, 0.0497, 0.1035, 0.1599, 0.2184, 0.2786, 0.3402, 0.4029, 0.4664, 0.5305, 0.595, 0.6599, 0.7251, 0.7905, 0.8563, 0.9224, 0.989],
        [0, 0.005, 0.0178, 0.0379, 0.0651, 0.0994, 0.1406, 0.1888, 0.2439, 0.3056, 0.3741, 0.4491, 0.5307, 0.6187, 0.7131, 0.8137, 0.9206],
    ]
    private static let mono = [0, 0.052, 0.1179, 0.1874, 0.2636, 0.3389, 0.4194, 0.4998, 0.5722, 0.6395, 0.7052, 0.767, 0.8219, 0.872, 0.917, 0.9531, 0.9823]

    static func exists(_ name: String) -> Bool { known[name] != nil || others.contains(name) }
    static func isSource(_ name: String) -> Bool { known[name]?.isSource ?? (name.hasSuffix("Generator") || name.hasSuffix("Gradient")) }
    /// Apple's other filters.
    private static let others = Set("""
        AccordionFoldTransition AdditionCompositing AffineTile AreaAlphaWeightedHistogram AreaAverageMaximumRed AreaBoundsRed
        AreaHistogram AreaLogarithmicHistogram AreaMaximum AreaMaximumAlpha AreaMinMax AreaMinMaxRed AreaMinimum AreaMinimumAlpha
        AttributedTextImageGenerator AztecCodeGenerator BarcodeGenerator BarsSwipeTransition BicubicScaleTransform
        BlendWithBlueMask BlendWithRedMask Bloom BlurredRectangleGenerator BlurredRoundedRectangleGenerator BokehBlur BoxBlur
        BumpDistortion BumpDistortionLinear CMYKHalftone CameraCalibrationLensCorrection CannyEdgeDetector CheckerboardGenerator
        CircleSplashDistortion CircularScreen CircularWrap Clamp CodabarBarcodeGenerator Code128BarcodeGenerator
        Code39BarcodeGenerator ColorAbsoluteDifference ColorClamp ColorCrossPolynomial ColorCube ColorCubeWithColorSpace
        ColorCubesMixedWithMask ColorCurves ColorMap ColorPolynomial ColorPosterize ColorThreshold ColorThresholdOtsu
        ColumnAverage ComicEffect ConvertLabToRGB ConvertRGBtoLab Convolution3X3 Convolution5X5 Convolution7X7
        Convolution9Horizontal Convolution9Vertical ConvolutionRGB3X3 ConvolutionRGB5X5 ConvolutionRGB7X7
        ConvolutionRGB9Horizontal ConvolutionRGB9Vertical CopyMachineTransition CoreMLModelFilter Crystallize DepthBlurEffect
        DepthOfField DepthToDisparity DiscBlur DisintegrateWithMaskTransition DisparityToDepth DisplacementDistortion
        DissolveTransition DistanceGradientFromRedMask Dither DivideBlendMode DocumentEnhancer DotScreen Droste
        EAN13BarcodeGenerator EdgePreserveUpsampleFilter EdgeWork Edges EightfoldReflectedTile FlashTransition
        FourfoldReflectedTile FourfoldRotatedTile FourfoldTranslatedTile GaborGradients GaussianGradient GlassDistortion
        GlassLozenge GlideReflectedTile Gloom GuidedFilter HatchedScreen HeightFieldFromMask HexagonalPixellate
        HighlightShadowAdjust HistogramDisplayFilter HoleDistortion HueSaturationValueGradient Interleaved2of5BarcodeGenerator
        KMeans Kaleidoscope KeystoneCorrectionCombined KeystoneCorrectionHorizontal KeystoneCorrectionVertical LabDeltaE
        LenticularHaloGenerator LightTunnel LineOverlay LineScreen LinearBurnBlendMode LinearLightBlendMode LinearToSRGBToneCurve
        MaskToAlpha MaskedVariableBlur MaximumComponent MaximumScaleTransform MedianFilter MeshGenerator MinimumComponent Mix
        ModTransition MorphologyGradient MorphologyMaximum MorphologyMinimum MorphologyRectangleMaximum MorphologyRectangleMinimum
        MotionBlur NinePartStretched NinePartTiled NoiseReduction OpTile PDF417BarcodeGenerator PageCurlTransition
        PageCurlWithShadowTransition PaletteCentroid Palettize ParallelogramTile PersonSegmentation PerspectiveCorrection
        PerspectiveRotate PerspectiveTile PerspectiveTransform PerspectiveTransformWithExtent PhotoEffectChrome PhotoEffectFade
        PhotoEffectInstant PhotoEffectNoir PhotoEffectProcess PhotoEffectTonal PhotoEffectTransfer PinLightBlendMode
        PinchDistortion Pixellate Pointillize RandomGenerator RippleTransition RoundedQRCodeGenerator RoundedRectangleGenerator
        RoundedRectangleStrokeGenerator RowAverage SRGBToneCurveToLinear SaliencyMapFilter SampleNearest SeimensStarGenerator
        ShadedMaterial SharpenLuminance SignedDistanceGradientFromRedMask SixfoldReflectedTile SixfoldRotatedTile
        SmoothLinearGradient SobelGradients SpotColor SpotLight StarShineGenerator StraightenFilter StretchCrop StripesGenerator
        SubtractBlendMode SunbeamsGenerator SwipeTransition SystemToneMap TextImageGenerator Thermal ToneCurve ToneMapHeadroom
        TorusLensDistortion TriangleKaleidoscope TriangleTile TwelvefoldReflectedTile TwirlDistortion UnsharpMask Vibrance
        Vignette VignetteEffect VividLightBlendMode VortexDistortion WhitePointAdjust XRay ZoomBlur
        """.split(whereSeparator: \.isWhitespace).map { "CI\($0)" })
}

/// The white of a light, by its temperature and tint.
private enum White {
    static func matrix(from old: CIVector?, to new: CIVector?) -> ColorMatrix {
        guard let old, let new, old.x > 0, new.x > 0 else { return .identity }
        let toLight = ColorMatrix(rows: eye).after(ColorMatrix(rows: xyz)), a = cones(old), b = cones(new)
        return toLight.inverted.after(ColorMatrix(rows: [[b[0] / a[0], 0, 0], [0, b[1] / a[1], 0], [0, 0, b[2] / a[2]]])).after(toLight)
    }
    private static let xyz = [[0.4124564, 0.3575761, 0.1804375], [0.2126729, 0.7151522, 0.0721750], [0.0193339, 0.1191920, 0.9503041]]
    /// How the eye's three kinds of cones see it, as far as measurements on macOS tell.
    private static let eye = [[1, 0.163645, -0.155843], [-0.40116, 1, 0.036631], [0.045577, -0.079953, 1]]

    /// A glowing body's color after Krystek, moved across its curve for the tint.
    private static func cones(_ vector: CIVector) -> [Double] {
        func place(_ t: Double) -> (Double, Double) {
            ((0.860117757 + 1.54118254e-4 * t + 1.28641212e-7 * t * t) / (1 + 8.42420235e-4 * t + 7.08145163e-7 * t * t),
             (0.317398726 + 4.22806245e-5 * t + 4.20481691e-8 * t * t) / (1 - 2.89741816e-5 * t + 1.61456053e-7 * t * t))
        }
        let temperature = Double(vector.x), near = place(temperature), next = place(temperature + 1)
        let (du, dv) = (next.0 - near.0, next.1 - near.1), offset = Double(vector.y) / 3000 / hypot(du, dv)
        let u = near.0 + dv * offset, v = near.1 - du * offset
        let x = 3 * u / (2 * u - 8 * v + 4), y = 2 * v / (2 * u - 8 * v + 4), light = [x / y, 1, (1 - x - y) / y]
        return eye.map { row in (0..<3).reduce(0) { $0 + row[$1] * light[$1] } }
    }
}
private extension ColorMatrix {
    func after(_ first: ColorMatrix) -> ColorMatrix { first.then(self) }
    var inverted: ColorMatrix {
        func m(_ row: Int, _ column: Int) -> Double { values[row % 3 * 5 + column % 3] }
        func minor(_ row: Int, _ column: Int) -> Double { m(row + 1, column + 1) * m(row + 2, column + 2) - m(row + 1, column + 2) * m(row + 2, column + 1) }
        let whole = (0..<3).reduce(0) { $0 + m(0, $1) * minor(0, $1) }
        return ColorMatrix(rows: (0..<3).map { row in (0..<3).map { minor($0, row) / whole } })
    }
}

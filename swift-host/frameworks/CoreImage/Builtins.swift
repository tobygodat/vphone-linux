// The filters by name, with their settings as properties.

public protocol CIFilterProtocol: AnyObject { var outputImage: CIImage? { get } }
public protocol CIQRCodeGenerator: CIFilterProtocol { var message: Data { get set }; var correctionLevel: String { get set } }
public protocol CICode128BarcodeGenerator: CIFilterProtocol { var message: Data { get set }; var quietSpace: Float { get set }; var barcodeHeight: Float { get set } }
public protocol CIGaussianBlur: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set } }
public protocol CIBoxBlur: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set } }
public protocol CIDiscBlur: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set } }
public protocol CIMotionBlur: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set }; var angle: Float { get set } }
public protocol CIZoomBlur: CIFilterProtocol { var inputImage: CIImage? { get set }; var center: CGPoint { get set }; var amount: Float { get set } }
public protocol CINoiseReduction: CIFilterProtocol { var inputImage: CIImage? { get set }; var noiseLevel: Float { get set }; var sharpness: Float { get set } }
public protocol CIColorControls: CIFilterProtocol { var inputImage: CIImage? { get set }; var saturation: Float { get set }; var brightness: Float { get set }; var contrast: Float { get set } }
public protocol CIExposureAdjust: CIFilterProtocol { var inputImage: CIImage? { get set }; var ev: Float { get set } }
public protocol CIGammaAdjust: CIFilterProtocol { var inputImage: CIImage? { get set }; var power: Float { get set } }
public protocol CIHueAdjust: CIFilterProtocol { var inputImage: CIImage? { get set }; var angle: Float { get set } }
public protocol CIVibrance: CIFilterProtocol { var inputImage: CIImage? { get set }; var amount: Float { get set } }
public protocol CISepiaTone: CIFilterProtocol { var inputImage: CIImage? { get set }; var intensity: Float { get set } }
public protocol CIColorInvert: CIFilterProtocol { var inputImage: CIImage? { get set } }
public protocol CIColorMonochrome: CIFilterProtocol { var inputImage: CIImage? { get set }; var color: CIColor { get set }; var intensity: Float { get set } }
public protocol CIFalseColor: CIFilterProtocol { var inputImage: CIImage? { get set }; var color0: CIColor { get set }; var color1: CIColor { get set } }
public protocol CITemperatureAndTint: CIFilterProtocol { var inputImage: CIImage? { get set }; var neutral: CIVector { get set }; var targetNeutral: CIVector { get set } }
public protocol CIHighlightShadowAdjust: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set }; var shadowAmount: Float { get set }; var highlightAmount: Float { get set } }
public protocol CIColorMatrix: CIFilterProtocol { var inputImage: CIImage? { get set }; var rVector: CIVector { get set }; var gVector: CIVector { get set }; var bVector: CIVector { get set }; var aVector: CIVector { get set }; var biasVector: CIVector { get set } }
public protocol CIColorClamp: CIFilterProtocol { var inputImage: CIImage? { get set }; var minComponents: CIVector { get set }; var maxComponents: CIVector { get set } }
public protocol CIColorPosterize: CIFilterProtocol { var inputImage: CIImage? { get set }; var levels: Float { get set } }
public protocol CIColorCube: CIFilterProtocol { var inputImage: CIImage? { get set }; var cubeDimension: Float { get set }; var cubeData: Data { get set } }
public protocol CIToneCurve: CIFilterProtocol { var inputImage: CIImage? { get set }; var point0: CGPoint { get set }; var point1: CGPoint { get set }; var point2: CGPoint { get set }; var point3: CGPoint { get set }; var point4: CGPoint { get set } }
public protocol CIVignette: CIFilterProtocol { var inputImage: CIImage? { get set }; var intensity: Float { get set }; var radius: Float { get set } }
public protocol CIVignetteEffect: CIFilterProtocol { var inputImage: CIImage? { get set }; var center: CGPoint { get set }; var radius: Float { get set }; var intensity: Float { get set }; var falloff: Float { get set } }
public protocol CISharpenLuminance: CIFilterProtocol { var inputImage: CIImage? { get set }; var sharpness: Float { get set }; var radius: Float { get set } }
public protocol CIUnsharpMask: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set }; var intensity: Float { get set } }
public protocol CIBloom: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set }; var intensity: Float { get set } }
public protocol CIGloom: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set }; var intensity: Float { get set } }
public protocol CIPixellate: CIFilterProtocol { var inputImage: CIImage? { get set }; var center: CGPoint { get set }; var scale: Float { get set } }
public protocol CICrystallize: CIFilterProtocol { var inputImage: CIImage? { get set }; var radius: Float { get set }; var center: CGPoint { get set } }
public protocol CIComicEffect: CIFilterProtocol { var inputImage: CIImage? { get set } }
public protocol CIEdges: CIFilterProtocol { var inputImage: CIImage? { get set }; var intensity: Float { get set } }
public protocol CIDither: CIFilterProtocol { var inputImage: CIImage? { get set }; var intensity: Float { get set } }
public protocol CIBlendWithMask: CIFilterProtocol { var inputImage: CIImage? { get set }; var backgroundImage: CIImage? { get set }; var maskImage: CIImage? { get set } }
public protocol CILanczosScaleTransform: CIFilterProtocol { var inputImage: CIImage? { get set }; var scale: Float { get set }; var aspectRatio: Float { get set } }
public protocol CIStraighten: CIFilterProtocol { var inputImage: CIImage? { get set }; var angle: Float { get set } }
public protocol CIPerspectiveCorrection: CIFilterProtocol { var inputImage: CIImage? { get set }; var topLeft: CGPoint { get set }; var topRight: CGPoint { get set }; var bottomRight: CGPoint { get set }; var bottomLeft: CGPoint { get set }; var crop: Bool { get set } }
public protocol CIAreaReductionFilter: CIFilterProtocol { var inputImage: CIImage? { get set }; var extent: CGRect { get set } }
public protocol CILinearGradient: CIFilterProtocol { var point0: CGPoint { get set }; var point1: CGPoint { get set }; var color0: CIColor { get set }; var color1: CIColor { get set } }
public protocol CIRadialGradient: CIFilterProtocol { var center: CGPoint { get set }; var radius0: Float { get set }; var radius1: Float { get set }; var color0: CIColor { get set }; var color1: CIColor { get set } }
public protocol CIRandomGenerator: CIFilterProtocol {}
public protocol CICheckerboardGenerator: CIFilterProtocol { var center: CGPoint { get set }; var color0: CIColor { get set }; var color1: CIColor { get set }; var width: Float { get set }; var sharpness: Float { get set } }
public protocol CIStripesGenerator: CIFilterProtocol { var center: CGPoint { get set }; var color0: CIColor { get set }; var color1: CIColor { get set }; var width: Float { get set }; var sharpness: Float { get set } }
public protocol CIPhotoEffect: CIFilterProtocol { var inputImage: CIImage? { get set } }
public protocol CICompositeOperation: CIFilterProtocol { var inputImage: CIImage? { get set }; var backgroundImage: CIImage? { get set } }

extension CIFilter {
    public class func qrCodeGenerator() -> any CIFilter & CIQRCodeGenerator { Builtin("CIQRCodeGenerator") }
    public class func code128BarcodeGenerator() -> any CIFilter & CICode128BarcodeGenerator { Builtin("CICode128BarcodeGenerator") }
    public class func gaussianBlur() -> any CIFilter & CIGaussianBlur { Builtin("CIGaussianBlur") }
    public class func boxBlur() -> any CIFilter & CIBoxBlur { Builtin("CIBoxBlur") }
    public class func discBlur() -> any CIFilter & CIDiscBlur { Builtin("CIDiscBlur") }
    public class func motionBlur() -> any CIFilter & CIMotionBlur { Builtin("CIMotionBlur") }
    public class func zoomBlur() -> any CIFilter & CIZoomBlur { Builtin("CIZoomBlur") }
    public class func noiseReduction() -> any CIFilter & CINoiseReduction { Builtin("CINoiseReduction") }
    public class func colorControls() -> any CIFilter & CIColorControls { Builtin("CIColorControls") }
    public class func exposureAdjust() -> any CIFilter & CIExposureAdjust { Builtin("CIExposureAdjust") }
    public class func gammaAdjust() -> any CIFilter & CIGammaAdjust { Builtin("CIGammaAdjust") }
    public class func hueAdjust() -> any CIFilter & CIHueAdjust { Builtin("CIHueAdjust") }
    public class func vibrance() -> any CIFilter & CIVibrance { Builtin("CIVibrance") }
    public class func sepiaTone() -> any CIFilter & CISepiaTone { Builtin("CISepiaTone") }
    public class func colorInvert() -> any CIFilter & CIColorInvert { Builtin("CIColorInvert") }
    public class func colorMonochrome() -> any CIFilter & CIColorMonochrome { Builtin("CIColorMonochrome") }
    public class func falseColor() -> any CIFilter & CIFalseColor { Builtin("CIFalseColor") }
    public class func temperatureAndTint() -> any CIFilter & CITemperatureAndTint { Builtin("CITemperatureAndTint") }
    public class func highlightShadowAdjust() -> any CIFilter & CIHighlightShadowAdjust { Builtin("CIHighlightShadowAdjust") }
    public class func colorMatrix() -> any CIFilter & CIColorMatrix { Builtin("CIColorMatrix") }
    public class func colorClamp() -> any CIFilter & CIColorClamp { Builtin("CIColorClamp") }
    public class func colorPosterize() -> any CIFilter & CIColorPosterize { Builtin("CIColorPosterize") }
    public class func colorCube() -> any CIFilter & CIColorCube { Builtin("CIColorCube") }
    public class func toneCurve() -> any CIFilter & CIToneCurve { Builtin("CIToneCurve") }
    public class func vignette() -> any CIFilter & CIVignette { Builtin("CIVignette") }
    public class func vignetteEffect() -> any CIFilter & CIVignetteEffect { Builtin("CIVignetteEffect") }
    public class func sharpenLuminance() -> any CIFilter & CISharpenLuminance { Builtin("CISharpenLuminance") }
    public class func unsharpMask() -> any CIFilter & CIUnsharpMask { Builtin("CIUnsharpMask") }
    public class func bloom() -> any CIFilter & CIBloom { Builtin("CIBloom") }
    public class func gloom() -> any CIFilter & CIGloom { Builtin("CIGloom") }
    public class func pixellate() -> any CIFilter & CIPixellate { Builtin("CIPixellate") }
    public class func crystallize() -> any CIFilter & CICrystallize { Builtin("CICrystallize") }
    public class func comicEffect() -> any CIFilter & CIComicEffect { Builtin("CIComicEffect") }
    public class func edges() -> any CIFilter & CIEdges { Builtin("CIEdges") }
    public class func dither() -> any CIFilter & CIDither { Builtin("CIDither") }
    public class func blendWithMask() -> any CIFilter & CIBlendWithMask { Builtin("CIBlendWithMask") }
    public class func lanczosScaleTransform() -> any CIFilter & CILanczosScaleTransform { Builtin("CILanczosScaleTransform") }
    public class func straighten() -> any CIFilter & CIStraighten { Builtin("CIStraightenFilter") }
    public class func perspectiveCorrection() -> any CIFilter & CIPerspectiveCorrection { Builtin("CIPerspectiveCorrection") }
    public class func areaAverage() -> any CIFilter & CIAreaReductionFilter { Builtin("CIAreaAverage") }
    public class func linearGradient() -> any CIFilter & CILinearGradient { Builtin("CILinearGradient") }
    public class func radialGradient() -> any CIFilter & CIRadialGradient { Builtin("CIRadialGradient") }
    public class func randomGenerator() -> any CIFilter & CIRandomGenerator { Builtin("CIRandomGenerator") }
    public class func checkerboardGenerator() -> any CIFilter & CICheckerboardGenerator { Builtin("CICheckerboardGenerator") }
    public class func stripesGenerator() -> any CIFilter & CIStripesGenerator { Builtin("CIStripesGenerator") }
    public class func photoEffectChrome() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectChrome") }
    public class func photoEffectFade() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectFade") }
    public class func photoEffectInstant() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectInstant") }
    public class func photoEffectMono() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectMono") }
    public class func photoEffectNoir() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectNoir") }
    public class func photoEffectProcess() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectProcess") }
    public class func photoEffectTonal() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectTonal") }
    public class func photoEffectTransfer() -> any CIFilter & CIPhotoEffect { Builtin("CIPhotoEffectTransfer") }
    public class func blendWithAlphaMask() -> any CIFilter & CIBlendWithMask { Builtin("CIBlendWithAlphaMask") }
    public class func smoothLinearGradient() -> any CIFilter & CILinearGradient { Builtin("CISmoothLinearGradient") }
    public class func sourceOverCompositing() -> any CIFilter & CICompositeOperation { Builtin("CISourceOverCompositing") }
    public class func sourceAtopCompositing() -> any CIFilter & CICompositeOperation { Builtin("CISourceAtopCompositing") }
    public class func sourceInCompositing() -> any CIFilter & CICompositeOperation { Builtin("CISourceInCompositing") }
    public class func sourceOutCompositing() -> any CIFilter & CICompositeOperation { Builtin("CISourceOutCompositing") }
    public class func multiplyCompositing() -> any CIFilter & CICompositeOperation { Builtin("CIMultiplyCompositing") }
    public class func maximumCompositing() -> any CIFilter & CICompositeOperation { Builtin("CIMaximumCompositing") }
    public class func minimumCompositing() -> any CIFilter & CICompositeOperation { Builtin("CIMinimumCompositing") }
    public class func additionCompositing() -> any CIFilter & CICompositeOperation { Builtin("CIAdditionCompositing") }
    public class func multiplyBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIMultiplyBlendMode") }
    public class func screenBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIScreenBlendMode") }
    public class func overlayBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIOverlayBlendMode") }
    public class func darkenBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIDarkenBlendMode") }
    public class func lightenBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CILightenBlendMode") }
    public class func colorDodgeBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIColorDodgeBlendMode") }
    public class func colorBurnBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIColorBurnBlendMode") }
    public class func softLightBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CISoftLightBlendMode") }
    public class func hardLightBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIHardLightBlendMode") }
    public class func differenceBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIDifferenceBlendMode") }
    public class func exclusionBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIExclusionBlendMode") }
    public class func hueBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIHueBlendMode") }
    public class func saturationBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CISaturationBlendMode") }
    public class func colorBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIColorBlendMode") }
    public class func luminosityBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CILuminosityBlendMode") }
    public class func linearDodgeBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CILinearDodgeBlendMode") }
    public class func linearBurnBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CILinearBurnBlendMode") }
    public class func divideBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIDivideBlendMode") }
    public class func subtractBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CISubtractBlendMode") }
    public class func pinLightBlendMode() -> any CIFilter & CICompositeOperation { Builtin("CIPinLightBlendMode") }
}

private final class Builtin: CIFilter, @unchecked Sendable,
    CIAreaReductionFilter, CIBlendWithMask, CIBloom, CIBoxBlur, CICheckerboardGenerator, CICode128BarcodeGenerator, CIColorClamp, CIColorControls,
    CIColorCube, CIColorInvert, CIColorMatrix, CIColorMonochrome, CIColorPosterize, CIComicEffect, CICompositeOperation, CICrystallize, CIDiscBlur,
    CIDither, CIEdges, CIExposureAdjust, CIFalseColor, CIGammaAdjust, CIGaussianBlur, CIGloom, CIHighlightShadowAdjust, CIHueAdjust,
    CILanczosScaleTransform, CILinearGradient, CIMotionBlur, CINoiseReduction, CIPerspectiveCorrection, CIPhotoEffect, CIPixellate,
    CIQRCodeGenerator, CIRadialGradient, CIRandomGenerator, CISepiaTone, CISharpenLuminance, CIStraighten, CIStripesGenerator, CITemperatureAndTint,
    CIToneCurve, CIUnsharpMask, CIVibrance, CIVignette, CIVignetteEffect, CIZoomBlur {
    init(_ name: String) { super.init(builtin: name) }

    var message: Data { get { inputs["inputMessage"] as? Data ?? Data() } set { inputs["inputMessage"] = newValue } }
    var correctionLevel: String { get { inputs["inputCorrectionLevel"] as? String ?? "" } set { inputs["inputCorrectionLevel"] = newValue } }
    var quietSpace: Float { get { Float(number("inputQuietSpace")) } set { inputs["inputQuietSpace"] = newValue } }
    var barcodeHeight: Float { get { Float(number("inputBarcodeHeight")) } set { inputs["inputBarcodeHeight"] = newValue } }
    var inputImage: CIImage? { get { image("inputImage") } set { inputs["inputImage"] = newValue } }
    var radius: Float { get { Float(number("inputRadius")) } set { inputs["inputRadius"] = newValue } }
    var angle: Float { get { Float(number("inputAngle")) } set { inputs["inputAngle"] = newValue } }
    var center: CGPoint { get { vector("inputCenter")?.cgPointValue ?? .zero } set { inputs["inputCenter"] = CIVector(cgPoint: newValue) } }
    var amount: Float { get { Float(number("inputAmount")) } set { inputs["inputAmount"] = newValue } }
    var noiseLevel: Float { get { Float(number("inputNoiseLevel")) } set { inputs["inputNoiseLevel"] = newValue } }
    var sharpness: Float { get { Float(number("inputSharpness")) } set { inputs["inputSharpness"] = newValue } }
    var saturation: Float { get { Float(number("inputSaturation")) } set { inputs["inputSaturation"] = newValue } }
    var brightness: Float { get { Float(number("inputBrightness")) } set { inputs["inputBrightness"] = newValue } }
    var contrast: Float { get { Float(number("inputContrast")) } set { inputs["inputContrast"] = newValue } }
    var ev: Float { get { Float(number("inputEV")) } set { inputs["inputEV"] = newValue } }
    var power: Float { get { Float(number("inputPower")) } set { inputs["inputPower"] = newValue } }
    var intensity: Float { get { Float(number("inputIntensity")) } set { inputs["inputIntensity"] = newValue } }
    var color: CIColor { get { color("inputColor") } set { inputs["inputColor"] = newValue } }
    var color0: CIColor { get { color("inputColor0") } set { inputs["inputColor0"] = newValue } }
    var color1: CIColor { get { color("inputColor1") } set { inputs["inputColor1"] = newValue } }
    var neutral: CIVector { get { vector("inputNeutral") ?? CIVector([]) } set { inputs["inputNeutral"] = newValue } }
    var targetNeutral: CIVector { get { vector("inputTargetNeutral") ?? CIVector([]) } set { inputs["inputTargetNeutral"] = newValue } }
    var shadowAmount: Float { get { Float(number("inputShadowAmount")) } set { inputs["inputShadowAmount"] = newValue } }
    var highlightAmount: Float { get { Float(number("inputHighlightAmount")) } set { inputs["inputHighlightAmount"] = newValue } }
    var rVector: CIVector { get { vector("inputRVector") ?? CIVector([]) } set { inputs["inputRVector"] = newValue } }
    var gVector: CIVector { get { vector("inputGVector") ?? CIVector([]) } set { inputs["inputGVector"] = newValue } }
    var bVector: CIVector { get { vector("inputBVector") ?? CIVector([]) } set { inputs["inputBVector"] = newValue } }
    var aVector: CIVector { get { vector("inputAVector") ?? CIVector([]) } set { inputs["inputAVector"] = newValue } }
    var biasVector: CIVector { get { vector("inputBiasVector") ?? CIVector([]) } set { inputs["inputBiasVector"] = newValue } }
    var minComponents: CIVector { get { vector("inputMinComponents") ?? CIVector([]) } set { inputs["inputMinComponents"] = newValue } }
    var maxComponents: CIVector { get { vector("inputMaxComponents") ?? CIVector([]) } set { inputs["inputMaxComponents"] = newValue } }
    var levels: Float { get { Float(number("inputLevels")) } set { inputs["inputLevels"] = newValue } }
    var cubeDimension: Float { get { Float(number("inputCubeDimension")) } set { inputs["inputCubeDimension"] = newValue } }
    var cubeData: Data { get { inputs["inputCubeData"] as? Data ?? Data() } set { inputs["inputCubeData"] = newValue } }
    var point0: CGPoint { get { vector("inputPoint0")?.cgPointValue ?? .zero } set { inputs["inputPoint0"] = CIVector(cgPoint: newValue) } }
    var point1: CGPoint { get { vector("inputPoint1")?.cgPointValue ?? .zero } set { inputs["inputPoint1"] = CIVector(cgPoint: newValue) } }
    var point2: CGPoint { get { vector("inputPoint2")?.cgPointValue ?? .zero } set { inputs["inputPoint2"] = CIVector(cgPoint: newValue) } }
    var point3: CGPoint { get { vector("inputPoint3")?.cgPointValue ?? .zero } set { inputs["inputPoint3"] = CIVector(cgPoint: newValue) } }
    var point4: CGPoint { get { vector("inputPoint4")?.cgPointValue ?? .zero } set { inputs["inputPoint4"] = CIVector(cgPoint: newValue) } }
    var falloff: Float { get { Float(number("inputFalloff")) } set { inputs["inputFalloff"] = newValue } }
    var scale: Float { get { Float(number("inputScale")) } set { inputs["inputScale"] = newValue } }
    var backgroundImage: CIImage? { get { image("inputBackgroundImage") } set { inputs["inputBackgroundImage"] = newValue } }
    var maskImage: CIImage? { get { image("inputMaskImage") } set { inputs["inputMaskImage"] = newValue } }
    var aspectRatio: Float { get { Float(number("inputAspectRatio")) } set { inputs["inputAspectRatio"] = newValue } }
    var topLeft: CGPoint { get { vector("inputTopLeft")?.cgPointValue ?? .zero } set { inputs["inputTopLeft"] = CIVector(cgPoint: newValue) } }
    var topRight: CGPoint { get { vector("inputTopRight")?.cgPointValue ?? .zero } set { inputs["inputTopRight"] = CIVector(cgPoint: newValue) } }
    var bottomRight: CGPoint { get { vector("inputBottomRight")?.cgPointValue ?? .zero } set { inputs["inputBottomRight"] = CIVector(cgPoint: newValue) } }
    var bottomLeft: CGPoint { get { vector("inputBottomLeft")?.cgPointValue ?? .zero } set { inputs["inputBottomLeft"] = CIVector(cgPoint: newValue) } }
    var crop: Bool { get { inputs["inputCrop"] as? Bool ?? true } set { inputs["inputCrop"] = newValue } }
    var extent: CGRect { get { vector("inputExtent")?.cgRectValue ?? .zero } set { inputs["inputExtent"] = CIVector(cgRect: newValue) } }
    var radius0: Float { get { Float(number("inputRadius0")) } set { inputs["inputRadius0"] = newValue } }
    var radius1: Float { get { Float(number("inputRadius1")) } set { inputs["inputRadius1"] = newValue } }
    var width: Float { get { Float(number("inputWidth")) } set { inputs["inputWidth"] = newValue } }
}

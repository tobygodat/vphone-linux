import FoundationEssentials
import class Foundation.Bundle
import struct Foundation.CGPoint
import struct Foundation.CGSize

/// A Metal shader of the app. The host can't run Metal, so views show without their shaders, with a message in the report.
public struct Shader: Hashable, Sendable {
    public struct Argument: Hashable, Sendable {
        private let numbers: [Double]
        private var data = Data()
        private init(_ numbers: [Double]) { self.numbers = numbers }

        public static let boundingRect = Self([])
        public static func float<T: BinaryFloatingPoint>(_ x: T) -> Self { Self([Double(x)]) }
        public static func float2<T: BinaryFloatingPoint>(_ x: T, _ y: T) -> Self { Self([Double(x), Double(y)]) }
        public static func float2(_ point: CGPoint) -> Self { float2(point.x, point.y) }
        public static func float2(_ size: CGSize) -> Self { float2(size.width, size.height) }
        public static func float3<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T) -> Self { Self([Double(x), Double(y), Double(z)]) }
        public static func float4<T: BinaryFloatingPoint>(_ x: T, _ y: T, _ z: T, _ w: T) -> Self {
            Self([Double(x), Double(y), Double(z), Double(w)])
        }
        public static func floatArray(_ array: [Float]) -> Self { Self(array.map { Double($0) }) }
        public static func color(_ color: Color) -> Self { Self([]) }
        public static func colorArray(_ array: [Color]) -> Self { Self([]) }
        public static func image(_ image: Image) -> Self { Self([]) }
        public static func data(_ data: Data) -> Self {
            var argument = Self([])
            argument.data = data
            return argument
        }
    }

    public var function: ShaderFunction
    public var arguments: [Argument]
    public var dithersColor = false

    public init(function: ShaderFunction, arguments: [Argument]) { (self.function, self.arguments) = (function, arguments) }

    fileprivate func skip() {
        MainActor.assumeIsolated { report() }
    }
    @MainActor private func report() {
        SideEffects.reached("ShaderLibrary.\(function.name)", "the view shows without this Metal shader")
    }
}

@dynamicCallable public struct ShaderFunction: Hashable, Sendable {
    public var library: ShaderLibrary
    public var name: String
    public init(library: ShaderLibrary, name: String) { (self.library, self.name) = (library, name) }
    public func dynamicallyCall(withArguments arguments: [Shader.Argument]) -> Shader { Shader(function: self, arguments: arguments) }
}

@dynamicMemberLookup public struct ShaderLibrary: Hashable, Sendable {
    private let place: String
    public static let `default` = Self(place: "")
    private init(place: String) { self.place = place }
    public init(url: URL) { place = url.absoluteString }
    public static func bundle(_ bundle: Bundle) -> Self { Self(place: bundle.bundlePath) }
    public static subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: .default, name: name) }
    public subscript(dynamicMember name: String) -> ShaderFunction { ShaderFunction(library: self, name: name) }
}

extension View {
    public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some View {
        if isEnabled { shader.skip() }
        return self
    }
    public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View {
        colorEffect(shader, isEnabled: isEnabled)
    }
    public func layerEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some View {
        colorEffect(shader, isEnabled: isEnabled)
    }
}

extension VisualEffect {
    public func colorEffect(_ shader: Shader, isEnabled: Bool = true) -> some VisualEffect {
        if isEnabled { shader.skip() }
        return self
    }
    public func distortionEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect {
        colorEffect(shader, isEnabled: isEnabled)
    }
    public func layerEffect(_ shader: Shader, maxSampleOffset: CGSize, isEnabled: Bool = true) -> some VisualEffect {
        colorEffect(shader, isEnabled: isEnabled)
    }
}

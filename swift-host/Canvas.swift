import FoundationEssentials
import struct Foundation.CGPoint
import struct Foundation.CGRect
import struct Foundation.CGSize

/// Runs its closure once its size is known, and again when the size or a value that the closure reads changes.
public struct Canvas: View, Primitive {
    public let body: Group

    public init(
        opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, rendersAsynchronously: Bool = false,
        renderer: @escaping (inout GraphicsContext, CGSize) -> Void
    ) {
        self.init(opaque: opaque, colorMode: colorMode, rendersAsynchronously: rendersAsynchronously, renderer: renderer) {}
    }

    /// The renderer finds the `symbols` by their tags, and draws them with `resolveSymbol(id:)`.
    public init(
        opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, rendersAsynchronously: Bool = false,
        renderer: @escaping (inout GraphicsContext, CGSize) -> Void, @ViewBuilder symbols: () -> Group
    ) {
        let symbols = symbols()
        body = Group { tree in
            tree.placed { place in
                Group { tree in
                    let size = place.size
                    var context = GraphicsContext(size: size, environment: tree.environment)
                    tree.namesRows = true
                    context.symbols = tree.render(symbols, id: "symbols")
                    tree.namesRows = false
                    renderer(&context, size)
                    return context.output.nodes
                }
            } in: { inside in
                var node = Node(kind: "layers", children: inside, layerAlignment: .topLeading)
                node.order(.limits([0, 10, .infinity, 0, 10, .infinity], .topLeading))
                return node
            }
        }
    }
}

/// Every drawing becomes a view as large as the canvas, with a `draw` step that has the state of the context.
public struct GraphicsContext {
    final class Output { var nodes: [Node] = [] }

    let output = Output()
    private var target: Output
    private let size: CGSize
    public private(set) var environment: EnvironmentValues
    public var transform = CGAffineTransform.identity
    public var opacity = 1.0
    public var blendMode = BlendMode.normal
    fileprivate var symbols: [Node] = []
    private var filters: [String] = []
    private var clips: [String] = []

    init(size: CGSize, environment: EnvironmentValues) {
        (self.size, self.environment, target) = (size, environment, output)
    }

    public struct BlendMode: Hashable, Sendable {
        let name: String
        public static let normal = Self(name: "normal")
        public static let multiply = Self(name: "multiply")
        public static let screen = Self(name: "screen")
        public static let overlay = Self(name: "overlay")
        public static let darken = Self(name: "darken")
        public static let lighten = Self(name: "lighten")
        public static let colorDodge = Self(name: "color-dodge")
        public static let colorBurn = Self(name: "color-burn")
        public static let softLight = Self(name: "soft-light")
        public static let hardLight = Self(name: "hard-light")
        public static let difference = Self(name: "difference")
        public static let exclusion = Self(name: "exclusion")
        public static let hue = Self(name: "hue")
        public static let saturation = Self(name: "saturation")
        public static let color = Self(name: "color")
        public static let luminosity = Self(name: "luminosity")
        public static let plusLighter = Self(name: "plus-lighter")
    }

    public struct Shading: Sendable {
        /// Points of a gradient are parts of the canvas, whose size only the context knows. Its colors mix by their RGB
        /// values, unlike in a view.
        let paint: @Sendable (CGSize) -> _Paint?

        public static var foreground: Shading { Shading { _ in nil } }
        public static func color(_ color: Color) -> Shading { Shading { _ in .color(color) } }
        public static func color(red: Double, green: Double, blue: Double, opacity: Double = 1) -> Shading {
            .color(Color(red: red, green: green, blue: blue, opacity: opacity))
        }
        public static func color(white: Double, opacity: Double = 1) -> Shading {
            .color(Color(red: white, green: white, blue: white, opacity: opacity))
        }
        public static func style(_ style: some ShapeStyle) -> Shading { Shading { _ in style._paint } }
        public static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint) -> Shading {
            Shading { LinearGradient(gradient: gradient, startPoint: part(startPoint, $0), endPoint: part(endPoint, $0))._paint.adding("\"flat\":true") }
        }
        public static func radialGradient(_ gradient: Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat) -> Shading {
            Shading {
                RadialGradient(gradient: gradient, center: part(center, $0), startRadius: Double(startRadius), endRadius: Double(endRadius))._paint.adding("\"flat\":true")
            }
        }
        public static func conicGradient(_ gradient: Gradient, center: CGPoint, angle: Angle = .zero) -> Shading {
            Shading { AngularGradient(gradient: gradient, center: part(center, $0), angle: angle)._paint.adding("\"flat\":true") }
        }
        private static func part(_ point: CGPoint, _ size: CGSize) -> UnitPoint {
            UnitPoint(x: size.width > 0 ? Double(point.x / size.width) : 0, y: size.height > 0 ? Double(point.y / size.height) : 0)
        }
    }

    public struct Filter: Sendable {
        let json: String
        public static func blur(radius: CGFloat) -> Filter { Filter(json: "[\"blur\",\(max(0, radius))]") }
        public static func shadow(
            color: Color = Color(red: 0, green: 0, blue: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0
        ) -> Filter {
            Filter(json: "[\"shadow\",\(max(0, radius)),\(x),\(y),\"\(color.rawValue)\"]")
        }
    }

    public struct ClipOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let inverse = Self(rawValue: 1)
    }

    public mutating func translateBy(x: CGFloat, y: CGFloat) { transform = transform.translatedBy(x: x, y: y) }
    public mutating func scaleBy(x: CGFloat, y: CGFloat) { transform = transform.scaledBy(x: x, y: y) }
    public mutating func rotate(by angle: Angle) { transform = transform.rotated(by: CGFloat(angle.radians)) }
    public mutating func concatenate(_ matrix: CGAffineTransform) { transform = matrix.concatenating(transform) }
    public mutating func addFilter(_ filter: Filter) { filters.append(filter.json) }
    public mutating func clip(to path: Path, style: FillStyle = FillStyle(), options: ClipOptions = []) {
        clips.append("[{\"shape\":\"path\"\(path.applying(transform).outline.detail)\(style.detail)},\(options.contains(.inverse))]")
    }

    public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) {
        draw(path, shading) { $0.detail += style.detail }
    }
    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: Double(lineWidth)))
    }
    public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {
        draw(path, shading) {
            $0.line = max(0, style.lineWidth)
            if let pen = style.pen { $0.detail += ",\"stroke\":\(pen)" }
        }
    }
    private func draw(_ path: Path, _ shading: Shading, _ change: (inout Outline) -> Void) {
        var node = Node(kind: "fill", ordered: true, extras: NodeExtrasBox(NodeExtras(shape: path.outline)))
        change(&node.shape!)
        if path.stroke != nil, node.shape?.line != nil { return draw(path.outlined, shading, change) }
        if let paint = shading.paint(size) { node.style(paint) }
        add(node)
    }

    /// Filters, opacity and blending of this context apply to the layer as one picture.
    public func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {
        var layer = GraphicsContext(size: size, environment: environment)
        layer.symbols = symbols
        try content(&layer)
        add(Node(kind: "layers", children: layer.output.nodes, layerAlignment: .topLeading, ordered: true))
    }

    private func add(_ node: Node, moved: CGAffineTransform = .identity) {
        let matrix = moved.concatenating(transform)
        let numbers = [matrix.a, matrix.b, matrix.c, matrix.d, matrix.tx, matrix.ty].map(Double.init)
        guard numbers.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else {
            MainActor.assumeIsolated { Host.unsupported = "Use finite numbers up to 1000000 in a Canvas." }
            return
        }
        var node = node
        if node.kind != "fill" || matrix != .identity || opacity != 1 || blendMode != .normal || !filters.isEmpty || !clips.isEmpty {
            node.order(.effect("[\"draw\",\(numbers),\(min(max(opacity.isFinite ? opacity : 1, 0), 1)),\"\(blendMode.name)\","
                               + "[\(filters.joined(separator: ","))],[\(clips.joined(separator: ","))]]"))
        }
        target.nodes.append(node)
    }

    // MARK: Texts, images and symbols

    /// A picture whose size is known.
    public struct ResolvedText {
        fileprivate var node: Node
        public var shading = Shading.foreground
        public func measure(in size: CGSize) -> CGSize { GraphicsContext.size(of: node, Double(size.width), Double(size.height)) }
    }
    public struct ResolvedImage {
        fileprivate let node: Node
        public var shading: Shading?
        public var size: CGSize { GraphicsContext.size(of: node, nil, nil) }
    }

    public struct ResolvedSymbol {
        fileprivate let node: Node
        public var size: CGSize { GraphicsContext.size(of: node, nil, nil) }
    }

    private static func node(_ view: some View) -> Node? {
        nonisolated(unsafe) let view = view
        nonisolated(unsafe) var node: Node?
        MainActor.assumeIsolated {
            if case .ready(let nodes) = view.group.content, nodes.count == 1 { node = nodes[0] } else {
                Host.unsupported = "A Canvas can only draw plain texts and images."
            }
        }
        // As on Apple, checks can't find what a canvas draws.
        node?.isHidden = true
        return node
    }
    fileprivate static func size(of node: Node, _ width: Double?, _ height: Double?) -> CGSize {
        nonisolated(unsafe) let node = node
        return MainActor.assumeIsolated {
            let size = Measurer(isInSheet: false).stack([node], Typeface()).size(width, height)
            return CGSize(width: size.width, height: size.height)
        }
    }

    public func resolve(_ text: Text) -> ResolvedText { ResolvedText(node: Self.node(text) ?? Node(kind: "text", title: "")) }
    public func resolve(_ image: Image) -> ResolvedImage { ResolvedImage(node: Self.node(image) ?? Node(kind: "text", title: "")) }

    public func resolveSymbol(id: some Hashable) -> ResolvedSymbol? {
        guard var node = symbols.first(where: { $0.tag == AnyHashable(id) }) else { return nil }
        node.isHidden = true
        return ResolvedSymbol(node: node)
    }

    public func draw(_ text: Text, at point: CGPoint, anchor: UnitPoint = .center) { draw(resolve(text), at: point, anchor: anchor) }
    public func draw(_ text: Text, in rect: CGRect) { draw(resolve(text), in: rect) }
    public func draw(_ text: ResolvedText, at point: CGPoint, anchor: UnitPoint = .center) {
        put(styled(text.node, text.shading), at: point, anchor, Self.size(of: text.node, nil, nil))
    }
    public func draw(_ text: ResolvedText, in rect: CGRect) {
        var node = styled(text.node, text.shading)
        node.order(.frame(Double(rect.width), Double(rect.height), .topLeading))
        add(node, moved: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    public func draw(_ image: Image, at point: CGPoint, anchor: UnitPoint = .center) { draw(resolve(image), at: point, anchor: anchor) }
    public func draw(_ image: Image, in rect: CGRect, style: FillStyle = FillStyle()) { draw(resolve(image), in: rect, style: style) }
    public func draw(_ image: ResolvedImage, at point: CGPoint, anchor: UnitPoint = .center) {
        put(styled(image.node, image.shading), at: point, anchor, image.size)
    }
    public func draw(_ image: ResolvedImage, in rect: CGRect, style: FillStyle = FillStyle()) {
        stretch(styled(image.node, image.shading), image.size, in: rect)
    }

    public func draw(_ symbol: ResolvedSymbol, at point: CGPoint, anchor: UnitPoint = .center) {
        put(symbol.node, at: point, anchor, symbol.size)
    }
    public func draw(_ symbol: ResolvedSymbol, in rect: CGRect) { stretch(symbol.node, symbol.size, in: rect) }

    private func styled(_ node: Node, _ shading: Shading?) -> Node {
        var node = node
        if let paint = shading?.paint(size) { node.style(paint) }
        return node
    }
    private func put(_ node: Node, at point: CGPoint, _ anchor: UnitPoint, _ size: CGSize) {
        var node = node
        node.order(.fixed(width: true, height: true))
        add(node, moved: CGAffineTransform(translationX: point.x - size.width * CGFloat(anchor.x), y: point.y - size.height * CGFloat(anchor.y)))
    }
    private func stretch(_ node: Node, _ size: CGSize, in rect: CGRect) {
        guard size.width > 0, size.height > 0 else { return }
        var node = node
        node.order(.fixed(width: true, height: true))
        add(node, moved: CGAffineTransform(a: rect.width / size.width, b: 0, c: 0, d: rect.height / size.height, tx: rect.minX, ty: rect.minY))
    }
}

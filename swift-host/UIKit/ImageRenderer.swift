import Foundation
@_spi(Resources) import CoreGraphics
@_spi(Resources) import SwiftUI

/// Makes a picture of a view. The picture holds the view's layout, which the host draws where the picture shows. There are
/// no pixels, so nothing can read them.
@MainActor public final class ImageRenderer<Content: View>: ObservableObject {
    @Published public var content: Content { didSet { view = nil } }
    @Published public var proposedSize = ProposedViewSize.unspecified
    @Published public var scale: CGFloat = 1
    @Published public var isOpaque = false
    @Published public var colorMode = ColorRenderingMode.nonLinear

    private var view: RenderedView?

    public init(content view: Content) { content = view }

    public var cgImage: CGImage? {
        func proposed(_ length: CGFloat?) -> Double? { length.map { Double($0) } }
        let view = view ?? RenderedView(content)
        self.view = view
        guard scale > 0, let (width, height, tree) = view.draw(width: proposed(proposedSize.width), height: proposed(proposedSize.height)) else { return nil }
        let wide = Int((width * scale).rounded(.up)), high = Int((height * scale).rounded(.up))
        let text = #"<svg data-vphone="drawing" xmlns="http://www.w3.org/2000/svg" width="\#(wide)" height="\#(high)" viewBox="0 0 \#(wide) \#(high)">"#
            + #"<metadata data-view="\#(width) \#(height) \#(Double(scale)) \#(isOpaque ? 1 : 0)">\#(Data(tree.utf8).base64EncodedString())</metadata></svg>"#
        return CGImage(data: Data(text.utf8), width: wide, height: high)
    }
    public var uiImage: UIImage? { cgImage.map { UIImage(cgImage: $0, scale: scale, orientation: .up) } }

    /// Without pixels, this draws the same picture into the context.
    public func render(rasterizationScale: CGFloat = 1, renderer: (CGSize, (CGContext) -> Void) -> Void) {
        guard let image = cgImage else { return }
        let size = CGSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        renderer(size) { $0.draw(image, in: CGRect(origin: .zero, size: size)) }
    }
}

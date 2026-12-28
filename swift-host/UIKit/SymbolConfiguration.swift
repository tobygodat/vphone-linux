@_spi(Resources) import SwiftUI

extension UIImage {
    public enum SymbolScale: Int, Sendable { case `default` = -1, unspecified, small, medium, large }
    public enum SymbolWeight: Int, Sendable {
        case unspecified, ultraLight, thin, light, regular, medium, semibold, bold, heavy, black
        public func fontWeight() -> UIFont.Weight {
            let all: [UIFont.Weight] = [.regular, .ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
            return all[rawValue]
        }
        init(_ font: UIFont) { self = (1...9).lazy.compactMap(Self.init).first { $0.fontWeight() == font.look.weight } ?? .unspecified }
    }

    open class Configuration: NSObject, @unchecked Sendable {}

    /// The size, weight, scale and colors of a symbol.
    public final class SymbolConfiguration: Configuration, @unchecked Sendable {
        private struct Look: Equatable {
            var font: UIFont?
            var weight: SymbolWeight?
            var scale: SymbolScale?
            var mode: SymbolRenderingMode?
            var colors: [UIColor] = []
        }
        private let look: Look
        private init(_ look: Look) { self.look = look }

        public convenience init(pointSize: CGFloat) { self.init(Look(font: .systemFont(ofSize: pointSize))) }
        public convenience init(pointSize: CGFloat, weight: SymbolWeight) { self.init(Look(font: .systemFont(ofSize: pointSize), weight: weight)) }
        public convenience init(pointSize: CGFloat, weight: SymbolWeight, scale: SymbolScale) {
            self.init(Look(font: .systemFont(ofSize: pointSize), weight: weight, scale: scale))
        }
        public convenience init(scale: SymbolScale) { self.init(Look(scale: scale)) }
        public convenience init(weight: SymbolWeight) { self.init(Look(weight: weight)) }
        public convenience init(textStyle: UIFont.TextStyle) { self.init(Look(font: .preferredFont(forTextStyle: textStyle))) }
        public convenience init(textStyle: UIFont.TextStyle, scale: SymbolScale) { self.init(Look(font: .preferredFont(forTextStyle: textStyle), scale: scale)) }
        public convenience init(font: UIFont) { self.init(Look(font: font, weight: SymbolWeight(font))) }
        public convenience init(font: UIFont, scale: SymbolScale) { self.init(Look(font: font, weight: SymbolWeight(font), scale: scale)) }
        public convenience init(paletteColors colors: [UIColor]) { self.init(Look(mode: .palette, colors: colors)) }
        public convenience init(hierarchicalColor color: UIColor) { self.init(Look(mode: .hierarchical, colors: [color])) }
        public class func preferringMulticolor() -> SymbolConfiguration { SymbolConfiguration(Look(mode: .multicolor)) }
        public class func preferringMonochrome() -> SymbolConfiguration { SymbolConfiguration(Look(mode: .monochrome)) }
        public class var unspecified: SymbolConfiguration { SymbolConfiguration(Look()) }

        /// What the other one says, and where it says nothing, what this one says.
        public func applying(_ other: SymbolConfiguration) -> SymbolConfiguration {
            var look = look
            let new = other.look
            if let font = new.font { look.font = font }
            if let weight = new.weight, weight != .unspecified { look.weight = weight }
            if let scale = new.scale, scale != .unspecified { look.scale = scale }
            if let mode = new.mode { (look.mode, look.colors) = (mode, new.colors) }
            return SymbolConfiguration(look)
        }

        @MainActor func dress(_ image: Image) -> Image {
            let weight = look.weight.flatMap { $0 == .unspecified ? nil : $0.fontWeight() }
            var font = look.font
            if let weight {
                var own = (font ?? .systemFont(ofSize: 17)).look
                own.weight = weight
                font = UIFont(own)
            }
            let scale: Image.Scale? = switch look.scale {
            case .small: .small
            case .medium, .default: .medium
            case .large: .large
            case .unspecified, nil: nil
            }
            return image.fixed(font: font.map { Font($0) }, scale: scale, mode: look.mode, colors: look.colors.map { Color($0) })
        }

        public override func isEqual(_ object: Any?) -> Bool { (object as? SymbolConfiguration)?.look == look }
        public override var hash: Int { look.font.hashValue }
    }

    /// The host can't tell which symbols exist, so unlike Apple's this never fails.
    public convenience init?(systemName name: String, withConfiguration configuration: Configuration?) {
        self.init(symbol: name, configuration as? SymbolConfiguration)
    }
    public var symbolConfiguration: SymbolConfiguration? { configuration as? SymbolConfiguration }
    public var isSymbolImage: Bool { symbolName != nil }
    public func withConfiguration(_ configuration: Configuration) -> UIImage { configured(configuration as? SymbolConfiguration) }
    public func applyingSymbolConfiguration(_ configuration: SymbolConfiguration) -> UIImage? {
        isSymbolImage ? configured(symbolConfiguration?.applying(configuration) ?? configuration) : nil
    }
    /// The picture for a view that prefers a configuration. What the picture has of its own comes first.
    func preferring(_ preferred: SymbolConfiguration?) -> UIImage {
        guard let preferred, isSymbolImage else { return self }
        return configured(symbolConfiguration.map { preferred.applying($0) } ?? preferred)
    }
    private func configured(_ new: SymbolConfiguration?) -> UIImage {
        guard let new, isSymbolImage else { return self }
        return with(new, dress: new.dress, color: color, mode: renderingMode)
    }

    public func withTintColor(_ color: UIColor) -> UIImage { withTintColor(color, renderingMode: renderingMode) }
    /// The shape of the picture in one color. As a template it takes the color of its view instead.
    public func withTintColor(_ color: UIColor, renderingMode mode: RenderingMode) -> UIImage {
        let isTemplate = mode == .alwaysTemplate || mode == .automatic && isSymbolImage
        let paint: Dress = { $0.fixed(color: Color(color)) }
        return with(configuration, dress: dress, color: isTemplate ? nil : paint, mode: mode)
    }
}

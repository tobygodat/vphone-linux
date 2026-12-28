@_spi(Resources) extension Image {
    /// A symbol whose size, weight and colors are its own, as UIKit's are. The modifiers around it don't change them.
    public func fixed(font: Font?, scale: Scale?, mode: SymbolRenderingMode?, colors: [Color]) -> Image {
        fixing { node in
            if let font { node.font = font }
            if scale != nil || mode != nil { node.look = SymbolLook(mode: mode, scale: scale).inside(node.look as? SymbolLook ?? SymbolLook()) }
            guard let first = colors.first, node.foreground == nil, node.paint == nil else { return }
            let others = colors.dropFirst().map(\._paint.json).joined(separator: ",")
            node.style(others.isEmpty ? first._paint : first._paint.adding("\"levels\":[\(others)]"))
        }
    }
    /// The picture's shape in one color.
    public func fixed(color: Color) -> Image {
        renderingMode(.template).fixing { node in
            (node.foreground, node.paint) = (nil, nil)
            node.style(color._paint)
        }
    }

    private func fixing(_ change: @escaping (inout Node) -> Void) -> Image {
        var image = self
        let before = own?.fix
        image.own = Own(own?.picture) { node in
            before?(&node)
            change(&node)
        }
        return image
    }
}

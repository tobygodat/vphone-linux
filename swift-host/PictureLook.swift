@_spi(Resources) extension Image {
    /// A symbol whose size, weight and colors are its own, as UIKit's are. The modifiers around it don't change them.
    public func fixed(font: Font?, scale: Scale?, mode: SymbolRenderingMode?, colors: [Color]) -> Image {
        fixing { node, _ in
            if let font { node.font = font }
            if scale != nil || mode != nil { node.look = SymbolLook(mode: mode, scale: scale).inside(node.look as? SymbolLook ?? SymbolLook()) }
            guard let first = colors.first, node.foreground == nil, node.paint == nil else { return }
            let others = colors.dropFirst().map(\._paint.json).joined(separator: ",")
            node.style(others.isEmpty ? first._paint : first._paint.adding("\"levels\":[\(others)]"))
        }
    }
    /// The picture's shape in one color, or without one in that of the views around it. An app that makes it a template later gets that too.
    public func fixed(color: Color?) -> Image {
        var image = self
        if var picture = own?.picture {
            picture.template = true
            image.own = Own(picture, own?.fix)
        }
        return image.fixing { node, mode in
            (node.foreground, node.paint) = (nil, nil)
            if node.symbol == nil { node.look = SymbolLook(mode: .monochrome, scale: (node.look as? SymbolLook)?.scale) }
            if let color, mode != .template { node.style(color._paint) }
        }
    }

    private func fixing(_ change: @escaping (inout Node, TemplateRenderingMode?) -> Void) -> Image {
        var image = self
        let before = own?.fix
        image.own = Own(own?.picture) { node, mode in
            before?(&node, mode)
            change(&node, mode)
        }
        return image
    }
}

extension Font {
    /// How wide each character of a text in this font is, for UIKit's own text drawing.
    @_spi(Resources) public func _widths(_ characters: [Character]) -> [Double] {
        var face = Typeface()
        face.font = self
        let ruler = Ruler(face)
        return characters.map { $0.unicodeScalars.reduce(0) { max($0, ruler.width($1)) } }
    }
}

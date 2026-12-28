import struct Foundation.CGRect

// Every shape can be asked for its path, and the linker takes whole files. This one is small and names no type of full
// Foundation, so that apps with shapes but no paths stay as they were. Path.swift has the rest.

/// Lines and curves in the coordinates of the view that draws them.
public struct Path: @unchecked Sendable {
    class Lines {}
    var made: Lines?
    /// The host's own shape that this is the path of. Its lines are made on first use.
    var later: Later?

    struct Later {
        let outline: Outline
        let x, y, width, height: Double
    }

    public init() {}
}

extension Outline {
    func later(in rect: CGRect) -> Path {
        var path = Path()
        path.later = .init(outline: self, x: Double(rect.origin.x), y: Double(rect.origin.y),
                           width: Double(rect.size.width), height: Double(rect.size.height))
        return path
    }
}

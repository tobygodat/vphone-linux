import UIKit

// What Kingfisher 7 added to ImageDrawing.swift.
extension KingfisherWrapper where Base: KFCrossPlatformImage {
    public func image(withRadius radius: Radius, fit size: CGSize, roundingCorners corners: RectCorner = .all,
                      backgroundColor: KFCrossPlatformColor? = nil) -> KFCrossPlatformImage {
        image(withRoundRadius: radius.compute(with: size), fit: size, roundingCorners: corners, backgroundColor: backgroundColor)
    }
    public func addingBorder(_ border: Border) -> KFCrossPlatformImage {
        unchanged(base, "border")
    }
}

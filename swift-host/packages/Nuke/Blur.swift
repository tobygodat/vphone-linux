@_spi(Resources) import SwiftUI
import UIKit

// The host can't change pixels, so a blurred picture stays as it was.
func unchanged(_ image: UIImage) -> UIImage {
    Task { @MainActor in SideEffects.reached("Nuke gaussianBlur", "the picture is shown unchanged, because the host can't change its pixels") }
    return image
}

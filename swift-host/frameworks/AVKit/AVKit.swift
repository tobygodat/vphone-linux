@_exported import AVFoundation
@_exported import UIKit
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

/// Black where the film would be, with the app's overlay on it.
public struct VideoPlayer: View {
    private let overlay: Group
    public init(player: AVPlayer?, @ViewBuilder videoOverlay: () -> Group = { EmptyView() }) { overlay = videoOverlay() }
    public var body: some View {
        let _ = SideEffects.reached("VideoPlayer", "a black area without a picture or controls")
        ZStack {
            Color.black
            overlay
        }
        .clipped()
    }
}

@MainActor public protocol AVPlayerViewControllerDelegate: AnyObject {}

/// Names the film. Its button closes it.
open class AVPlayerViewController: _PlaceholderController {
    open weak var delegate: (any AVPlayerViewControllerDelegate)?
    open var player: AVPlayer? { didSet { placeholder.detail = (player?.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent } }
    open var showsPlaybackControls = true
    open var videoGravity = AVLayerVideoGravity.resizeAspect
    open var allowsPictureInPicturePlayback = true
    open var canStartPictureInPictureAutomaticallyFromInline = false
    open var entersFullScreenWhenPlaybackBegins = false
    open var exitsFullScreenWhenPlaybackEnds = false

    open override func viewDidLoad() {
        super.viewDidLoad()
        placeholder.name = "Video"
        placeholder.button = ("Done", { [unowned self] in closeScreen() })
    }
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("AVPlayerViewController", "a placeholder names the film, which is not shown")
    }
}

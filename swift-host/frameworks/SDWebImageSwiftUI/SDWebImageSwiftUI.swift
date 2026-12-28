import VPhoneRemoteImages
@_spi(Resources) import SwiftUI
@_exported import UIKit

// The names of SDWebImageSwiftUI (https://github.com/SDWebImage/SDWebImageSwiftUI) that apps use most, over this host's
// own loader. None of the package's code is here.

public enum SDImageCacheType: Int, Sendable { case none, disk, memory, all }

/// What a `WebImage` shows over its placeholder while it loads.
public struct Indicator: Sendable {
    public static let activity = Indicator()
}

@preconcurrency @MainActor
public struct WebImage: View {
    private var image: _RemoteImage
    public var body: some View { image }

    public init(url: URL?) { image = _RemoteImage(url) }

    private func with(_ change: (inout _RemoteImage) -> Void) -> WebImage {
        var copy = self
        change(&copy.image)
        return copy
    }

    public func resizable() -> WebImage { with { $0.isResizable = true } }
    public func renderingMode(_ mode: Image.TemplateRenderingMode?) -> WebImage { with { $0.changes.append { $0.renderingMode(mode) } } }

    public func placeholder(@ViewBuilder content: () -> Group) -> WebImage {
        let content = content()
        return with { $0.placeholder = { content } }
    }
    @_disfavoredOverload public func placeholder(content: () -> some View) -> WebImage {
        let content = Group(any: content())
        return with { $0.placeholder = { content } }
    }
    public func placeholder(_ image: Image) -> WebImage {
        with { view in
            let changed = view.changes.reduce(image) { $1($0) }
            let isResizable = view.isResizable
            view.placeholder = { isResizable ? Group(any: changed.resizable()) : Group(any: changed) }
        }
    }
    public func indicator(_ indicator: Indicator) -> some View { with { $0.indicator = { Group(any: ProgressView()) } } }

    public func onSuccess(perform action: ((UIImage, Data?, SDImageCacheType) -> Void)? = nil) -> WebImage {
        with {
            $0.succeeded = action.map { action in
                { picture in
                    let kind: SDImageCacheType = switch picture.origin { case .network: .none; case .memory: .memory; case .disk: .disk }
                    action(picture.image, picture.data, kind)
                }
            }
        }
    }
    public func onFailure(perform action: ((any Error) -> Void)? = nil) -> WebImage {
        with {
            $0.failed = action.map { action in
                { failure in
                    if case .session(let error) = failure { action(error) } else { action(failure ?? URLError(.badURL)) }
                }
            }
        }
    }
}

@_exported import UIKit
@_spi(Resources) import SwiftUI

/// The package puts its banners in the window, above the app's screen, and the host shows only the screen.
@MainActor open class BaseNotificationBanner {
    public let style: BannerStyle
    public var duration: TimeInterval = 5
    public var autoDismiss = true

    init(style: BannerStyle) { self.style = style }

    public func show() { SideEffects.reached("\(type(of: self)).show", "the host shows no banner in front of the screen") }
    public func dismiss() {}
}

public final class NotificationBanner: BaseNotificationBanner {
    public init(title: String? = nil, subtitle: String? = nil, style: BannerStyle = .info) { super.init(style: style) }
}
public final class FloatingNotificationBanner: BaseNotificationBanner {
    public init(title: String? = nil, subtitle: String? = nil, style: BannerStyle = .info) { super.init(style: style) }
}

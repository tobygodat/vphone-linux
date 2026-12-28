@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

/// A link's card: its title over its site, without a picture. Its look is a guess, not Apple's.
open class LPLinkView: UIView {
    open var metadata: LPLinkMetadata { didSet { changed() } }

    public init(url: URL) {
        metadata = LPLinkMetadata()
        (metadata.originalURL, metadata.url) = (url, url)
        super.init(frame: .zero)
    }
    public init(metadata: LPLinkMetadata) {
        self.metadata = metadata
        super.init(frame: .zero)
    }
    public override init(frame: CGRect) {
        metadata = LPLinkMetadata()
        super.init(frame: frame)
    }
    public convenience init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 64) }

    @_spi(Resources) open override var content: Group? {
        SideEffects.reached("LPLinkView", "a card shows the title and the site, without a picture")
        let site = (metadata.url ?? metadata.originalURL)?.host
        return Group(any: VStack(alignment: .leading, spacing: 2) {
            if let title = metadata.title ?? site { Text(verbatim: title).font(.subheadline).bold().foregroundColor(Color(.label)).lineLimit(2) }
            if metadata.title != nil, let site { Text(verbatim: site).font(.footnote).foregroundColor(Color(.secondaryLabel)).lineLimit(1) }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(Color(.secondarySystemBackground)).cornerRadius(12))
    }
}

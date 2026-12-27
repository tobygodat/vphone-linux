import UIKit
import WebFoundation

/// A link's card: the page's title over its site. It has no picture, and its look is ours, not recorded from iOS.
open class LPLinkView: UIView {
    open var metadata: LPLinkMetadata { didSet { show() } }
    private let title = UILabel(), site = UILabel()

    public init(url: URL) {
        metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        super.init(frame: .zero)
        prepare()
    }

    public init(metadata: LPLinkMetadata) {
        self.metadata = metadata
        super.init(frame: .zero)
        prepare()
    }

    public override init(frame: CGRect) {
        metadata = LPLinkMetadata()
        super.init(frame: frame)
        prepare()
    }

    public convenience init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) { return nil }

    private func prepare() {
        _vphoneReport("LPLinkView", "a card with the title and site, without a picture")
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.numberOfLines = 2
        site.font = .systemFont(ofSize: 13)
        site.textColor = .secondaryLabel
        addSubview(title)
        addSubview(site)
        show()
    }

    private func show() {
        let url = metadata.url ?? metadata.originalURL
        site.text = url?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        title.text = metadata.title ?? url?.absoluteString
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    open override func sizeThatFits(_ size: CGSize) -> CGSize {
        let wide = size.width > 0 ? min(size.width, 400) : 300
        let inside = CGSize(width: wide - 24, height: .greatestFiniteMagnitude)
        return CGSize(width: wide, height: 20 + title.sizeThatFits(inside).height + site.sizeThatFits(inside).height)
    }

    open override var intrinsicContentSize: CGSize { sizeThatFits(bounds.size) }

    open override func layoutSubviews() {
        super.layoutSubviews()
        let inside = CGSize(width: bounds.width - 24, height: bounds.height)
        title.frame = CGRect(x: 12, y: 10, width: inside.width, height: title.sizeThatFits(inside).height)
        site.frame = CGRect(x: 12, y: title.frame.maxY, width: inside.width, height: site.sizeThatFits(inside).height)
    }
}

extension LPLinkMetadata: NSSecureCoding {
    public static var supportsSecureCoding: Bool { true }

    public func encode(with coder: NSCoder) {
        coder.encode(originalURL?.absoluteString as NSString?, forKey: "originalURL")
        coder.encode(url?.absoluteString as NSString?, forKey: "URL")
        coder.encode(title as NSString?, forKey: "title")
        coder.encode(_summary as NSString?, forKey: "summary")
    }

    func _read(_ coder: NSCoder) {
        func text(_ key: String) -> String? { coder.decodeObject(of: NSString.self, forKey: key).map { "\($0)" } }
        originalURL = text("originalURL").flatMap(URL.init(string:))
        url = text("URL").flatMap(URL.init(string:))
        title = text("title")
        _summary = text("summary")
    }
}

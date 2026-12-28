@_spi(Resources) import SwiftUI

public enum NSTextAlignment: Int, Sendable {
    case left, center, right, justified, natural
    var horizontal: HorizontalAlignment { self == .center ? .center : self == .right ? .trailing : .leading }
    var text: TextAlignment { self == .center ? .center : self == .right ? .trailing : .leading }
}
public enum NSLineBreakMode: Int, Sendable { case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle }

open class UILabel: UIView {
    open var text: String? { didSet { if text != oldValue { changed() } } }
    /// Only the characters are shown, in the label's own font and color.
    open var attributedText: NSAttributedString? {
        didSet {
            SideEffects.reached("UILabel.attributedText", "the text has one style")
            text = attributedText?.string
        }
    }
    open var font: UIFont! = .systemFont(ofSize: UIFont.labelFontSize) { didSet { changed() } }
    open var textColor: UIColor! = .label { didSet { changed() } }
    open var textAlignment = NSTextAlignment.natural { didSet { changed() } }
    open var numberOfLines = 1 { didSet { changed() } }
    open var lineBreakMode = NSLineBreakMode.byTruncatingTail { didSet { changed() } }
    open var adjustsFontSizeToFitWidth = false
    open var minimumScaleFactor: CGFloat = 0
    open var adjustsFontForContentSizeCategory = false
    open var preferredMaxLayoutWidth: CGFloat = 0
    open var isEnabled = true { didSet { changed() } }

    override var isElement: Bool { true }
    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (true, true) }
    @_spi(Resources) open override var content: Group? {
        guard let text, !text.isEmpty else { return Group(any: Color.clear.frame(width: 0, height: 0)) }
        let mode: Text.TruncationMode = lineBreakMode == .byTruncatingHead ? .head : lineBreakMode == .byTruncatingMiddle ? .middle : .tail
        return Group(any: Text(verbatim: text).font(Font(font)).foregroundColor(Color(isEnabled ? textColor : .tertiaryLabel))
            .lineLimit(numberOfLines == 0 ? nil : numberOfLines).truncationMode(mode).multilineTextAlignment(textAlignment.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: textAlignment.horizontal, vertical: .center)))
    }
}

open class UIImageView: UIView {
    open var image: UIImage? { didSet { changed() } }
    open var highlightedImage: UIImage?
    /// The host shows the first of these while the view animates.
    open var animationImages: [UIImage]? { didSet { changed() } }
    open var animationDuration: TimeInterval = 0
    open var animationRepeatCount = 0
    public private(set) var isAnimating = false { didSet { changed() } }
    open func startAnimating() {
        if let animationImages, animationImages.count > 1 { SideEffects.reached("UIImageView.startAnimating", "the host shows the first picture only") }
        isAnimating = true
    }
    open func stopAnimating() { isAnimating = false }
    public init(image: UIImage?) {
        self.image = image
        super.init(frame: .zero)
    }
    public override init(frame: CGRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { nil }

    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (image != nil, image != nil) }
    @_spi(Resources) open override var content: Group? {
        guard let image = (isAnimating ? animationImages?.first : nil) ?? image else { return nil }
        let picture = Image(uiImage: image)
        let shown: Group = switch contentMode {
        case .scaleToFill, .redraw: Group(any: picture.resizable())
        case .scaleAspectFit: Group(any: picture.resizable().scaledToFit())
        case .scaleAspectFill: Group(any: picture.resizable().scaledToFill())
        default: Group(any: picture)
        }
        let place: Alignment = switch contentMode {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        default: .center
        }
        return Group(any: shown.foregroundColor(Color(tintColor)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place))
    }
}

open class UIActivityIndicatorView: UIView {
    public enum Style: Int, Sendable { case whiteLarge, white, gray, medium = 100, large }
    open var style = Style.medium { didSet { changed() } }
    open var color: UIColor! { didSet { changed() } }
    open var hidesWhenStopped = true { didSet { isHidden = hidesWhenStopped && !isAnimating } }
    public private(set) var isAnimating = false

    public convenience init(style: Style) {
        self.init(frame: .zero)
        self.style = style
    }
    public override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .vertical)
    }
    public required init?(coder: NSCoder) { nil }

    open func startAnimating() { (isAnimating, isHidden) = (true, false) }
    open func stopAnimating() { (isAnimating, isHidden) = (false, hidesWhenStopped) }

    private var isLarge: Bool { style == .large || style == .whiteLarge }
    open override var intrinsicContentSize: CGSize { isLarge ? CGSize(width: 37, height: 37) : CGSize(width: 20, height: 20) }
    @_spi(Resources) open override var content: Group? {
        let own = color ?? (style == .white || style == .whiteLarge ? .white : nil)
        return Group(any: ProgressView().controlSize(isLarge ? .large : .regular).tint(own.map { Color($0) }))
    }
}

open class UIProgressView: UIView {
    public enum Style: Int, Sendable { case `default`, bar }
    open var progress: Float = 0 { didSet { changed() } }
    open var progressTintColor: UIColor? { didSet { changed() } }
    open var trackTintColor: UIColor?
    public convenience init(progressViewStyle style: Style) { self.init(frame: .zero) }
    open func setProgress(_ progress: Float, animated: Bool) { self.progress = progress }

    open override var intrinsicContentSize: CGSize { CGSize(width: Self.noIntrinsicMetric, height: 4) }
    @_spi(Resources) open override var content: Group? {
        Group(any: ProgressView(value: Double(progress)).tint(Color(progressTintColor ?? tintColor)))
    }
}

// MARK: - Controls

@preconcurrency @MainActor public final class UIAction: UIMenuElement {
    let handler: (UIAction) -> Void
    public init(title: String = "", image: UIImage? = nil, handler: @escaping (UIAction) -> Void) {
        self.handler = handler
        super.init(title, image)
    }
}

open class UIControl: UIView {
    public struct Event: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let touchDown = Self(rawValue: 1), touchUpInside = Self(rawValue: 64), touchUpOutside = Self(rawValue: 128)
        public static let valueChanged = Self(rawValue: 4096), primaryActionTriggered = Self(rawValue: 8192)
        public static let editingDidBegin = Self(rawValue: 1 << 16), editingChanged = Self(rawValue: 1 << 17)
        public static let editingDidEnd = Self(rawValue: 1 << 18), editingDidEndOnExit = Self(rawValue: 1 << 19)
        public static let allEvents = Self(rawValue: 0xffff_ffff)
    }
    public struct State: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let normal: Self = [], highlighted = Self(rawValue: 1), disabled = Self(rawValue: 2), selected = Self(rawValue: 4)
        public static let focused = Self(rawValue: 8), application = Self(rawValue: 0x00ff_0000), reserved = Self(rawValue: 0xff00_0000)
    }

    private struct Target {
        weak var object: AnyObject?
        let action: Selector, event: Event
    }
    private var actions: [(event: Event, action: UIAction)] = []
    private var targets: [Target] = []
    open var isEnabled = true { didSet { changed() } }
    open var isSelected = false { didSet { changed() } }
    open var isHighlighted = false
    open func addAction(_ action: UIAction, for event: Event) { actions.append((event, action)) }
    open func removeAction(_ action: UIAction, for event: Event) { actions.removeAll { $0.action === action && $0.event == event } }
    /// The control doesn't keep the target, as on Apple.
    open func addTarget(_ target: Any?, action: Selector, for event: Event) {
        targets.append(Target(object: target as AnyObject?, action: action, event: event))
    }
    open func removeTarget(_ target: Any?, action: Selector?, for event: Event) {
        let mine = { (entry: Target) in (target == nil || entry.object === target as AnyObject?) && !entry.event.isDisjoint(with: event) }
        guard let action else { return targets.removeAll(where: mine) }
        // Two #selector of the same method are two values here, so only one that is kept in a variable can be found again.
        if targets.contains(where: mine), !targets.contains(where: { mine($0) && $0.action == action }) {
            Launch.fail("UIControl.removeTarget: keep the #selector in a variable and pass the same one, or pass nil to remove all.")
        }
        targets.removeAll { mine($0) && $0.action == action }
    }
    open func sendActions(for event: Event) {
        for entry in actions where !entry.event.isDisjoint(with: event) { entry.action.handler(entry.action) }
        for entry in targets where !entry.event.isDisjoint(with: event) {
            if let object = entry.object { entry.action.perform(on: object, with: self) }
        }
    }
}

open class UIButton: UIControl {
    public enum ButtonType: Int, Sendable { case custom, system, detailDisclosure, infoLight, infoDark, contactAdd, close = 7 }
    public private(set) var buttonType = ButtonType.custom
    private var titles: [State: String] = [:]
    private var images: [State: UIImage] = [:]
    private var colors: [State: UIColor] = [:]
    private var backgrounds: [State: UIImage] = [:]
    public private(set) lazy var titleLabel: UILabel? = {
        let label = UILabel()
        label.font = .systemFont(ofSize: buttonType == .system ? 15 : 18)
        return label
    }()

    public override init(frame: CGRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { nil }
    public convenience init(type: ButtonType) {
        self.init(frame: .zero)
        buttonType = type
    }
    public convenience init(type: ButtonType = .system, primaryAction: UIAction?) {
        self.init(type: type)
        guard let primaryAction else { return }
        setTitle(primaryAction.title, for: .normal)
        setImage(primaryAction.image, for: .normal)
        addAction(primaryAction, for: .primaryActionTriggered)
    }

    open func setTitle(_ title: String?, for state: State) { titles[state] = title; changed() }
    open func setImage(_ image: UIImage?, for state: State) { images[state] = image; changed() }
    /// Stretched over the whole button, behind its title.
    open func setBackgroundImage(_ image: UIImage?, for state: State) { backgrounds[state] = image; changed() }
    open func backgroundImage(for state: State) -> UIImage? { backgrounds[state] ?? backgrounds[.normal] }
    open func setTitleColor(_ color: UIColor?, for state: State) { colors[state] = color; changed() }
    open func title(for state: State) -> String? { titles[state] ?? titles[.normal] }
    open func image(for state: State) -> UIImage? { images[state] ?? images[.normal] }
    public var currentTitle: String? { title(for: state) }
    public var currentImage: UIImage? { image(for: state) }
    private var state: State { !isEnabled ? .disabled : isSelected ? .selected : .normal }

    override var isElement: Bool { true }
    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (true, true) }
    @_spi(Resources) open override var content: Group? {
        let color: UIColor = colors[state] ?? colors[.normal] ?? (buttonType == .system ? tintColor : .white)
        let font: UIFont = titleLabel?.font ?? .systemFont(ofSize: UIFont.buttonFontSize)
        let (title, image) = (currentTitle ?? "", currentImage)
        let button = Button { [unowned self] in sendActions(for: [.touchUpInside, .primaryActionTriggered]) } label: {
            HStack(spacing: 0) {
                if let image { Image(uiImage: image) }
                if !title.isEmpty { Text(verbatim: title).font(Font(font)) }
            }
        }
        let shown = button.foregroundColor(Color(color)).disabled(!isEnabled).frame(maxWidth: .infinity, maxHeight: .infinity)
        guard let background = backgroundImage(for: state) else { return Group(any: shown) }
        return Group(any: shown.background(Image(uiImage: background).resizable()))
    }
}

/// Views in a row or column.
open class UIStackView: UIView {
    public enum Alignment: Int, Sendable {
        case fill, leading, firstBaseline, center, trailing, lastBaseline
        public static let top = Alignment.leading, bottom = Alignment.trailing
    }
    public enum Distribution: Int, Sendable { case fill, fillEqually, fillProportionally, equalSpacing, equalCentering }
    public private(set) var arrangedSubviews: [UIView] = []
    open var axis = NSLayoutConstraint.Axis.horizontal { didSet { changed() } }
    open var spacing: CGFloat = 0 { didSet { changed() } }
    open var alignment = Alignment.fill { didSet { changed() } }
    open var distribution = Distribution.fill { didSet { changed() } }

    public convenience init(arrangedSubviews views: [UIView]) {
        self.init(frame: .zero)
        for view in views { addArrangedSubview(view) }
    }
    open func addArrangedSubview(_ view: UIView) { insertArrangedSubview(view, at: arrangedSubviews.count) }
    open func insertArrangedSubview(_ view: UIView, at index: Int) {
        arrangedSubviews.removeAll { $0 === view }
        arrangedSubviews.insert(view, at: min(index, arrangedSubviews.count))
        addSubview(view)
    }
    open func removeArrangedSubview(_ view: UIView) {
        arrangedSubviews.removeAll { $0 === view }
        changed()
    }

    override var placedSubviews: [UIView] { subviews.filter { !arrangedSubviews.contains($0) } }
    private var shown: [UIView] { arrangedSubviews.filter { !$0.isHidden && $0.superview === self } }
    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (!shown.isEmpty, !shown.isEmpty) }
    @_spi(Resources) open override var content: Group? {
        let (views, isRow) = (shown, axis == .horizontal)
        guard !views.isEmpty else { return nil }
        let isEven = distribution == .fillEqually, isFilled = alignment == .fill
        let rows = ForEach(views.map { Row(view: $0) }) { row in
            let own = row.view.fixedSize
            let along = isEven || (isRow ? own.width : own.height) != nil
            row.view.drawn(fills: isRow ? (along, isFilled) : (isFilled, along)).frame(width: own.width, height: own.height)
        }
        let isFirst = alignment == .leading, isLast = alignment == .trailing
        return isRow ? Group(any: HStack(alignment: isFirst ? .top : isLast ? .bottom : .center, spacing: Double(spacing)) { rows })
            : Group(any: VStack(alignment: isFirst ? .leading : isLast ? .trailing : .center, spacing: Double(spacing)) { rows })
    }
    private struct Row: Identifiable {
        let view: UIView
        var id: ObjectIdentifier { ObjectIdentifier(view) }
    }
}

// MARK: - Blur

open class UIVisualEffect: NSObject, @unchecked Sendable {}
public final class UIBlurEffect: UIVisualEffect, @unchecked Sendable {
    public enum Style: Int, Sendable {
        case extraLight, light, dark, regular = 4, prominent, systemUltraThinMaterial, systemThinMaterial, systemMaterial, systemThickMaterial
        case systemChromeMaterial, systemUltraThinMaterialLight, systemThinMaterialLight, systemMaterialLight, systemThickMaterialLight
        case systemChromeMaterialLight, systemUltraThinMaterialDark, systemThinMaterialDark, systemMaterialDark, systemThickMaterialDark
        case systemChromeMaterialDark
    }
    let style: Style
    public init(style: Style) { self.style = style }

    /// The flat translucent colors of the host's SwiftUI materials. A style for one appearance keeps that one's color.
    @MainActor var fill: Group {
        let (opacity, isDark): (Double, Bool?) = switch style {
        case .systemUltraThinMaterial: (0.6, nil)
        case .systemThinMaterial: (0.7, nil)
        case .systemThickMaterial, .systemChromeMaterial: (0.9, nil)
        case .regular, .prominent, .systemMaterial: (0.8, nil)
        case .systemUltraThinMaterialLight: (0.6, false)
        case .systemThinMaterialLight: (0.7, false)
        case .extraLight, .light, .systemMaterialLight: (0.8, false)
        case .systemThickMaterialLight, .systemChromeMaterialLight: (0.9, false)
        case .systemUltraThinMaterialDark: (0.6, true)
        case .systemThinMaterialDark: (0.7, true)
        case .dark, .systemMaterialDark: (0.8, true)
        case .systemThickMaterialDark, .systemChromeMaterialDark: (0.9, true)
        }
        func shade(_ dark: Bool) -> Color { Color(white: dark ? 0.15 : 0.97, opacity: opacity) }
        return Group(any: isDark.map(shade) ?? Color(light: shade(false), dark: shade(true)))
    }
}

public enum UIVibrancyEffectStyle: Int, Sendable {
    case label, secondaryLabel, tertiaryLabel, quaternaryLabel, fill, secondaryFill, tertiaryFill, separator
}
/// Shows its content without the glow that Apple gives it.
public final class UIVibrancyEffect: UIVisualEffect, @unchecked Sendable {
    public init(blurEffect: UIBlurEffect) {}
    public init(blurEffect: UIBlurEffect, style: UIVibrancyEffectStyle) {}
}

open class UIVisualEffectView: UIView {
    open var effect: UIVisualEffect? { didSet { changed() } }
    public let contentView = UIView()

    public init(effect: UIVisualEffect?) {
        self.effect = effect
        super.init(frame: .zero)
        settle()
    }
    public override init(frame: CGRect) {
        super.init(frame: frame)
        settle()
    }
    public required init?(coder: NSCoder) { nil }
    private func settle() {
        contentView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(contentView)
    }
    @_spi(Resources) open override var content: Group? { (effect as? UIBlurEffect)?.fill }
}

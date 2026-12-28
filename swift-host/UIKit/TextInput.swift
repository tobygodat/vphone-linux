@_spi(Resources) import SwiftUI

public enum UIReturnKeyType: Int, Sendable { case `default`, go, google, join, next, route, search, send, yahoo, done, emergencyCall, `continue` }
public enum UITextAutocorrectionType: Int, Sendable { case `default`, no, yes }
public enum UITextSpellCheckingType: Int, Sendable { case `default`, no, yes }

@preconcurrency @MainActor public protocol UITextFieldDelegate: AnyObject {
    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool
    func textFieldDidBeginEditing(_ textField: UITextField)
    func textFieldShouldEndEditing(_ textField: UITextField) -> Bool
    func textFieldDidEndEditing(_ textField: UITextField)
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool
    func textFieldDidChangeSelection(_ textField: UITextField)
    func textFieldShouldReturn(_ textField: UITextField) -> Bool
}
extension UITextFieldDelegate {
    public func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool { true }
    public func textFieldDidBeginEditing(_ textField: UITextField) {}
    public func textFieldShouldEndEditing(_ textField: UITextField) -> Bool { true }
    public func textFieldDidEndEditing(_ textField: UITextField) {}
    public func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool { true }
    public func textFieldDidChangeSelection(_ textField: UITextField) {}
    public func textFieldShouldReturn(_ textField: UITextField) -> Bool { true }
}

/// A check types with ["enter", placeholder, text], which replaces the whole text. No check step presses Return.
open class UITextField: UIControl {
    public enum BorderStyle: Int, Sendable { case none, line, bezel, roundedRect }
    public enum ViewMode: Int, Sendable { case never, whileEditing, unlessEditing, always }
    open var text: String? = "" { didSet { if text != oldValue { changed() } } }
    open var placeholder: String? { didSet { changed() } }
    open var font: UIFont? = .systemFont(ofSize: 17) { didSet { changed() } }
    open var textColor: UIColor? = .label { didSet { changed() } }
    open var textAlignment = NSTextAlignment.natural { didSet { changed() } }
    open var borderStyle = BorderStyle.none { didSet { changed() } }
    open weak var delegate: (any UITextFieldDelegate)?
    open var keyboardType = UIKeyboardType.default
    open var returnKeyType = UIReturnKeyType.default
    open var autocapitalizationType = UITextAutocapitalizationType.sentences
    open var autocorrectionType = UITextAutocorrectionType.default
    open var spellCheckingType = UITextSpellCheckingType.default
    open var clearButtonMode = ViewMode.never
    open var isSecureTextEntry = false { didSet { changed() } }
    public private(set) var isEditing = false

    open override var isFirstResponder: Bool { isEditing }
    open override var canBecomeFirstResponder: Bool { isEnabled }
    @discardableResult open override func becomeFirstResponder() -> Bool {
        guard !isEditing else { return true }
        guard isEnabled, delegate?.textFieldShouldBeginEditing(self) ?? true else { return false }
        isEditing = true
        sendActions(for: .editingDidBegin)
        delegate?.textFieldDidBeginEditing(self)
        return true
    }
    @discardableResult open override func resignFirstResponder() -> Bool {
        guard isEditing else { return true }
        guard delegate?.textFieldShouldEndEditing(self) ?? true else { return false }
        isEditing = false
        sendActions(for: .editingDidEnd)
        delegate?.textFieldDidEndEditing(self)
        return true
    }
    @discardableResult open override func endEditing(_ force: Bool) -> Bool { resignFirstResponder() }

    private func type(_ new: String) {
        guard becomeFirstResponder(), new != text else { return }
        let range = NSRange(location: 0, length: text?.utf16.count ?? 0)
        guard delegate?.textField(self, shouldChangeCharactersIn: range, replacementString: new) ?? true else { return }
        text = new
        sendActions(for: .editingChanged)
        delegate?.textFieldDidChangeSelection(self)
    }

    override var isElement: Bool { true }
    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (true, true) }
    @_spi(Resources) open override var content: Group? {
        let shown = isSecureTextEntry ? String(repeating: "•", count: text?.count ?? 0) : text ?? ""
        let binding = Binding(get: { shown }, set: { [unowned self] in type($0) })
        let field = TextField(placeholder ?? "", text: binding).font(font.map { Font($0) } ?? .body).foregroundColor(Color(textColor ?? .label))
        let framed = borderStyle == .roundedRect ? Group(any: field.textFieldStyle(.roundedBorder)) : Group(any: field)
        return Group(any: framed.disabled(!isEnabled).frame(maxHeight: .infinity))
    }
}

@preconcurrency @MainActor public protocol UITextViewDelegate: AnyObject {
    func textViewShouldBeginEditing(_ textView: UITextView) -> Bool
    func textViewDidBeginEditing(_ textView: UITextView)
    func textViewDidEndEditing(_ textView: UITextView)
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool
    func textViewDidChange(_ textView: UITextView)
    func textViewDidChangeSelection(_ textView: UITextView)
}
extension UITextViewDelegate {
    public func textViewShouldBeginEditing(_ textView: UITextView) -> Bool { true }
    public func textViewDidBeginEditing(_ textView: UITextView) {}
    public func textViewDidEndEditing(_ textView: UITextView) {}
    public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { true }
    public func textViewDidChange(_ textView: UITextView) {}
    public func textViewDidChangeSelection(_ textView: UITextView) {}
}

/// Text over several lines. It starts at the top and does not scroll.
open class UITextView: UIView {
    open var text: String! = "" { didSet { if text != oldValue { changed() } } }
    open var attributedText: NSAttributedString! {
        didSet {
            SideEffects.reached("UITextView.attributedText", "the text has one style")
            text = attributedText?.string ?? ""
        }
    }
    open var font: UIFont? { didSet { changed() } }
    open var textColor: UIColor? = .label { didSet { changed() } }
    open var textAlignment = NSTextAlignment.natural { didSet { changed() } }
    open var textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0) { didSet { changed() } }
    open weak var delegate: (any UITextViewDelegate)?
    open var isEditable = true { didSet { changed() } }
    open var isSelectable = true
    open var isScrollEnabled = true { didSet { changed() } }
    open var keyboardType = UIKeyboardType.default
    open var returnKeyType = UIReturnKeyType.default
    open var autocapitalizationType = UITextAutocapitalizationType.sentences
    open var autocorrectionType = UITextAutocorrectionType.default
    private var isEditing = false

    open override var isFirstResponder: Bool { isEditing }
    open override var canBecomeFirstResponder: Bool { isEditable }
    @discardableResult open override func becomeFirstResponder() -> Bool {
        guard !isEditing else { return true }
        guard isEditable, delegate?.textViewShouldBeginEditing(self) ?? true else { return false }
        isEditing = true
        delegate?.textViewDidBeginEditing(self)
        return true
    }
    @discardableResult open override func resignFirstResponder() -> Bool {
        guard isEditing else { return true }
        isEditing = false
        delegate?.textViewDidEndEditing(self)
        return true
    }
    @discardableResult open override func endEditing(_ force: Bool) -> Bool { resignFirstResponder() }

    private func type(_ new: String) {
        guard becomeFirstResponder(), new != text else { return }
        let range = NSRange(location: 0, length: text.utf16.count)
        guard delegate?.textView(self, shouldChangeTextIn: range, replacementText: new) ?? true else { return }
        text = new
        delegate?.textViewDidChange(self)
        delegate?.textViewDidChangeSelection(self)
    }

    override var isElement: Bool { true }
    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (!isScrollEnabled, !isScrollEnabled) }
    @_spi(Resources) open override var content: Group? {
        let shown = Text(verbatim: text).font(Font(font ?? .systemFont(ofSize: 12))).foregroundColor(Color(textColor ?? .label))
            .multilineTextAlignment(textAlignment.text)
        let words = isEditable ? shown.editing { [unowned self] in type($0) } : Group(any: shown)
        // UIKit's text container adds 5 points at each side.
        return Group(any: words.padding(.top, Double(textContainerInset.top)).padding(.bottom, Double(textContainerInset.bottom))
            .padding(.leading, Double(textContainerInset.left) + 5).padding(.trailing, Double(textContainerInset.right) + 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: textAlignment.horizontal, vertical: .top)))
    }
}

@preconcurrency @MainActor public protocol UISearchBarDelegate: AnyObject {
    func searchBarShouldBeginEditing(_ searchBar: UISearchBar) -> Bool
    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar)
    func searchBarTextDidEndEditing(_ searchBar: UISearchBar)
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String)
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar)
    func searchBarCancelButtonClicked(_ searchBar: UISearchBar)
}
extension UISearchBarDelegate {
    public func searchBarShouldBeginEditing(_ searchBar: UISearchBar) -> Bool { true }
    public func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {}
    public func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {}
    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {}
    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {}
    public func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {}
}

/// A check types with ["enter", placeholder, text]. No check step presses Search.
open class UISearchBar: UIView {
    public enum Style: Int, Sendable { case `default`, prominent, minimal }
    open var text: String? = "" { didSet { if text != oldValue { changed() } } }
    open var placeholder: String? { didSet { changed() } }
    open var showsCancelButton = false { didSet { changed() } }
    open var searchBarStyle = Style.default
    open var backgroundImage: UIImage?
    open var barTintColor: UIColor?
    open var isTranslucent = true
    open weak var delegate: (any UISearchBarDelegate)?
    open var keyboardType = UIKeyboardType.default
    open var returnKeyType = UIReturnKeyType.search
    open var autocapitalizationType = UITextAutocapitalizationType.sentences
    open var autocorrectionType = UITextAutocorrectionType.default
    open var enablesReturnKeyAutomatically = true
    private var isEditing = false
    open func setShowsCancelButton(_ shows: Bool, animated: Bool) { showsCancelButton = shows }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setContentHuggingPriority(.defaultHigh, for: .vertical)
    }
    public required init?(coder: NSCoder) { nil }

    open override var isFirstResponder: Bool { isEditing }
    @discardableResult open override func becomeFirstResponder() -> Bool {
        guard !isEditing else { return true }
        guard delegate?.searchBarShouldBeginEditing(self) ?? true else { return false }
        isEditing = true
        delegate?.searchBarTextDidBeginEditing(self)
        return true
    }
    @discardableResult open override func resignFirstResponder() -> Bool {
        guard isEditing else { return true }
        isEditing = false
        delegate?.searchBarTextDidEndEditing(self)
        return true
    }
    @discardableResult open override func endEditing(_ force: Bool) -> Bool { resignFirstResponder() }

    private func type(_ new: String) {
        guard becomeFirstResponder(), new != text else { return }
        text = new
        delegate?.searchBar(self, textDidChange: new)
    }

    open override var intrinsicContentSize: CGSize { CGSize(width: Self.noIntrinsicMetric, height: 56) }
    @_spi(Resources) open override var content: Group? {
        let shown = text ?? ""
        let binding = Binding(get: { shown }, set: { [unowned self] in type($0) })
        return Group(any: HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundColor(Color(.secondaryLabel))
                TextField(placeholder ?? "", text: binding)
            }.padding(.horizontal, 10).frame(height: 36).background { RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemFill)) }
            if showsCancelButton { Button("Cancel") { [unowned self] in delegate?.searchBarCancelButtonClicked(self) } }
        }.padding(.horizontal, 8))
    }
}

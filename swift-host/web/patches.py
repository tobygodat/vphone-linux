"""Changes to the pinned engine's source: what a check needs to drive it, and what apps need without Objective-C or a browser."""

import json
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import text as fonts  # noqa: E402
from reports import ENGINE, insert  # noqa: E402
from render import PHONE_TYPE  # noqa: E402

UIKIT = "Packages/UIKitWeb/Sources"
TEXT = "Packages/WebGraphics/Sources/WebGraphics/Text"
FONT = HERE.parent / "font"
STRINGS = HERE.parent / "support/Strings.swift"
SPECIFIER = STRINGS.with_name("NumberSpecifier.swift")
MARKDOWN = HERE.parent / "support/MarkdownStrings.swift"
INLINE = "Packages/WebGraphics/Sources/WebFoundation/InlineMarkdown.swift"
ENTITY = """\
                if c == "&", let (value, end) = _InlineMarkdown.entity(chars[(index + 1)...]) {
                    text += value
                    index = end
                    continue
                }
"""
COMBINE = "Packages/WebGraphics/Sources/WebCombine"
# Our files, and the engine folders they join.
FILES = {
    "Appearance.swift": "Sources/SwiftUIWebCore/Runtime",
    "AttributedRuns.swift": "Sources/SwiftUIWebUIKit",
    "BarColors.swift": "Sources/SwiftUIWebCore/Runtime",
    "Bridge.swift": COMBINE,
    "Composition.swift": "Sources/AVFoundation",
    "Fonts.swift": "Packages/WebGraphics/Sources/WebGraphicsCairo",
    "HealthQueries.swift": "Sources/HealthKit",
    "Images.swift": "Packages/WebGraphics/Sources/WebGraphicsCairo",
    "Layers.swift": f"{UIKIT}/UIKitWebCore/Layers",
    "Links.swift": "Sources/LinkPresentation",
    "Location.swift": "Sources/CoreLocation",
    "Map.swift": "Sources/MapKit",
    "Reports.swift": "Packages/WebGraphics/Sources/WebFoundation",
    "Screen.swift": "Sources/SwiftUIWebCore/Runtime",
    "Selectors.swift": f"{UIKIT}/UIKitWebCore/App",
    "Speech.swift": "Sources/AVFAudio",
    "Strings.swift": "Packages/WebGraphics/Sources/WebFoundation",
    "Symbols.swift": TEXT,
    "Text.swift": TEXT,
}
# (file, text that must occur once, its replacement). @ stands for UIKIT.
EDITS = [
    ("Sources/SwiftUI/SwiftUI.swift", "extension App {\n",
     """\
nonisolated(unsafe) public var _vphoneHook: (@MainActor (Runtime) -> Void)?
nonisolated(unsafe) public var _vphonePrepare: (@MainActor (Runtime) -> Void)?

extension App {
"""),
    ("Sources/SwiftUI/SwiftUI.swift", "            let runtime = Runtime()\n",
     """\
            let runtime = Runtime()
            _vphonePrepare?(runtime)
"""),
    ("Sources/SwiftUI/SwiftUI.swift", "            runtime.mount(Self._rootView())\n",
     """\
            runtime.mount(_vphoneScreen(Self._rootView()))
            // Reads the app's body again when the app's own state changes, as the engine's other hosts do.
            _appRemount = (runtime, {
                runtime.mount(_vphoneScreen(Self._rootView()))
                runtime.requestLayout()
            })
            if let hook = _vphoneHook { hook(runtime); return }
"""),
    ("Sources/SwiftUIWebCore/API/App.swift", "        let windows = Body._windows(of: _instance.body)   // the instance first: its adaptor may register an object\n",
     """\
        let app = _instance   // first, because its adaptor may register an object
        let windows = withObservationTracking { Body._windows(of: app.body) } onChange: {
            _vphoneModelChange { appPropertyNode.invalidate() }
        }
"""),
    ("Sources/SwiftUIWebCore/Runtime/ViewNode.swift", "import Observation\n", """\
import Observation
import Foundation

func _vphoneModelChange(_ notify: @escaping @MainActor () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated(notify) } else { DispatchQueue.main.async(execute: notify) }
}
"""),
    ("Sources/SwiftUIWebCore/Runtime/ViewNode.swift", """\
        // Observation calls this from the property's `willSet`, on the mutating thread. State
        // mutation is main-actor only in SwiftUI and here, so hop synchronously. The node is held
        // weakly: a task finishing after its tree was torn down must not revive a dead node (whose
        // runtime is unowned).
        MainActor.assumeIsolated {
""", """\
        _vphoneModelChange { [weak node] in
"""),
    # Our icons, for the symbols that the engine has no drawing for.
    (f"{TEXT}/SystemSymbolGlyphs.swift", "    public var ink: SymbolInk? = nil\n",
     "    public var ink: SymbolInk? = nil\n    public var fallback: OpenSymbol? = nil\n"),
    (f"{TEXT}/SystemSymbolGlyphs.swift", "let outline = outline(for: glyph.icon) else { return nil }\n",
     "let outline = outline(for: glyph.icon) else { return OpenSymbol.glyph(named: name) }\n"),
    ("Sources/SwiftUIWebCore/Text/SystemSymbolMetrics.swift", "values.count >= 36 else { return nil }\n",
     """\
values.count >= 36 else {
            let factor = scale == .small ? OpenSymbol.scales.small : scale == .large ? OpenSymbol.scales.large : 1
            guard SystemSymbolGlyphs.table[name] == nil,
                  let frame = OpenSymbol.frame(name, pointSize: pointSize, weight: weight.value, scale: factor) else { return nil }
            return Size(width: frame.width, height: frame.height, descent: frame.descent)
        }
"""),
    ("Sources/SwiftUIWebCore/Runtime/ImageNodes.swift", "(measured != nil || pending ? SystemSymbolGlyphs.glyph(named: \"square.dashed\") : nil)",
     "OpenSymbol.plate(name)"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "(measure(name) != nil ? SystemSymbolGlyphs.glyph(named: \"square.dashed\") : nil)",
     "OpenSymbol.plate(name)"),
    ("Sources/SwiftUIWebCore/Runtime/SymbolPainting.swift", "    package var split = false\n",
     """\
    package var split = false
    package var fallback: [RGBA]?
    package var fading = false
"""),
    ("Sources/SwiftUIWebCore/Runtime/SymbolPainting.swift", "        guard bounds.width > 0, bounds.height > 0 else { return }\n",
     """\
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let fallback = symbol.glyph.fallback {
            fallback.paint(ink: symbol.glyph.ink ?? .typical, in: bounds, weight: weight, colors: layers?.fallback ?? [color],
                           fading: layers?.fading ?? false, gradient: gradient, into: &list)
            return
        }
"""),
    ("Sources/SwiftUIWebCore/Runtime/SymbolPainting.swift", "            list.append(fill(whole))\n",
     "            list.append(fill(whole._vphoneClosedParts))\n"),
    ("Sources/SwiftUIWebCore/Runtime/SymbolPainting.swift", "        let knockout = RGBA(red: 1, green: 1, blue: 1, alpha: 1)\n", ""),
    ("Sources/SwiftUIWebCore/Runtime/SymbolPainting.swift", "            let first = paths(containerOps)\n",
     """\
            let first = paths(containerOps)
            if layers?.rest == nil && !restOps.isEmpty {
                list.append(.save)
                list._vphoneExclude(paths(restOps), style: style, in: bounds)
            }
"""),
    ("Sources/SwiftUIWebCore/Runtime/SymbolPainting.swift", "                list.append(.strokePath(paths(restOps), style: style, layers?.rest ?? knockout))\n",
     """\
                if let rest = layers?.rest {
                    list.append(.strokePath(paths(restOps), style: style, rest))
                } else {
                    list.append(.restore)
                }
"""),
    ("@/UIKitWebCore/Controls/SymbolPainter.swift", """\
        case 1:
            list.append(.fillPath(first, color))
            list.append(.strokePath(first, style: stroke, color))
            list.append(.fillPath(path, color))""",
     """\
        case 1:
            list.append(.fillPath(first._vphoneClosedParts, color))
            list.append(.strokePath(first, style: stroke, color))
            list.append(.fillPath(path._vphoneClosedParts, color))"""),
    ("@/UIKitWebCore/Controls/SymbolPainter.swift", "        case 2:\n            list.append(.fillPath(first, color))",
     "        case 2:\n            list.append(.save)\n            list._vphoneExclude(path, style: stroke, in: rect)\n            list.append(.fillPath(first, color))"),
    ("@/UIKitWebCore/Controls/SymbolPainter.swift", "            list.append(.strokePath(path, style: stroke, RGBA.white))",
     "            list.append(.restore)"),
    ("Sources/SwiftUIWebCore/Runtime/ImageNodes.swift", "        guard mode != .monochrome else { return nil }\n",
     """\
        guard mode != .monochrome else { return nil }
        if let fallback = symbol?.glyph.fallback {
            var colors = [color] + palette.map { $0.resolve(in: environment) }
            let fading = mode == .hierarchical || mode == .palette && palette.isEmpty
            if fading { colors = OpenSymbol.faded(color) }
            if mode == .multicolor {
                colors = fallback.colors.isEmpty ? [color] : fallback.colors.map { $0.flatMap(Self.systemColor)?.resolve(in: environment) ?? color }
            }
            return _SymbolLayerColors(container: color, rest: nil, fallback: colors, fading: fading)
        }
"""),
    ("@/UIKitWebCore/Controls/UIImageView.swift", "        guard SystemSymbolGlyphs.table[name] != nil else { return nil }\n",
     "        guard SystemSymbolGlyphs.table[name] != nil || OpenSymbol.isKnown(name) else { return nil }\n"),
    ("@/UIKitWebCore/Controls/SymbolPainter.swift", "        guard let (glyph, outline) = SystemSymbolGlyphs.glyph(named: name) else { return }\n",
     """\
        guard let (glyph, outline) = SystemSymbolGlyphs.glyph(named: name) ?? OpenSymbol.plate(name) else { return }
        if let fallback = glyph.fallback {
            let ink = glyph.ink ?? .typical, fit = min(rect.width / ink.width, rect.height / ink.height)
            fallback.paint(ink: ink, in: rect.insetBy(dx: (rect.width - ink.width * fit) / 2, dy: (rect.height - ink.height * fit) / 2),
                           weight: weight, colors: [color], into: &list)
            return
        }
"""),
    # A text hosted in UIKit was measured before its engine arrived, and never drew.
    ("Sources/SwiftUIWebUIKit/UIHostingController.swift", "        runtime = Runtime(environment: environment)\n",
     """\
        runtime = Runtime(environment: environment)
        runtime.textEngine = UIKitScene.shared.textEngine
"""),
    (INLINE, 'string.contains { $0 == "*"', 'string.contains { $0 == "&" || $0 == "*"'),
    (INLINE, '                if c == "[", let link = parseLink()', ENTITY + '                if c == "[", let link = parseLink()'),
    (INLINE, '                if c == "[", style.link == nil', ENTITY + '                if c == "[", style.link == nil'),
    ("Sources/SwiftUIWebCore/API/Text.swift", "    public init(_ value: String) { key = value }\n",
     "    public init(_ value: String) { key = _vphoneString(value) ?? value }\n"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "    public init(stringLiteral value: String) { key = value }\n",
     "    public init(stringLiteral value: String) { key = _vphoneString(value) ?? value }\n"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "    package var key: String\n",
     "    package var key: String\n    fileprivate var markdown: String?\n"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "        key = stringInterpolation.output\n",
     "        key = stringInterpolation.format.string() ?? stringInterpolation.output\n"
     "        markdown = stringInterpolation.format.markdown()\n"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "_InlineMarkdown.parse(key.key).map(\\.text)",
     "_InlineMarkdown.parse(key.markdown ?? key.key).map(\\.text)"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "_InlineMarkdown.parse(key.key).map { run in",
     "_InlineMarkdown.parse(key.markdown ?? key.key).map { run in"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "        private var hasText = false\n",
     """\
        private var hasText = false
        /// The same literal as the app's string tables name it.
        fileprivate var format = _VphoneFormat()
"""),
    ("Sources/SwiftUIWebCore/API/Text.swift", "appendLiteral(_ literal: String) { appendPlain(literal) }",
     "appendLiteral(_ literal: String) { format.append(literal: literal); appendPlain(literal) }"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "appendInterpolation(_ string: String) { appendPlain(string) }",
     "appendInterpolation(_ string: String) { format.append(string, text: string); appendPlain(string) }"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "{ appendPlain(String(string)) }",
     "{ format.append(String(string), text: String(string)); appendPlain(String(string)) }"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "{ appendPlain(value.description) }",
     "{ format.append(value, text: value.description); appendPlain(value.description) }"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "{ appendPlain(String(describing: value)) }",
     "{ format.append(String(describing: value), text: String(describing: value)); appendPlain(String(describing: value)) }"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "            appendPlain(format.format(input))\n",
     """\
            self.format.append(format.format(input), text: format.format(input))
            appendPlain(format.format(input))
"""),
    ("Sources/SwiftUIWebCore/API/Text.swift", "            appendPlain(formatter?.string(for: subject) ?? String(describing: subject))\n",
     """\
            let text = formatter?.string(for: subject) ?? String(describing: subject)
            format.append(text, text: text)
            appendPlain(formatter?.string(for: subject) ?? String(describing: subject))
"""),
    ("Sources/SwiftUIWebCore/API/Text.swift", "            appendPlain(String(format: specifier, value))\n",
     """\
            format.append(value, text: String(format: specifier, value), specifier: specifier)
            appendPlain(String(format: specifier, value))
"""),
    ("@/UIKitWebCore/App/UIWindow.swift", """\
public protocol UIApplicationDelegate: AnyObject {
    #if !canImport(ObjectiveC)""",
     """\
public protocol UIApplicationDelegate: AnyObject {
    #if false"""),
    ("@/UIKitWebCore/App/UIScene.swift", """\
public protocol UISceneDelegate: AnyObject {
    #if !canImport(ObjectiveC)""",
     """\
public protocol UISceneDelegate: AnyObject {
    #if false"""),
    ("@/UIKitWebCore/App/UIScene.swift", "        return type.init()\n",
     "        return _vphoneMake(type) as? any UISceneDelegate\n"),
    ("@/UIKitWebCore/App/UIScene.swift", """\
extension UIKitScene {
    /// The launch sequence""",
     """\
/// Makes delegates of the classes an app registers, which stands in for looking a class up by name.
@MainActor public var _vphoneDelegates: [ObjectIdentifier: @MainActor () -> AnyObject] = [:]
@MainActor public func _vphoneMake(_ type: Any.Type) -> AnyObject {
    _vphoneRegisterOnce()
    guard let make = _vphoneDelegates[ObjectIdentifier(type)] else {
        fatalError("vphone: cannot create the delegate \\(type); it must be an internal or public top-level class with init()")
    }
    return make()
}

extension UIKitScene {
    /// The launch sequence"""),
    ("@/UIKit/UIKit.swift", "        return Delegate()\n",
     "        return _vphoneMake(type) as! any UIApplicationDelegate\n"),
    ("@/UIKit/UIKit.swift", """\
            launch(delegate: makeDelegate())
            UIKitScene.shared.layout(in: CGSize(width: 390, height: 844))
""",
     """\
            if let engine = _vphoneSceneHost { engine(false) }
            launch(delegate: makeDelegate())
            if let engine = _vphoneSceneHost { engine(true); return }
            UIKitScene.shared.layout(in: CGSize(width: 390, height: 844))
"""),
    ("@/UIKit/UIKit.swift", "/// The launch sequence shared by the hosts.\n",
     """\
/// Called with false before a UIKit app launches and true once its window is up.
nonisolated(unsafe) public var _vphoneSceneHost: (@MainActor (Bool) -> Void)?

/// The launch sequence shared by the hosts.
"""),
    ("@/UIKitWebCore/App/UIKitScene.swift", "    public func configureScreen(size: CGSize, scale: CGFloat) {\n",
     """\
    /// Sets the part of the screen that the status bar and the home indicator cover.
    public func _vphoneSafeArea(top: CGFloat, bottom: CGFloat) {
        UIScreen.main.safeAreaInsets = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
    }

    public func configureScreen(size: CGSize, scale: CGFloat) {
"""),
    ("Sources/SwiftUIWebUIKit/UIApplicationDelegateAdaptor.swift", "        let delegate = D()\n",
     "        let delegate = _vphoneMake(type) as! D\n"),
    ("@/UIKitWebCore/App/UIWindow.swift", """\
        #else
        return false
        #endif
    }

    /// Background time""",
     """\
        #else
        return _vphoneSend(action, target, sender, event)
        #endif
    }

    /// Background time"""),
    ("@/UIKitWebCore/Views/UIVisualEffectView.swift", "open class UIVibrancyEffect: UIVisualEffect {",
     """\
public typealias UIVibrancyEffectStyle = UIVibrancyEffect.Style
open class UIVibrancyEffect: UIVisualEffect {"""),
    ("Sources/SwiftUIWebCore/API/State.swift", "    package nonisolated(unsafe) var value: Value {\n        didSet { invalidateNode() }\n    }",
     """\
    private let lock = NSLock()
    private var current: Value

    package var value: Value {
        get { lock.withLock { current } }
        set { set(newValue, transaction: nil) }
    }"""),
    ("Sources/SwiftUIWebCore/API/State.swift", "    package nonisolated(unsafe) private(set) var lastTransaction: Transaction?",
     """\
    private var previous: Transaction?
    package var lastTransaction: Transaction? { lock.withLock { previous } }"""),
    ("Sources/SwiftUIWebCore/API/State.swift", "        self.value = value\n", "        current = value\n"),
    ("Sources/SwiftUIWebCore/API/State.swift", """\
    package func set(_ newValue: Value, transaction: Transaction) {
        lastTransaction = transaction
        value = newValue
    }

    private func invalidateNode() {
        guard let node else { return }
        MainActor.assumeIsolated { node.invalidate() }
    }
}""",
     """\
    package func set(_ newValue: Value, transaction: Transaction?) {
        var value = newValue
        var update = transaction
        lock.withLock {
            swap(&current, &value)
            if update != nil { swap(&previous, &update) }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated { node?.invalidate() }
        } else {
            DispatchQueue.main.async { [weak self] in
                _vphoneBackgroundState = true
                self?.node?.invalidate()
            }
        }
    }
}

import Foundation
@MainActor public private(set) var _vphoneBackgroundState = false"""),
    ("Sources/SwiftUIWebCore/API/PaintModifiers.swift", "        overlay(Rectangle().strokeBorder(content, lineWidth: width))\n",
     """\
        overlay(Rectangle().strokeBorder(content, lineWidth: width))
    }

    nonisolated public func border<S: ShapeStyle>(_ content: S, width: CGFloat = 1, cornerRadius: CGFloat) -> some View {
        overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(content, lineWidth: width))
"""),
    ("Sources/SwiftUIWebCore/API/Searchable.swift", "    public static let automatic = SearchFieldPlacement",
     "    package var displayMode: NavigationBarDrawerDisplayMode = .automatic\n    public static let automatic = SearchFieldPlacement"),
    ("Sources/SwiftUIWebCore/API/Searchable.swift", '        SearchFieldPlacement(name: "navigationBarDrawer")',
     '        SearchFieldPlacement(name: "navigationBarDrawer", displayMode: displayMode)'),
    ("Sources/SwiftUIWebCore/Runtime/SearchNodes.swift", "    var keepsBar: Bool\n",
     "    var keepsBar: Bool\n    var inDrawer: Bool\n"),
    ("Sources/SwiftUIWebCore/Runtime/SearchNodes.swift", "                     selection: environment._searchSelection,",
     """\
                     inDrawer: modifier.placement == .navigationBarDrawer(displayMode: .always),
                     selection: environment._searchSelection,"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
        var top: CGFloat
        var bottom: CGFloat
""", """\
        var top: CGFloat
        var fieldBand: CGFloat
        var bottom: CGFloat { source.inDrawer ? 0 : fieldBand }
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
        return SearchChrome(source: source, presented: presented, scopes: scopes, top: top,
                            bottom: presented ? PlatformMetrics.searchPresentedBandHeight : PlatformMetrics.searchBandHeight)
""", """\
        let band = presented ? PlatformMetrics.searchPresentedBandHeight : PlatformMetrics.searchBandHeight
        if source.inDrawer {
            let inset = presented ? PlatformMetrics.searchPresentedFieldTop : PlatformMetrics.searchFieldTop
            let height = inset + PlatformMetrics.searchFieldHeight
            return SearchChrome(source: source, presented: presented, scopes: scopes, top: top + height, fieldBand: height)
        }
        return SearchChrome(source: source, presented: presented, scopes: scopes, top: top, fieldBand: band)
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift",
     "        let band = CGRect(x: 0, y: frame.height - chrome.bottom, width: frame.width, height: chrome.bottom)",
     """\
        let y = chrome.source.inDrawer ? barHeight : frame.height - chrome.bottom
        let band = CGRect(x: 0, y: y, width: frame.width, height: chrome.fieldBand)"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", "    private var barTopInset: CGFloat {",
     """\
    private func enclosingToolbarItems() -> [_ToolbarItemData] {
        var ancestor = parent
        while let node = ancestor, !(node is PresentationNode) {
            if let stack = node as? NavigationStackNode {
                return stack.toolbarSources.filter { source in
                    guard let wrapper = source.node, wrapper.isMounted else { return false }
                    return _vphoneIsInside(wrapper)
                }.flatMap(\\.items)
            }
            ancestor = node.parent
        }
        return []
    }

    private var barTopInset: CGFloat {"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", "let items = toolbarItems(over: nodes).filter(\\.placement.isInIOSNavigationBar)",
     """\
let inherited = index == 0 ? enclosingToolbarItems() : []
        let items = (toolbarItems(over: nodes) + inherited).filter(\\.placement.isInIOSNavigationBar)"""),
    ("Sources/SwiftUIWebCore/API/Navigation.swift", "    @State private var localPath: [AnyHashable] = []\n",
     """\
    @State private var localPath: [AnyHashable] = []
    @State private var ownEditMode = EditMode.inactive
    @Environment(\\.editMode) private var editMode
"""),
    ("Sources/SwiftUIWebCore/API/Navigation.swift", "        _NavigationStackHost(root: AnyView(root), path: path, values: values)\n",
     """\
        _NavigationStackHost(root: _vphoneScreen(AnyView(root)), path: path, values: values).environment(\\.editMode, editMode ?? $ownEditMode)
"""),
    ("Sources/SwiftUIWebCore/API/DeprecatedAPI.swift", "    public var body: some View { NavigationStack { content } }",
     """\
    @Environment(\\.horizontalSizeClass) private var sizeClass
    public var body: some View {
        if sizeClass == .compact, let primary = (content as? any _VphoneSeveralViews)?.firstColumn {
            NavigationStack { primary }
        } else {
            NavigationStack { content }
        }
    }"""),
    # Widths, line heights and line breaks are those of the default host's text.py, and Inter is drawn at those widths.
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoTextEngine.swift", """\
        let family: String
        switch font.family {
        case "system", "system-rounded": family = "sans-serif"
        case "system-serif": family = "serif"
        case "system-monospaced": family = "monospace"
        default: family = font.family
        }
        cairo_select_font_face(context, family, font.italic ? CAIRO_FONT_SLANT_ITALIC : CAIRO_FONT_SLANT_NORMAL, font.weight.value >= 600 ? CAIRO_FONT_WEIGHT_BOLD : CAIRO_FONT_WEIGHT_NORMAL)
        cairo_set_font_size(context, Double(font.size))
        var extents = cairo_text_extents_t()
        cairo_text_extents(context, text, &extents)
        let width = CGFloat(extents.x_advance)
""",
     """\
        let width = VphoneText.width(text, family: font.family, size: font.size, weight: font.weight.value, italic: font.italic, tabular: font.tabularDigits)
"""),
    ("Sources/SwiftUIWebUIKit/Bridging.swift", "        } else {\n            image = uiImage.isSystemSymbol ?",
     """\
        } else if uiImage.name.hasPrefix("data:image/png;base64,"), uiImage.scale.isFinite, uiImage.scale > 0,
                  let data = uiImage.data, let info = _ImageFileInfo(data.prefix(24)) {
            let pixels = CGSize(width: info.pixelWidth, height: info.pixelHeight)
            image = Image(source: .url(uiImage.name, pixelSize: pixels, scale: uiImage.scale), label: nil)
        } else {
            image = uiImage.isSystemSymbol ?"""),
    ("Sources/SwiftUIWebCore/Layout/StackLayout.swift", "            p[axis] = size[axis]\n",
     "            if proposal[axis] != nil { p[axis] = size[axis] }\n"),
    ("Sources/SwiftUIWebCore/Layout/StackLayout.swift",
     "    @MainActor private func place(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews) {\n",
     """\
    @MainActor private func place(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews) {
        let proposal = ProposedViewSize(width: proposal.width ?? bounds.width, height: proposal.height ?? bounds.height)
"""),
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoPainter.swift", """\
            cairo_set_source_surface(context, surface, 0, 0)
            cairo_paint(context)
        }
        cairo_restore(context)""",
     """\
            if let tint = draw.tint {
                setColor(context, tint)
                cairo_mask_surface(context, surface, 0, 0)
            } else {
                cairo_set_source_surface(context, surface, 0, 0)
                cairo_paint(context)
            }
        }
        cairo_restore(context)"""),
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoPainter.swift", "    private func surface(for file: String) -> OpaquePointer? {",
     """\
    public func loadPNG(_ data: Data, for url: String) -> CGSize? {
        guard let image = surface(for: url, data: data) else { return nil }
        return CGSize(width: Int(cairo_image_surface_get_width(image)), height: Int(cairo_image_surface_get_height(image)))
    }

    private func surface(for file: String, data: Data? = nil) -> OpaquePointer? {"""),
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoPainter.swift", """\
        let path: String
        if file.hasPrefix("/") {
            path = file
        } else if let base = assetBase {
            path = base.appendingPathComponent(file).path
        } else {
            path = file
        }
        let surface = cairo_image_surface_create_from_png(path)""",
     """\
        let surface: OpaquePointer?
        let prefix = "data:image/png;base64,"
        if let data {
            surface = pngSurface(data)
        } else if file.hasPrefix(prefix) {
            surface = Data(base64Encoded: String(file.dropFirst(prefix.count))).flatMap(pngSurface)
        } else {
            let path = file.hasPrefix("/") ? file : (assetBase?.appendingPathComponent(file).path ?? file)
            surface = cairo_image_surface_create_from_png(path)
        }"""),
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoPainter.swift", "    private func end(_ group: Group, _ context: OpaquePointer) {\n",
     """\
    private static func shadowMask(_ pattern: OpaquePointer, radius: CGFloat) -> OpaquePointer? {
        var surface: OpaquePointer?
        guard radius > 0, cairo_pattern_get_surface(pattern, &surface) == CAIRO_STATUS_SUCCESS,
              cairo_surface_get_type(surface) == CAIRO_SURFACE_TYPE_RECORDING else { return nil }
        var matrix = cairo_matrix_t()
        cairo_pattern_get_matrix(pattern, &matrix)
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0, dx = 0.0, dy = 0.0
        cairo_recording_surface_ink_extents(surface, &x, &y, &w, &h)
        cairo_surface_get_device_offset(surface, &dx, &dy)
        let scale = (matrix.xx * matrix.xx + matrix.yx * matrix.yx).squareRoot()
        let extent = max(w, h) + 6 * radius * scale
        guard w > 0, h > 0, extent.isFinite else { return nil }
        let resolution = min(1, 1024 / extent)
        let ink = CGRect(x: (x - dx) * resolution, y: (y - dy) * resolution, width: w * resolution, height: h * resolution)
        let pad = (3 * radius * scale * resolution).rounded(.up)
        let box = ink.insetBy(dx: -pad, dy: -pad).integral
        guard let image = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, Int32(box.width), Int32(box.height)) else { return nil }
        defer { cairo_surface_destroy(image) }
        cairo_surface_set_device_offset(image, -box.minX, -box.minY)
        let copy = cairo_create(image)
        cairo_scale(copy, resolution, resolution)
        cairo_transform(copy, &matrix)
        cairo_get_matrix(copy, &matrix)
        cairo_mask(copy, pattern)
        cairo_destroy(copy)
        apply(.blur(radius: radius, opaque: false), to: image, deviceBox: ink, scale: scale * resolution)
        let blurred = cairo_pattern_create_for_surface(image)
        cairo_pattern_set_matrix(blurred, &matrix)
        return blurred
    }

    private func end(_ group: Group, _ context: OpaquePointer) {
"""),
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoPainter.swift", """\
            // The group's shape, offset and tinted at the colour under the group itself (the
            // blur is not reproduced: cairo has no filter, so the shadow's edge is sharp at
            // a lowered alpha that stands in for the spread).
            let pattern = cairo_pop_group(context)!
            cairo_save(context)
            cairo_translate(context, Double(offset.width), Double(offset.height))
            setColor(context, RGBA(r: Int(color.red * 255), g: Int(color.green * 255), b: Int(color.blue * 255), a: color.alpha * (radius > 0 ? 0.6 : 1)))
            cairo_mask(context, pattern)
""",
     """\
            let pattern = cairo_pop_group(context)!
            cairo_save(context)
            cairo_translate(context, Double(offset.width), Double(offset.height))
            setColor(context, color)
            if let shadow = Self.shadowMask(pattern, radius: radius) {
                cairo_mask(context, shadow)
                cairo_pattern_destroy(shadow)
            } else {
                cairo_mask(context, pattern)
            }
"""),
    ("Packages/WebGraphics/Sources/WebGraphicsCairo/CairoPainter.swift", """\
        let family: String
        switch font.family {
        case "system", "system-rounded": family = "sans-serif"
        case "system-serif": family = "serif"
        case "system-monospaced": family = "monospace"
        default: family = font.family
        }
        cairo_select_font_face(context, family, font.italic ? CAIRO_FONT_SLANT_ITALIC : CAIRO_FONT_SLANT_NORMAL, font.weight >= 600 ? CAIRO_FONT_WEIGHT_BOLD : CAIRO_FONT_WEIGHT_NORMAL)
        cairo_set_font_size(context, Double(font.size))
        cairo_move_to(context, Double(origin.x), Double(origin.y))
        if font.letterSpacing != 0 {
            var x = Double(origin.x)
            for character in text {
                let glyph = String(character)
                cairo_move_to(context, x, Double(origin.y))
                cairo_show_text(context, glyph)
                var extents = cairo_text_extents_t()
                cairo_text_extents(context, glyph, &extents)
                x += extents.x_advance + Double(font.letterSpacing)
            }
        } else {
            cairo_show_text(context, text)
        }
""",
     "        showText(context, text, font, origin)\n"),
    (f"{TEXT}/FontMetricsTable.swift", "            metrics.unroundedLineHeight = serif.lineHeight\n        }\n        return metrics\n",
     "            metrics.unroundedLineHeight = serif.lineHeight\n        }\n        return VphoneText.adjust(metrics, for: font)\n"),
    ("Sources/SwiftUIWebCore/Runtime/LayoutNodes.swift", "            list.append(.fillRect(bounds, color))",
     "            list.append(.fillRect(CGRect(origin: context.origin, size: presentedFrame.size), color))"),
    (f"{TEXT}/TextLayouter.swift", "{ (w * 2).rounded(.up) / 2 }", "{ VphoneText.up(w) }"),
    (f"{TEXT}/TextLayouter.swift", "{ (value * 2 - 1e-9).rounded(.up) / 2 }", "{ VphoneText.up(value) }"),
    (f"{TEXT}/TextLayouter.swift", "lineFonts.contains { $0.sizeCategory != nil }",
     "lineFonts.contains { $0.sizeCategory != nil || $0.profile == \"iOS\" }"),
    (f"{TEXT}/TextLayouter.swift", "guard hi == chars.count || isSpace(chars[hi - 1]) else",
     "guard hi == chars.count || isSpace(chars[hi - 1]) || VphoneText.breaks(chars, at: hi) else"),
    (f"{TEXT}/TextLayouter.swift", "let reportEnd = (hi < chars.count && chars[hi - 1] == \" \") ? hi : ink",
     "let reportEnd = hi > lo && chars[hi - 1] == \"\\n\" ? hi - 1 : hi"),
    (f"{TEXT}/TextLayouter.swift", "half(raw(lo, inkEnd(lo, hi))) > maxWidth", "raw(lo, inkEnd(lo, hi)) > maxWidth + VphoneText.slack"),
    (f"{TEXT}/TextLayouter.swift", "half(raw(lo, end + 1)) <= maxWidth", "raw(lo, end + 1) <= maxWidth + VphoneText.slack"),
    (f"{TEXT}/TextLayouter.swift", "half(prefixWidth(k) + ellipsisWidth(run)) <= limit", "prefixWidth(k) + ellipsisWidth(run) <= limit + VphoneText.slack"),
    # How many lines fit a height, with heights rounded up to a pixel instead of half a point.
    ("Sources/SwiftUIWebCore/API/ShapeStyle.swift",
     "        list.append(.backdropBlur(path, bounds: bounds, radius: blurRadius))\n", ""),
    ("Sources/SwiftUIWebCore/API/Text.swift", ": font.sizeCategory != nil && metrics.unroundedLineHeight > 0 ?",
     ": (font.sizeCategory != nil || font.profile == \"iOS\") && metrics.unroundedLineHeight > 0 ?"),
    ("Sources/SwiftUIWebCore/API/Text.swift", "((unrounded + CGFloat(count - 1) * pitch) * 2 - 1e-9).rounded(.up) / 2 }",
     "VphoneText.up(unrounded + CGFloat(count - 1) * pitch) }"),
    # The text after a line break is not part of a line that ends in an ellipsis.
    (f"{TEXT}/TextLayouter.swift", "            let end = chars.count\n            func ellipsisWidth",
     "            let end = chars[lo...].firstIndex(of: \"\\n\") ?? chars.count\n            func ellipsisWidth"),
    # iOS moves a word down so that a paragraph of any length doesn't end in one short word.
    (f"{TEXT}/TextLayouter.swift", "if index - start == 1, !pieces[start].truncated", "if index > start, chars[pieces[index - 1].hi - 1] == \" \", !pieces[index - 1].truncated"),
    (f"{TEXT}/TextLayouter.swift", "let first = pieces[start], second = piece", "let first = pieces[index - 1], second = piece"),
    (f"{TEXT}/TextLayouter.swift", """\
                            let width1 = raw(first.lo, ink1), width2 = raw(second.lo, ink2)
                            let newWidth1 = raw(first.lo, inkEnd(first.lo, split)), newWidth2 = raw(split, ink2)
                            if half(newWidth2) <= maxWidth, abs(newWidth1 - newWidth2) < abs(width1 - width2) {
                                pieces[start] =""",
     """\
                            if raw(second.lo, ink2) <= maxWidth * Fit.short, raw(split, ink2) <= maxWidth + VphoneText.slack {
                                pieces[index - 1] ="""),
    ("Sources/WebCoreData/Context.swift", "            newValue?._attach(self)\n",
     """\
            newValue?._attach(self)
            if concurrencyType == .mainQueueConcurrencyType { Self._vphoneMain = self }
"""),
    ("Sources/WebCoreData/Context.swift", """\
    public var transactionAuthor: String?
    /// Recorded;""",
     """\
    public var transactionAuthor: String?
    nonisolated(unsafe) static weak var _vphoneMain: NSManagedObjectContext?
    /// No undo history is kept.
    public var undoManager: UndoManager? { get { nil } set { if newValue != nil { fatalError("vphone: Core Data undo is not available") } } }
    /// Recorded;"""),
    ("Sources/WebCoreData/Context.swift", """\
    open override var requestType: NSPersistentStoreRequestType { .fetchRequestType }

    open var description: String {
        "<NSFetchRequest:""",
     """\
    /// Fetches in the context whose block this runs in, or else in the app's main-queue context.
    public func execute() throws -> [ResultType] {
        guard let context = NSManagedObjectContext._running ?? NSManagedObjectContext._vphoneMain else { fatalError("vphone: NSFetchRequest.execute() found no main-queue context") }
        return try context.fetch(self)
    }

    open override var requestType: NSPersistentStoreRequestType { .fetchRequestType }

    open var description: String {
        "<NSFetchRequest:"""),
    ("Sources/WebCoreData/Context.swift", """\
    /// Runs the block (at once here; Core Data runs it on the context's queue).
    open func perform(_ block: @escaping () -> Void) { block() }
""", """\
    /// The context whose block runs on this thread.
    static var _running: NSManagedObjectContext? {
        get { Thread.current.threadDictionary["vphone.CoreData.running"] as? NSManagedObjectContext }
        set { Thread.current.threadDictionary["vphone.CoreData.running"] = newValue }
    }

    private func _run<T>(_ block: () throws -> T) rethrows -> T {
        let outer = Self._running
        Self._running = self
        defer { Self._running = outer }
        return try block()
    }

    /// Runs the block (at once here; Core Data runs it on the context's queue).
    open func perform(_ block: @escaping () -> Void) { _run(block) }
"""),
    ("Sources/WebCoreData/Context.swift", """\
    open func performAndWait(_ block: () -> Void) { block() }
""", """\
    open func performAndWait(_ block: () -> Void) { _run(block) }
"""),
    ("Sources/WebCoreData/Context.swift", """\
    public func performAndWait<T>(_ block: () throws -> T) rethrows -> T { try block() }
""", """\
    public func performAndWait<T>(_ block: () throws -> T) rethrows -> T { try _run(block) }
"""),
    ("Sources/WebCoreData/Context.swift", """\
async rethrows -> T {
        try block()
    }
""", """\
async rethrows -> T {
        try _run(block)
    }
"""),
    ("Sources/WebCoreData/Store.swift", """\
(_ block: @escaping (NSManagedObjectContext) -> Void) {
        block(newBackgroundContext())
""", """\
(_ block: @escaping (NSManagedObjectContext) -> Void) {
        let context = newBackgroundContext()
        context.performAndWait { block(context) }
"""),
    ("Sources/WebCoreData/Store.swift", """\
        try block(newBackgroundContext())
""", """\
        let context = newBackgroundContext()
        return try context.performAndWait { try block(context) }
"""),
    # A font, colour or tint set on a button or around it wins over the style's own.
    ("Sources/SwiftUIWebCore/API/Button.swift", """\
struct _IOSBorderlessButtonBody: View {
    let configuration: ButtonStyleConfiguration
""", """\
extension EnvironmentValues {
    /// Whether the app set how text is coloured here. A list colours its headers itself.
    var _vphoneOwnForeground: Bool {
        foregroundGradient != nil || foregroundColor != nil && foregroundColor != _vphoneHeaderColor
    }

    var _vphoneHeaderColor: Color? {
        get { self[_VphoneHeaderColorKey.self] }
        set { self[_VphoneHeaderColorKey.self] = newValue }
    }
}

private struct _VphoneHeaderColorKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

private struct _VphoneButtonLook: ViewModifier {
    let font: Font
    let color: Color
    @Environment(\\.self) private var environment

    func body(content: Content) -> some View {
        if environment._vphoneOwnForeground {
            content.font(environment.font ?? font)
        } else {
            content.font(environment.font ?? font).foregroundColor(color)
        }
    }
}

struct _IOSBorderlessButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\\._tint) private var tint
"""),
    ("Sources/SwiftUIWebCore/API/Button.swift", """\
            .font(_ButtonSizeMetrics(controlSize, metrics: metrics, isIOS: true).font)
            .foregroundColor(_iosButtonTint(configuration.role, enabled: isEnabled, metrics: metrics).opacity(configuration.isPressed ? 0.5 : 1))
""", """\
            .modifier(_VphoneButtonLook(font: _ButtonSizeMetrics(controlSize, metrics: metrics, isIOS: true).font,
                                        color: _iosButtonTint(configuration.role, enabled: isEnabled, metrics: metrics, tint: tint)))
            .opacity(configuration.isPressed ? 0.5 : 1)
"""),
    ("Sources/SwiftUIWebCore/API/Button.swift", "func _iosButtonTint(_ role: ButtonRole?, enabled: Bool, metrics: PlatformMetricsTable) -> Color {",
     "func _iosButtonTint(_ role: ButtonRole?, enabled: Bool, metrics: PlatformMetricsTable, tint: Color?) -> Color {"),
    ("Sources/SwiftUIWebCore/API/Button.swift", "Color(red: red.red, green: red.green, blue: red.blue) : Color.accentColor\n}",
     "Color(red: red.red, green: red.green, blue: red.blue) : tint ?? Color.accentColor\n}"),
    ("Sources/SwiftUIWebCore/API/Button.swift", "    let prominent: Bool\n", "    let prominent: Bool\n    @Environment(\\._tint) private var ownTint\n"),
    ("Sources/SwiftUIWebCore/API/Button.swift", "let tint = _iosButtonTint(configuration.role, enabled: isEnabled, metrics: metrics)",
     "let tint = _iosButtonTint(configuration.role, enabled: isEnabled, metrics: metrics, tint: ownTint)"),
    ("Sources/SwiftUIWebCore/API/Button.swift", "            .font(size.font)\n            .foregroundColor(label)\n",
     "            .modifier(_VphoneButtonLook(font: size.font, color: label))\n"),
    ("Sources/SwiftUIWebCore/API/Button.swift", "            height = metrics.buttonHeight\n",
     "            height = isIOS ? 0 : metrics.buttonHeight  // An iPhone's is its label and padding, at every font.\n"),
    # Layers that draw themselves, or animate a property of their own.
    ("@/UIKitWebCore/Layers/CALayer.swift", "    open var name: String?\n", """\
    open var name: String?
    open var actions: [String: Any]?
    var _vphoneValues: [String: CGFloat] = [:]
    var _vphoneDrawing: [DisplayCommand] = []
    var _vphoneMoved = false
    open class func needsDisplay(forKey key: String) -> Bool { false }
    open func action(forKey event: String) -> (any CAAction)? { actions?[event] as? any CAAction }
    open func draw(in ctx: UIGraphicsRecordingContext) {}
    open var isGeometryFlipped = false
    /// Every change of bounds draws a layer again here.
    open var needsDisplayOnBoundsChange = false
    open func contentsAreFlipped() -> Bool { isGeometryFlipped != (superlayer?.contentsAreFlipped() ?? false) }
    open func presentation() -> CALayer? { _vphonePresentation() }
"""),
    ("@/UIKitWebCore/Layers/CALayer.swift", "    open func display() { view?.display(self) }\n",
     "    open func display() { if let view { view.display(self) } else { _vphoneRecord() } }\n"),
    ("@/UIKitWebCore/Layers/CALayer.swift", "    open var lineDashPattern: [CGFloat]? ", "    open var lineDashPattern: [NSNumber]? "),
    ("@/UIKitWebCore/Layers/LayerPainting.swift", "dash: lineDashPattern ?? []", "dash: lineDashPattern?.map { CGFloat($0.doubleValue) } ?? []"),
    ("@/UIKitWebCore/Layers/LayerPainting.swift", "        displayIfNeeded()\n",
     "        let moves = animating && _vphoneAnimates()\n        if moves || _vphoneMoved { needsDisplayCall = true }\n"
     "        _vphoneMoved = moves\n        displayIfNeeded()\n"),
    ("@/UIKitWebCore/Layers/LayerPainting.swift", "            emitter.paintParticles(into: &list, context: child)\n        }\n",
     "            emitter.paintParticles(into: &list, context: child)\n        }\n        _vphonePaint(into: &list, context: child, in: rect)\n"),
    ("@/UIKitWebCore/Layers/LayerAnimation.swift", "    case strokeStart, strokeEnd, lineWidth, fillColor, strokeColor\n",
     "    case strokeStart, strokeEnd, lineWidth, fillColor, strokeColor\n    case custom(String)\n"),
    ("@/UIKitWebCore/Layers/LayerAnimation.swift", "        } else if layer.view == nil, layer.isCommitted, let group",
     "        } else if layer.view == nil, layer.isCommitted, !(layer.actions?[\"\\(property)\"] is NSNull), let group"),
    ("@/UIKitWebCore/Layers/PropertyAnimator.swift", "        case .strokeColor: return .color((self as? CAShapeLayer)?.strokeColor.flatMap { RGBA(cgColor: $0) })\n",
     "        case .strokeColor: return .color((self as? CAShapeLayer)?.strokeColor.flatMap { RGBA(cgColor: $0) })\n"
     "        case .custom(let key): return .scalar(Double(_vphoneValues[key] ?? 0))\n"),
    ("@/UIKitWebCore/Layers/PropertyAnimator.swift", "        case .strokeColor: (self as? CAShapeLayer)?.strokeColor = value.color.map { $0.cgColor }\n",
     "        case .strokeColor: (self as? CAShapeLayer)?.strokeColor = value.color.map { $0.cgColor }\n"
     "        case .custom(let key): _vphoneValues[key] = CGFloat(value.scalar)\n"),
    ("@/UIKitWebCore/Layers/CAAnimation.swift", ".strokeStart, .strokeEnd, .lineWidth:", ".strokeStart, .strokeEnd, .lineWidth, .custom:"),
    ("@/UIKitWebCore/Layers/CAAnimation.swift", "    public let keyPath: String?\n", "    open var keyPath: String?\n"),
    ("@/UIKitWebCore/Layers/CAAnimation.swift", """\
        guard let keyPath, let property = LayerKeyPath(keyPath) else { return [] }
        let model = property.value(of: layer)
        // Additive""", """\
        guard let keyPath, let property = LayerKeyPath(keyPath) ?? LayerKeyPath(custom: keyPath, of: layer) else { return [] }
        let model = property.value(of: layer)
        // Additive"""),
    ("@/UIKitWebCore/Drawing/GraphicsContext.swift", "    public var isPathEmpty: Bool { path.isEmpty }\n", """\
    public var isPathEmpty: Bool { path.isEmpty }
    public func replacePathWithStrokedPath() { path = path.strokedPath(strokeStyle) }
"""),
    ("Packages/WebGraphics/Sources/WebGraphics/Images/CGImage.swift", "#if os(WASI)\nextension CGColor {",
     "import func WebFoundation._vphoneReport\nextension CGColor {"),
    ("Packages/WebGraphics/Sources/WebGraphics/Images/CGImage.swift", "\n#endif\npublic func CGColorSpaceCreateDeviceGray()",
     "\npublic func CGColorSpaceCreateDeviceGray()"),
    ("Packages/WebGraphics/Sources/WebGraphics/Images/CGImage.swift", """\
options: CFDictionary?) -> CGColor? {
""", """\
options: Any?) -> CGColor? {
        if space.numberOfComponents != 1, space.name != CGColorSpace.sRGB { _vphoneReport("CGColor.converted", "colors stay in sRGB") }
"""),
    # A navigation bar takes the space above the first section only, headers and footers wrap,
    # and a field's text follows the alignment set on it.
    ("Sources/SwiftUIWebCore/API/LazyGrids.swift", "        let tracks = resolvedTracks(in: available)",
     """\
        var tracks = resolvedTracks(in: available)
        if axis == .horizontal, available == nil, !tracks.isEmpty {
            var row = 0
            for subview in subviews {
                if _lazySectionRole(of: subview.node, in: subview.container) != nil {
                    row = 0
                    continue
                }
                if case let .flexible(_, maximum) = self.tracks[row].size {
                    let ideal = subview.sizeThatFits(.unspecified).height
                    tracks[row].size = min(maximum, max(tracks[row].size, ideal))
                }
                row = (row + 1) % tracks.count
            }
        }"""),
    ("Sources/SwiftUIWebCore/Runtime/ListNodes.swift", "                        default: y += profile.topInset\n",
     "                        default: y += profile.cards ? PlatformMetrics.listGroupedTopInset : 0\n"),
    ("Sources/SwiftUIWebCore/Runtime/ListNodes.swift", """\
                let size = element.node.sizeThatFits(ProposedViewSize(width: nil, height: nil))
                element.contentFrame""", """\
                let size = element.node.sizeThatFits(ProposedViewSize(width: contentWidth - 2 * profile.contentInset, height: nil))
                element.contentFrame"""),
    ("Sources/SwiftUIWebCore/Runtime/ListNodes.swift", """\
                let size = element.node.sizeThatFits(ProposedViewSize(width: nil, height: nil))
                let followedByHeader""", """\
                let size = element.node.sizeThatFits(ProposedViewSize(width: contentWidth - 2 * profile.contentInset, height: nil))
                let followedByHeader"""),
    ("Sources/SwiftUIWebCore/Runtime/TextFieldNodes.swift", "let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal",
     "let width = proposal.width ?? ideal"),
    ("Sources/SwiftUIWebCore/Runtime/TextFieldNodes.swift", """\
            if !view.placeholder.isEmpty {
                list.append(.drawText(view.placeholder, DisplayFont(font)""",
     """\
            if !view.placeholder.isEmpty, rect.width > 0 {
                let width = frame.width - insets.leading - insets.trailing
                let layout = runtime.layoutText([StyledRun(view.placeholder, font: font)], options: TextLayoutOptions(lineLimit: 1), width: width)
                let prompt = layout.lines.first?.fragments.map(\\.text).joined() ?? ""
                list.withSavedState { list in
                    list.append(.clipRect(rect))
                    list.append(.drawText(prompt, DisplayFont(font)"""),
    ("Sources/SwiftUIWebCore/Runtime/TextFieldNodes.swift", "            }\n        } else if view.isSecure {",
     "                }\n            }\n        } else if view.isSecure {"),
    ("Sources/SwiftUIWebCore/Runtime/TextFieldNodes.swift", """\
        return CGRect(x: insets.leading + shift, y: textTop(height: frame.height, lines: lines), width: width, height: height)
""", """\
        let share: CGFloat = environment.multilineTextAlignment == .leading ? 0 : environment.multilineTextAlignment == .center ? 0.5 : 1
        var x = insets.leading + shift, shown = width
        if share > 0, !isVertical || lines == 1 {
            let text = displayText
            let used = text.isEmpty ? textWidth(view.placeholder)
                : view.isSecure ? position(of: text.utf16.count, in: text, width: width).x + PlatformMetrics.secureBulletInset
                : textWidth(text)
            let free = max(0, width - used)
            x += free * share
            shown = width - free
        }
        return CGRect(x: x, y: textTop(height: frame.height, lines: lines), width: shown, height: height)
"""),
    # A fetch request updates its view for changes to its own results. Updating for every change in
    # the context never ends when a row's initial state makes another kind of object.
    ("Sources/WebCoreData/Context.swift", """\
        for observer in Array(_objectObservers.values) { observer(object) }
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }
""", """\
        for observer in Array(_objectObservers.values) { observer(object) }
        let outer = _changing
        _changing = object
        defer { _changing = outer }
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }

    var _changing: NSManagedObject?
"""),
    ("Sources/WebCoreData/SwiftUI.swift", "            guard let self else { return }\n            if onMain {", """\
            guard let self else { return }
            if onMain, let object = self.watched?._changing, self.ignores?(object) == true { return }
            if onMain {"""),
    ("Sources/WebCoreData/SwiftUI.swift", "    private var snapshot: Any?\n", """\
    private var snapshot: Any?
    /// Whether a changed object is neither in the results nor matched by the request.
    private var ignores: ((NSManagedObject) -> Bool)?
"""),
    ("Sources/WebCoreData/SwiftUI.swift", "        snapshot = fetch(request, in: context)\n", """\
        let results = fetch(request, in: context)
        snapshot = results
        let entity = request.entity, name = request.entity?.name ?? request.entityName
        let shown = Set(results.compactMap { ($0 as? NSManagedObject).map(ObjectIdentifier.init) })
        ignores = { [weak self] object in
            guard let self, !shown.contains(ObjectIdentifier(object)) else { return false }
            var kind: NSEntityDescription? = object.entity
            while let now = kind, now !== entity, now.name != name { kind = now.superentity }
            if kind == nil { return true }
            if object.isDeleted { return true }
            guard let predicate = self.predicate(request) else { return false }
            return !predicate.evaluate(with: object)
        }
"""),
    ("Sources/WebCoreData/Model.swift", "open class NSEntityDescription: Hashable, CustomStringConvertible, @unchecked Sendable {\n", """\
/// An index only makes Core Data's fetches faster, so it is kept and not used.
public enum NSFetchIndexElementType: UInt, Sendable { case binary, rTree }

open class NSFetchIndexElementDescription: @unchecked Sendable {
    public let property: NSPropertyDescription?
    public var collationType: NSFetchIndexElementType
    public var isAscending = true
    public init(property: NSPropertyDescription, collationType: NSFetchIndexElementType) { (self.property, self.collationType) = (property, collationType) }
}

open class NSFetchIndexDescription: @unchecked Sendable {
    public var name: String
    public var elements: [NSFetchIndexElementDescription]
    public var partialIndexPredicate: NSPredicate?
    public init(name: String, elements: [NSFetchIndexElementDescription]?) { (self.name, self.elements) = (name, elements ?? []) }
}

open class NSEntityDescription: Hashable, CustomStringConvertible, @unchecked Sendable {
    public var indexes: [NSFetchIndexDescription] = []
"""),
    ("Package.swift", '.target(name: "LinkPresentation", dependencies: [.product(name: "WebFoundation", package: "WebGraphics")],',
     '.target(name: "LinkPresentation", dependencies: [.product(name: "WebFoundation", package: "WebGraphics"), .product(name: "UIKit", package: "UIKitWeb")],'),
    ("Sources/LinkPresentation/LinkPresentation.swift", "    var _summary: String?\n    public override init() { super.init() }\n",
     "    var _summary: String?\n    public override init() { super.init() }\n    public required init?(coder: NSCoder) {\n        super.init()\n        _read(coder)\n    }\n"),
    ("Package.swift", '.target(name: "HealthKit", dependencies: [', '.target(name: "HealthKit", dependencies: ["CoreLocation", '),
    # Nothing plays, but a graph of audio nodes knows its connections.
    ("Sources/AVFAudio/AVAudio.swift", "    public init(standardFormatWithSampleRate sampleRate: Double, channels: UInt32) {\n",
     "    public convenience init() { self.init(standardFormatWithSampleRate: 0, channels: 0) }\n\n"
     "    public init(standardFormatWithSampleRate sampleRate: Double, channels: UInt32) {\n"),
    ("Sources/AVFAudio/AVAudio.swift", "public class AVAudioNode {\n", """\
public class AVAudioConnectionPoint {
    public private(set) weak var node: AVAudioNode?
    public let bus: AVAudioNodeBus
    public init(node: AVAudioNode, bus: AVAudioNodeBus) { (self.node, self.bus) = (node, bus) }
}

public class AVAudioNode: Hashable {
    public static func == (a: AVAudioNode, b: AVAudioNode) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
"""),
    ("Sources/AVFAudio/AVAudio.swift", "    public override init() { super.init() }\n}\n", """\
    public override init() { super.init() }
    public var nextAvailableInputBus: AVAudioNodeBus {
        (0...).first { engine?.inputConnectionPoint(for: self, inputBus: $0) == nil }!
    }
}
"""),
    ("Sources/AVFAudio/AVAudio.swift", "    public func detach(_ node: AVAudioNode) { node.engine = nil }\n", """\
    public func detach(_ node: AVAudioNode) {
        disconnectNodeInput(node)
        disconnectNodeOutput(node)
        node.engine = nil
    }

    private var connections: [(from: AVAudioConnectionPoint, to: AVAudioConnectionPoint)] = []
    public func connect(_ sourceNode: AVAudioNode, to destNodes: [AVAudioConnectionPoint], fromBus sourceBus: AVAudioNodeBus, format: AVAudioFormat?) {
        connections.removeAll { $0.from.node === sourceNode && $0.from.bus == sourceBus }
        for place in destNodes {
            connections.removeAll { $0.to.node === place.node && $0.to.bus == place.bus }
            connections.append((AVAudioConnectionPoint(node: sourceNode, bus: sourceBus), place))
        }
    }
    public func outputConnectionPoints(for node: AVAudioNode, outputBus bus: AVAudioNodeBus) -> [AVAudioConnectionPoint] {
        connections.filter { $0.from.node === node && $0.from.bus == bus && $0.to.node != nil }.map(\\.to)
    }
    public func inputConnectionPoint(for node: AVAudioNode, inputBus bus: AVAudioNodeBus) -> AVAudioConnectionPoint? {
        connections.first { $0.to.node === node && $0.to.bus == bus && $0.from.node != nil }?.from
    }
"""),
    ("Sources/AVFAudio/AVAudio.swift", "to node2: AVAudioNode, format: AVAudioFormat?) {}\n", """\
to node2: AVAudioNode, format: AVAudioFormat?) {
        connect(node1, to: node2, fromBus: 0, toBus: (node2 as? AVAudioMixerNode)?.nextAvailableInputBus ?? 0, format: format)
    }
"""),
    ("Sources/AVFAudio/AVAudio.swift", "toBus bus2: AVAudioNodeBus, format: AVAudioFormat?) {}\n", """\
toBus bus2: AVAudioNodeBus, format: AVAudioFormat?) {
        connect(node1, to: [AVAudioConnectionPoint(node: node2, bus: bus2)], fromBus: bus1, format: format)
    }
"""),
    ("Sources/AVFAudio/AVAudio.swift", "    public func disconnectNodeInput(_ node: AVAudioNode) {}\n", "    public func disconnectNodeInput(_ node: AVAudioNode) { connections.removeAll { $0.to.node === node } }\n"),
    ("Sources/AVFAudio/AVAudio.swift", "    public func disconnectNodeOutput(_ node: AVAudioNode) {}\n", "    public func disconnectNodeOutput(_ node: AVAudioNode) { connections.removeAll { $0.from.node === node } }\n"),
    # The views of a label stand side by side.
    ("Sources/SwiftUIWebCore/API/TupleView.swift", "extension TupleView: View {\n",
     """\
@MainActor protocol _VphoneSeveralViews {
    var firstColumn: AnyView? { get }
}
extension TupleView: _VphoneSeveralViews {
    var firstColumn: AnyView? {
        guard let first = Mirror(reflecting: value).children.first?.value as? any View else { return nil }
        return _eraseView(first)
    }
}

struct _VphoneLabel<Content: View>: View {
    let content: Content
    var body: some View {
        if content is any _VphoneSeveralViews { HStack { content } } else { content }
    }
}

extension TupleView: View {
"""),
    ("Sources/SwiftUIWebCore/API/Button.swift", "Label(AnyView(label.environment(", "Label(AnyView(_VphoneLabel(content: label).environment("),
    ("Sources/SwiftUIWebCore/API/Button.swift", "Label(AnyView(label)), isPressed", "Label(AnyView(_VphoneLabel(content: label))), isPressed"),
    ("Sources/SwiftUIWebCore/API/Navigation.swift", "            label.frame(maxWidth: .infinity, alignment: .leading)",
     "            _VphoneLabel(content: label).frame(maxWidth: .infinity, alignment: .leading)"),
    ("Sources/SwiftUI/Preview.swift", "public protocol PreviewProvider {\n", "@MainActor @preconcurrency public protocol PreviewProvider {\n"),
    ("Sources/SwiftUIWebCore/Runtime/CollectionNodes.swift", "        styled._sectionStyling = nil\n",
     "        styled._sectionStyling = nil\n        styled._vphoneHeaderColor = styled.foregroundColor\n"),
    ("Sources/SwiftUIWebCore/Runtime/MenuNodes.swift", """\
            environment.font = .body
            environment.foregroundColor = enabled ? Color.accentColor : \
""", """\
            environment.font = environment.font ?? .body
            guard !environment._vphoneOwnForeground else { return environment }
            environment.foregroundColor = enabled ? environment._tint ?? Color.accentColor : \
"""),
    ("Sources/MapKit/MapKit.swift", "    let binding: Binding<MapCameraPosition>?\n",
     """\
    let binding: Binding<MapCameraPosition>?
    @Environment(\\._vphoneMapPlace) private var place
"""),
    ("Sources/MapKit/MapKit.swift", "            _MapTiles(region: region, size: geometry.size, items: items)\n",
     """\
            let _ = place?.drew(region, in: geometry)
            _MapTiles(region: region, size: geometry.size, items: items)
"""),
    ("Sources/MapKit/MapKit.swift", "        let scaledTile = Double(Self.tileSize) * tileScale\n",
     """\
        let scaledTile = Double(Self.tileSize) * tileScale
        let label = CGPoint(x: center.x, y: center.y - (items.isEmpty ? 0 : size.height / 4))
"""),
    ("Sources/MapKit/MapKit.swift", r'                        _Tile(url: "\(Self.tileURL)/\(level)/\(wrapped)/\(ty).png")',
     """\
                        let offset = CGPoint(x: label.x - Double(tx) * scaledTile, y: label.y - Double(ty) * scaledTile)
                        let missing = (0..<scaledTile).contains(offset.x) && (0..<scaledTile).contains(offset.y)
                        _Tile(url: "\\(Self.tileURL)/\\(level)/\\(wrapped)/\\(ty).png", label: missing ? offset : nil)"""),
    ("Sources/MapKit/MapKit.swift", "struct _Tile: View {\n    let url: String",
     "struct _Tile: View {\n    let url: String\n    let label: CGPoint?"),
    ("Sources/MapKit/MapKit.swift", "        } placeholder: {\n            Color.clear\n",
     """\
        } placeholder: {
            if let label {
                Text("Map unavailable offline")
                    .font(.footnote)
                    .foregroundStyle(Color(red: 0.25, green: 0.27, blue: 0.3))
                    .position(label)
            } else {
                Color.clear
            }
"""),
    # An app's closure need not be sendable, or start on the main actor.
    ("Sources/SwiftUIWebCore/API/Preferences.swift", "perform action: @escaping @MainActor (K.Value) -> Void) -> some View where K.Value: Equatable {\n",
     """\
perform action: @escaping (K.Value) -> Void) -> some View where K.Value: Equatable {
        nonisolated(unsafe) let action = action
"""),
    ("Sources/SwiftUIWebCore/API/Preferences.swift", "        modifier(_PreferenceActionModifier<K>(action: action))\n",
     "        return modifier(_PreferenceActionModifier<K>(action: { action($0) }))\n"),
    ("@/UIKitWebCore/App/UIAppearance.swift", "@MainActor @dynamicMemberLookup\n", "@preconcurrency @MainActor @dynamicMemberLookup\n"),
    ("@/UIKitWebCore/App/UIAppearance.swift", "    func recordedValue(for type:", "    @_spi(Vphone) public func recordedValue(for type:"),
    ("@/UIKitWebCore/Containers/UITabBarController.swift", "    open var tintColor2: UIColor?",
     "    open var tintColor2: UIColor?\n    open var barTintColor: UIColor?"),
    ("@/UIKitWebCore/Containers/UITabBarController.swift", "public final class UITabBarAppearance {\n",
     """\
public final class UITabBarItemStateAppearance {
    public var iconColor: UIColor?
    public var titleTextAttributes: [NSAttributedString.Key: Any] = [:]
}

@preconcurrency @MainActor
public final class UITabBarItemAppearance {
    public let normal = UITabBarItemStateAppearance()
    public let selected = UITabBarItemStateAppearance()
    public init() {}
}

@preconcurrency @MainActor
public final class UITabBarAppearance {
    public var stackedLayoutAppearance = UITabBarItemAppearance()
"""),
    ("Package.swift", 'dependencies: ["BackgroundTasksHost", "CoreTransferable",',
     'dependencies: ["BackgroundTasksHost", "CoreTransferable", .product(name: "UIKitWebCore", package: "UIKitWeb"),'),
    ("@/UIKitWebCore/Containers/UITabBarController.swift", """\
    public func configureWithOpaqueBackground() {}
    public func configureWithTransparentBackground() {}
    public func configureWithDefaultBackground() {}""", """\
    public func configureWithOpaqueBackground() { backgroundColor = nil }
    public func configureWithTransparentBackground() { backgroundColor = .clear }
    public func configureWithDefaultBackground() { backgroundColor = nil }"""),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "            item.environment = environment",
     """\
            var colors = environment
            if case .stack = owner, item.placement.isInIOSNavigationBar, item.placement.iOSGroup != .principal,
               colors.foregroundColor == nil, let tint = BarColors.tint {
                colors.foregroundColor = colors._tint ?? tint
            }
            item.environment = colors"""),
    ("Sources/SwiftUIWebCore/API/Toolbar.swift", "    public init(visibility: Visibility) { self.visibility = visibility }",
     """\
    package var tabBar: Visibility = .automatic
    public init(visibility: Visibility) { self.visibility = visibility }
    fileprivate init(_ visibility: Visibility, for bars: [ToolbarPlacement]) {
        self.visibility = bars.isEmpty || bars.contains(where: { $0 == .automatic || $0 == .windowToolbar || $0 == .navigationBar }) ? visibility : .automatic
        if bars.contains(.tabBar) { tabBar = visibility }
    }"""),
    *(("Sources/SwiftUIWebCore/API/Toolbar.swift",
       f"func {api}(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {{\n"
       "        modifier(_ToolbarVisibilityModifier(visibility: bars.isEmpty || bars.contains(where: { $0 == .automatic || $0 == .windowToolbar || $0 == .navigationBar }) ? visibility : .automatic))",
       f"func {api}(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {{\n"
       "        modifier(_ToolbarVisibilityModifier(visibility, for: bars))") for api in ("toolbar", "toolbarVisibility")),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "runtime.setToolbarVisibility(self, modifier.visibility)",
     "runtime.setToolbarVisibility(self, modifier)"),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "runtime.setToolbarVisibility(self, view.modifier.visibility)",
     "runtime.setToolbarVisibility(self, view.modifier)"),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "func setToolbarVisibility(_ node: ViewNode, _ visibility: Visibility?)",
     "func setToolbarVisibility(_ node: ViewNode, _ modifier: _ToolbarVisibilityModifier?)"),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "if let visibility { toolbarVisibility.append(ToolbarVisibilitySource(node: node, visibility: visibility)) }",
     "if let modifier { toolbarVisibility.append(ToolbarVisibilitySource(node: node, modifier: modifier)) }"),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "struct ToolbarVisibilitySource {\n    weak var node: ViewNode?\n    var visibility: Visibility",
     """\
struct ToolbarVisibilitySource {
    weak var node: ViewNode?
    var modifier: _ToolbarVisibilityModifier
    var visibility: Visibility { modifier.visibility }"""),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "func toolbarBackground(for bar: ToolbarPlacement)",
     "func toolbarBackground(for bar: ToolbarPlacement, in scope: ViewNode? = nil)"),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "            guard source.modifier.bars.contains(where:",
     """\
            if let scope, let node = source.node, !node._vphoneIsInside(scope), !scope._vphoneIsInside(node) { continue }
            guard source.modifier.bars.contains(where:"""),
    ("Sources/SwiftUIWebCore/Runtime/ToolbarNodes.swift", "        return (style, visibility)",
     """\
        if style == nil, visibility != .hidden { style = BarColors.background(bar) }
        return (style, visibility)"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", "runtime.toolbarBackground(for: .navigationBar)",
     "runtime.toolbarBackground(for: .navigationBar, in: self)"),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift",
     "        let band = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bar.height)",
     """\
        let top = min(safeAreaExtension.top, runtime.safeAreaInsets.top)
        let band = CGRect(x: bounds.minX, y: bounds.minY - top, width: bounds.width, height: bar.height + top)"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", "let color = (environment.foregroundColor ?? .primary).resolve",
     "let color = (BarColors.title(large: bar.showsLargeTitle) ?? environment.foregroundColor ?? .primary).resolve"),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", "let tint = (environment.isEnabled ? Color.accentColor.resolve",
     "let tint = (environment.isEnabled ? (environment._tint ?? BarColors.tint ?? Color.accentColor).resolve"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "        let labelWidth = tabs.compactMap",
     """\
        if let selected, runtime.toolbarVisibility.contains(where: { source in
            guard source.modifier.tabBar == .hidden, let node = source.node, node.isMounted else { return false }
            let scope = tabs[selected].node
            return node._vphoneIsInside(scope) || scope._vphoneIsInside(node)
        }) {
            for index in tabs.indices {
                tabs[index].shown = nil
                tabs[index].icon = nil
                tabs[index].badgeLabel = nil
            }
            return (tabs, .zero, selected)
        }
        let labelWidth = tabs.compactMap"""),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "?? PlatformMetrics.tabBarHeight + contentSize.height",
     "?? (plan.bar.isEmpty ? 0 : PlatformMetrics.tabBarHeight) + contentSize.height"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "frame.height - PlatformMetrics.tabBarContentBottomInset",
     "frame.height - (bar.isEmpty ? 0 : PlatformMetrics.tabBarContentBottomInset)"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "    private var enabled: Bool { environment.isEnabled }",
     "    package var isInteractive: Bool { !bottomBar || !bar.isEmpty }\n    private var enabled: Bool { isInteractive && environment.isEnabled }"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "        let barRect = context.absoluteRect(bar)\n        let radius = bar.height / 2",
     "        guard !bar.isEmpty else { return }\n        let barRect = context.absoluteRect(bar)\n        let radius = bar.height / 2"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "        for (spread, alpha) in [(2.0, 0.035), (6.0, 0.025), (11.0, 0.018), (17.0, 0.012)] {",
     """\
        let transparent = BarColors.transparentTabBackground
        let shadows = [(2.0, 0.035), (6.0, 0.025), (11.0, 0.018), (17.0, 0.012)]
        for (spread, alpha) in shadows where !transparent {"""),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "        if let selectedIndex, selectedIndex < tabs.count {\n            let pill = context.absoluteRect",
     "        if !transparent, let selectedIndex, selectedIndex < tabs.count {\n            let pill = context.absoluteRect"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "        let background = runtime.toolbarBackground(for: .tabBar)",
     """\
        let selected = selectedIndex.flatMap { tabs.indices.contains($0) ? tabs[$0].node : nil }
        let background = runtime.toolbarBackground(for: .tabBar, in: selected)"""),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "let tint: Color = selected ? (environment._tint ?? .accentColor) : .primary",
     "let colors = BarColors.tab(selected: selected, tint: environment._tint)"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", "weight: .medium)).foregroundStyle(tint))",
     "weight: .medium)).foregroundStyle(colors.title))"),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", ".foregroundStyle(tint).symbolVariant(.fill)",
     ".foregroundStyle(colors.icon).symbolVariant(.fill)"),
    ("@/UIKitWebCore/Views/UIResponder.swift", """\
open class UIResponderBase {
    public init() {}
""",
     """\
open class UIResponderBase {
    public init() {}
    open func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        fatalError("vphone: \\(type(of: self)) did not handle a change of \\(keyPath ?? "a value")")
    }
"""),
    ("@/UIKitWebCore/Views/UIResponder.swift", "extension UIResponderBase: Hashable {\n", """\
extension UIResponderBase: Hashable, NSObjectProtocol {
    nonisolated public func `self`() -> Self { self }
    nonisolated public func isProxy() -> Bool { false }
    nonisolated public var description: String { String(describing: type(of: self)) }
"""),
    ("@/UIKitWebCore/Controls/UIControl.swift", """\
    #if canImport(ObjectiveC)
    /// The targets""",
     """\
    #if true
    /// The targets"""),
    ("@/UIKitWebCore/Controls/UIControl.swift", "NSStringFromSelector($0.selector)", "$0.selector.name"),
    ("@/UIKitWebCore/Events/UIGestureRecognizer.swift", "    open var cancelsTouchesInView = true\n",
     """\
    open var cancelsTouchesInView = true
    open var requiresExclusiveTouchType = true
"""),
    ("@/UIKitWebCore/Controls/UISearchBar.swift", "        searchTextField.searchBar = self\n",
     "        setContentHuggingPriority(.defaultHigh, for: .vertical)\n        searchTextField.searchBar = self\n"),
    ("@/UIKitWebCore/Controls/UISearchBar.swift", "        if searchBarStyle != .minimal {\n            let band",
     "        if searchBarStyle != .minimal, backgroundImage == nil {\n            let band"),
    ("@/UIKitWebCore/Controls/UISearchBar.swift", "    static let height: CGFloat = 64\n",
     """\
    static let height: CGFloat = 64
    open var enablesReturnKeyAutomatically = false {
        didSet {
        }
    }
    /// Apps set an empty picture to remove the band behind the field.
    open var backgroundImage: UIImage? {
        didSet {
            if let backgroundImage, backgroundImage.size != .zero { _vphoneReport("UISearchBar.backgroundImage", "only an empty picture works") }
            setNeedsDisplay()
        }
    }
"""),
    ("@/UIKitWebCore/Events/UIGestureRecognizer.swift", """\
    #if canImport(ObjectiveC)
    /// The targets""",
     """\
    #if true
    /// The targets"""),
    ("@/UIKitWebCore/Events/UIGestureRecognizer.swift", "            (entry.target.object as? NSObject)?._send(entry.action, passing: self)\n",
     """\
            if let object = entry.target.object { _vphoneDeliver(entry.action, to: object, self) }
"""),
    ("@/UIKitWebCore/Events/UIGestureRecognizer.swift", """\
            #if canImport(ObjectiveC)
            sendTargetActions()""",
     """\
            #if true
            sendTargetActions()"""),
    ("@/UIKitWebCore/Layers/CADisplayLink.swift", """\
    #if canImport(ObjectiveC)
    /// iOS's link""",
     """\
    #if true
    /// iOS's link"""),
    ("@/UIKitWebCore/Layers/CADisplayLink.swift", "(object as? NSObject)?._send(selector, passing: link)",
     "_vphoneDeliver(selector, to: object, link)"),
    ("@/UIKitWebCore/Containers/UINavigationController.swift", """\
        #if canImport(ObjectiveC)
        if let selector""",
     """\
        #if true
        if let selector"""),
    ("@/UIKitWebCore/Containers/UINavigationController.swift", """\
        #if canImport(ObjectiveC)
        return item?""",
     """\
        #if true
        return item?"""),
    ("Sources/SwiftUIWebCore/API/TextField.swift", """\
value: Binding<V>, formatter: Formatter,
                   onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void) where Label == Text {
        self.init(titleKey,""",
     """\
value: Binding<V>, formatter: Formatter,
                   onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void = {}) where Label == Text {
        self.init(titleKey,"""),
    ("Sources/WebCoreData/ManagedObject.swift", "    open class func fetchRequest()",
     "    @_disfavoredOverload open class func fetchRequest()"),
    ("Sources/SwiftDataMacros/ModelMacro.swift", "        var entries: [String] = []\n", r'''        var entries: [String] = []
        var constants: [String] = []
        for member in declaration.memberBlock.members {
            guard let field = member.decl.as(VariableDeclSyntax.self), field.bindingSpecifier.text == "let",
                  !field.modifiers.contains(where: { $0.name.text == "static" }) else { continue }
            let attributes = field.attributes.compactMap { $0.as(AttributeSyntax.self) }
            if attributes.contains(where: { $0.attributeName.trimmedDescription == "Transient" }) { continue }
            let unique = attributes.first { $0.attributeName.trimmedDescription == "Attribute" }?.arguments?.description.contains(".unique") ?? false
            for binding in field.bindings where binding.initializer == nil {
                guard let key = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                      let type = binding.typeAnnotation?.type.trimmedDescription else { continue }
                entries.append("""
                _PersistedProperty(name: "\(key)", kind: .attribute, isUnique: \(unique),
                    read: { ($0 as! \(name)).\(key)._storedValue },
                    write: { model, value, _ in
                        if (model as! \(name)).\(key)._storedValue != value {
                            _vphoneReport("SwiftData", "an immutable attribute cannot change in place")
                        }
                    })._attribute(\(name).self, \\\(name).\(key))
                """)
                constants.append("""
                guard let decoded = \(type)._fromStoredValue(_uninitialized["\(key)"] ?? .null) else {
                    preconditionFailure("SwiftData: cannot restore \(name).\(key)")
                }
                self.\(key) = decoded
                """)
            }
        }
'''),
    ("Sources/SwiftDataMacros/ModelMacro.swift", "            internal init(_uninitialized: Void) {}",
     r'''            internal init(_uninitialized: [String: _StoredValue]) {
                \(raw: constants.joined(separator: "\n"))
            }'''),
    ("Sources/SwiftDataMacros/ModelMacro.swift", "(_uninitialized: ())", "(_uninitialized: values)"),
    ("Sources/SwiftData/SwiftData.swift", "extension URL: _PersistableValue {\n",
     """\
extension UUID: _PersistableValue {
    public var _storedValue: _StoredValue { .string(uuidString) }
    public static func _fromStoredValue(_ value: _StoredValue) -> UUID? { if case .string(let s) = value { return UUID(uuidString: s) }; return nil }
}
extension URL: _PersistableValue {
"""),
    ("Sources/SwiftUIWebCore/API/Publishers.swift", "{ MainActor.assumeIsolated { held._subscribe(action) } }",
     "{ held._subscribe(action) }"),
    ("@/UIKitWebCore/App/UIScene.swift", """\
#if os(WASI)
import WebFoundation
#else
import Foundation
#endif
""",
     "import WebFoundation\n"),
    ("@/UIKitWebCore/App/UIKitScene.swift", """\
            lastHostFrame = hostFrame
        }
""",
     """\
            lastHostFrame = hostFrame
        }
        // Hosts nested in each other each name a frame of their own; the outer call advances for all.
        guard !advancingTimers else { return true }
        advancingTimers = true
        defer { advancingTimers = false }
"""),
    ("@/UIKitWebCore/App/UIKitScene.swift", "    private var lastHostFrame: AnyHashable?\n",
     """\
    private var lastHostFrame: AnyHashable?
    private var advancingTimers = false
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", "        guard let view = entry.view else {\n",
     "        guard let view = entry.view.map(_vphoneScreen) else {\n"),
    ("Sources/SwiftUIWebCore/API/Presentation.swift",
     "        let content = AnyView(_AlertContent(title: title, message: AnyView(message()), actions: AnyView(actions())))",
     """\
        let buttons = A.self == EmptyView.self ? AnyView(Button("OK") {}) : AnyView(actions())
        let content = AnyView(_AlertContent(title: title, message: AnyView(message()), actions: buttons))"""),
    ("Sources/SwiftUIWebCore/Runtime/PresentationNodes.swift",
     "            let fill = dialog ? m.dialogGlassFill : (m.alertFill ?? m.presentationGlassFill)",
     """\
            let alert = environment._isDark ? environment._groupedCard : (m.alertFill ?? m.presentationGlassFill)
            let fill = dialog ? m.dialogGlassFill : alert"""),
    ("Sources/SwiftUIWebCore/Runtime/PresentationNodes.swift", "presented.update(view: modifier.content.make())",
     "presented.update(view: content())"),
    ("Sources/SwiftUIWebCore/Runtime/PresentationNodes.swift", "kind: modifier.kind, view: modifier.content.make(), environment",
     "kind: modifier.kind, view: content(), environment"),
    ("Sources/SwiftUIWebCore/Runtime/PresentationNodes.swift", "    private func sync() {\n        if modifier.presented {\n",
     """\
    private func content() -> AnyView {
        switch modifier.kind {
        case .sheet, .popover: return _vphoneScreen(modifier.content.make())
        default: return modifier.content.make()
        }
    }

    private func sync() {
        if modifier.presented {
"""),
    # Views at the same depth updated in a dictionary's order, which changes between runs.
    ("Sources/SwiftUIWebCore/Runtime/Runtime.swift", "            let batch = dirty.values.sorted { $0.depth < $1.depth }\n",
     """\
            let batch = dirty.values.sorted { ($0.depth, $0.serial) < ($1.depth, $1.serial) }
"""),
    ("Sources/SwiftUIWebCore/Runtime/ViewNode.swift", "    package let depth: Int\n",
     """\
    package let depth: Int
    /// The order in which nodes were made.
    package let serial: Int = { lastSerial += 1; return lastSerial }()
    private static var lastSerial = 0
"""),
    # A covered navigation screen disappears. Apple tells the path's observers first, then the new screen, and the old one after the slide.
    ("Sources/SwiftUIWebCore/Runtime/LifecycleNodes.swift", """\
        if let appear = context.view.modifier.appear {
            runtime.scheduler.enqueue { appear.run() }
        }
    }
""",
     """\
        if let appear = context.view.modifier.appear {
            runtime.scheduler.enqueueAppearance(of: self) { appear.run() }
        }
    }

    package var covered = 0
    package func screenDidChange(hidden: Bool) {
        if let action = hidden ? view.modifier.disappear : view.modifier.appear {
            runtime.scheduler.enqueueAppearance(of: self) { action.run() }
        }
    }
"""),
    ("Sources/SwiftUIWebCore/Runtime/LifecycleNodes.swift", """\
        if let disappear = view.modifier.disappear {
            runtime.scheduler.enqueue { disappear.run() }
""",
     """\
        if covered == 0, let disappear = view.modifier.disappear {
            runtime.scheduler.enqueueAppearance(of: self) { disappear.run() }
"""),
    ("Sources/SwiftUIWebCore/Runtime/LifecycleNodes.swift", """\
TypedNode<ModifiedContent<Content, _AppearanceActionModifier>> {
""",
     """\
TypedNode<ModifiedContent<Content, _AppearanceActionModifier>>, _VphoneAppearing {
"""),
    ("Sources/SwiftUIWebCore/Runtime/LifecycleNodes.swift", """\
TypedNode<ModifiedContent<Content, _TaskModifier>> {
""",
     """\
TypedNode<ModifiedContent<Content, _TaskModifier>>, _VphoneAppearing {
"""),
    ("Sources/SwiftUIWebCore/Runtime/LifecycleNodes.swift", """\
        runtime.scheduler.enqueue { [weak self] in
            guard let self, self.task == nil else { return }
            self.task = Task(priority: modifier.priority) { @MainActor in await modifier.action.run() }
        }
    }
""",
     """\
        runtime.scheduler.enqueueAppearance(of: self) { [weak self] in
            guard let self, self.task == nil, self.covered == 0, self.isMounted else { return }
            self.task = Task(priority: modifier.priority) { @MainActor in await modifier.action.run() }
        }
    }

    package var covered = 0
    package func screenDidChange(hidden: Bool) {
        task?.cancel()
        task = nil
        if !hidden { start() }
    }
"""),
    ("Sources/SwiftUIWebCore/Runtime/Runtime.swift", """\
    package func flush() {
        guard hasPendingWork else { return }
        flushCount += 1
""",
     """\
    /// While a navigation stack changes screens, what their views do as they appear or disappear.
    package var appearances: [(node: ViewNode, action: @MainActor () -> Void)]?

    package func enqueueAppearance(of node: ViewNode, _ action: @escaping @MainActor () -> Void) {
        if appearances == nil { enqueue(action) } else { appearances?.append((node, action)) }
    }

    package func flush() {
        guard hasPendingWork else { return }
        flushCount += 1
"""),
    ("Sources/SwiftUIWebCore/API/PaintModifiers.swift", "        modifier(_BackgroundModifier(background: FillShapeView(shape: Rectangle(), style: style, fillStyle: FillStyle(), background: EmptyView()), alignment: .center))\n",
     """\
        modifier(_BackgroundModifier(background: FillShapeView(shape: Rectangle(), style: style, fillStyle: FillStyle(), background: EmptyView())
            .ignoresSafeArea(edges: edges), alignment: .center))
"""),
    ("Sources/SwiftUIWebCore/API/PaintModifiers.swift", "        modifier(_OverlayModifier(overlay: FillShapeView(shape: Rectangle(), style: style, fillStyle: FillStyle(), background: EmptyView()), alignment: .center))\n",
     """\
        modifier(_OverlayModifier(overlay: FillShapeView(shape: Rectangle(), style: style, fillStyle: FillStyle(), background: EmptyView())
            .ignoresSafeArea(edges: edges), alignment: .center))
"""),
    ("Sources/SwiftUIWebCore/API/ScrollView.swift", "    public var showsIndicators: Bool\n", """\
    public var showsIndicators: Bool
    package private(set) var isList = false

    package init(list: Bool, @ViewBuilder content: () -> Content) {
        self.init(.vertical, content: content)
        isList = list
    }
"""),
    ("Sources/SwiftUIWebCore/API/List.swift", "        ScrollView(.vertical) {", "        ScrollView(list: true) {"),
    ("Sources/SwiftUIWebCore/Runtime/ScrollNodes.swift", "    package private(set) var contentInsets = EdgeInsets()\n", """\
    package private(set) var contentInsets = EdgeInsets()

    private var resolvedInsets: EdgeInsets {
        var overlap = safeAreaOverlap
        if view.isList, environment.platformProfile.isIOS, environment._navigationBarOverhang > 0 {
            overlap.top = max(overlap.top, platformSafeAreaOverlap.top)
        }
        return overlap + environment._contentMargins.content
    }
"""),
    ("Sources/SwiftUIWebCore/Runtime/ScrollNodes.swift", "let insets = safeAreaOverlap + environment._contentMargins.content",
     "let insets = resolvedInsets"),
    ("Sources/SwiftUIWebCore/Runtime/ScrollNodes.swift", "contentInsets = safeAreaOverlap + environment._contentMargins.content",
     "contentInsets = resolvedInsets"),
    ("Sources/SwiftUIWebCore/Runtime/ScrollNodes.swift", "            let overhang = environment._navigationBarOverhang\n",
     """\
            if environment.platformProfile.isIOS, axes.contains(.vertical), safeAreaExtension.bottom <= runtime.safeAreaInsets.bottom {
                bounds.size.height += safeAreaExtension.bottom
            }
            let overhang = environment._navigationBarOverhang
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
                             into list: inout DisplayList, context: PaintContext) {
        let bounds = absoluteBounds(context)
        if shift != 0 {
""",
     """\
                             into list: inout DisplayList, context: PaintContext) {
        let reach = safeAreaExtension
        let bounds = context.absoluteRect(CGRect(x: 0, y: -reach.top, width: presentedFrame.width,
                                                 height: presentedFrame.height + reach.top + reach.bottom))
        if shift != 0 {
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
            return EdgeInsets(top: bar.height, leading: 0, bottom: 0, trailing: 0)
        }
        return EdgeInsets()
    }
""",
     """\
            return EdgeInsets(top: bar.height, leading: 0, bottom: index == screens.count - 1 ? lowerBand : 0, trailing: 0)
        }
        return EdgeInsets()
    }
    /// The height of the search field and bottom toolbar under the top screen.
    private var lowerBand: CGFloat = 0
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
            if placed.isEmpty { placed = [] }
""",
     """\
            lowerBand = (chrome?.bottom ?? 0) + bottomBand
            if placed.isEmpty { placed = [] }
"""),
    ("Sources/SwiftUIWebCore/Runtime/TabViewNodes.swift", """\
    /// The red capsule behind a badge's text""",
     """\
    /// The bar takes its presses from content that reaches under it.
    override package func capturesHit(at point: CGPoint) -> Bool {
        tabs.contains { $0.segment.contains(point) }
    }

    /// The bar's region is unsafe for the selected tab, so its background continues under the bar.
    override package func providedSafeAreaInsets(for child: ViewNode) -> EdgeInsets {
        guard bottomBar, !bar.isEmpty, let selectedIndex, selectedIndex < tabs.count, tabs[selectedIndex].node === child else { return EdgeInsets() }
        return EdgeInsets(top: 0, leading: 0, bottom: PlatformMetrics.tabBarContentBottomInset, trailing: 0)
    }

    /// The red capsule behind a badge's text"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
        let count = groups.count
        let retired = body()
        let after = groups.last ?? []
""",
     """\
        let count = groups.count
        let previous = entries, scheduler = runtime.scheduler, outer = scheduler.appearances
        scheduler.appearances = []
        var retired = body()
        var covering: ViewNode?
        let changed = previous.count != entries.count || zip(previous, entries).contains { $0 !== $1 }
        if changed {
            finishSlide()
            for entry in retired where entry !== previous.last { entry.node?.unmount() }
            retired = retired.filter { $0 === previous.last }
            if entries.last !== previous.last {
                if entries.last == nil || previous.contains(where: { $0 === entries.last }) { (entries.last?.node ?? root)?._vphoneCover(false) }
                if retired.isEmpty { covering = previous.last?.node ?? root }
            }
        }
        let collected = scheduler.appearances ?? []
        scheduler.appearances = outer
        let top = entries.last?.node
        let first = collected.filter { item in top.map(item.node._vphoneIsInside) ?? false }
        let rest = collected.filter { item in !(top.map(item.node._vphoneIsInside) ?? false) }
        if !changed || popping {
            for item in collected { scheduler.enqueueAppearance(of: item.node, item.action) }
        } else if !collected.isEmpty {
            scheduler.enqueue { for item in first + rest { scheduler.enqueue(item.action) } }
        }
        defer { if let covering { if slide == nil { covering._vphoneCover(true) } else { self.covering = covering } } }
        let after = groups.last ?? []
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
    private func beginSlide(push: Bool,""",
     """\
    /// The screen that a push covers once its slide ends.
    private var covering: ViewNode?
    /// Whether the person or `dismiss` is going back, which Apple tells the screens before the path's observers.
    private var popping = false

    private func beginSlide(push: Bool,"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
        for entry in slide.leaving { entry.node?.unmount() }
        runtime.requestRepaint()
""",
     """\
        for entry in slide.leaving { entry.node?.unmount() }
        covering?._vphoneCover(true)
        covering = nil
        runtime.requestRepaint()
"""),
    ("Sources/SwiftUIWebCore/Runtime/NavigationNodes.swift", """\
            rootBack()
            return true
        }
        switch top.kind {
""",
     """\
            rootBack()
            return true
        }
        popping = true
        defer { popping = false }
        switch top.kind {
"""),
    ("Sources/SwiftUIWebCore/API/ObservableObject.swift", "object.objectWillChange.subscribe { [weak node]",
     "_vphoneObserve(object) { [weak node]"),
]
PRODUCT = "VphoneFrameworks"
TARGET = """
package.targets.append(.target(name: "VphoneFrameworks", dependencies: [
    "SwiftUI", "SDWebImage", "SDWebImageSwiftUI", "SwiftUIWebCore", "Charts", "MapKit", "SceneKit", "SpriteKit", "ARKit", "AVFoundation", "AVFAudio", "AVKit",
    "Speech", "SwiftData", "WebCoreData", "CryptoKit", "CoreHaptics", "WidgetKit", "EventKit", "EventKitUI", "Intents",
    "IntentsUI", "Contacts", "ContactsUI", "CoreTransferable", "ActivityKit", "BackgroundTasks", "Translation",
    "_Translation_SwiftUI", "TipKit", "JavaScriptCore", "CloudKit", "Photos", "PhotosUI", "AuthenticationServices",
    "CoreMotion", "AudioToolbox", "PDFKit", "CoreSpotlight", "NaturalLanguage", "FoundationModels", "QuickLook",
    "LinkPresentation", "WeatherKit", "MediaPlayer", "CoreTelephony", "WatchConnectivity", "PencilKit", "SQLite3", "GameKit",
    "HealthKit", "StoreKit", "AppIntents", "WebKit", "CoreLocation",
    .product(name: "UserNotifications", package: "UIKitWeb"), .product(name: "WebCombine", package: "WebGraphics"),
    .product(name: "WebImageIO", package: "WebGraphics"), .product(name: "WebImageDestination", package: "WebGraphics"),
    .product(name: "WebFoundationFormats", package: "WebGraphics"), .product(name: "WebCoreImage", package: "WebGraphics"),
    .product(name: "WebSIMD", package: "WebGraphics"), .product(name: "WebGraphicsCairo", package: "WebGraphics"),
], path: "VphoneFrameworks"))
package.products.append(.library(name: "VphoneFrameworks", type: .dynamic, targets: ["VphoneFrameworks"]))
"""


def install(src):
    """Apply every edit, or change nothing if one doesn't fit."""
    texts = {}
    for name, old, new in EDITS:
        path = src / name.replace("@", UIKIT, 1)
        text = texts.get(path) or path.read_text()
        if text.count(old) != 1:
            raise ValueError(f"{path.relative_to(src)} needs exactly one {old.strip()!r}. Update the engine pin and patches.py together")
        texts[path] = text.replace(old, new)
    for name, places in ENGINE.items():
        path = src / name
        texts[path] = insert(texts.get(path) or path.read_text(), places, name)
    markdown = MARKDOWN.read_text()
    texts[src / INLINE] += "\nextension _InlineMarkdown {\n" + markdown[markdown.index("    private static func entity("):]
    link = src / UIKIT / "UIKitWebCore/Layers/CADisplayLink.swift"
    texts[link] = "import WebFoundation\n" + texts[link]
    for path, text in texts.items():
        path.write_text(text)
    # SwiftUI, Core Data, packages and the app share the default host's Combine, so an object of one works in the others.
    # Some packages name the lock that the engine's Combine exports.
    (src / COMBINE / "Lock.swift").rename(src / "Packages/Shadows/Sources/Combine/Lock.swift")
    for path in (src / COMBINE).glob("*.swift"):
        path.unlink()
    for path in sorted((HERE.parent / "Combine").glob("*.swift")):
        (src / COMBINE / path.name).write_text(re.sub(r"\bCombine\.", "WebCombine.", path.read_text()))
    for name, folder in FILES.items():
        text = (HERE / "additions" / name).read_text()
        if name == "Strings.swift":
            text = string_tables() + text
        if name == "Text.swift":
            text += text_tables()
        (src / folder / f"Vphone{name}").write_text(text)
    with (src / "Package.swift").open("a") as manifest:
        manifest.write(TARGET)
    shutil.copy(FONT / "Inter.woff2", src)
    (src / PRODUCT).mkdir()
    (src / PRODUCT / "Frameworks.swift").write_text("import SwiftUI\n")


def string_tables():
    """The default host's lookup and plural rules, under names that don't clash with this engine's."""
    text = STRINGS.read_text().partition("\nextension Text {")[0] + "\n"
    text = re.sub(r"(?ms)^public struct LocalizedStringResource.*?^}\n|^extension String \{.*?^}\n", "", text)
    text = re.sub(r"(?ms)^private func reportResource.*?^}\n", "private func reportResource(_ problem: String) { print(\"vphone:\", problem) }\n", text)
    text = text.replace("@_exported import Foundation\n", "import Foundation\n").replace("@_spi(Resources) import SwiftUI\n", "")
    return SPECIFIER.read_text() + "\n" + text.replace("LocalizedStringKey", "_VphoneKey")


def text_tables():
    """The numbers that text.py reads, as constants, so that an app has nothing to parse when it starts."""
    def numbers(values):
        return f"[{', '.join(map(str, values))}]"

    def points(values):
        return numbers(f"({place}, {value})" for place, value in (values.items() if isinstance(values, dict) else values))

    def font(name, data):
        cuts = ", ".join(
            "[" + ", ".join(f"Cut(weight: {weight}, advances: {numbers(advances)})" for weight, advances in data[key].items()) + "]"
            for key in ("advances", "large") if key in data)
        return (f"    static let {name} = OpenFont(em: {data['em']}, chars: {numbers(map(ord, data['chars']))}, "
                f"first: {numbers(data['first'])}, second: {numbers(data['second'])}, "
                f"pairs: {numbers(value for row in data['pairs'] for value in row)}, columns: {len(data['pairs'][0])}, cuts: [{cuts}])\n")

    def correction(name, data):
        return (f"    static let {name} = Correction(scale: {points(data['scale'])}, spacing: {points(data['spacing'])}, "
                f"digit: {points(data['digit'])}, space: {data['space']})\n")

    fit = json.loads((FONT / "fitted.json").read_text())
    rounded = fit["designs"]["rounded"]
    pitch = ", ".join(f'"{style}": ({PHONE_TYPE[style][0]}, {value})' for style, value in fonts.PITCH.items())
    return (
        "\nenum Fit {\n" + font("inter", json.loads((FONT / fonts.INTER).read_text())) + font("serif", json.loads((FONT / fonts.SERIF).read_text()))
        + correction("defaultFit", fit["default"]) + correction("serifFit", fit["serif"])
        + f"    static let rounded = (scale: {rounded['scale']}, spacing: {rounded['spacing']}, digit: {rounded['digit']})\n"
        f"    static let italic = {fit['designs']['italic']['spacing']}, monospaced = {fit['monospaced']}\n"
        f"    static let cut: [(Double, Double)] = {points(fonts.CUT)}, emoji: [(Double, Double)] = {points(fit['emoji'])}\n"
        f"    static let scripts: [String: Double] = [{', '.join(f'{json.dumps(name)}: {ems}' for name, ems in fit['scripts'].items())}]\n"
        f"    static let ranges: [(String, UInt32, UInt32)] = [{', '.join(f'({json.dumps(name)}, {low}, {high})' for name, low, high in fonts.SCRIPTS)}]\n"
        f"    static let ratio: CGFloat = {fonts.RATIO}, ascent: CGFloat = {fonts.ASCENT}, short: CGFloat = {fonts.SHORT}\n"
        f"    static let pitch: [String: (CGFloat, CGFloat)] = [{pitch}]\n}}\n")


def inputs():
    """Everything that decides the patched source."""
    folders = (HERE / "additions", HERE.parent / "Combine")
    return [Path(__file__), HERE / "reports.py", HERE / "symbols.py", HERE.parent / "icons.py", HERE.parent / "icons/icons.json",
            HERE.parent / "icons/LICENSE.txt", STRINGS, MARKDOWN, SPECIFIER, FONT / "Inter.woff2", text_tables(), *(path for folder in folders for path in sorted(folder.glob("*.swift")))]

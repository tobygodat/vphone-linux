import Foundation
import XCTest

/// What finds elements by their kind: the app, an element or a query.
public protocol XCUIElementTypeQueryProvider {
    func descendants(matching type: XCUIElement.ElementType) -> XCUIElementQuery
}

extension XCUIElementTypeQueryProvider {
    public var otherElements: XCUIElementQuery { descendants(matching: .other) }
    public var groups: XCUIElementQuery { descendants(matching: .group) }
    public var windows: XCUIElementQuery { descendants(matching: .window) }
    public var sheets: XCUIElementQuery { descendants(matching: .sheet) }
    public var drawers: XCUIElementQuery { descendants(matching: .drawer) }
    public var alerts: XCUIElementQuery { descendants(matching: .alert) }
    public var dialogs: XCUIElementQuery { descendants(matching: .dialog) }
    public var buttons: XCUIElementQuery { descendants(matching: .button) }
    public var radioButtons: XCUIElementQuery { descendants(matching: .radioButton) }
    public var radioGroups: XCUIElementQuery { descendants(matching: .radioGroup) }
    public var checkBoxes: XCUIElementQuery { descendants(matching: .checkBox) }
    public var disclosureTriangles: XCUIElementQuery { descendants(matching: .disclosureTriangle) }
    public var popUpButtons: XCUIElementQuery { descendants(matching: .popUpButton) }
    public var comboBoxes: XCUIElementQuery { descendants(matching: .comboBox) }
    public var menuButtons: XCUIElementQuery { descendants(matching: .menuButton) }
    public var toolbarButtons: XCUIElementQuery { descendants(matching: .toolbarButton) }
    public var popovers: XCUIElementQuery { descendants(matching: .popover) }
    public var keyboards: XCUIElementQuery { descendants(matching: .keyboard) }
    public var keys: XCUIElementQuery { descendants(matching: .key) }
    public var navigationBars: XCUIElementQuery { descendants(matching: .navigationBar) }
    public var tabBars: XCUIElementQuery { descendants(matching: .tabBar) }
    public var tabGroups: XCUIElementQuery { descendants(matching: .tabGroup) }
    public var toolbars: XCUIElementQuery { descendants(matching: .toolbar) }
    public var statusBars: XCUIElementQuery { descendants(matching: .statusBar) }
    public var tables: XCUIElementQuery { descendants(matching: .table) }
    public var tableRows: XCUIElementQuery { descendants(matching: .tableRow) }
    public var tableColumns: XCUIElementQuery { descendants(matching: .tableColumn) }
    public var outlines: XCUIElementQuery { descendants(matching: .outline) }
    public var outlineRows: XCUIElementQuery { descendants(matching: .outlineRow) }
    public var browsers: XCUIElementQuery { descendants(matching: .browser) }
    public var collectionViews: XCUIElementQuery { descendants(matching: .collectionView) }
    public var sliders: XCUIElementQuery { descendants(matching: .slider) }
    public var pageIndicators: XCUIElementQuery { descendants(matching: .pageIndicator) }
    public var progressIndicators: XCUIElementQuery { descendants(matching: .progressIndicator) }
    public var activityIndicators: XCUIElementQuery { descendants(matching: .activityIndicator) }
    public var segmentedControls: XCUIElementQuery { descendants(matching: .segmentedControl) }
    public var pickers: XCUIElementQuery { descendants(matching: .picker) }
    public var pickerWheels: XCUIElementQuery { descendants(matching: .pickerWheel) }
    public var switches: XCUIElementQuery { descendants(matching: .switch) }
    public var toggles: XCUIElementQuery { descendants(matching: .toggle) }
    public var links: XCUIElementQuery { descendants(matching: .link) }
    public var images: XCUIElementQuery { descendants(matching: .image) }
    public var icons: XCUIElementQuery { descendants(matching: .icon) }
    public var searchFields: XCUIElementQuery { descendants(matching: .searchField) }
    public var scrollViews: XCUIElementQuery { descendants(matching: .scrollView) }
    public var scrollBars: XCUIElementQuery { descendants(matching: .scrollBar) }
    public var staticTexts: XCUIElementQuery { descendants(matching: .staticText) }
    public var textFields: XCUIElementQuery { descendants(matching: .textField) }
    public var secureTextFields: XCUIElementQuery { descendants(matching: .secureTextField) }
    public var datePickers: XCUIElementQuery { descendants(matching: .datePicker) }
    public var textViews: XCUIElementQuery { descendants(matching: .textView) }
    public var menus: XCUIElementQuery { descendants(matching: .menu) }
    public var menuItems: XCUIElementQuery { descendants(matching: .menuItem) }
    public var menuBars: XCUIElementQuery { descendants(matching: .menuBar) }
    public var menuBarItems: XCUIElementQuery { descendants(matching: .menuBarItem) }
    public var maps: XCUIElementQuery { descendants(matching: .map) }
    public var webViews: XCUIElementQuery { descendants(matching: .webView) }
    public var incrementArrows: XCUIElementQuery { descendants(matching: .incrementArrow) }
    public var decrementArrows: XCUIElementQuery { descendants(matching: .decrementArrow) }
    public var timelines: XCUIElementQuery { descendants(matching: .timeline) }
    public var ratingIndicators: XCUIElementQuery { descendants(matching: .ratingIndicator) }
    public var valueIndicators: XCUIElementQuery { descendants(matching: .valueIndicator) }
    public var splitGroups: XCUIElementQuery { descendants(matching: .splitGroup) }
    public var splitters: XCUIElementQuery { descendants(matching: .splitter) }
    public var relevanceIndicators: XCUIElementQuery { descendants(matching: .relevanceIndicator) }
    public var colorWells: XCUIElementQuery { descendants(matching: .colorWell) }
    public var helpTags: XCUIElementQuery { descendants(matching: .helpTag) }
    public var mattes: XCUIElementQuery { descendants(matching: .matte) }
    public var dockItems: XCUIElementQuery { descendants(matching: .dockItem) }
    public var rulers: XCUIElementQuery { descendants(matching: .ruler) }
    public var rulerMarkers: XCUIElementQuery { descendants(matching: .rulerMarker) }
    public var grids: XCUIElementQuery { descendants(matching: .grid) }
    public var levelIndicators: XCUIElementQuery { descendants(matching: .levelIndicator) }
    public var cells: XCUIElementQuery { descendants(matching: .cell) }
    public var layoutAreas: XCUIElementQuery { descendants(matching: .layoutArea) }
    public var layoutItems: XCUIElementQuery { descendants(matching: .layoutItem) }
    public var handles: XCUIElementQuery { descendants(matching: .handle) }
    public var steppers: XCUIElementQuery { descendants(matching: .stepper) }
    public var tabs: XCUIElementQuery { descendants(matching: .tab) }
    public var touchBars: XCUIElementQuery { descendants(matching: .touchBar) }
    public var statusItems: XCUIElementQuery { descendants(matching: .statusItem) }
}

extension XCUIElement {
    public enum ElementType: UInt, Sendable {
        case any = 0, other, application, group, window, sheet, drawer, alert, dialog, button, radioButton, radioGroup, checkBox
        case disclosureTriangle, popUpButton, comboBox, menuButton, toolbarButton, popover, keyboard, key, navigationBar, tabBar, tabGroup
        case toolbar, statusBar, table, tableRow, tableColumn, outline, outlineRow, browser, collectionView, slider, pageIndicator
        case progressIndicator, activityIndicator, segmentedControl, picker, pickerWheel, `switch`, toggle, link, image, icon, searchField
        case scrollView, scrollBar, staticText, textField, secureTextField, datePicker, textView, menu, menuItem, menuBar, menuBarItem
        case map, webView, incrementArrow, decrementArrow, timeline, ratingIndicator, valueIndicator, splitGroup, splitter
        case relevanceIndicator, colorWell, helpTag, matte, dockItem, ruler, rulerMarker, grid, levelIndicator, cell, layoutArea
        case layoutItem, handle, stepper, tab, touchBar, statusItem

        /// Its name in messages, such as "Button".
        var name: String { self == .any ? "Element" : "\(self)".prefix(1).uppercased() + "\(self)".dropFirst() }
    }
}

/// One element of a screen.
struct Found {
    var type: XCUIElement.ElementType
    var identifier: String
    var label: String
    var title: String
    var value: String?
    var placeholder: String?
    var isEnabled: Bool
    var isSelected: Bool
    var hasKeyboard: Bool
    var isHittable: Bool
    var frame: CGRect
    /// The screen under an alert, a sheet or a cover. A snapshot leaves it out.
    var isCovered = false
    /// The place after its last descendant.
    var end = 0
    var parent: Int?

    /// By the names that a predicate reads.
    var attributes: [String: Any] {
        var all: [String: Any] = ["elementType": type.rawValue, "identifier": identifier, "label": label, "title": title, "isEnabled": isEnabled, "enabled": isEnabled,
                                  "isSelected": isSelected, "selected": isSelected, "hasFocus": false, "hasKeyboardFocus": hasKeyboard,
                                  "isHittable": isHittable, "hittable": isHittable, "exists": true]
        all["value"] = value
        all["placeholderValue"] = placeholder
        return all
    }
    func isNamed(_ name: String) -> Bool { [identifier, label, title, value, placeholder].contains(name) }
}

/// The elements of one screen, each before its descendants.
struct Screen {
    var number = 0
    var all: [Found] = []

    init(_ json: [String: Any]) {
        number = json["screen"] as? Int ?? 0
        if let tree = json["tree"] as? [String: Any] { add(tree, in: nil) }
    }

    private mutating func add(_ json: [String: Any], in parent: Int?) {
        func text(_ key: String) -> String? { json[key] as? String }
        func flag(_ key: String, _ usual: Bool = false) -> Bool { json[key] as? Bool ?? usual }
        let frame = (json["frame"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
        let place = all.count
        all.append(Found(type: (json["type"] as? Int).flatMap { .init(rawValue: UInt($0)) } ?? .other, identifier: text("identifier") ?? "", label: text("label") ?? "",
                         title: text("title") ?? "", value: text("value"), placeholder: text("placeholder"), isEnabled: flag("enabled", true),
                         isSelected: flag("selected"), hasKeyboard: flag("focus"), isHittable: flag("hittable"),
                         frame: frame.count == 4 ? CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]) : .zero, isCovered: flag("covered"), parent: parent))
        for child in json["children"] as? [[String: Any]] ?? [] { add(child, in: place) }
        all[place].end = all.count
    }

    func descendants(of place: Int) -> Range<Int> { place + 1..<all[place].end }
}

public protocol XCUIElementAttributes {
    var identifier: String { get }
    var frame: CGRect { get }
    var value: Any? { get }
    var title: String { get }
    var label: String { get }
    var elementType: XCUIElement.ElementType { get }
    var isEnabled: Bool { get }
    var placeholderValue: String? { get }
    var isSelected: Bool { get }
    var hasFocus: Bool { get }
}
public protocol XCUIElementSnapshot: XCUIElementAttributes {
    var children: [any XCUIElementSnapshot] { get }
}

struct Snapshot: XCUIElementSnapshot {
    let screen: Screen, place: Int
    private var one: Found { screen.all[place] }
    var identifier: String { one.identifier }
    var frame: CGRect { one.frame }
    var value: Any? { one.value }
    var title: String { one.title }
    var label: String { one.label }
    var elementType: XCUIElement.ElementType { one.type }
    var isEnabled: Bool { one.isEnabled }
    var placeholderValue: String? { one.placeholder }
    var isSelected: Bool { one.isSelected }
    var hasFocus: Bool { false }
    var children: [any XCUIElementSnapshot] { screen.descendants(of: place).filter { screen.all[$0].parent == place && !screen.all[$0].isCovered }.map { Snapshot(screen: screen, place: $0) } }
}

/// The places of what matches, in the order of the screen.
typealias Search = (Screen) -> [Int]

public class XCUIElementQuery: XCUIElementTypeQueryProvider, CustomStringConvertible, @unchecked Sendable {
    let app: XCUIApplication, type: XCUIElement.ElementType, search: Search
    /// How a message names an element of it.
    let named: String

    init(_ app: XCUIApplication, _ type: XCUIElement.ElementType, _ named: String, _ search: @escaping Search) {
        (self.app, self.type, self.named, self.search) = (app, type, named, search)
    }

    private func filtered(_ named: String, _ keeps: @escaping (Screen, Int) -> Bool) -> XCUIElementQuery {
        XCUIElementQuery(app, type, named) { [search] screen in search(screen).filter { keeps(screen, $0) } }
    }
    private func element(_ named: String, _ search: @escaping Search) -> XCUIElement { XCUIElement(app, type, named, search) }

    public var element: XCUIElement { element(named, search) }
    public var firstMatch: XCUIElement { element("First Match of \(named)") { [search] in Array(search($0).prefix(1)) } }
    public func element(boundBy index: Int) -> XCUIElement {
        element("\(named) (Element at index \(index))") { [search] screen in
            let all = search(screen), place = index < 0 ? all.count + index : index
            return all.indices.contains(place) ? [all[place]] : []
        }
    }
    @available(*, deprecated, renamed: "element(boundBy:)") public func element(at index: Int) -> XCUIElement { element(boundBy: index) }
    public func element(matching predicate: NSPredicate) -> XCUIElement { matching(predicate).element }
    public func element(matching type: XCUIElement.ElementType, identifier: String?) -> XCUIElement { matching(type, identifier: identifier).element }
    public subscript(key: String) -> XCUIElement { matching(identifier: key).element }

    public var count: Int { app.look().map { search($0).count } ?? 0 }
    public var allElementsBoundByIndex: [XCUIElement] { (0..<count).map(element(boundBy:)) }
    @available(*, deprecated) public var allElementsBoundByAccessibilityElement: [XCUIElement] { allElementsBoundByIndex }

    public func descendants(matching type: XCUIElement.ElementType) -> XCUIElementQuery {
        XCUIElementQuery(app, type, type.name) { [search] screen in
            var seen = -1, found: [Int] = []
            for place in search(screen) {
                for inside in screen.descendants(of: place) where inside > seen {
                    seen = inside
                    if type == .any || screen.all[inside].type == type { found.append(inside) }
                }
            }
            return found
        }
    }
    public func children(matching type: XCUIElement.ElementType) -> XCUIElementQuery {
        XCUIElementQuery(app, type, type.name) { [search] screen in
            search(screen).flatMap { place in screen.descendants(of: place).filter { screen.all[$0].parent == place && (type == .any || screen.all[$0].type == type) } }
        }
    }
    public func matching(identifier: String) -> XCUIElementQuery {
        filtered("\"\(identifier)\" \(type.name)") { $0.all[$1].isNamed(identifier) }
    }
    public func matching(_ type: XCUIElement.ElementType, identifier: String?) -> XCUIElementQuery {
        let kinds = XCUIElementQuery(app, type, type.name) { [search] screen in search(screen).filter { type == .any || screen.all[$0].type == type } }
        return identifier.map(kinds.matching(identifier:)) ?? kinds
    }
    public func matching(_ predicate: NSPredicate) -> XCUIElementQuery {
        filtered("\(named) matching a predicate") { predicate.evaluate(with: $0.all[$1].attributes) }
    }
    public func containing(_ predicate: NSPredicate) -> XCUIElementQuery {
        filtered("\(named) containing a match of a predicate") { screen, place in
            screen.descendants(of: place).contains { predicate.evaluate(with: screen.all[$0].attributes) }
        }
    }
    public func containing(_ type: XCUIElement.ElementType, identifier: String?) -> XCUIElementQuery {
        filtered("\(named) containing \(identifier.map { "\"\($0)\" " } ?? "")\(type.name)") { screen, place in
            screen.descendants(of: place).contains {
                (type == .any || screen.all[$0].type == type) && (identifier.map(screen.all[$0].isNamed) ?? true)
            }
        }
    }
    public var description: String { "Query for \(named)" }
    public var debugDescription: String {
        guard let screen = app.look() else { return description }
        return ([description] + search(screen).map { screen.line($0, 1) }).joined(separator: "\n")
    }
}

extension XCUIElementQuery {
    public var includesNonModalElements: Void { unsupported("XCUIElementQuery.includesNonModalElements") }
}

extension Screen {
    func line(_ place: Int, _ depth: Int) -> String {
        let one = all[place], frame = one.frame
        var parts = ["\(one.type.name), {{\(frame.minX), \(frame.minY)}, {\(frame.width), \(frame.height)}}"]
        for (key, text) in [("identifier", one.identifier), ("label", one.label), ("title", one.title), ("placeholderValue", one.placeholder ?? "")] where !text.isEmpty {
            parts.append("\(key): '\(text)'")
        }
        if let value = one.value { parts.append("value: \(value)") }
        for (word, isTrue) in [("Disabled", !one.isEnabled), ("Selected", one.isSelected), ("Keyboard Focused", one.hasKeyboard)] where isTrue { parts.append(word) }
        return String(repeating: "  ", count: depth) + parts.joined(separator: ", ")
    }

    func outline(of place: Int) -> String {
        (place..<all[place].end).map { inside in
            var depth = 0, above = inside
            while above != place, let parent = all[above].parent { (depth, above) = (depth + 1, parent) }
            return line(inside, depth)
        }.joined(separator: "\n")
    }
}

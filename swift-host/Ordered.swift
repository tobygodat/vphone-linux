import FoundationEssentials

/// Writes a screen whose modifiers must keep their order. `layout.py` places and draws it by Apple's layout rules.
extension String {
    mutating func appendOrdered(_ nodes: [Node], isRoot: Bool = false, hearing outer: [String]? = nil) throws {
        self += "["
        for (index, node) in nodes.enumerated() {
            if index != 0 { self += "," }
            self += "{\"kind\":\"\(node.kind)\""
            if isRoot {
                self += Appearance.isDark ? ",\"ordered\":true,\"dark\":true" : ",\"ordered\":true"
                if let accent = Appearance.accent { self += ",\"accent\":\"\(accent)\"" }
            }
            if let title = node.title { self += ",\"title\":" + (try quoted(title)) }
            if let value = node.value { self += ",\"value\":" + (try quoted(value)) }
            if let id = node.identifier { self += ",\"identifier\":" + (try quoted(id)) }
            if let label = node.label { self += ",\"label\":" + (try quoted(label)) }
            func heard(after start: Int) -> [String]? {
                guard outer != [] else { return [] }
                var names = outer
                for case .place(let mark) in node.steps[start...] {
                    guard let steps = mark.touches else { continue }
                    if steps.isEmpty { return [] }
                    names = (names ?? []) + steps.filter { names?.contains($0) != true }
                }
                return names
            }
            if let children = node.children {
                self += ",\"children\":"
                try appendOrdered(children, hearing: heard(after: 0))
            } else if let actions = heard(after: 0) {
                self += ",\"touch\":\(actions)"
            }
            if node.isSpaced, let gap = node.gap { try appendNumber("gap", gap) }
            if let disabled = node.disabled { self += ",\"disabled\":\(disabled)" }
            if let fades = node.fades { self += ",\"fades\":\(fades)" }
            if let bold = node.bold { self += ",\"bold\":\(bold)" }
            if let alignment = node.layerAlignment { try appendObject("alignment", alignment.names) }
            else if let alignment = node.rowAlignment { try appendObject("alignment", ["center", alignment.line.told]) }
            else if let alignment = node.alignment { try appendObject("alignment", [alignment.line.told, "center"]) }
            try appendFont(node)
            if node.font?.hasEqualDigits == true { self += ",\"monospacedDigit\":true" }
            if let weight = node.weight { self += ",\"weight\":\(weight.rawValue)" }
            if let size = node.typeSize { self += ",\"typeSize\":\"\(size)\"" }
            for setting in node.text { self += ",\"\(setting.key)\":\(setting.value)" }
            if let parts = node.parts {
                self += ",\"parts\":["
                for (index, part) in parts.enumerated() {
                    if index != 0 { self += "," }
                    try appendOrdered(part)
                }
                self += "]"
            }
            if let content = node.content {
                self += ",\"content\":"
                try appendOrdered(content)
            }
            if node.tap != nil, !node.isControl { self += ",\"taps\":true" }
            if let foreground = node.foreground { self += ",\"foreground\":\"\(foreground.rawValue)\"" }
            if let gradient = node.gradient { self += ",\"gradient\":" + gradient }
            if let paint = node.paint { self += ",\"paint\":" + paint }
            if let style = node.style { self += ",\"style\":\"\(style.rawValue)\"" }
            if let tint = node.tint { self += ",\"tint\":\"\(tint.rawValue)\"" }
            if let title = node.navigationTitle { self += ",\"navigationTitle\":" + (try quoted(title)) }
            if let mode = node.navigationBar { self += ",\"navigationBar\":\"\(mode == .inline ? "inline" : "large")\"" }
            for (key, flag) in [
                ("list", node.isList), ("section", node.isSection),
                ("navigationLink", node.isNavigationLink), ("isSymbol", node.isSymbol), ("hidden", node.isHidden), ("unspoken", node.isUnspoken),
                ("tabs", node.isTabs), ("docked", node.isDocked), ("free", node.isFree), ("selected", node.isSelected), ("prominent", node.isProminent), ("gesture", node.isGesture),
                ("link", node.isLink), ("submenu", node.opensMenu), ("redacted", node.isRedacted == true), ("unlabeled", node.hidesLabel), ("disclosure", node.isDisclosure),
            ] where flag { self += ",\"\(key)\":true" }
            if let form = node.fieldForm { self += ",\"fieldForm\":\"\(form.rawValue)\"" }
            if let keyboard = node.keyboardType { self += ",\"keyboardType\":\"\(keyboard.rawValue)\"" }
            if node.textFieldStyle != nil { self += ",\"textFieldStyle\":\"roundedBorder\"" }
            if let caps = node.autocapitalization { self += ",\"autocapitalization\":\"\(caps.rawValue)\"" }
            if let (width, height) = node.stretch { try appendObject("stretch", [width, height]) }
            if let symbol = node.symbol { try appendObject("symbol", symbol) }
            if let look = node.look { self += try look.json() }
            if let axes = node.scrollAxes {
                self += ",\"axes\":[\(axes.contains(.horizontal)),\(axes.contains(.vertical))]"
            }
            if let role = node.role { self += ",\"role\":\"\(role.name)\"" }
            if let picker = node.picker { self += ",\"picker\":\"\(picker)\"" }
            if node.turnPage != nil { self += ",\"pages\":true" }
            if let badge = node.badge { self += ",\"badge\":" + (try quoted(badge.text)) }
            if let slot = node.slot { self += ",\"slot\":\"\(slot)\"" }
            if node.isAnchor { self += ",\"anchor\":true" }
            if let presentation = node.presentation {
                self += ",\"presentation\":\"\(presentation.style.rawValue)\""
                if let scheme = presentation.scheme { self += ",\"scheme\":\"\(scheme == .dark ? "dark" : "light")\"" }
                self += ",\"backdrop\":"
                try appendOrdered(presentation.backdrop)
                if let options = node.sheetOptions {
                    if let detent = options.detent { try appendNumber("detent", detent.height) }
                    if let color = options.background { self += ",\"background\":\"\(color.rawValue)\"" }
                    if let radius = options.cornerRadius { try appendNumber("radius", radius) }
                    if let shows = options.showsIndicator { self += ",\"indicator\":\(shows)" }
                }
            }
            if let shape = node.shape {
                self += ",\"shape\":\"\(shape.kind.rawValue)\""
                if shape.radius > 0 { try appendNumber("radius", shape.radius) }
                if let line = shape.line { try appendNumber(shape.isInset ? "innerLine" : "line", line) }
                self += shape.detail
            }
            #if VPHONE_EVENTUALLY
            if let spot = node.spot, spot.number > 0 { self += ",\"pan\":[\(spot.number),\(spot.refresh != nil)]" }
            #endif
            if let spot = node.spot, spot.x != 0 || spot.y != 0 { try appendObject("offset", [spot.x, spot.y]) }
            if let list = node.list { self += try list.json() }
            if let row = node.row { self += try row.json() }
            if node.steps.contains(where: { $0.told != nil }) {
                self += ",\"steps\":["
                var comma = ""
                for (index, step) in node.steps.enumerated() {
                    guard let step = step.told else { continue }
                    self += comma
                    try appendStep(step, hearing: heard(after: index + 1))
                    comma = ","
                }
                self += "]"
                if let count = node.labelSteps { self += ",\"labelSteps\":\(node.steps.prefix(count).count { $0.told != nil })" }
            }
            #if VPHONE_EVENTUALLY
            if let detail = Motion.detail { self += detail(node) }
            #endif
            self += "}"
        }
        self += "]"
    }

    mutating func appendStep(_ step: LayoutStep, hearing touches: @autoclosure () -> [String]? = nil) throws {
        func list(_ values: [Double?]) -> String {
            values.map { $0.map { $0 == .infinity ? "\"infinity\"" : "\($0)" } ?? "null" }.joined(separator: ",")
        }
        func names(_ alignment: Alignment) -> String { "[\"\(alignment.names[0])\",\"\(alignment.names[1])\"]" }
        switch step {
        case .padding(let edges): self += "[\"padding\",\(list(edges))]"
        case .frame(let width, let height, let alignment): self += "[\"frame\",\(list([width, height])),\(names(alignment))]"
        case .limits(let sizes, let alignment): self += "[\"limits\",\(list(sizes)),\(names(alignment))]"
        case .fill(let color, let radius, let shadow): self += "[\"fill\",\"\(color.rawValue)\",\(list([radius, shadow]))]"
        case .border(let color, let width): self += "[\"border\",\"\(color.rawValue)\",\(width)]"
        case .corners(let radius): self += "[\"corners\",\(radius)]"
        case .aspect(let ratio, let mode): self += "[\"aspect\",\(list([ratio])),\"\(mode == .fit ? "fit" : "fill")\"]"
        case .fixed(let width, let height): self += "[\"fixed\",\(width),\(height)]"
        case .priority(let value): self += "[\"priority\",\(value)]"
        case .behind(let nodes, let alignment):
            self += "[\"behind\",\(names(alignment)),"
            try appendOrdered(nodes, hearing: touches())
            self += "]"
        case .front(let nodes, let alignment), .mask(let nodes, let alignment):
            if case .mask = step { self += "[\"mask\"," } else { self += "[\"front\"," }
            self += "\(names(alignment)),"
            try appendOrdered(nodes, hearing: touches())
            self += "]"
        case .own(let grows, let shrinks, let isElement):
            self += "[\"own\",\(grows.width),\(grows.height),\(shrinks.width),\(shrinks.height),\(isElement)]"
        case .effect(let json): self += json
        case .place: break
        case .safeArea(let edges):
            self += "[\"safeArea\"" + edges.names.sorted().map { ",\"\($0)\"" }.joined() + "]"
        }
    }
}

extension LayoutStep {
    var isPlace: Bool { if case .place = self { true } else { false } }
    /// The step for `layout.py`, or nil if that needs to know nothing about it.
    var told: LayoutStep? {
        guard case .place(let mark) = self else { return self }
        return MainActor.assumeIsolated { mark.told }.map { .effect($0) }
    }
}

private extension Alignment {
    var names: [String] { [horizontal.line.told, vertical.line.told] }
}

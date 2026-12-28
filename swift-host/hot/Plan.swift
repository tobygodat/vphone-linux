// Decides whether a saved Swift edit can be patched into a running app, using the compiler's own parser.
// One JSON request per line on stdin, one JSON reply per line on stdout.
import Foundation
import SwiftParser
import SwiftSyntax

struct Request: Decodable {
    var op: String
    var files: [String: String]?
    var generation: Int?
}

struct Reply: Encodable {
    var sources: [String: String]?
    var rebuild: String?
}

/// A function or computed property whose body can be replaced.
struct Unit {
    var type: String?
    var clause = ""
    var name: String
    var target: String
    var header: String
    var body: String
    var tokens: String
    var problem: String?
    var opaque = false
    var returns = false
    var getter = false
    var launches: String
    var launchNames: Set<String>
    var names: Set<String>
    var mayCallItself: Bool
    var places: [Place]
    var feeds: [Feed]
    /// The declaration around the body: text before the new name, text after it.
    var before: String
    var after: String
}

/// Where in a view's body a name is used. The app finds a child view's state by its type and this path.
struct Place: Equatable {
    var name: String
    var path: [String]
    /// Names in the conditions and row data around it, which decide whether it exists.
    var deciders: Set<String> = []
}

/// A value that gets another name: a local constant, or an argument of a call.
struct Feed: Equatable {
    var name: String?
    var call: String?
    var text: String
    var names: Set<String>
}

struct File {
    var units: [Unit] = []
    var skeleton = ""
    var names: Set<String> = []
    var imports: [String] = []
    var annotated = ""
    var launchTypes: Set<String> = []
    /// Names whose views have state of their own, or may contain some that a caller passed in.
    var stateful: Set<String> = []
    var broken = false
    var conditional = false
    var readsLine = false
}

/// What the standard library and Foundation can call by themselves while the first state is built.
let implicit: Set<String> = [
    "hash", "description", "debugDescription", "encode", "next", "makeIterator", "errorDescription",
    "startIndex", "endIndex", "index", "rawValue", "count", "id",
]

/// Host modifiers that leave the state of the views below them in place. Any other modifier may move it.
let still: Set<String> = [
    "accessibilityElement", "accessibilityIdentifier", "accessibilityLabel", "allowsHitTesting", "aspectRatio", "autocapitalization", "blur", "bold",
    "buttonStyle", "clipShape", "clipped", "cornerRadius", "edgesIgnoringSafeArea", "fixedSize", "focused", "font",
    "fontWeight", "foregroundStyle", "frame", "gesture", "hidden", "highPriorityGesture", "keyboardType", "layoutPriority", "navigationBarTitle",
    "navigationBarTitleDisplayMode", "navigationTitle", "offset", "onLongPressGesture", "onTapGesture", "opacity", "padding", "position", "previewLayout",
    "rotationEffect", "scaleEffect", "scaledToFill", "scaledToFit", "shadow", "simultaneousGesture", "textFieldStyle", "tint", "zIndex",
]

func compact(_ node: some SyntaxProtocol, skipping cuts: [Range<AbsolutePosition>] = []) -> String {
    var text = ""
    var gap = false, line = false
    for token in node.tokens(viewMode: .sourceAccurate) {
        if cuts.contains(where: { $0.contains(token.positionAfterSkippingLeadingTrivia) }) { continue }
        for piece in token.leadingTrivia.pieces { gap = true; if piece.isNewline { line = true } }
        text += line ? "\n" : gap ? " " : ""
        text += token.text
        gap = !token.trailingTrivia.isEmpty
        line = false
    }
    return text
}

/// Names a piece of code refers to, and what in it could make a patch wrong.
final class Contents: SyntaxVisitor {
    var names: Set<String> = []
    var inherited: Set<SyntaxIdentifier> = []
    var own: Set<String> = []
    var launches: [String] = []
    var launchNames: Set<String> = []
    var problem: String?
    var returns = false
    var readsLine = false
    var places: [Place] = []
    var feeds: [Feed] = []
    private var path: [String] = []
    private var deciders: [Set<String>] = []
    private var depth = 0
    private let cuts: [Range<AbsolutePosition>]

    init(_ node: some SyntaxProtocol, skipping cuts: [Range<AbsolutePosition>] = []) {
        self.cuts = cuts
        super.init(viewMode: .sourceAccurate)
        walk(node)
    }

    private func enter(_ block: some SyntaxProtocol) -> SyntaxVisitorContinueKind {
        cuts.contains { $0.lowerBound == block.positionAfterSkippingLeadingTrivia } ? .skipChildren : .visitChildren
    }
    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind { enter(node) }
    override func visit(_ node: AccessorBlockSyntax) -> SyntaxVisitorContinueKind { enter(node) }
    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.identifier?.name ?? node.baseName.text
        names.insert(name)
        places.append(Place(name: name, path: path, deciders: deciders.reduce(into: []) { $0.formUnion($1) }))
        if !inherited.contains(node.id) { own.insert(name) }
        return .visitChildren
    }
    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        if node.base?.is(SuperExprSyntax.self) == true { inherited.insert(node.declName.id) }
        if let step = move(node) {
            path.append(step)
            deciders.append(node.parent?.as(FunctionCallExprSyntax.self).map { Contents($0.arguments).names } ?? [])
        }
        return .visitChildren
    }
    override func visitPost(_ node: MemberAccessExprSyntax) {
        if move(node) != nil { path.removeLast(); deciders.removeLast() }
    }
    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if let value = node.initializer?.value {
            let names = Contents(value).names
            for token in node.pattern.tokens(viewMode: .sourceAccurate) {
                if let name = token.identifier?.name { feeds.append(Feed(name: name, text: compact(value), names: names)) }
            }
        }
        return .visitChildren
    }
    private static let color = #/(Color\.\w+|\.(red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|white|gray|black|clear))(\.opacity\([\d.]+\))?|Color\([^()]*\)/#
    /// What a call like `.background(Card())` adds to the place of the view before the dot.
    private func move(_ node: MemberAccessExprSyntax) -> String? {
        let name = node.declName.baseName.text
        guard node.base != nil, !still.contains(name), let call = node.parent?.as(FunctionCallExprSyntax.self),
              call.calledExpression.id == node.id else { return nil }
        let values = compact(call.arguments)
        // Other styles, such as `.tint`, are drawn by a second view beside this one.
        let first = call.arguments.first.map { compact($0.expression) } ?? ""
        let isColor = first.wholeMatch(of: Self.color) != nil && call.arguments.dropFirst().allSatisfy { $0.label?.text == "width" }
        if ["background", "border"].contains(name), isColor { return nil }
        if name == "ignoresSafeArea", call.arguments.allSatisfy({ $0.label?.text == "edges" }) { return nil }
        return "." + name + (name == "foregroundColor" && isColor ? "" : values)
    }
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let modifier = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text ?? ""
        // With the dot, an app's own value named `task` is not the modifier.
        names.insert("." + modifier)
        places.append(Place(name: "." + modifier, path: path, deciders: deciders.reduce(into: []) { $0.formUnion($1) }))
        if ["onReceive", "onAppear", "onPreferenceChange", "onGeometryChange", "task"].contains(modifier)
            || modifier == "onChange" && node.arguments.contains(where: { $0.label?.text == "initial" }) {
            for part in [Syntax(node.arguments), node.trailingClosure.map(Syntax.init), Syntax(node.additionalTrailingClosures)] {
                guard let part else { continue }
                launches.append(compact(part))
                launchNames.formUnion(Contents(part).names)
            }
        }
        let call = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ?? node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        for argument in node.arguments {
            feeds.append(Feed(name: argument.label?.identifier?.name, call: call?.identifier?.name,
                              text: compact(argument.expression), names: Contents(argument.expression).names))
        }
        return .visitChildren
    }
    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        problem = problem ?? "uses #\(node.macroName.text)"
        if ["line", "column"].contains(node.macroName.text) { readsLine = true }
        return .visitChildren
    }
    override func visit(_ node: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
        problem = problem ?? "uses #\(node.macroName.text)"
        return .visitChildren
    }
    override func visit(_ node: CodeBlockItemSyntax) -> SyntaxVisitorContinueKind {
        let views = node.parent?.as(CodeBlockItemListSyntax.self)?.filter { !$0.item.is(DeclSyntax.self) } ?? []
        path.append(views.count > 1 ? "\(views.firstIndex { $0.id == node.id } ?? -1)" : "")
        return .visitChildren
    }
    override func visitPost(_ node: CodeBlockItemSyntax) { path.removeLast() }
    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        walk(node.conditions)
        path.append("if " + compact(node.conditions))
        deciders.append(Contents(node.conditions).names)
        walk(node.body)
        path[path.count - 1] = "else " + compact(node.conditions)
        if let other = node.elseBody { walk(other) }
        path.removeLast()
        deciders.removeLast()
        return .skipChildren
    }
    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        path.append(compact(node.subject))
        let labels = node.cases.compactMap { $0.as(SwitchCaseSyntax.self)?.label }
        deciders.append(labels.reduce(into: Contents(node.subject).names) { $0.formUnion(Contents($1).names) })
        return .visitChildren
    }
    override func visitPost(_ node: SwitchExprSyntax) { path.removeLast(); deciders.removeLast() }
    override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
        path.append(compact(node.label))
        return .visitChildren
    }
    override func visitPost(_ node: SwitchCaseSyntax) { path.removeLast() }
    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        if depth == 0 { returns = true }
        return .visitChildren
    }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        depth += 1
        var call = node.parent
        while let next = call, !next.is(FunctionCallExprSyntax.self), !next.is(CodeBlockItemSyntax.self) { call = next.parent }
        let owner = call?.as(FunctionCallExprSyntax.self)
        let name = owner?.calledExpression.trimmedDescription ?? ""
        // Stacks do not take part in a view's identity. Repeated rows are found by their data.
        path.append(["VStack", "HStack", "ZStack", "ScrollView", "Group"].contains(name) ? "" : name.first?.isUppercase == true
            ? name + (owner.map { compact($0.arguments) } ?? "") : "closure")
        deciders.append(["ForEach", "List"].contains(name) ? owner.map { Contents($0.arguments).names } ?? [] : [])
        return .visitChildren
    }
    override func visitPost(_ node: ClosureExprSyntax) { depth -= 1; path.removeLast(); deciders.removeLast() }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { depth += 1; return .visitChildren }
    override func visitPost(_ node: FunctionDeclSyntax) { depth -= 1 }
    private func local() -> SyntaxVisitorContinueKind {
        problem = problem ?? "declares a type inside its body"
        return .visitChildren
    }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { local() }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { local() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { local() }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { local() }
}

final class Scanner: SyntaxVisitor {
    var file = File()
    private var types: [(name: String, clause: String, problem: String?)] = []
    private var hosts: [String: Set<String>] = [:]
    private var cuts: [Range<AbsolutePosition>] = []
    private var marks: [AbsolutePosition] = []

    static func scan(_ source: String) -> File {
        let tree = Parser.parse(source: source)
        let scanner = Scanner(viewMode: .sourceAccurate)
        scanner.walk(tree)
        scanner.file.broken = tree.hasError
        scanner.file.skeleton = compact(tree, skipping: scanner.cuts)
        let rest = Contents(tree, skipping: scanner.cuts)
        scanner.file.names = rest.names
        scanner.file.readsLine = scanner.file.readsLine || rest.readsLine
        var bytes = Array(source.utf8)
        for mark in scanner.marks.sorted(by: >) { bytes.insert(contentsOf: "@ViewBuilder ".utf8, at: mark.utf8Offset) }
        scanner.file.annotated = String(decoding: bytes, as: UTF8.self)
        return scanner.file
    }

    private func enter(_ name: String, clause: String = "", _ attributes: AttributeListSyntax, _ inherited: InheritanceClauseSyntax?,
                       generic: GenericParameterClauseSyntax? = nil) -> SyntaxVisitorContinueKind {
        let outer = types.last
        let odd = Self.unknown(attributes, allowed: ["MainActor", "Observable", "available", "main"])
        types.append((outer.map { "\($0.name).\(name)" } ?? name, clause, outer?.problem ?? odd.map { "is in a type with \($0)" }))
        let parents = inherited?.inheritedTypes.map { $0.type.trimmedDescription.split(separator: ".").last.map(String.init) ?? "" } ?? []
        hosts[types.last!.name] = Set(generic?.parameters.filter { $0.inheritedType?.trimmedDescription.contains("View") ?? true }.map(\.name.text) ?? [])
        if !Set(parents).isDisjoint(with: ["App", "Scene"]) { file.launchTypes.insert(types.last!.name) }
        return .visitChildren
    }
    private static func unknown(_ attributes: AttributeListSyntax, allowed: Set<String>) -> String? {
        for element in attributes {
            guard case .attribute(let attribute) = element else { return "#if around an attribute" }
            let name = attribute.attributeName.trimmedDescription
            if !allowed.contains(name) { return "@\(name)" }
        }
        return nil
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        file.imports.append(node.trimmedDescription)
        return .skipChildren
    }
    override func visit(_ node: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind {
        file.conditional = true
        return .skipChildren
    }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { 
        enter(node.name.text, node.attributes, node.inheritanceClause, generic: node.genericParameterClause)
    }
    override func visitPost(_ node: StructDeclSyntax) { types.removeLast() }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text, node.attributes, node.inheritanceClause) }
    override func visitPost(_ node: ClassDeclSyntax) { types.removeLast() }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text, node.attributes, node.inheritanceClause) }
    override func visitPost(_ node: EnumDeclSyntax) { types.removeLast() }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text, node.attributes, node.inheritanceClause) }
    override func visitPost(_ node: ActorDeclSyntax) { types.removeLast() }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        enter(node.extendedType.trimmedDescription, clause: node.genericWhereClause?.trimmedDescription ?? "", node.attributes, node.inheritanceClause)
    }
    override func visitPost(_ node: ExtensionDeclSyntax) { types.removeLast() }
    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if let type = types.last?.name {
            let wrapped = Self.unknown(node.attributes, allowed: ["Binding", "Bindable", "ObservedObject", "Environment", "EnvironmentObject", "AppStorage", "SceneStorage", "MainActor", "ViewBuilder", "available"]) != nil
            if wrapped {
                file.stateful.insert(type.split(separator: ".").last.map(String.init) ?? type)
            }
            // A stored view, or a closure that makes one, comes from the caller and may have state.
            for binding in node.bindings where binding.accessorBlock == nil && !wrapped {
                let kind = binding.typeAnnotation?.type.trimmedDescription ?? ""
                if hosts[type]?.contains(kind) == true || kind.contains("View") || kind.contains("Group") || kind.contains("->") {
                    file.stateful.insert(binding.pattern.trimmedDescription)
                }
            }
        }
        guard node.bindings.count == 1, let binding = node.bindings.first, binding.initializer == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let type = binding.typeAnnotation?.type, let block = binding.accessorBlock else { return .skipChildren }
        var getter = true
        if case .accessors(let list) = block.accessors {
            let kinds = Set(list.map(\.accessorSpecifier.text))
            guard kinds.isSubset(of: ["get", "set"]), kinds.contains("get") else { return .skipChildren }
            getter = false
        }
        add(node, attributes: node.attributes, modifiers: node.modifiers, name: name, target: name.text, keyword: "var",
            after: binding.typeAnnotation!.trimmedDescription, result: type, block: Syntax(block), getter: getter)
        return .skipChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let body = node.body, case .identifier = node.name.tokenKind else { return .skipChildren }
        var signature = node.signature
        var labels = ""
        signature.parameterClause.parameters = FunctionParameterListSyntax(signature.parameterClause.parameters.map {
            labels += $0.firstName.text + ":"
            var parameter = $0
            parameter.defaultValue = nil
            return parameter
        })
        let after = [node.genericParameterClause?.trimmedDescription ?? "", signature.trimmedDescription]
            .joined() + " " + (node.genericWhereClause?.trimmedDescription ?? "")
        add(node, attributes: node.attributes, modifiers: node.modifiers, name: node.name, target: "\(node.name.text)(\(labels))",
            keyword: "func", after: after, result: node.signature.returnClause?.type, block: Syntax(body), getter: false)
        return .skipChildren
    }

    private func add(_ node: some DeclSyntaxProtocol, attributes: AttributeListSyntax, modifiers: DeclModifierListSyntax,
                     name: TokenSyntax, target: String, keyword: String, after: String, result: TypeSyntax?, block: Syntax, getter: Bool) {
        let contents = Contents(block)
        // The content of a view modifier is a view of the caller, which may have state.
        if name.text == "body", let parameter = node.as(FunctionDeclSyntax.self)?.signature.parameterClause.parameters.first {
            file.stateful.insert((parameter.secondName ?? parameter.firstName).text)
        }
        var problem = types.last?.problem ?? contents.problem
        if let odd = Self.unknown(attributes, allowed: ["MainActor", "ViewBuilder", "discardableResult", "available"]) {
            problem = problem ?? "has \(odd)"
        }
        var kept: [String] = []
        for modifier in modifiers {
            switch modifier.name.text {
            case "private", "fileprivate", "internal", "public", "open", "package", "final", "override": break
            case "static", "class", "mutating", "nonmutating", "nonisolated": kept.append(modifier.trimmedDescription)
            default: problem = problem ?? "is \(modifier.name.text)"
            }
        }
        let type = result?.trimmedDescription ?? ""
        let opaque = type == "some View" || type == "some SwiftUI.View"
        if !opaque, result?.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "some" }) == true {
            problem = problem ?? "returns \(type)"
        }
        var marked = attributes.map(\.trimmedDescription)
        // A view builder always returns the same type, so a later body can replace this one.
        if opaque, !contents.returns, !marked.contains(where: { $0.hasSuffix("ViewBuilder") }), keyword == "func" || getter {
            marks.append(node.positionAfterSkippingLeadingTrivia)
            marked.append("@ViewBuilder")
        }
        if opaque, keyword == "var", !getter { problem = problem ?? "returns some View from an accessor" }
        cuts.append(block.positionAfterSkippingLeadingTrivia..<block.endPositionBeforeTrailingTrivia)
        file.readsLine = file.readsLine || contents.readsLine
        file.units.append(Unit(
            type: types.last?.name, clause: types.last?.clause ?? "", name: name.identifier?.name ?? name.text, target: target,
            header: "\(keyword) \(target)", body: block.trimmedDescription, tokens: compact(block), problem: problem,
            opaque: opaque, returns: contents.returns, getter: getter, launches: contents.launches.joined(separator: "\n"),
            launchNames: contents.launchNames, names: contents.names,
            mayCallItself: contents.own.contains(name.identifier?.name ?? name.text),
            places: contents.places.map { Place(name: $0.name, path: $0.path.filter { !$0.isEmpty }, deciders: $0.deciders) },
            feeds: contents.feeds,
            before: (marked + ["private"] + kept + [keyword]).joined(separator: " "), after: after))
    }
}

struct Rebuild: Error { var reason: String }

/// Names of functions that ran before this edit to make the first state, directly or through other functions.
func launchNames(_ files: [String: File]) -> Set<String> {
    let units = files.values.flatMap(\.units)
    let launchTypes = files.values.reduce(into: Set<String>()) { $0.formUnion($1.launchTypes) }
    var pending = files.values.reduce(into: implicit) { $0.formUnion($1.names) }
    for unit in units {
        pending.formUnion(unit.launchNames)
        if let type = unit.type, launchTypes.contains(type) { pending.formUnion(unit.names) }
    }
    let bodies = Dictionary(grouping: units.filter { !($0.opaque && $0.name == "body") }, by: \.name)
    var found: Set<String> = []
    while let name = pending.popFirst() {
        guard found.insert(name).inserted else { continue }
        for unit in bodies[name] ?? [] { pending.formUnion(unit.names.subtracting(found)) }
    }
    return found
}

/// Names that draw a view with state of its own, directly or through other views.
func statefulNames(_ files: [String: File]) -> Set<String> {
    var found = files.values.reduce(into: Set([".onReceive", ".onAppear", ".onDisappear", ".onChange", ".onPreferenceChange", ".onGeometryChange",
                                             ".task", "NavigationLink", "NavigationStack", "NavigationView"])) { $0.formUnion($1.stateful) }
    let units = files.values.flatMap(\.units)
    var grew = true
    while grew {
        grew = false
        for unit in units where !unit.names.isDisjoint(with: found) {
            let owner = unit.name == "body" ? unit.type?.split(separator: ".").last.map(String.init) ?? "" : unit.name
            if found.insert(owner).inserted { grew = true }
        }
    }
    return found
}

/// Names of values that decide which views with state exist, directly or through other values.
struct Deciders {
    var names: Set<String> = []
    /// Views and functions with such a choice inside. Their arguments may decide it under another name.
    private var choosing: Set<String> = []

    init(_ files: [String: File], stateful: Set<String>) {
        let units = files.values.flatMap(\.units)
        for unit in units {
            for place in unit.places where stateful.contains(place.name) && !place.deciders.isEmpty {
                names.formUnion(place.deciders)
                choosing.insert(unit.name == "body" ? unit.type?.split(separator: ".").last.map(String.init) ?? "" : unit.name)
            }
        }
        names.remove("body")
        var size = 0
        while names.count > size {
            size = names.count
            for unit in units {
                if names.contains(unit.name) { names.formUnion(unit.names) }
                for feed in unit.feeds where has(feed) { names.formUnion(feed.names) }
            }
            names.remove("body")
        }
    }

    func has(_ feed: Feed) -> Bool {
        if let name = feed.name, names.contains(name) { return true }
        // A function can use another name inside than its argument label. A view can do so only without a label.
        guard let call = feed.call, choosing.contains(call) else { return false }
        return feed.name == nil || call.first?.isLowercase == true
    }
}

func plan(_ old: [String: File], _ new: [String: File], generation: Int) throws -> [String: String] {
    guard old.keys == new.keys else { throw Rebuild(reason: "The app's files changed.") }
    var sources: [String: String] = [:]
    let launched = launchNames(new)
    let stateful = statefulNames(old).union(statefulNames(new))
    let deciders = [Deciders(old, stateful: stateful), Deciders(new, stateful: stateful)]
    let launchTypes = new.values.reduce(into: Set<String>()) { $0.formUnion($1.launchTypes) }
    let targets = Dictionary(grouping: new.values.flatMap(\.units)) { "\($0.type ?? "").\($0.target)" }
    for (path, after) in new.sorted(by: { $0.key < $1.key }) {
        let before = old[path]!
        let file = path.split(separator: "/").last.map(String.init) ?? path
        if after.broken { throw Rebuild(reason: "\(file) has a syntax error.") }
        let changed = after.units.indices.filter { !before.units.indices.contains($0) || before.units[$0].tokens != after.units[$0].tokens }
        if before.skeleton != after.skeleton || before.units.count != after.units.count {
            throw Rebuild(reason: "\(file) changed outside a function or computed property body.")
        }
        if after.readsLine { throw Rebuild(reason: "\(file) reads its own line numbers.") }
        if changed.isEmpty { continue }
        if after.conditional { throw Rebuild(reason: "\(file) has declarations inside #if.") }
        var text = "@_private(sourceFile: \"\(file)\") import app\n" + after.imports.joined(separator: "\n") + "\n"
        for index in changed {
            let was = before.units[index], unit = after.units[index]
            let label = "\(file): \(unit.type.map { $0 + "." } ?? "")\(unit.target)"
            func reject(_ reason: String) -> Rebuild { Rebuild(reason: "\(label) \(reason).") }
            if let problem = unit.problem ?? was.problem { throw reject(problem) }
            if unit.opaque && (unit.returns || was.returns) { throw reject("returns some View with an explicit return") }
            if let type = unit.type, launchTypes.contains(type) { throw reject("runs only when the app starts") }
            if unit.launches != was.launches { throw reject("changes an action such as onAppear, which may have run already") }
            if launched.contains(unit.name), !(unit.opaque && unit.name == "body") {
                throw reject("may have been used to create the app's first state")
            }
            if unit.opaque && unit.type == "View" { throw reject("may move the state of a view it is used on") }
            func children(_ unit: Unit) -> [Place] { unit.places.filter { stateful.contains($0.name) } }
            if children(was) != children(unit) { throw reject("moves a child view that may have its own state") }
            if deciders.contains(where: { choice in
                (choice.names.contains(unit.name) && unit.name != "body") || was.feeds.filter(choice.has) != unit.feeds.filter(choice.has)
            }) { throw reject("decides which child views exist") }
            if targets["\(unit.type ?? "").\(unit.target)"]!.count > 1 { throw reject("has overloads") }
            let name = "__hot\(generation)_\(index)"
            var thunk = "\(unit.before) \(name)\(unit.after) \(unit.body)"
            if unit.mayCallItself {
                // Inside a replacement, Swift sends a call to the replaced function to its old body.
                guard unit.getter else { throw reject("may call itself") }
                thunk = "\(unit.before) \(name)_new\(unit.after) \(unit.body)\n"
                    + "@_dynamicReplacement(for: \(unit.target)) \(unit.before) \(name)\(unit.after) { \(name)_new }"
            } else {
                thunk = "@_dynamicReplacement(for: \(unit.target)) " + thunk
            }
            text += unit.type.map { "extension \($0) \(unit.clause) {\n\(thunk)\n}\n" } ?? thunk + "\n"
        }
        sources[path] = text
    }
    return sources
}

@main struct Planner {
    static func main() throws {
        var running: [String: File] = [:]
        var saved: [String: File] = [:]
        while let line = readLine() {
            let request = try JSONDecoder().decode(Request.self, from: Data(line.utf8))
            var reply = Reply()
            switch request.op {
            case "start":
                saved = request.files!.mapValues(Scanner.scan)
                reply.sources = saved.mapValues(\.annotated)
            case "plan":
                saved = running
                for (path, text) in request.files! { saved[path] = Scanner.scan(text) }
                do { reply.sources = try plan(running, saved, generation: request.generation!) }
                catch let error as Rebuild { reply.rebuild = error.reason }
            default:
                running = saved
            }
            FileHandle.standardOutput.write(try JSONEncoder().encode(reply) + Data("\n".utf8))
        }
    }
}

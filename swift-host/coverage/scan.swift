// Print the declarations and API-shaped expressions of Swift files as JSON lines. Parses only, never compiles the input.
import Foundation
import SwiftParser
import SwiftSyntax

func emit(_ record: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: data, as: UTF8.self))
}

/// Which side of an #if an iOS build takes. Unknown flags are off, DEBUG is on.
func active(_ condition: ExprSyntax) -> Bool {
    if let call = condition.as(FunctionCallExprSyntax.self) {
        let argument = call.arguments.first?.expression.trimmedDescription ?? ""
        switch call.calledExpression.trimmedDescription {
        case "os": return argument == "iOS"
        case "canImport": return !["AppKit", "Cocoa", "WatchKit", "Glibc", "TVUIKit"].contains(argument)
        case "targetEnvironment": return false
        case "compiler", "swift": return !argument.hasPrefix("<")
        default: return false
        }
    }
    if let not = condition.as(PrefixOperatorExprSyntax.self), not.operator.text == "!" { return !active(not.expression) }
    if let tuple = condition.as(TupleExprSyntax.self), let only = tuple.elements.first { return active(only.expression) }
    if let sequence = condition.as(SequenceExprSyntax.self) {
        var alternatives = [true]
        for element in sequence.elements {
            if let op = element.as(BinaryOperatorExprSyntax.self) {
                if op.operator.text == "||" { alternatives.append(true) }
            } else {
                alternatives[alternatives.count - 1] = alternatives[alternatives.count - 1] && active(element)
            }
        }
        return alternatives.contains(true)
    }
    if let flag = condition.as(BooleanLiteralExprSyntax.self) { return flag.literal.text == "true" }
    return condition.trimmedDescription == "DEBUG"
}

final class Scan: SyntaxVisitor {
    let file: String
    let lines: SourceLocationConverter

    init(_ file: String, _ tree: SourceFileSyntax) {
        self.file = file
        lines = SourceLocationConverter(fileName: file, tree: tree)
        super.init(viewMode: .sourceAccurate)
    }

    func put(_ node: any SyntaxProtocol, _ kind: String, _ name: String, _ more: [String: Any] = [:]) {
        var record: [String: Any] = ["k": kind, "n": name, "f": file, "l": node.startLocation(converter: lines).line]
        record.merge(more) { old, _ in old }
        emit(record)
    }

    override func visit(_ node: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind {
        for clause in node.clauses where clause.condition.map(active) ?? true {
            if let elements = clause.elements { walk(elements) }
            break
        }
        return .skipChildren
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        put(node, "import", node.path.first?.name.text ?? "")
        return .skipChildren
    }

    // Declarations

    func declare(_ node: some SyntaxProtocol, _ name: TokenSyntax, _ inherits: InheritanceClauseSyntax?,
                 _ generics: GenericParameterClauseSyntax? = nil) {
        let types = inherits?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        put(node, "type", name.text, ["i": types, "in": nested(node)])
        for parameter in generics?.parameters ?? [] { put(node, "generic", parameter.name.text) }
        for type in inherits?.inheritedTypes ?? [] { put(type, "conform", type.type.trimmedDescription) }
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node, node.name, node.inheritanceClause, node.genericParameterClause); return .visitChildren
    }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node, node.name, node.inheritanceClause, node.genericParameterClause); return .visitChildren
    }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node, node.name, node.inheritanceClause, node.genericParameterClause); return .visitChildren
    }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node, node.name, node.inheritanceClause, node.genericParameterClause); return .visitChildren
    }
    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        declare(node, node.name, node.inheritanceClause); return .visitChildren
    }
    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        put(node, "type", node.name.text, ["i": [String](), "in": nested(node)]); return .visitChildren
    }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        put(node, "extend", node.extendedType.trimmedDescription)
        for type in node.inheritanceClause?.inheritedTypes ?? [] { put(type, "conform", type.type.trimmedDescription) }
        return .visitChildren
    }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        put(node, "func", node.name.text, [
            "a": node.signature.parameterClause.parameters.map { $0.firstName.text },
            "on": extended(node) ?? "",
        ])
        for parameter in node.genericParameterClause?.parameters ?? [] { put(node, "generic", parameter.name.text) }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if let type = extended(node) {
            put(node, "init", type, ["a": node.signature.parameterClause.parameters.map { $0.firstName.text }])
        }
        return .visitChildren
    }

    func nested(_ node: some SyntaxProtocol) -> Bool {
        sequence(first: node.parent, next: { $0?.parent }).contains { $0?.is(MemberBlockSyntax.self) == true }
    }

    func extended(_ node: some SyntaxProtocol) -> String? {
        var parent = node.parent
        while let current = parent {
            if let owner = current.as(ExtensionDeclSyntax.self) { return owner.extendedType.trimmedDescription }
            parent = current.parent
        }
        return nil
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
            let type = binding.typeAnnotation?.type
            let optional = type?.is(OptionalTypeSyntax.self) == true
            put(node, "var", name, [
                "on": extended(node) ?? "", "static": node.modifiers.contains { $0.name.text == "static" },
            ])
            for case .attribute(let attribute) in node.attributes {
                wrapper(attribute, name, binding.initializer != nil ? "=" : optional ? "?" : "")
            }
        }
        return .visitChildren
    }

    func wrapper(_ node: AttributeSyntax, _ variable: String, _ initial: String) {
        var argument = ""
        if case .argumentList(let list) = node.arguments, let first = list.first {
            argument = first.expression.is(KeyPathExprSyntax.self)
                ? first.expression.trimmedDescription : (first.label?.text ?? "_") + ":"
        }
        put(node, "wrapper", node.attributeName.trimmedDescription, ["v": variable, "w": argument, "s": initial])
    }

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        if node.parent?.parent?.is(VariableDeclSyntax.self) != true {
            put(node, "attribute", node.attributeName.trimmedDescription)
        }
        return .visitChildren
    }

    // Uses

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        var parent = node.parent
        while let current = parent, current.is(TypeSyntax.self) { parent = current.parent }
        if parent?.is(InheritedTypeSyntax.self) != true && parent?.is(AttributeSyntax.self) != true
            && parent?.is(ExtensionDeclSyntax.self) != true {
            put(node, "ref", node.name.text)
        }
        return .visitChildren
    }

    /// The first expression of a member chain: what .padding() is ultimately applied to.
    func root(_ expression: ExprSyntax) -> (kind: String, name: String) {
        var current = expression
        while true {
            if let call = current.as(FunctionCallExprSyntax.self) {
                current = call.calledExpression
            } else if let member = current.as(MemberAccessExprSyntax.self) {
                guard let base = member.base else { return ("implicit", member.declName.baseName.text) }
                current = base
            } else if let optional = current.as(OptionalChainingExprSyntax.self) {
                current = optional.expression
            } else if let forced = current.as(ForceUnwrapExprSyntax.self) {
                current = forced.expression
            } else if let index = current.as(SubscriptCallExprSyntax.self) {
                current = index.calledExpression
            } else if let generic = current.as(GenericSpecializationExprSyntax.self) {
                current = generic.expression
            } else if let tuple = current.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
                current = only.expression
            } else if let name = current.as(DeclReferenceExprSyntax.self) {
                return ("name", name.baseName.text)
            } else {
                return ("other", "\(current.syntaxNodeType)")
            }
        }
    }

    /// The call and label an expression is an argument of, through ternaries and parentheses.
    func slot(_ node: some SyntaxProtocol) -> [String] {
        var child = Syntax(node)
        while let parent = child.parent {
            if let argument = parent.as(LabeledExprSyntax.self) {
                guard let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self) else {
                    if argument.parent?.parent?.is(TupleExprSyntax.self) == true { child = parent; continue }
                    return []
                }
                let index = call.arguments.index(of: argument)
                let position = index.map { call.arguments.distance(from: call.arguments.startIndex, to: $0) } ?? 0
                return [callee(call).name, argument.label?.text ?? "_", String(position)]
            }
            if let binding = parent.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self) {
                return ["", binding.typeAnnotation?.type.trimmedDescription ?? "", "0"]
            }
            if let ternary = parent.as(TernaryExprSyntax.self), ternary.condition.id == child.id { return [] }
            if let sequence = parent.parent?.as(SequenceExprSyntax.self) {
                let elements = Array(sequence.elements)
                guard let choice = elements.firstIndex(where: { $0.is(UnresolvedTernaryExprSyntax.self) }),
                      let own = elements.firstIndex(where: { $0.id == child.id }), own > choice else { return [] }
            }
            let kinds = parent.is(TernaryExprSyntax.self) || parent.is(TupleExprSyntax.self)
                || parent.is(UnresolvedTernaryExprSyntax.self) || parent.is(SequenceExprSyntax.self)
                || parent.is(ExprListSyntax.self) || parent.is(LabeledExprListSyntax.self)
                || parent.is(ArrayElementSyntax.self) || parent.is(ArrayElementListSyntax.self)
                || parent.is(ArrayExprSyntax.self)
                || (parent.as(MemberAccessExprSyntax.self)?.base?.id == child.id)
                || (parent.as(FunctionCallExprSyntax.self)?.calledExpression.id == child.id)
            guard kinds else { return [] }
            child = parent
        }
        return []
    }

    func callee(_ node: FunctionCallExprSyntax) -> (name: String, base: String?) {
        var expression = node.calledExpression
        if let generic = expression.as(GenericSpecializationExprSyntax.self) { expression = generic.expression }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return (member.declName.baseName.text, member.base.map { base in
                base.as(DeclReferenceExprSyntax.self)?.baseName.text ?? base.as(MemberAccessExprSyntax.self)?.trimmedDescription ?? "?"
            } ?? ".")
        }
        return (expression.as(DeclReferenceExprSyntax.self)?.baseName.text ?? "?", nil)
    }

    /// The $0 and $1 a closure uses itself, not those of closures inside it.
    func shorthand(_ node: Syntax) -> Set<String> {
        if node.is(ClosureExprSyntax.self) { return [] }
        if let token = node.as(TokenSyntax.self) { return token.text.hasPrefix("$") ? [token.text] : [] }
        return node.children(viewMode: .sourceAccurate).reduce(into: []) { $0.formUnion(shorthand($1)) }
    }

    func closure(_ node: ClosureExprSyntax) -> [String: Any] {
        var count = 0
        var binding = false
        switch node.signature?.parameterClause {
        case .simpleInput(let names):
            count = names.count
            binding = names.contains { $0.name.text.hasPrefix("$") }
        case .parameterClause(let clause):
            count = clause.parameters.count
        case nil:
            let names = shorthand(Syntax(node.statements))
            count = names.contains("$1") ? 2 : names.contains("$0") ? 1 : 0
        }
        let roots = node.statements.map { item -> String in
            guard case .expr(let expression) = item.item else { return "" }
            return root(expression).name
        }
        return ["p": binding ? "$" : String(count), "b": Array(roots.prefix(4))]
    }

    func statement(_ node: some SyntaxProtocol) -> Bool {
        var child = Syntax(node)
        while let parent = child.parent {
            if parent.is(CodeBlockItemSyntax.self) { return true }
            guard parent.as(MemberAccessExprSyntax.self)?.base?.id == child.id
                || parent.as(FunctionCallExprSyntax.self)?.calledExpression.id == child.id else { return false }
            child = parent
        }
        return false
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let (name, base) = callee(node)
        guard name != "?" else { return .visitChildren }
        var closures: [[String: Any]] = []
        if let trailing = node.trailingClosure {
            closures.append(closure(trailing).merging(["n": ""]) { old, _ in old })
        }
        for extra in node.additionalTrailingClosures {
            closures.append(closure(extra.closure).merging(["n": extra.label.text]) { old, _ in old })
        }
        let arguments = node.arguments.map { argument -> [String: Any] in
            var item: [String: Any] = ["n": argument.label?.text ?? "_"]
            if let literal = argument.expression.as(ClosureExprSyntax.self) { item["c"] = closure(literal)["p"] }
            let (kind, first) = root(argument.expression)
            if kind == "name", first.first?.isUppercase == true { item["r"] = first }
            if argument.expression.is(KeyPathExprSyntax.self) { item["v"] = argument.expression.trimmedDescription }
            if let literal = argument.expression.as(StringLiteralExprSyntax.self) {
                item["v"] = "\"\""
                for case .expressionSegment(let segment) in literal.segments where segment.expressions.count > 1 {
                    item["s"] = segment.expressions.dropFirst().first?.label?.text
                }
            }
            return item
        }
        var record: [String: Any] = ["a": arguments, "t": closures, "stmt": statement(node)]
        if let base {
            record["base"] = base
            let (kind, first) = root(node.calledExpression)
            record["r"] = [kind, first]
            if base == "." { record["slot"] = slot(node) }
        }
        let written = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName
        put(written.map(Syntax.init) ?? Syntax(node), "call", name, record)
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        let called = node.parent?.as(FunctionCallExprSyntax.self)?.calledExpression.id == ExprSyntax(node).id
        let name = node.declName.baseName.text
        if called { return .visitChildren }
        if node.base == nil {
            put(node, "implicit", name, ["slot": slot(node)])
        } else if let base = node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text, base.first?.isUppercase == true {
            put(node, "member", name, ["base": base, "stmt": statement(node)])
        }
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.text
        if name.hasPrefix("$"), name.dropFirst().first?.isLetter == true {
            let path = node.parent?.as(MemberAccessExprSyntax.self)?.base?.id == ExprSyntax(node).id
            put(node, "projection", String(name.dropFirst()), ["path": path])
        } else if name.first?.isUppercase == true {
            put(node, "name", name)
        }
        return .visitChildren
    }

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        put(node, "macro", node.macroName.text); return .visitChildren
    }
    override func visit(_ node: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
        put(node, "macro", node.macroName.text); return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated() where index > 0 && index + 1 < elements.count {
            guard element.as(BinaryOperatorExprSyntax.self)?.operator.text == "+" else { continue }
            if root(elements[index - 1]).name == "Text" && root(elements[index + 1]).name == "Text" {
                put(node, "join", "Text")
            }
        }
        return .visitChildren
    }
}

while let path = readLine() {
    guard let source = try? String(decoding: Data(contentsOf: URL(fileURLWithPath: path)), as: UTF8.self) else { continue }
    let tree = Parser.parse(source: source)
    Scan(path, tree).walk(tree)
}

// Swift compiler plugin for SwiftData's macros. The expansion of @Model started from SwiftUIWeb's (see notices/SwiftUIWeb.txt).
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

struct Message: DiagnosticMessage {
    let message: String
    init(_ message: String) { self.message = message }
    var diagnosticID: MessageID { MessageID(domain: "SwiftData", id: "macro") }
    var severity: DiagnosticSeverity { .error }
}

/// A stored property that the store keeps.
struct Property {
    let name: String
    let isLet: Bool
    let hasValue: Bool
    let options: String

    init?(_ member: some DeclSyntaxProtocol, in context: (some MacroExpansionContext)? = nil as BasicContext?) {
        guard let variable = member.as(VariableDeclSyntax.self), let binding = variable.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text, binding.accessorBlock == nil,
              !variable.modifiers.contains(where: { ["static", "class", "lazy"].contains($0.name.text) }) else { return nil }
        let attributes = variable.attributes.compactMap { $0.as(AttributeSyntax.self) }
        func attribute(_ name: String) -> AttributeSyntax? {
            attributes.first { $0.attributeName.trimmedDescription.split(separator: ".").last.map(String.init) == name }
        }
        if attribute("Transient") != nil { return nil }
        if variable.bindings.count > 1 {
            context?.diagnose(Diagnostic(node: Syntax(variable), message: Message("@Model needs one declaration for each property")))
        }
        self.name = name
        isLet = variable.bindingSpecifier.text == "let"
        hasValue = binding.initializer != nil
        options = ["Attribute", "Relationship"].compactMap { kind in
            attribute(kind).map { ", \(kind.lowercased()): SwiftData.Schema.\(kind)(\($0.arguments?.trimmedDescription ?? ""))" }
        }.joined()
    }
}

/// Only names the type for a missing context.
final class BasicContext: MacroExpansionContext {
    func makeUniqueName(_ name: String) -> TokenSyntax { "\(raw: name)" }
    func diagnose(_ diagnostic: Diagnostic) {}
    func location(of node: some SyntaxProtocol, at position: PositionInSyntaxNode, filePathMode: SourceLocationFilePathMode) -> AbstractSourceLocation? { nil }
    var lexicalContext: [Syntax] { [] }
}

public struct ModelMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let type = declaration.as(ClassDeclSyntax.self) else {
            context.diagnose(Diagnostic(node: Syntax(node), message: Message("@Model can only be applied to a class")))
            return []
        }
        let name = type.name.text
        let members = declaration.memberBlock.members
        let properties = members.compactMap { Property($0.decl, in: context) }
        let table = properties.map { property in
            "SwiftData._Property(\"\(property.name)\", \\\(name).\(property.name), isLet: \(property.isLet)\(property.options))"
        }
        let unique = members.compactMap { $0.decl.as(MacroExpansionDeclSyntax.self) }.filter { $0.macroName.text == "Unique" }
            .flatMap { $0.arguments.map(\.expression.trimmedDescription) }
        // The properties' own initial values go to the backing that the class starts with, and this one replaces it.
        let assigned = properties.compactMap { property -> String? in
            if !property.isLet { return "_\(property.name) = SwiftData._NoValue()" }
            return property.hasValue ? nil : "\(property.name) = backing.value(\"\(property.name)\")"
        }
        return [
            "public var _$backing = SwiftData._Backing()",
            """
            nonisolated public static let _properties: [SwiftData._Property] = [
                \(raw: table.joined(separator: ",\n    "))
            ]
            """,
            "nonisolated public static var _unique: [[PartialKeyPath<\(raw: name)>]] { [\(raw: unique.joined(separator: ", "))] }",
            """
            required public init(_backing backing: SwiftData._Backing) {
                \(raw: assigned.joined(separator: "\n    "))
                _$backing = backing
            }
            """,
        ]
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax, providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        guard let property = Property(member, in: nil as BasicContext?), !property.isLet else { return [] }
        return ["@SwiftData._PersistedProperty"]
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        // A file that is compiled on its own finds only the conformances that the macro names, not those that follow from them.
        if protocols.isEmpty { return [] }
        let extended: DeclSyntax = "extension \(raw: type.trimmedDescription): \(raw: protocols.map(\.trimmedDescription).joined(separator: ", ")) {}"
        return [extended.cast(ExtensionDeclSyntax.self)]
    }
}

public struct PersistedPropertyMacro: AccessorMacro, PeerMacro {
    public static func expansion(
        of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        guard let name = Property(declaration, in: nil as BasicContext?)?.name else { return [] }
        return [
            """
            @storageRestrictions(accesses: _$backing, initializes: _\(raw: name))
            init(initialValue) {
                _$backing.start("\(raw: name)", initialValue)
                _\(raw: name) = SwiftData._NoValue()
            }
            """,
            """
            get { _$backing.value("\(raw: name)", \\.\(raw: name), of: self) }
            """,
            """
            set { _$backing.set("\(raw: name)", newValue, of: self) }
            """,
        ]
    }

    public static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let name = Property(declaration, in: nil as BasicContext?)?.name else { return [] }
        return ["private var _\(raw: name): SwiftData._NoValue"]
    }
}

/// @Attribute, @Relationship and @Transient: @Model reads them.
public struct MarkMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] { [] }
}

/// #Unique, which @Model reads, and #Index, which changes no result.
public struct NoteMacro: DeclarationMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) throws -> [DeclSyntax] { [] }
}

public struct ModelActorMacro: MemberMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        ["nonisolated public let modelExecutor: any SwiftData.ModelExecutor", "nonisolated public let modelContainer: SwiftData.ModelContainer",
         """
         public init(modelContainer: SwiftData.ModelContainer) {
             modelExecutor = SwiftData.DefaultSerialModelExecutor(modelContext: SwiftData.ModelContext(modelContainer))
             self.modelContainer = modelContainer
         }
         """]
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        let extended: DeclSyntax = "extension \(raw: type.trimmedDescription): SwiftData.ModelActor {}"
        return [extended.cast(ExtensionDeclSyntax.self)]
    }
}

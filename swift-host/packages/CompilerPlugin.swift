// The part of swift-syntax that the toolchain leaves out. The compiler loads a macro from its library by name and never runs main().
@_exported import SwiftSyntaxMacros

public protocol CompilerPlugin {
    init()
    var providingMacros: [any Macro.Type] { get }
}
extension CompilerPlugin {
    public static func main() {}
}

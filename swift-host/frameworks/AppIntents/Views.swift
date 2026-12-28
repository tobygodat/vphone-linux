import Foundation
@_spi(Resources) import SwiftUI
import VPhoneStrings

/// Runs an intent in the app, as a tap on a button with an intent does, and then the intent that it opens.
@MainActor private func run(_ intent: any AppIntent) {
    Task { @MainActor in
        var next: (any AppIntent)? = intent
        do { while let intent = next { next = try await following(intent) } } catch {
            FileHandle.standardError.write(Data("The intent \(type(of: next!)) failed: \(error)\n".utf8))
        }
    }
}
private func following(_ intent: some AppIntent) async throws -> (any AppIntent)? { (try await intent.perform() as? any Opening)?.next }

extension Button {
    public init(intent: some AppIntent, @ViewBuilder label: () -> Group) { self.init(action: { run(intent) }, label: label) }
    public init(role: ButtonRole?, intent: some AppIntent, @ViewBuilder label: () -> Group) { self.init(role: role, action: { run(intent) }, label: label) }
    public init(_ key: LocalizedStringKey, role: ButtonRole? = nil, intent: some AppIntent) { self.init(role: role, intent: intent) { Text(key) } }
    @_disfavoredOverload public init(_ title: LocalizedStringResource, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, intent: intent) { Text(title) }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, intent: intent) { Text(String(title)) }
    }
    public init(_ key: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, intent: intent) { Label(key, systemImage: systemImage) }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, role: ButtonRole? = nil, intent: some AppIntent) {
        self.init(role: role, intent: intent) { Label(String(title), systemImage: systemImage) }
    }
}
extension Toggle {
    public init(isOn: Bool, intent: some AppIntent, @ViewBuilder label: () -> Group) {
        self.init(isOn: Binding(get: { isOn }, set: { _ in run(intent) }), label: label)
    }
    public init(_ key: LocalizedStringKey, isOn: Bool, intent: some AppIntent) { self.init(isOn: isOn, intent: intent) { Text(key) } }
    @_disfavoredOverload public init(_ title: some StringProtocol, isOn: Bool, intent: some AppIntent) {
        self.init(isOn: isOn, intent: intent) { Text(String(title)) }
    }
}

public struct SiriTipViewStyle: Sendable { public static let automatic = Self(), light = Self(), dark = Self() }
/// Shows nothing, because there is no Siri to give a tip about.
public struct SiriTipView: View {
    public init(intent: some AppIntent, isVisible: Binding<Bool>? = nil) {}
    public var body: some View {
        SideEffects.reached("SiriTipView", "there is no Siri, so no tip is shown")
        return EmptyView()
    }
}
public struct ShortcutsLinkStyle: Sendable {
    public static let automatic = Self(), automaticOutline = Self(), light = Self(), lightOutline = Self(), dark = Self(), darkOutline = Self()
}
/// A plain button in place of Apple's.
public struct ShortcutsLink: View {
    private let action: () -> Void
    public init(action: @escaping () -> Void = {}) { self.action = action }
    public var body: some View {
        Button("Shortcuts") {
            SideEffects.reached("ShortcutsLink", "there is no Shortcuts app to open")
            action()
        }
    }
}
extension View {
    public func siriTipViewStyle(_ style: SiriTipViewStyle) -> some View { self }
    public func shortcutsLinkStyle(_ style: ShortcutsLinkStyle) -> some View { self }
}

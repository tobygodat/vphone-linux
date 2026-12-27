import Foundation
import SwiftUI

// Localized titles of alerts, dialogs and tabs. In a file of their own, so that other apps don't link those.

extension Button {
    public init(_ key: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(key.resolved(), role: role, action: action)
    }
    public init(_ key: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(key.resolved(), systemImage: systemImage, role: role, action: action)
    }
}

extension View {
    public func alert(_ key: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group) -> some View {
        alert(Text(key), isPresented: isPresented, actions: actions)
    }
    public func alert(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group,
        @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        alert(Text(key), isPresented: isPresented, actions: actions, message: message)
    }
    public func alert<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        alert(Text(key), isPresented: isPresented, presenting: data, actions: actions)
    }
    public func alert<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: @escaping (Value) -> Group,
        @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        alert(Text(key), isPresented: isPresented, presenting: data, actions: actions, message: message)
    }

    public func confirmationDialog(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
        @ViewBuilder actions: @escaping () -> Group
    ) -> some View {
        confirmationDialog(Text(key), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions)
    }
    public func confirmationDialog(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
        @ViewBuilder actions: @escaping () -> Group, @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        confirmationDialog(Text(key), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions, message: message)
    }
    public func confirmationDialog<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(Text(key), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions)
    }
    public func confirmationDialog<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group, @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(
            Text(key), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions, message: message)
    }
}

extension Tab {
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: @escaping () -> Group) {
        self.init(key.resolved(), systemImage: systemImage, content: content)
    }
    public init(_ key: LocalizedStringKey, systemImage: String, value: some Hashable, @ViewBuilder content: @escaping () -> Group) {
        self.init(key.resolved(), systemImage: systemImage, value: value, content: content)
    }
}

extension View {
    public func searchable(
        text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey
    ) -> some View {
        searchable(text: text, placement: placement, prompt: Text(prompt))
    }
    public func searchable(
        text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey
    ) -> some View {
        searchable(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt))
    }
}

extension LabeledContent {
    public init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Group) { self.init(content: content) { Text(title) } }
    public init(_ title: LocalizedStringKey, value: some StringProtocol) { self.init(title) { Text(String(value)) } }
}

extension DisclosureGroup {
    public init(_ title: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Group) {
        self.init(isExpanded: isExpanded, content: content) { Text(title) }
    }
    public init(_ title: LocalizedStringKey, @ViewBuilder content: @escaping () -> Group) { self.init(content: content) { Text(title) } }
}

extension Menu {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Group) { self.init(key.resolved(), content: content) }
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Group, primaryAction: @escaping () -> Void) {
        self.init(key.resolved(), content: content, primaryAction: primaryAction)
    }
    public init(_ key: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Group) {
        self.init(key.resolved(), systemImage: systemImage, content: content)
    }
}

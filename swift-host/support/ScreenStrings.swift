import Foundation
import SwiftUI

// Localized titles of alerts and dialogs. In a file of their own, so that other apps don't link those.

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

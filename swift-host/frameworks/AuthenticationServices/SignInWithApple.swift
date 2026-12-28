import SwiftUI

/// Apple's button. Its logo is left out, and its look is not compared with an iPhone's.
public struct SignInWithAppleButton: View {
    public struct Label: Hashable, Sendable {
        let title: String
        public static let signIn = Self(title: "Sign in with Apple"), `continue` = Self(title: "Continue with Apple")
        public static let signUp = Self(title: "Sign up with Apple")
    }
    public struct Style: Hashable, Sendable {
        let name: String
        public static let black = Self(name: "black"), white = Self(name: "white"), whiteOutline = Self(name: "whiteOutline")
    }
    let label: Label
    let onRequest: (ASAuthorizationAppleIDRequest) -> Void
    let onCompletion: (Result<ASAuthorization, any Error>) -> Void
    @Environment(\.appleButtonStyle) private var style

    public init(_ label: Label = .signIn, onRequest: @escaping (ASAuthorizationAppleIDRequest) -> Void,
                onCompletion: @escaping (Result<ASAuthorization, any Error>) -> Void) {
        (self.label, self.onRequest, self.onCompletion) = (label, onRequest, onCompletion)
    }

    public var body: some View {
        Button {
            onRequest(ASAuthorizationAppleIDProvider().createRequest())
            say("SignInWithAppleButton")
            Task { onCompletion(.failure(ASAuthorizationError(.canceled))) }
        } label: {
            Text(verbatim: label.title)
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(style == .black ? .white : .black)
                .lineLimit(1)
                .frame(minWidth: 140, maxWidth: .infinity, minHeight: 30, idealHeight: 44, maxHeight: 64)
                .background(RoundedRectangle(cornerRadius: 6).fill(style == .black ? Color.black : Color.white))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black, lineWidth: style == .whiteOutline ? 1 : 0))
        }
        .buttonStyle(.plain)
    }
}
private struct AppleButtonStyleKey: EnvironmentKey { static let defaultValue = SignInWithAppleButton.Style.black }
extension EnvironmentValues {
    var appleButtonStyle: SignInWithAppleButton.Style {
        get { self[AppleButtonStyleKey.self] }
        set { self[AppleButtonStyleKey.self] = newValue }
    }
}
extension View {
    public func signInWithAppleButtonStyle(_ style: SignInWithAppleButton.Style) -> some View { environment(\.appleButtonStyle, style) }
}

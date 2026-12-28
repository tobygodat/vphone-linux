"""Check the stand-ins for signing in and for background tasks on Linux."""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import needed

APP = """import AuthenticationServices
import BackgroundTasks
import SwiftUI

@MainActor final class Account: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding, ASAuthorizationControllerDelegate {
    @Published var shown = "nobody"
    private var session: ASWebAuthenticationSession?

    func web() {
        let session = ASWebAuthenticationSession(url: URL(string: "https://example.com")!, callbackURLScheme: "app") { url, error in
            let failure = error.map { $0 as NSError }
            let closed = failure?.domain == ASWebAuthenticationSessionError.errorDomain && failure?.code == ASWebAuthenticationSessionError.canceledLogin.rawValue
            MainActor.assumeIsolated { self.shown = "web \\(url == nil) \\(closed)" }
        }
        self.session = session
        guard !session.start() else { return shown = "a page without a window" }
        session.presentationContextProvider = self
        let second = ASWebAuthenticationSession(url: URL(string: "https://example.com")!, callback: .https(host: "example.com", path: "/done")) { _, error in
            if case ASWebAuthenticationSessionError.canceledLogin? = error { MainActor.assumeIsolated { self.shown = "closed" } }
        }
        second.presentationContextProvider = self
        self.session = second
        if !second.start() || second.start() { shown = "started wrongly" }
    }
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { ASPresentationAnchor() }
    }

    func passkey() {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.com")
        let controller = ASAuthorizationController(authorizationRequests: [
            provider.createCredentialAssertionRequest(challenge: Data([1])), ASAuthorizationPasswordProvider().createRequest()])
        controller.delegate = self
        controller.performRequests()
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        if let error = error as? ASAuthorizationError, error.code == .canceled { shown = "passkey canceled \\(controller.authorizationRequests.count)" }
    }
}

struct Root: View {
    @StateObject private var account = Account()
    @State private var tasks = "none"
    @Environment(\\.authorizationController) private var authorization

    private func schedule() async {
        let scheduler = BGTaskScheduler.shared
        let first = scheduler.register(forTaskWithIdentifier: "refresh", using: nil) { $0.setTaskCompleted(success: true) }
        let again = scheduler.register(forTaskWithIdentifier: "refresh", using: nil) { _ in }
        let request = BGAppRefreshTaskRequest(identifier: "refresh")
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        var refused = false
        do {
            try scheduler.submit(request)
            try scheduler.submit(BGAppRefreshTaskRequest(identifier: "refresh"))
            try scheduler.submit(BGAppRefreshTaskRequest(identifier: "other"))
        } catch BGTaskScheduler.Error.tooManyPendingTaskRequests { refused = true } catch {}
        let waiting = await scheduler.pendingTaskRequests().count
        scheduler.cancel(taskRequestWithIdentifier: "refresh")
        let left = await scheduler.pendingTaskRequests().count
        tasks = "\\(first) \\(again) \\(refused) \\(waiting) \\(left)"
    }

    var body: some View {
        VStack {
            Text(account.shown)
            Text(tasks)
            Button("Web") { account.web() }
            Button("Passkey") { account.passkey() }
            Button("Async") {
                Task {
                    do { _ = try await authorization.performRequest(ASAuthorizationPasswordProvider().createRequest()) }
                    catch { account.shown = "async \\((error as? ASAuthorizationError)?.code == .canceled)" }
                }
            }
            Button("Tasks") { Task { await schedule() } }
            SignInWithAppleButton(.continue) { $0.requestedScopes = [.fullName, .email] } onCompletion: { result in
                if case .failure(ASAuthorizationError.canceled) = result { account.shown = "apple canceled" }
            }
            .signInWithAppleButtonStyle(.white)
        }
    }
}

@main struct Main: App {
    var body: some Scene {
        WindowGroup { Root() }
            .backgroundTask(.appRefresh("refresh")) { await Task.yield() }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        for name in ("AuthenticationServices", "BackgroundTasks"):
            self.assertIn(name, needed(f"import {name}"))
            self.assertNotIn(name, needed(f"// {name}"))


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_every_sign_in_ends_as_if_closed(self):
        steps = [["tap", "Web"], ["eventually", "closed", "5000"], ["tap", "Passkey"], ["eventually", "passkey canceled 2", "5000"],
                 ["tap", "Async"], ["eventually", "async true", "5000"], ["tap", "Continue with Apple"], ["eventually", "apple canceled", "5000"],
                 ["tap", "Tasks"], ["eventually", "true false true 1 0", "5000"]]
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            (temp / "Root.swift").write_text(APP)
            (temp / "checks.json").write_text(json.dumps({"sign in": steps}))
            result = subprocess.run([ROOT / "vphone", "swift", temp / "Root.swift", "--checks", temp / "checks.json",
                                     "--output", temp / "out"], capture_output=True, text=True, timeout=900)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        for line in ("Not real: ASWebAuthenticationSession: ", "Not real: ASAuthorizationController: ", "Not real: authorizationController: ",
                     "Not real: SignInWithAppleButton: ", "Not real: BGTaskScheduler.submit: ", "Ignored: backgroundTask(.appRefresh)"):
            self.assertIn(line, output)


if __name__ == "__main__":
    unittest.main()

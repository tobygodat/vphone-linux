"""Check apps with a web view, which names a page and loads none, on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support

SOURCE = """import SwiftUI
import WebKit
final class Model: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    @Published var state = "none"
    let view: WKWebView
    private var watch: NSKeyValueObservation?
    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.addUserScript(WKUserScript(source: "1", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(self, name: "page")
        view.navigationDelegate = self
        view.scrollView.isScrollEnabled = false
        watch = view.observe(\\.isLoading, options: [.new, .prior]) { view, change in
            print("loading", change.isPrior, change.newValue.map(String.init) ?? "-")
        }
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {}
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        print("asks", action.request.url?.absoluteString ?? "-")
        decisionHandler(action.request.url?.host == "blocked.example" ? .cancel : .allow)
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { print("starts") }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("finishes", webView.title ?? "-", webView.estimatedProgress, webView.canGoBack)
        webView.evaluateJavaScript("document.title") { value, error in
            print("script", value == nil, (error as? WKError)?.code == .javaScriptExceptionOccurred)
            self.state = "done"
        }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        print("fails", (error as NSError).code, webView.url?.absoluteString ?? "-")
        state = "failed"
    }
}
struct Web: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
struct Root: View {
    @StateObject private var model = Model()
    var body: some View {
        VStack {
            Button("Site") { model.view.load(URLRequest(url: URL(string: "https://example.com/news")!)); print("called") }
            Button("Blocked") { model.view.load(URLRequest(url: URL(string: "https://blocked.example")!)) }
            Button("Text") { model.view.loadHTMLString("<html><title>Terms</title>Hello</html>", baseURL: nil) }
            Text(model.state)
            Web(view: model.view).frame(height: 300)
        }
    }
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, found in (("// WebKit", False), ("import WebKit", True), ("import class WebKit.WKWebView", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("WebKit" in Support([path]).modules, found, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_a_site_fails_and_a_text_of_the_app_finishes(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({
                "site": [["tap", "Site"], ["expect", "https://example.com/news"], ["eventually", "failed", "5000"]],
                "blocked": [["tap", "Blocked"], ["eventually", "failed", "5000"]],
                "text": [["tap", "Text"], ["eventually", "done", "5000"], ["expect", "Web page"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertIn("Not real: WKWebView: an area names the page; no page is loaded and no script runs", output)
            report = json.loads((work / "out/swift-host/report.json").read_text())
            logs = {saved["name"]: (work / "out/swift-host" / saved["directory"] / "app.log").read_text().splitlines() for saved in report["results"]}
        self.assertEqual(logs["site"], ["loading true -", "loading false true", "called", "asks https://example.com/news", "starts",
                                        "loading true -", "loading false false", "fails -1009 -"])
        self.assertEqual(logs["blocked"][-1], "fails 102 -")
        self.assertNotIn("starts", logs["blocked"])
        self.assertEqual(logs["text"][-3:], ["loading false false", "finishes Terms 1.0 false", "script true true"])


if __name__ == "__main__":
    unittest.main()

"""HTML read into an attributed string, as recorded on iOS 27.2."""

import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = r"""import SwiftUI
import Foundation

struct Pages: View {
    func read(_ html: String) -> NSAttributedString? {
        try? NSAttributedString(
            data: Data(html.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil)
    }
    func lines(_ html: String) -> String { (read(html)?.string ?? "none").replacingOccurrences(of: "\n", with: "|") }
    func links(_ html: String) -> String {
        guard let text = read(html), let shown = try? AttributedString(text, including: \.swiftUI) else { return "none" }
        return shown.runs.map { "\(String(shown[$0.range].characters)) \($0.link?.absoluteString ?? "-")" }.joined(separator: "|")
    }

    var body: some View {
        Text(lines("<p><p>One<p><p>Two"))
        Text(lines("Three<br>Four<br/>Five"))
        Text(lines("a &amp; b &lt;c&gt; &#x27;d&#x27; caf&eacute;"))
        Text(lines("Before<p><pre><code>let a = 1\n  let b = 2\n</code></pre>\nAfter"))
        Text(lines("Many   spaces\n and <!-- hidden --> <i>lines</i>"))
        Text(links("Go to <a href=\"https:&#x2F;&#x2F;example.com&#x2F;a?b=1&amp;c=2\" rel=\"nofollow\">example.com</a> now"))
    }
}
"""
SHOWN = ["|One||Two|", "Three|Four|Five", "a & b <c> 'd' café", "Before||let a = 1|  let b = 2|After", "Many spaces and lines",
         "Go to  -|example.com https://example.com/a?b=1&c=2| now -"]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
class HTMLTests(unittest.TestCase):
    def test_html_becomes_text_with_links(self):
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "App.swift").write_text(APP)
            Path(tmp, "checks.json").write_text(json.dumps({"html": [["expect", text] for text in SHOWN]}))
            result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Pages", "--checks", "checks.json", "--json", "--output", "out"],
                                    cwd=tmp, capture_output=True, text=True, check=False)
            self.assertTrue(json.loads(result.stdout)["ok"], result.stdout + result.stderr[-2000:])


if __name__ == "__main__":
    unittest.main()

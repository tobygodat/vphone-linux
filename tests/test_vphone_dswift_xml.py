"""XML and the text calls that packages use to write it."""

import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = r"""import SwiftUI
import Foundation

final class Reader: NSObject, XMLParserDelegate {
    var found: [String] = []
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        found.append(name + (attributes["lat"] ?? ""))
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { found.append(string) }
}

struct Track: View {
    var body: some View {
        let text = NSMutableString(string: "<gpx>")
        let name: NSMutableString = "home"
        let _ = text.appendFormat("<wpt %@=\"%@\">%@</wpt>", "lat", "51.5", name)
        let _ = text.append("</gpx>")
        let reader = Reader()
        let parser = XMLParser(data: Data((text as NSString).description.utf8))
        let _ = parser.delegate = reader
        Text("read \(parser.parse() ? "yes" : "no")")
        Text(reader.found.joined(separator: " "))
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
class XMLTests(unittest.TestCase):
    def test_an_app_writes_and_reads_xml(self):
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "App.swift").write_text(APP)
            Path(tmp, "checks.json").write_text(json.dumps({"xml": [["expect", "read yes"], ["expect", "gpx wpt51.5 home"]]}))
            result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--view", "Track", "--checks", "checks.json", "--json", "--output", "out"],
                                    cwd=tmp, capture_output=True, text=True, check=False)
            self.assertTrue(json.loads(result.stdout)["ok"], result.stdout + result.stderr[-2000:])


if __name__ == "__main__":
    unittest.main()

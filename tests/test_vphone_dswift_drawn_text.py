"""Check text that an app draws or measures with UIKit, and formatters inside a text."""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""import SwiftUI
import UIKit

struct Root: View {
    private static let day: DateFormatter = {
        let day = DateFormatter()
        (day.dateFormat, day.locale, day.timeZone) = ("d MMM yyyy", Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "UTC"))
        return day
    }()
    private let font = UIFont.systemFont(ofSize: 20)
    private var sizes: String {
        let one = "Wide word".size(withAttributes: [.font: font]), same = ("Wide word" as NSString).size(withAttributes: [.font: font])
        let bold = NSAttributedString(string: "Wide word", attributes: [.font: UIFont.boldSystemFont(ofSize: 20)]).size()
        let two = "Wide word".boundingRect(with: CGSize(width: one.width - 5, height: 500), options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil)
        let spaced = "Wide word".size(withAttributes: [.font: font, .kern: 2])
        return "\(one == same) \(one.height == font.lineHeight) \(bold.width > one.width) \(two.height == 2 * one.height) \(two.width < one.width) \(Int((spaced.width - one.width).rounded()))"
    }
    private var picture: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { _ in
            "A < B".draw(at: CGPoint(x: 10, y: 5), withAttributes: [.font: font, .foregroundColor: UIColor.red])
            let middle = NSMutableParagraphStyle()
            middle.alignment = .center
            NSAttributedString(string: "Middle", attributes: [.font: font, .paragraphStyle: middle, .underlineStyle: 1]).draw(in: CGRect(x: 0, y: 50, width: 200, height: 40))
        }
    }
    private var layer: String {
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: 40, height: 20)
        layer.position = CGPoint(x: 100, y: 50)
        let first = layer.frame.origin
        layer.anchorPoint = .zero
        return "\(first.x) \(first.y) \(layer.position.x) \(layer.position.y) \(layer.frame.minX)"
    }
    var body: some View { VStack {
        Text("On \(Date(timeIntervalSince1970: 0), formatter: Self.day)")
        Text(sizes)
        Text(layer)
        Text(String(data: picture.pngData() ?? Data(), encoding: .utf8) == nil ? "no text" : "text")
        Image(uiImage: picture)
        Circle().fill(.angularGradient(Gradient(colors: [.red, .blue]), center: .center, startAngle: .zero, endAngle: .degrees(360))).frame(width: 20, height: 20)
    } }
}
"""


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class DrawnText(unittest.TestCase):
    def test_an_app_measures_and_draws_text(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"check": [
                ["expect", "On 1 Jan 1970"], ["expect", "true true true true true 18"], ["expect", "80.0 40.0 100.0 50.0 100.0"]]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            keep = os.environ.get("KEEP_DRAWN_TEXT")
            if keep:
                shutil.copytree(work / "out", keep, dirs_exist_ok=True)


if __name__ == "__main__":
    unittest.main()

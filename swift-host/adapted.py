"""Changes that let a package written for iOS compile for the default host. A package that isn't listed is built as it is."""

import re
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent / "packages"
IMPORT = re.compile(r"^([ \t]*)(?:@\w+[ \t]+)*import[ \t]+(?:(?:struct|class|enum|func|protocol)[ \t]+)?(\w+)[^\n;]*(?:;[ \t]*)?", re.M)


class Adaptation:
    def __init__(self, left_out, edits, added):
        """`left_out` matches names of files whose Apple types the host lacks; an app that calls them doesn't compile.
        `added` maps one of our files to a declaration that the package must have for the file to be needed."""
        self.left_out, self.edits, self.added = re.compile(left_out), edits, added

    def keeps(self, path):
        return not self.left_out.search(path.name)

    def apply(self, folder, name, modules):
        """Change the copies in a folder that web/packages.py made."""
        files = sorted(folder.rglob("*.swift"))
        for path in files:
            text = path.read_text(encoding="utf-8")
            for file, pattern, replacement in self.edits:
                if file in ("", path.name):
                    text = re.sub(pattern, replacement, text, flags=re.S | re.M)
            path.write_text(IMPORT.sub(lambda match: match[0] if match[2] in modules else match[1], text), encoding="utf-8")
        whole = "\n".join(path.read_text(encoding="utf-8") for path in files)
        return files + [Path(shutil.copy(HERE / name / file, folder)) for file, sign in self.added.items() if sign in whole]


ADAPTED = {
    "Kingfisher": Adaptation(
        r"AVAssetImage|PHPicker|PhotosPicker|PHLive|\+LivePhoto"
        r"|^(Deprecated|ImageDrawing|Filter|GraphicsContext|AnimatedImageView|DisplayLink|Runtime"
        r"|(TVMonogramView|NSButton|WKInterfaceImage|CPListItem)\+Kingfisher)\.swift$",
        [
            ("", r"let selector = \w+\(\"sharedApplication\"\)\s*guard .*?as\? UIApplication", "return UIApplication.shared"),
            # The browser that draws a picture turns it as its data says.
            ("Image.swift", r"(public var normalized: \w+ \{\n).*?\n    \}", r"\1        return base\n    }"),
            ("Image.swift", r"    func fixOrientation\(in context.*?\n    \}\n", ""),
            ("HasImageComponent+Kingfisher.swift", r"^(?:@available[^\n]*\n)?extension (?:UIAction|UICommand|UIBarItem)\s*:[^\n]*\n", ""),
            ("KFImageOptions.swift", r"    @available[^\n]*\n    public func loadTransition<T: Transition>.*?\n    \}\n", ""),
            ("String+SHA256.swift", r"(guard let data = base\.data[^\n]*\n).*?\n    \}\n", r"\1        return sha256Text(data)\n    }\n"),
        ],
        {"Hash.swift": "sha256Text(", "Drawing.swift": "struct KingfisherWrapper", "Borders.swift": "struct Border"}),
}

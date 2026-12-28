"""Changes that let a package written for iOS compile for the default host. A package that isn't listed is built as it is."""

import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent / "packages"
if str(HERE.parent / "web") not in sys.path:
    sys.path.append(str(HERE.parent / "web"))

from packages import PATCHES  # noqa: E402

IMPORT = re.compile(r"^([ \t]*)(?:@\w+[ \t]+)*import[ \t]+(?:(?:struct|class|enum|func|protocol)[ \t]+)?(\w+)[^\n;]*(?:;[ \t]*)?", re.M)


class Adaptation:
    def __init__(self, left_out, edits, added):
        """`left_out` matches names of files whose Apple types the host lacks; an app that calls them doesn't compile.
        `added` maps one of our files to a declaration that the package must have for the file to be needed."""
        self.left_out, self.edits, self.added = re.compile(left_out), edits, added

    def keeps(self, path):
        return not self.left_out.search(path.name)

    def apply(self, path, name, text, modules):
        """The text of one of the package's files, with iOS's side of each condition. Lines may move."""
        text = phone(text)
        for pattern, new in PATCHES.get(name, ()):
            text = re.sub(pattern, new, text)
        for file, pattern, new in self.edits:
            if file in ("", path.name):
                text = re.sub(pattern, new, text, flags=re.S | re.M)
        return IMPORT.sub(lambda match: match[0] if match[2] in modules else match[1], text)

    def files(self, name, texts):
        """Our own files that the package needs besides."""
        whole = "\n".join(texts)
        return [HERE / name / file for file, sign in self.added.items() if sign in whole]


def phone(text):
    """The text with iOS's side of each condition, for Linux."""
    return re.sub(r"^[ \t]*#(?:if|elseif)\b.*$", ios, text, flags=re.M)


def ios(line):
    text = re.sub(r"\bos\(\s*(iOS|Linux)\s*\)", lambda match: "os(Linux)" if match[1] == "iOS" else "os(iOS)", line[0])
    return re.sub(r"\btargetEnvironment\(\s*simulator\s*\)", "os(Linux)", text)


def unchanged(function, call):
    """An edit that gives a function in ImageDrawing.swift a body the host can do."""
    return ("ImageDrawing.swift", rf"^(    public func {function}\([^{{]*\{{\n).*?^    \}}\n", rf"\1        {call}\n    }}\n")


NODE_TYPES = """\
    cmark_gfm_core_extensions_ensure_registered()
    let parser = cmark_parser_new(CMARK_OPT_DEFAULT)
    for name in ["table", "strikethrough"] { cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name)) }
    let text = "| a |\\\\n| - |\\\\n\\\\n~~a~~\\\\n"
    cmark_parser_feed(parser, text, text.utf8.count)
    let document = cmark_parser_finish(parser)
    let table = cmark_node_first_child(document), row = cmark_node_first_child(table)
    CMARK_NODE_TABLE = cmark_node_get_type(table)
    CMARK_NODE_TABLE_ROW = cmark_node_get_type(row)
    CMARK_NODE_TABLE_CELL = cmark_node_get_type(cmark_node_first_child(row))
    CMARK_NODE_STRIKETHROUGH = cmark_node_get_type(cmark_node_first_child(cmark_node_next(table)))
    cmark_node_free(document)
    cmark_parser_free(parser)
"""

ADAPTED = {
    "Kingfisher": Adaptation(
        r"AVAssetImage|PHPicker|PhotosPicker|PHLive|\+LivePhoto"
        r"|^(Deprecated|Filter|AnimatedImageView|DisplayLink|Runtime"
        r"|(TVMonogramView|NSButton|WKInterfaceImage|CPListItem)\+Kingfisher)\.swift$",
        [
            ("", r"let selector = \w+\(\"sharedApplication\"\)\s*guard .*?as\? UIApplication", "return UIApplication.shared"),
            # The host has the photo picker, but no live photos.
            ("", r"\bcanImport\(PhotosUI\)", "false"),
            # Foundation on Linux marks these unavailable.
            ("", r"\bNSURLAuthenticationMethodServerTrust\b", "_vphoneServerTrustMethod"),
            ("", r"\bprotectionSpace\.serverTrust\b", "protectionSpace._vphoneServerTrust"),
            # The browser that draws a picture turns it as its data says.
            ("Image.swift", r"(public var normalized: \w+ \{\n).*?\n    \}", r"\1        return base\n    }"),
            ("Image.swift", r"    func fixOrientation\(in context.*?\n    \}\n", ""),
            unchanged("blurred", 'unchanged(base, "blur")'),
            unchanged("tinted", 'unchanged(base, "tint")'),
            unchanged("adjusted", 'unchanged(base, "color control")'),
            # Nothing is decoded ahead of time here, so the picture is ready as it is.
            unchanged("decoded", "base"),
            ("ImageDrawing.swift", r"(static func create\(ref: CGImage\) -> CGImage\? \{\n).*?\n    \}\n", r"\1        return ref\n    }\n"),
            ("HasImageComponent+Kingfisher.swift", r"^(?:@available[^\n]*\n)?extension (?:UIAction|UICommand|UIBarItem)\s*:[^\n]*\n", ""),
            ("KFImageOptions.swift", r"    @available[^\n]*\n    public func loadTransition<T: Transition>.*?\n    \}\n", ""),
            ("String+SHA256.swift", r"(guard let data = base\.data[^\n]*\n).*?\n    \}\n", r"\1        return sha256Text(data)\n    }\n"),
        ],
        {"Hash.swift": "sha256Text(", "Drawing.swift": "struct KingfisherWrapper"}),
    # Its own filters need Core Image. Linux has no memory warnings, no lzfse and no Objective-C runtime.
    "Nuke": Adaptation(r"\+CoreImage\.swift$", [
        ("Cache.swift", r"^    private let memoryPressure: [^\n]*\n", ""),
        ("Cache.swift", r"^        self\.memoryPressure = .*?self\.memoryPressure\.resume\(\)\n", ""),
        ("Cache.swift", r"^        memoryPressure\.cancel\(\)\n", ""),
        ("DataCache.swift", r"\btry \(data as NSData\)\.(?:de)?compressed\(using: \.lzfse\) as Data", "data"),
        # Foundation on Linux answers what a delegate leaves out, and never tells it of a new or waiting task.
        ("DataLoader.swift", r"^ *\(delegate as\? \w+\)\?\.urlSession\?\(session, (?:didCreateTask|taskIsWaitingForConnectivity): task\)\n", ""),
        ("DataLoader.swift", r"\.urlSession\?\(", ".urlSession("),
        ("DataLoader.swift", r"^ *task\.prefersIncrementalDelivery = [^\n]*\n", ""),
        # The browser decodes each picture.
        ("ImageDecompression.swift", r"^ *objc_setAssociatedObject\([^\n]*\n", ""),
        ("ImageDecompression.swift", r"\bobjc_getAssociatedObject\([^\n]*", "nil"),
        ("ImageEncoders+ImageIO.swift", r"\blet data = CFDataCreateMutable\(nil, 0\)", "case let data = NSMutableData()"),
        ("ImageEncoders+ImageIO.swift", r"\[\s*kCGImageDestinationLossyCompressionQuality: \w+\s*\]", "[:]"),
        ("ImageEncoders+ImageIO.swift", r"\breturn data as Data\b", "return Data(referencing: data)"),
        ("ImageProcessors+GaussianBlur.swift", r"\btry CoreImageFilter\.applyFilter\([^\n]*", "unchanged(image)"),
        ("ImageProcessors.swift", r"^extension ImageProcessing where Self == ImageProcessors\.CoreImageFilter \{.*?^\}\n", ""),
    ], {"Blur.swift": "unchanged(image)"}),
    # Its view takes a TupleView of its content and its placeholder.
    "Request": Adaptation(
        r"(?!)",
        [
            ("RequestView.swift", r"struct RequestView<Content, Placeholder> : View where Content: View, Placeholder: View", "struct RequestView: View"),
            ("RequestView.swift", r"@ViewBuilder (content: @escaping \(\w+\?\) -> )TupleView<\(Content, Placeholder\)>", r"@PartsBuilder \1[Group]"),
            ("RequestView.swift", r"TupleView<\(Content, Placeholder\)>", "[Group]"),
            ("RequestView.swift", r"\.value\.([01])\b", r"[\1]"),
        ],
        {"Parts.swift": "struct RequestView"}),
    # The host has no guides at the bars of a controller, and what Debugging.swift changes can't be changed on Linux.
    "SnapKit": Adaptation(r"LayoutSupport|^Debugging\.swift$", [], {"Associated.swift": "objc_setAssociatedObject("}),
    # It asks the linker for these, and an app here shows the linker none of its own names. A small text has them all.
    "swift-markdown-ui": Adaptation(r"(?!)", [
        ("MarkdownParser.swift", r"^    func findNodeType\(.*?^    dlclose\(handle\)\n", NODE_TYPES)], {}),
    "FancyScrollView": Adaptation(r"^View\+(?:hideNavigationBar|navigationAllow)", [
        # The host's GeometryReader takes what a ViewBuilder makes.
        ("", r"(GeometryReader \{ geometry) -> (?:Text|AnyView) in$", r"\1 in"),
        ("AppleMusicStyleScrollView.swift", r"^( +)DispatchQueue\.main\.async", r"\1let _: Void = DispatchQueue.main.async"),
        ("AppleMusicStyleScrollView.swift", r"return Text\(\"\"\)", 'Text("")'),
        ("HeaderScrollView.swift", r"return AnyView\($", "AnyView("),
    ], {"Navigation.swift": "struct FancyScrollView"}),
}

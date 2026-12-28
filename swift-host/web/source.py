"""Prepare a private copy of an app's Swift for Linux: no Objective-C runtime, and iOS conditions that hold."""

import re

IMPORT = re.compile(r"^([ \t]*(?:@\w+[ \t]+)*import[ \t]+\w+[ \t]*)$", re.M)
MODULE = re.compile(
    r"^\s*(?:@\w+(?:\(\w+\))?\s+)*(?:public |internal |private )?import\s+"
    r"(?:(?:class|struct|func|enum|protocol|var|let|typealias)\s+)?(\w+)", re.M)
OBJC = re.compile(r"(?<![\w`])@objc(?:Members)?(?:\([^)\n]*\))?")
SELECTOR = re.compile(
    r"#selector\(\s*(?:getter:\s*|setter:\s*)?(?:[\w`]+\.)*`?(\w+)`?\s*(?:\([^()]*\))?"
    r"(?:\s+as\s+[^()]*(?:\([^()]*\)[^()]*)*)?\s*\)")
COLLECTIONS = ("NSSet", "NSOrderedSet", "NSPredicate", "NSCompoundPredicate", "NSComparisonPredicate", "NSExpression",
               "NSSortDescriptor", "NSMutableSet")
RELATE = """extension NSManagedObject {
    func _vphoneRelate(_ key: String, _ value: Any, adding: Bool) {
        let given = (value as? Set<AnyHashable>) ?? Set([value as? AnyHashable].compactMap { $0 })
        let now: Set<AnyHashable>? = _genValue(key)
        _genSetValue((adding ? (now ?? []).union(given) : (now ?? []).subtracting(given)) as Set<AnyHashable>?, key)
    }
}
"""


def imports(text):
    return set(MODULE.findall(text))


def bare(text):
    return re.sub(r"//[^\n]*", " ", re.sub(r"/\*.*?\*/", " ", text, flags=re.S))


def mask(text):
    """Blank out comments and strings, keeping every position."""
    pattern = r'//[^\n]*|/\*.*?\*/|""".*?"""|"(?:\\.|[^"\\\n])*"'
    return re.sub(pattern, lambda match: re.sub(r"[^\n]", " ", match[0]), text, flags=re.S)


def split(text):
    """Split a parameter list at its own commas."""
    parts, depth, current = [], 0, ""
    for character in text:
        if character == "," and not depth:
            parts.append(current)
            current = ""
            continue
        depth += (character in "([<{") - (character in ")]>}")
        current += character
    return [part for part in [*parts, current] if part.strip()]


def selectors(texts):
    return {match[1] for text in texts for match in SELECTOR.finditer(text)}


def methods(text, names, tag):
    """Swift that registers this file's methods the selectors name, and the functions that do so."""
    raw = mask(text)
    masked = raw.replace("->", "  ")
    types = {match.end() - 1: match for match in re.finditer(
        r"\b(class|extension|struct|enum|actor|protocol)\s+([A-Z][\w.]*)[^{}()]*\{", masked)}
    found = {match.start(): match for match in re.finditer(r"\bfunc\s+`?(\w+)`?\s*\(", masked) if match[1] in names}
    scopes, code, calls = [], [], []
    for i, character in enumerate(masked):
        if i in found and scopes and all(scopes) and scopes[-1][0] in ("class", "extension"):
            match, end, depth = found[i], found[i].end(), 1
            while end < len(masked) and depth:
                depth += (masked[end] == "(") - (masked[end] == ")")
                end += 1
            before = masked[max(0, masked.rfind("\n", 0, i) - 60):i].split("}")[-1].split("{")[-1]
            takes_closure = "->" in raw[match.end():end - 1]
            if takes_closure or re.search(r"\bstatic\b|\bclass\s*$", before) or any(scope[2] for scope in scopes[1:]):
                continue
            arguments = []
            for n, parameter in enumerate(split(masked[match.end():end - 1])):
                label, kind = parameter.split(":", 1)
                label, kind = label.split()[0], re.sub(r"@\w+|\binout\b", "", kind.split("=")[0]).strip()
                if kind.endswith("!"):
                    kind = kind[:-1] + "?"
                arguments.append(("" if label == "_" else f"{label}: ") + f"_vphoneArgument(arguments, {n}, ({kind}).self)")
            owner, name = ".".join(scope[1] for scope in scopes), f"_vphoneMethod_{tag}_{len(calls)}"
            code.append(
                f'func {name}() {{ _vphoneAddMethod("{match[1]}") {{ target, arguments in '
                f"guard let target = target as? {owner} else {{ return false }}; {owner}._{name}(target, arguments); return true }} }}\n"
                f"extension {owner} {{ @MainActor fileprivate static func _{name}(_ target: {owner}, _ arguments: [Any]) "
                f"{{ _ = target.{match[1]}({', '.join(arguments)}) }} }}")
            calls.append(f"{name}()")
        if character == "{":
            head = types.get(i)
            line = head and masked[max(0, head.start() - 40):head.start()].split("\n")[-1]
            scopes.append(head and (head[1], head[2], bool(re.search(r"\bprivate\b", line))))
        elif character == "}" and scopes:
            scopes.pop()
    return "\n".join(code) + "\n" if code else "", calls


def listing(calls):
    return "import UIKit\nlet _vphoneModuleMethods: Void = {\n    " + "\n    ".join(calls) + "\n}()\n"


def getter(kind, name):
    if re.fullmatch(r"U?Int\d*", kind):
        return f'_genInteger("{name}")'
    if kind in ("Double", "Float", "Bool"):
        return f'_gen{kind}("{name}")'
    if kind == "NSNumber?":
        return f'_genNumber("{name}")'
    return f'_genValue("{name}")' + ("" if kind.endswith(("?", "!")) else "!")


def managed(text):
    """Give @NSManaged members the bodies that Core Data makes at run time."""
    def variable(match):
        kind = match[3].strip()
        return (f'{match[1].replace("dynamic", "")}var {match[2]}: {kind} {{ get {{ {getter(kind, match[2])} }} '
                f'set {{ _genSetValue(newValue, "{match[2]}") }} }} ')

    def accessor(match):
        key = match[3][0].lower() + match[3][1:]
        adding = "true" if match[2] == "addTo" else "false"
        return f'{match[1]}func {match[2]}{match[3]}(_ {match[4]}: {match[5]}) {{ _vphoneRelate("{key}", {match[4]}, adding: {adding}) }}'

    text = re.sub(r"@NSManaged\s+((?:(?:public|open|internal|fileprivate|private|dynamic)\s+)*)var\s+(\w+)\s*:\s*([^\n{=/]+)",
                  variable, text)
    return re.sub(r"@NSManaged\s+((?:(?:public|open|internal)\s+)*)func\s+(addTo|removeFrom)(\w+)\(_\s+(\w+):\s*([\w.]+)\)",
                  accessor, text)


def transform(text, ios=True):
    """Lines keep their numbers. Without `ios`, conditions read as they do on Linux."""
    def condition(match):
        line = re.sub(r"\bos\(\s*(iOS|Linux)\s*\)", lambda m: "os(Linux)" if m[1] == "iOS" else "os(iOS)", match[0])
        return re.sub(r"\btargetEnvironment\(\s*simulator\s*\)", "os(Linux)", line)

    if ios:
        text = re.sub(r"^[ \t]*#(?:if|elseif)\b.*$", condition, text, flags=re.M)
    text = without_previews(text) if "#Preview" in text else text
    # Foundation has both on Linux, and then these don't compile.
    text = re.sub(r"^((?:public )?func < ?\(lhs: NSNumber, rhs: NSNumber\))", r"@_disfavoredOverload \1", text, flags=re.M)
    if re.search(r"\bextension CGFloat\b", text):
        text = re.sub(r"(?<![\w.])(?<!func )abs\(", "Swift.abs(", text)
    text = re.sub(r"@UIApplicationMain\b", "@main", text)
    text = re.sub(r"^([ \t]*(?:@\w+[ \t]+)*import[ \t]+)UIKit\.\w+", r"\1UIKit", text, flags=re.M)
    text = re.sub(r"^([ \t]*(?:@\w+[ \t]+)*import[ \t]+)Darwin(?:\.\w+)*[ \t]*$", r"\1Glibc", text, flags=re.M)
    text = re.sub(r"^[ \t]*import[ \t]+ObjectiveC(?:\.\w+)*[ \t]*$", "", text, flags=re.M)
    text = re.sub(r"\bFoundation\.(?=URL(?:Session|Request|Response|Protocol|Cache|Credential|AuthenticationChallenge)|HTTP)",
                  "FoundationNetworking.", text)
    # Foundation on Linux marks these unavailable; the shims have stand-ins.
    for name, stand_in in (
        (".waitsForConnectivity =", "._vphoneWaitsForConnectivity ="),
        ("NSURLAuthenticationMethodServerTrust", "_vphoneServerTrustMethod"),
        ("NSURLAuthenticationMethodClientCertificate", "_vphoneClientCertificateMethod"),
        ("protectionSpace.serverTrust", "protectionSpace._vphoneServerTrust"),
        ("Unmanaged<CFString>", "Unmanaged<AnyObject>"),
        ("MeasurementFormatter", "_VphoneMeasurementFormatter"),
    ):
        text = text.replace(name, stand_in)
    text = re.sub(r"Unmanaged\.passRetained\((\w+) as CFString\)", r"Unmanaged.passRetained(\1 as AnyObject)", text)
    text = re.sub(r"(?<![\w.])Progress\(\)", "Progress(totalUnitCount: 0)", text)
    # There is no certificate to observe. Many apps copy these lines from the WebView package.
    text = re.sub(r"[ \t]*subscriber\(for: \\\.serverTrust\),\n", "\n", text)
    text = re.sub(r"(\bpthread_mutexattr_settype\([^,\n]+, *)(PTHREAD_MUTEX_\w+)\)", r"\1Int32(\2))", text)
    text = re.sub(r"\bNSSelectorFromString\(", "_vphoneSelector(", text)
    if "UTType" in text:
        text = IMPORT.sub(r"\1; import UniformTypeIdentifiers", text, count=1)
    if re.search(r"@FetchRequest\b|\bFetchedResults\b|\bmanagedObjectContext\b", text) and "CoreData" not in imports(text):
        text = IMPORT.sub(r"\1; import CoreData", text, count=1)
    if "selector" in text or "removeObserver(self" in text:
        text = re.sub(r"(NotificationCenter\.default|\bnotificationCenter|\bcenter)\.removeObserver\(",
                      r"\1._vphoneRemoveObserver(", text)
    if SELECTOR.search(text) or any(name in text for name in
                                    ("_vphoneSelector(", "NSKeyValueObservation", "selector:", "_vphoneRemoveObserver")):
        text = IMPORT.sub(r"\1; import UIKit", text, count=1)
    text = SELECTOR.sub(lambda match: f'_vphoneSelector("{match[1]}", _vphoneModuleMethods)', text)
    return managed(OBJC.sub("", text))


def without_previews(text):
    """Leave out #Preview blocks, which only Xcode's canvas runs. Lines keep their numbers."""
    for match in reversed(list(re.finditer(r"^(?:[ \t]*@available\([^)\n]*\)[ \t]*\n)*[ \t]*#Preview\b", mask(text), re.M))):
        masked, depth, end = mask(text), 0, match.end()
        while end < len(text):
            depth += (masked[end] in "({") - (masked[end] in ")}")
            end += 1
            if not depth and masked[end - 1] == "}":
                break
        text = text[:match.start()] + re.sub(r"[^\n]", "", text[match.start():end]) + text[end:]
    return text


def core_data(texts):
    """Swift that picks Core Data's own classes where Foundation on Linux has others of the same names."""
    code = "\n".join(map(bare, texts))
    if "CoreData" not in imports(code):
        return ""
    return "import WebCoreData\n" + "".join(
        f"public typealias {name} = WebCoreData.{name}\n" for name in COLLECTIONS
        if not re.search(rf"\b(?:class|struct|typealias) {name}\b", code))


def launch(texts):
    """Swift that makes the app's delegates, which UIKit finds by class name on iOS."""
    code = "\n".join(map(bare, texts))
    declared = re.findall(r"(?<!\w)(?<!private )(?<!fileprivate )class\s+(\w+)\s*:\s*([^{]*)\{", code)
    declared += re.findall(r"\bextension\s+(\w+)\s*:\s*([^{]*)\{", code)
    scenes = [name for name, bases in declared if re.search(r"UI(Window)?SceneDelegate", bases)]
    names = dict.fromkeys([name for name, bases in declared if "UIApplicationDelegate" in bases] + scenes)
    body = [f"_vphoneDelegates[ObjectIdentifier({name}.self)] = {{ {name}() }}" for name in names]
    if scenes:
        body.append(f"UIApplication.shared.sceneDelegateType = {scenes[0]}.self")
    text = "import UIKit\n"
    if "AVAudioSession" in code and ".observe(" in code:
        text += "import AVFoundation\nextension AVAudioSession: _VphoneObservable {}\n"
    if chosen := core_data(texts):
        text += chosen + RELATE
    return (text + '@_cdecl("vphone_delegates") public func vphone_delegates() { MainActor.assumeIsolated {\n    '
            + "\n    ".join(body) + "\n} }\n")


def models(text, texts):
    """Adjust the engine's Core Data classes to what Xcode generates."""
    code = "\n".join(map(bare, texts))
    text = re.sub(r"\nextension (\w+): Identifiable \{\}", lambda match: "" if re.search(
        rf"\b(?:extension|class)\s+{match[1]}\s*:[^{{]*\bIdentifiable\b", code) else match[0], text)

    def decimal(match):
        body = re.sub(r'(_genValue\("\w+"\))', r"(\1 as Decimal?).map { NSDecimalNumber(decimal: $0) }", match[2])
        return match[1] + "NSDecimalNumber?" + body.replace("newValue", "newValue?.decimalValue")

    return re.sub(r"(public var \w+: )Decimal\?(.*?\n    \})", decimal, text, flags=re.S)


def symbols(text):
    """Extend the generated asset names to the places that this engine reads them from."""
    text = text.partition("#if canImport(UIKit)\n")[0]
    text = re.sub(r'(Resource)\(name: ("(?:[^"\\]|\\.)*")\)', r"\1(name: \2, bundle: .main)", text)
    parts = [text, "import UIKit\n"]
    for resource, owner, kind, value in (
        ("Color", "ShapeStyle where Self == Color", "Color", "Color(ColorResource.{})"),
        ("Color", "UIColor", "UIColor", "UIColor(resource: .{})"),
        ("Image", "UIImage", "UIImage", "UIImage(resource: .{})"),
    ):
        names = [name for name in re.findall(rf"(?m)^    nonisolated static let (`?\w+`?) = {resource}Resource", text) if name != "accent"]
        if names and f"extension {owner} {{" not in text:
            lines = (f"    static var {name}: {kind} {{ MainActor.assumeIsolated {{ {value.format(name)} }} }}\n" for name in names)
            parts.append(f"extension {owner} {{\n" + "".join(lines) + "}\n")
    return "".join(parts)

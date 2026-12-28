"""Build modules that apps import by name: swiftui-web's own shadows of Apple's modules, adapted to Linux, and ours."""

import re
import shutil
import subprocess
from pathlib import Path

from reports import MODULES as REPORTS
from reports import insert

HERE = Path(__file__).resolve().parent
MODULES = """VphoneFoundation Combine CoreBluetooth CoreData CoreGraphics CoreImage ImageIO MobileCoreServices CoreServices
UniformTypeIdentifiers os OSLog Security Network SystemConfiguration LocalAuthentication SafariServices QuartzCore CoreText
Vision Symbols Compression Accelerate CommonCrypto simd Metal MetalKit MessageUI MultipeerConnectivity CoreLocationUI CoreMedia CoreVideo""".split()
# Modules with the declarations an app needs to compile and start, but no device, account or service behind them.
STAND_INS = """ARKit ActivityKit AuthenticationServices BackgroundTasks CloudKit Contacts CoreBluetooth CoreHaptics CoreLocation CoreMotion
CoreTelephony EventKit FoundationModels GameKit HealthKit LocalAuthentication MediaPlayer MessageUI Metal MetalKit Network Photos Security
MultipeerConnectivity Speech StoreKit SystemConfiguration Translation UserNotifications Vision WatchConnectivity WeatherKit""".split()
for stand_in in sorted((HERE / "modules").glob("*/StandIn.swift")):
    MODULES.append(stand_in.parent.name)
    STAND_INS.append(stand_in.parent.name)
HEICS = """import VphoneFoundation
public let kCGImagePropertyHEICSDictionary: CFString = "{HEICS}"
public let kCGImagePropertyHEICSDelayTime: CFString = "DelayTime"
public let kCGImagePropertyHEICSUnclampedDelayTime: CFString = "UnclampedDelayTime"
public let kCGImagePropertyHEICSLoopCount: CFString = "LoopCount"
"""
DRAWING = """import UIKitWebCore
/// Drawing goes to the engine's recorder.
public typealias CGContext = UIGraphicsRecordingContext
public typealias CGPath = UIKitWebCore.CGPath
public typealias CGMutablePath = UIKitWebCore.CGMutablePath
public typealias CGPathFillRule = UIKitWebCore.CGPathFillRule
public typealias CGGradient = UIGraphicsGradient
public typealias CGGradientDrawingOptions = UIKitWebCore.CGGradientDrawingOptions
public typealias CAShapeLayerLineCap = CGLineCap
public typealias CAShapeLayerLineJoin = CGLineJoin
public typealias CAAction = UIKitWebCore.CAAction
"""
TRUST = """import FoundationNetworking
extension URLProtectionSpace { public var _vphoneServerTrust: SecTrust? { nil } }
extension URLCredential {
    public convenience init(trust: SecTrust) { fatalError("vphone: server certificates are not available") }
}
"""
STATUS = """public func SCError() -> Int32 { 0 }
public func SCErrorString(_ status: Int32) -> String { "vphone: network status \\(status)" }
"""
# Files of ours beside the engine's.
ADDED = {
    "CoreGraphics": {"Drawing.swift": "import UIKitWebCore\npublic typealias CGBlendMode = UIKitWebCore.CGBlendMode\n"},
    "ImageIO": {"HEICS.swift": HEICS}, "QuartzCore": {"Drawing.swift": DRAWING}, "Security": {"ServerTrust.swift": TRUST},
    "SystemConfiguration": {"Errors.swift": STATUS},
}
# (file, pattern, replacement): each must match, so that a new engine pin can't drop one silently.
EDITS = {
    "VphoneFoundation": [
        ("CoreFoundation.swift", r'domain\?\.string \?\? ""', r'domain.map { "\\($0)" } ?? ""'),
        ("Trust.swift", r"\bhostname\?\.string\b", r'hostname.map { "\\($0)" }'),
    ],
    # Core Image has the same type, and a file that sees two couldn't name either.
    "ImageIO": [("ImageSource.swift", r"public enum CGImagePropertyOrientation[^}]*\}",
                 "public typealias CGImagePropertyOrientation = WebCoreImage.CGImagePropertyOrientation"),
                ("ImageSource.swift", r"(?m)^import WebGraphics$", "import WebGraphics\nimport WebCoreImage")],
    "os": [
        ("os.swift", r"(?ms)^public struct OSAllocatedUnfairLock.*?(?=^// MARK: Signposts)", ""),
        ("os.swift", r"(?m)^(public func os_log\(.*_ args: )CVarArg\.\.\.", r"\1Any..."),
        ("os.swift", r"(?m)^(func _osLog\(.*_ args: )\[CVarArg\]", r"\1[Any]"),
    ],
    "OSLog": [("OSLog.swift", r"(?m)^@_exported import os$", "@_exported import os\nimport VphoneFoundation")],
    "Vision": [
        ("Vision.swift", r"(?m)^#if !canImport\(ObjectiveC\)", "#if false"),
        ("Vision.swift", r"([^.A-Za-z])CGImagePropertyOrientation", r"\1ImageIO.CGImagePropertyOrientation"),
    ],
}


def sources(module, engine, out):
    """Copy a module's Swift: ours, the engine's shadow of it, or both."""
    graphics = engine / "Packages/WebGraphics/Sources"
    out.mkdir(parents=True)
    given = [engine / "Packages/Shadows/Sources" / module, HERE / "modules" / module]
    paths = [path for folder in given if folder.is_dir() for path in sorted(folder.rglob("*.swift"))]
    if module == "VphoneFoundation":
        paths += [graphics / "WebFoundation" / f"{name}.swift" for name in ("CoreFoundation", "Trust", "OSLogFormat")]
        formats = (graphics / "WebFoundationFormats/MoreFormats.swift").read_text()
        formatter = re.search(r"^open class DateComponentsFormatter.*?^\}", formats, re.M | re.S)[0]
        initializer = "    public override init() { super.init() }"
        (out / "DateComponentsFormatter.swift").write_text("import Foundation\n" + formatter.replace(
            initializer, initializer + "\n    public required init?(coder: NSCoder) { super.init(coder: coder) }"
        ) + "\n")
    if module == "ImageIO":
        paths += [graphics / "WebImageIO/ImageSource.swift", graphics / "WebImageDestination/ImageDestination.swift"]
    for path in paths:
        shutil.copy(path, out)
    for name, text in ADDED.get(module, {}).items():
        (out / name).write_text(text)
    for path in out.glob("*.swift"):
        text = path.read_text().replace("os(WASI)", "os(Linux)").replace("WASILibc", "Glibc")
        if module != "VphoneFoundation":
            text = re.sub(r"(?m)^(@_exported )?import WebFoundation( .*)?$", r"\1import VphoneFoundation", text)
            text = re.sub(r"(import (?:enum|struct|typealias|func|protocol|class)) WebFoundation\.", r"\1 VphoneFoundation.", text)
        text = re.sub(r"(?m)^(@_exported )?import CoreFoundation$", r"\1import VphoneFoundation", text)
        if module == "ImageIO":
            text = re.sub(r"(?m)^@_exported import Web.*\n", "", text).replace("@_exported import VphoneFoundation", "import VphoneFoundation")
        path.write_text(text)
    for name, pattern, replacement in EDITS.get(module, ()):
        text, count = re.subn(pattern, replacement, (out / name).read_text())
        if not count:
            raise ValueError(f"{module}/{name} no longer has {pattern!r}. Update the engine pin and shims.py together")
        (out / name).write_text(text)
    for (owner, name), places in REPORTS.items():
        if owner == module:
            (out / name).write_text(insert((out / name).read_text(), places, f"{module}/{name}"))
    return sorted(map(str, out.glob("*.swift")))


def build(engine, flags, library, work):
    """Write the modules to the library folder and link them into one shared library."""
    objects = []
    for module in MODULES:
        files = sources(module, engine, work / module)
        target = work / f"{module}.o"
        result = subprocess.run(
            ["swiftc", "-parse-as-library", "-O", "-wmo", "-Xcc", "-fPIC", "-swift-version", "6", "-suppress-warnings",
             "-package-name", "vphone", "-module-name", module, "-emit-module", "-emit-module-path",
             str(library / f"{module}.swiftmodule"), "-c", "-o", str(target), "-I", str(library), *flags, *files],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
        if result.returncode:
            raise ValueError(f"Module {module} exited {result.returncode}\n{result.stdout}")
        objects.append(str(target))
    return objects

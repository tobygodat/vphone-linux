"""Add the small Swift modules and files that an app's own code asks for. Other apps build as before."""

import hashlib
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
NEEDS = {
    "VPhoneAssets": re.compile(r"\b(?:Color|Image)\(\s*(?:decorative\s*:|(?!\w+\s*:)[^\s)])|\b(?:Color|Image)Resource\b"),
    "VPhoneStrings": re.compile(r"\bLocalizedString(?:Key|Resource)\b|\bLocalizationValue\b|\bString\(\s*localized\s*:|\bAttributedString\b"),
    "VPhoneStorage": re.compile(r"\bAppStorage\b"),
    "VPhoneRelativeDates": re.compile(r"\bRelativeDateTimeFormatter\b"),
    "VPhoneDurations": re.compile(r"\bDateComponentsFormatter\b"),
    "VPhoneMeasurements": re.compile(r"\bMeasurement(?:Formatter)?\b"),
    "VPhoneFiles": re.compile(r"\bNSFile(?:Coordinator|Presenter|AccessIntent)\b|\bkCFBundle(?:Name|Identifier|Version|Executable)Key\b"),
    "VPhoneNames": re.compile(r"\bCF(?:AbsoluteTime\w*|TimeInterval)\b|\bCACurrentMediaTime\b|\bstartAccessingSecurityScopedResource\b|\bcontainerURL\(|\bListFormatter\b|\.appendFormat\(|\.atomicWrite\b|\.is(?:iOSAppOnMac|MacCatalystApp)\b"
                              r"|\.value\(\s*forKey\s*:|\bsetValue\(|\bmach_task_basic_info\b"),
    "VPhoneRareViews": re.compile(r"\bPreview(?:Trait|Modifier)\b|\bCustomizableToolbarContent\b|\bAccessibilityRotorContent\b|\bTable(?:Column|Row)Content\b"),
    "VPhoneSplitViewController": re.compile(r"\bUISplitViewController\b"),
    "VPhoneKeyPaths": re.compile(r"\b_KeyPathObserver\b"),
    "VPhoneGenericViews": re.compile(r"\bDynamicViewContent\b|\b_(?:ForEach|NavigationLink|NavigationStack)\b"),
    "VPhoneFileEvents": re.compile(r"\bmakeFileSystemObjectSource\b"),
    "VPhoneClockNames": re.compile(r"\b(?:[NU]SEC_PER_M?U?SEC|MSEC_PER_SEC)\b"),
    "VPhoneXML": re.compile(r"\bXMLParser\w*\b"),
    "VPhoneMemoryPressure": re.compile(r"\b(?:makeMemoryPressureSource|DispatchSourceMemoryPressure)\b"),
    "FoundationNetworking": re.compile(
        r"\b(?:URLSession\w*|URLRequest|URLResponse|HTTPURLResponse|CachedURLResponse|URLCache|URLProtocol\w*"
        r"|URLCredential\w*|URLProtectionSpace|URLAuthenticationChallenge\w*|HTTPCookie\w*|NSURLRequest|NSMutableURLRequest)\b"
    ),
    "VPhoneNetworking": re.compile(r"\bwaitsForConnectivity\b|\bURLCache\b|\.data\((?:from|for):\)"),
    "Foundation": re.compile(r"\bBundle\b|\bNSLocalizedString\b"),
    "CoreData": re.compile(r"\bimport\s+(?:\w+\s+)?CoreData\b|@FetchRequest\b|\bmanagedObjectContext\b"),
    "SwiftData": re.compile(r"\bimport\s+(?:\w+\s+)?SwiftData\b"),
    "CoreGraphics": re.compile(r"\bimport\s+(?:\w+\s+)?CoreGraphics\b|\bCG(?:Context|Image|Gradient|ColorSpace|BitmapInfo)\w*\b"),
    "UIKit": re.compile(r"\bimport\s+(?:\w+\s+)?UIKit\b|\bUI(?!KeyboardType\b|TextAutocapitalizationType\b|TextContentType\b)[A-Z]\w+"
                        r"|\bui(?:Color|Image)\s*:|\bImageRenderer\b|#(?:color|image)Literal\b|#selector\b|\b[cC][gG]Color\b|\bColor\(\s*\."),
    "ImageIO": re.compile(r"\bimport\s+(?:\w+\s+)?ImageIO\b|\bCGImageSourceCreate\w+"),
    "VPhoneAsyncImage": re.compile(r"\bAsyncImage(?:Phase)?\b"),
    "SystemConfiguration": re.compile(r"\bimport\s+(?:\w+\s+)?SystemConfiguration\b"),
    "SafariServices": re.compile(r"\bimport\s+(?:\w+\s+)?SafariServices\b"),
    "Security": re.compile(r"\bimport\s+(?:\w+\s+)?Security\b|\bkSec[A-Z]\w+|\bSec(?:Item|Random)[A-Z]\w+"),
    "SDWebImageSwiftUI": re.compile(r"\bimport\s+(?:\w+\s+)?SDWebImageSwiftUI\b"),
    "Lottie": re.compile(r"\bimport\s+(?:\w+\s+)?Lottie\b"),
    "PhotosUI": re.compile(r"\bimport\s+(?:\w+\s+)?PhotosUI\b"),
    "CoreLocation": re.compile(r"\bimport\s+(?:\w+\s+)?CoreLocation\b"),
    "MapKit": re.compile(r"\bimport\s+(?:\w+\s+)?MapKit\b"),
    "Charts": re.compile(r"\bimport\s+(?:\w+\s+)?Charts\b"),
    "CoreLocationUI": re.compile(r"\bimport\s+(?:\w+\s+)?CoreLocationUI\b"),
    "os": re.compile(r"\bimport\s+(?:\w+\s+)?os\b|\bos_unfair_lock"),
    "OSLog": re.compile(r"\bimport\s+(?:\w+\s+)?OSLog\b"),
    "AVFAudio": re.compile(r"\bimport\s+(?:\w+\s+)?AVFAudio\b"),
    "AudioToolbox": re.compile(r"\bimport\s+(?:\w+\s+)?AudioToolbox\b"),
    "CoreMedia": re.compile(r"\bimport\s+(?:\w+\s+)?CoreMedia\b"),
    "AVFoundation": re.compile(r"\bimport\s+(?:\w+\s+)?AVFoundation\b"),
    "AVKit": re.compile(r"\bimport\s+(?:\w+\s+)?AVKit\b"),
    "Speech": re.compile(r"\bimport\s+(?:\w+\s+)?Speech\b"),
    "WebKit": re.compile(r"\bimport\s+(?:\w+\s+)?WebKit\b"),
    "UserNotifications": re.compile(r"\bimport\s+(?:\w+\s+)?UserNotifications\b|\bUN(?:UserNotificationCenter|MutableNotificationContent)\b"),
    "LocalAuthentication": re.compile(r"\bimport\s+(?:\w+\s+)?LocalAuthentication\b"),
    "HealthKit": re.compile(r"\bimport\s+(?:\w+\s+)?HealthKit\b"),
    "UniformTypeIdentifiers": re.compile(r"\bimport\s+(?:\w+\s+)?UniformTypeIdentifiers\b"),
    "MobileCoreServices": re.compile(r"\bimport\s+(?:\w+\s+)?MobileCoreServices\b"),
    "StoreKit": re.compile(r"\bimport\s+(?:\w+\s+)?StoreKit\b"),
    "LinkPresentation": re.compile(r"\bimport\s+(?:\w+\s+)?LinkPresentation\b"),
    "MediaPlayer": re.compile(r"\bimport\s+(?:\w+\s+)?MediaPlayer\b"),
    "Compression": re.compile(r"\bimport\s+(?:\w+\s+)?Compression\b"),
    "CryptoKit": re.compile(r"\bimport\s+(?:\w+\s+)?CryptoKit\b"),
    "AuthenticationServices": re.compile(r"\bimport\s+(?:\w+\s+)?AuthenticationServices\b"),
    "Vision": re.compile(r"\bimport\s+(?:\w+\s+)?Vision\b"),
    "VisionKit": re.compile(r"\bimport\s+(?:\w+\s+)?VisionKit\b"),
    "QuickLook": re.compile(r"\bimport\s+(?:\w+\s+)?QuickLook\b"),
    "QuartzCore": re.compile(r"\bimport\s+(?:\w+\s+)?QuartzCore\b"),
    "Accelerate": re.compile(r"\bimport\s+(?:\w+\s+)?Accelerate\b"),
    "ActivityKit": re.compile(r"\bimport\s+(?:\w+\s+)?ActivityKit\b"),
    "BackgroundTasks": re.compile(r"\bimport\s+(?:\w+\s+)?BackgroundTasks\b"),
    "EventKit": re.compile(r"\bimport\s+(?:\w+\s+)?EventKit\b"),
    "EventKitUI": re.compile(r"\bimport\s+(?:\w+\s+)?EventKitUI\b"),
    "Photos": re.compile(r"\bimport\s+(?:\w+\s+)?Photos\b"),
    "Network": re.compile(r"\bimport\s+(?:\w+\s+)?Network\b"),
    "WeatherKit": re.compile(r"\bimport\s+(?:\w+\s+)?WeatherKit\b"),
    "WidgetKit": re.compile(r"\bimport\s+(?:\w+\s+)?WidgetKit\b"),
    "CoreSpotlight": re.compile(r"\bimport\s+(?:\w+\s+)?CoreSpotlight\b"),
    "CloudKit": re.compile(r"\bimport\s+(?:\w+\s+)?CloudKit\b"),
    "AppIntents": re.compile(r"\bimport\s+(?:\w+\s+)?AppIntents\b"),
    "CoreBluetooth": re.compile(r"\bimport\s+(?:\w+\s+)?CoreBluetooth\b"),
    "MessageUI": re.compile(r"\bimport\s+(?:\w+\s+)?MessageUI\b"),
    "MultipeerConnectivity": re.compile(r"\bimport\s+(?:\w+\s+)?MultipeerConnectivity\b"),
    "simd": re.compile(r"\bimport\s+(?:\w+\s+)?simd\b"),
    "zlib": re.compile(r"\bimport\s+(?:\w+\s+)?zlib\b"),
    "CommonCrypto": re.compile(r"\bimport\s+(?:\w+\s+)?CommonCrypto\b"),
    "SQLite3": re.compile(r"\bimport\s+(?:\w+\s+)?SQLite3\b"),
}
# C libraries of the system: what a module map calls them, their module, the files to link in the order of choice, and their package.
LIBRARIES = {"z": ("zlib", ("libz.a", "libz.so", "libz.so.1"), "zlib1g-dev"),
             "sqlite3": ("SQLite3", ("libsqlite3.so", "libsqlite3.so.0"), "libsqlite3-0")}
C_MODULES = {name: rest for name, *rest in LIBRARIES.values()}
PICTURES = ("VPhoneRemoteImages", "UIKit", "CoreGraphics", "VPhoneAssets", "FoundationNetworking")
# What a module needs, and its source files if they are not one file in support/.
BUILT_ON = {"SwiftData": ("CoreData",), "VPhoneNetworking": ("FoundationNetworking",), "VPhoneAsyncImage": ("UIKit", "CoreGraphics", "VPhoneAssets", "FoundationNetworking"),
            "VPhoneRemoteImages": PICTURES[1:], "SDWebImageSwiftUI": PICTURES,
            "Lottie": ("UIKit", "CoreGraphics", "VPhoneAssets"), "PhotosUI": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "UIKit": ("CoreGraphics", "VPhoneAssets"), "VPhoneSplitViewController": ("UIKit", "CoreGraphics", "VPhoneAssets"), "VPhoneKeyPaths": ("UIKit", "CoreGraphics", "VPhoneAssets"), "SafariServices": ("UIKit", "CoreGraphics", "VPhoneAssets"), "ImageIO": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "MapKit": ("CoreLocation", "UIKit", "CoreGraphics", "VPhoneAssets"), "CoreLocationUI": ("CoreLocation",), "HealthKit": ("CoreLocation",),
            "Photos": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "EventKit": ("CoreLocation", "CoreGraphics", "VPhoneAssets"),
            "EventKitUI": ("EventKit", "CoreLocation", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "WeatherKit": ("CoreLocation",), "AuthenticationServices": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "OSLog": ("os",), "AudioToolbox": ("AVFAudio",),
            "AVFoundation": ("AVFAudio", "AudioToolbox", "CoreMedia", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "AVKit": ("AVFoundation", "AVFAudio", "AudioToolbox", "CoreMedia", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "MediaPlayer": ("AVFoundation", "AVFAudio", "AudioToolbox", "CoreMedia", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "Speech": ("AVFoundation", "AVFAudio", "AudioToolbox", "CoreMedia", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "Vision": ("CoreGraphics",), "VisionKit": ("Vision", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "QuickLook": ("UIKit", "CoreGraphics", "VPhoneAssets"), "QuartzCore": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "LinkPresentation": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "MessageUI": ("UIKit", "CoreGraphics", "VPhoneAssets"),
            "MultipeerConnectivity": ("FoundationNetworking", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "StoreKit": ("FoundationNetworking", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "WebKit": ("FoundationNetworking", "UIKit", "CoreGraphics", "VPhoneAssets"),
            "CoreSpotlight": ("UniformTypeIdentifiers",), "AppIntents": ("CoreSpotlight", "UniformTypeIdentifiers", "VPhoneStrings"),
            "CloudKit": ("CoreData", "CoreLocation", "UIKit", "CoreGraphics", "VPhoneAssets")}
SOURCES = {"VPhoneAssets": "support/Assets.swift", "VPhoneStrings": "support/*Strings.swift support/NumberSpecifier.swift support/Title*.swift",
           "VPhoneNumbers": "support/Number*.swift support/FormatterStrings.swift support/ScreenStrings.swift support/Title*.swift", "VPhoneStorage": "support/Storage.swift",
           "VPhoneRelativeDates": "support/RelativeDates.swift", "VPhoneDurations": "support/Durations.swift",
           "VPhoneMeasurements": "support/Measurements.swift", "VPhoneFiles": "support/FileCoordination.swift", "VPhoneNames": "support/FoundationNames.swift support/DefaultsByKey.swift support/TaskInfo.swift", "VPhoneXML": "support/XML.swift", "VPhoneMemoryPressure": "support/MemoryPressure.swift",
           "VPhoneRareViews": "support/RareViews.swift", "VPhoneGenericViews": "support/GenericViews.swift", "VPhoneFileEvents": "support/FileEvents.swift", "VPhoneClockNames": "support/ClockNames.swift",
           "FoundationNetworking": "support/Offline.c", "VPhoneResponses": "support/Responses.swift",
           "CoreData": "CoreData/*.swift", "SwiftData": "frameworks/SwiftData/*.swift", "CoreGraphics": "CoreGraphics/*.swift", "UIKit": "UIKit/*.swift", "VPhoneAsyncImage": "support/AsyncImage.swift", "VPhoneNetworking": "support/Networking.swift",
           "VPhoneRemoteImages": "frameworks/RemoteImages/*.swift", "SDWebImageSwiftUI": "frameworks/SDWebImageSwiftUI/*.swift",
           "Lottie": "frameworks/Lottie/*.swift", "PhotosUI": "frameworks/PhotosUI/*.swift", "VPhoneSplitViewController": "support/SplitViewController.swift", "VPhoneKeyPaths": "support/KeyPathObserving.swift",
           "SafariServices": "frameworks/SafariServices/*.swift", "CoreLocation": "frameworks/CoreLocation/*.swift",
           "MapKit": "frameworks/MapKit/*.swift", "Charts": "frameworks/Charts/*.swift", "CoreLocationUI": "web/modules/CoreLocationUI/*.swift",
           "os": "frameworks/os/*.swift", "OSLog": "frameworks/OSLog/*.swift",
           "AVFAudio": "frameworks/AVFAudio/*.swift", "AudioToolbox": "frameworks/AudioToolbox/*.swift", "CoreMedia": "frameworks/CoreMedia/*.swift",
           "AVFoundation": "frameworks/AVFoundation/*.swift", "AVKit": "frameworks/AVKit/*.swift",
           "ImageIO": "frameworks/ImageIO/*.swift", "SystemConfiguration": "frameworks/SystemConfiguration/*.swift",
           "Security": "frameworks/Security/*.swift",
           "Speech": "frameworks/Speech/*.swift",
           "WebKit": "frameworks/WebKit/*.swift",
           "UserNotifications": "frameworks/UserNotifications/*.swift",
           "LocalAuthentication": "frameworks/LocalAuthentication/*.swift",
           "HealthKit": "frameworks/HealthKit/*.swift",
           "UniformTypeIdentifiers": "frameworks/UniformTypeIdentifiers/*.swift",
           "MobileCoreServices": "frameworks/MobileCoreServices/*.swift",
           "StoreKit": "frameworks/StoreKit/*.swift",
           "LinkPresentation": "frameworks/LinkPresentation/*.swift",
           "MediaPlayer": "frameworks/MediaPlayer/*.swift",
           "Compression": "frameworks/Compression/*.swift",
           "CryptoKit": "frameworks/CryptoKit/*.swift",
           "AuthenticationServices": "frameworks/AuthenticationServices/*.swift",
           "Vision": "frameworks/Vision/*.swift", "VisionKit": "frameworks/VisionKit/*.swift",
           "QuickLook": "frameworks/QuickLook/*.swift",
           "QuartzCore": "frameworks/QuartzCore/*.swift",
           "Accelerate": "frameworks/Accelerate/*.swift",
           "ActivityKit": "frameworks/ActivityKit/*.swift",
           "BackgroundTasks": "frameworks/BackgroundTasks/*.swift",
           "EventKit": "frameworks/EventKit/*.swift",
           "EventKitUI": "frameworks/EventKitUI/*.swift",
           "Photos": "frameworks/Photos/*.swift",
           "Network": "frameworks/Network/*.swift",
           "WeatherKit": "frameworks/WeatherKit/*.swift",
           "WidgetKit": "frameworks/WidgetKit/*.swift",
           "CoreSpotlight": "frameworks/CoreSpotlight/*.swift", "AppIntents": "frameworks/AppIntents/*.swift",
           "CloudKit": "frameworks/CloudKit/*.swift",
           "CoreBluetooth": "web/modules/CoreBluetooth/*.swift",
           "MessageUI": "web/modules/MessageUI/*.swift",
           "MultipeerConnectivity": "web/modules/MultipeerConnectivity/*.swift",
           "simd": "frameworks/simd/*.swift",
           "zlib": "frameworks/zlib/module.modulemap", "SQLite3": "frameworks/SQLite3/*",
           "CommonCrypto": "frameworks/CommonCrypto/*"}

MACROS = HERE / "frameworks/SwiftData/Macros/Macros.swift"

# The frameworks that come with iOS.
APPLE = set("""
ARKit AVFAudio AVFoundation AVKit Accelerate AccessorySetupKit ActivityKit AppIntents AudioToolbox AuthenticationServices
BackgroundTasks CFNetwork CallKit Charts CloudKit Combine CommonCrypto Compression Contacts CoreAudio CoreBluetooth CoreData 
CoreGraphics CoreHaptics CoreImage CoreLocation CoreLocationUI CoreML CoreMedia CoreMotion CoreSpotlight
CoreTelephony CoreText CoreTransferable CoreVideo CryptoKit Darwin DeviceCheck EventKit EventKitUI ExternalAccessory FoundationModels
GameController GameKit HealthKit ImageIO Intents IntentsUI JavaScriptCore LinkPresentation LocalAuthentication MachO MapKit
MediaPlayer MessageUI Metal MetalKit MetricKit MobileCoreServices MultipeerConnectivity NaturalLanguage Network NetworkExtension
ObjectiveC OSLog PDFKit PassKit PencilKit Photos PhotosUI PushKit QuartzCore QuickLook RealityKit SafariServices SceneKit
ScreenCaptureKit Security Social Speech SpriteKit StoreKit SwiftData SystemConfiguration TipKit Translation UIKit
UniformTypeIdentifiers UserNotifications VideoToolbox Vision VisionKit WatchConnectivity WeatherKit WebKit WidgetKit os simd SQLite3 zlib
""".split())

# Foundation on Linux has classes of the same names, which know nothing of managed objects. An app's own module picks these.
COLLECTIONS = ("NSSet", "NSMutableSet", "NSOrderedSet", "NSMutableOrderedSet", "NSPredicate", "NSCompoundPredicate",
               "NSComparisonPredicate", "NSExpression", "NSSortDescriptor")
MANAGED = re.compile(r"@NSManaged\b(\s+(?:(?:public|open|internal|fileprivate|private|dynamic)\s+)*)var\s+(\w+)\s*:\s*([^\n{}=/;]+)")
RELATED = re.compile(r"@NSManaged\b(\s+(?:(?:public|open|internal|dynamic)\s+)*)func\s+(addTo|removeFrom|insertInto|replace)(\w+)\(([^)\n]*)\)")


COMMENT_OR_STRING = r'//[^\n]*|/\*.*?\*/|#+"""[^#].*?"""#+|""".*?"""|#+"[^\n]*?"#+|"(?:\\.|[^"\\\n])*"'
# A value in a string literal. Texts and titles write its numbers in another way than a String does.
INTERPOLATION = re.compile(r"\\#*\(")
# What a view may read as Markdown in a string literal. A match too many only makes the app larger.
MARKDOWN = re.compile(r"&#?\w+;|\*[^\s*].*\*|(?<!\w)_[^\s_].*_(?!\w)|~[^\s~].*~|`[^`]+`|\[[^\]]+\]\(|<\w[\w+.-]+:[^\s>]+>|\\\\[!-/:-@[-`{-~]")
# Swift on Linux has no Objective-C runtime. Each of these gets a replacement of the same length, so that every message
# from the compiler still points at the right place. `_S` takes the method itself. See UIKit/Selectors.swift.
REWRITES = [
    (re.compile(r"@UIApplicationMain\b"), "@main"),
    (re.compile(r"@objc(?:Members)?(?:\([\w:]*\))?(?=\s)"), ""),
    (re.compile(r"#selector\(\s*(?:(?:UIKit\.)?UIResponder|UIView|UITextField)\.resignFirstResponder(?:\(\))?\s*\)"), '"resignFirstResponder"'),
    (re.compile(r"#selector\((?=\s*\w+(?:\([\w:]*\))?\s*\))"), "  _S(Self."),
    (re.compile(r"#selector\(self\.(?=\w+(?:\([\w:]*\))?\s*\))"), "       _S(Self."),
    (re.compile(r"#selector\((?=\s*(?!self\.)(?!(?:(?:UIKit\.)?UIResponder|UIView|UITextField)\.resignFirstResponder\b)\w+(?:\.\w+)+(?:\([\w:]*\))?\s*\))"), "_S("),
    (re.compile(r"(?<=import )UIKit\.UI\w+"), "UIKit"),
    (re.compile(r"(?<=import )Darwin\b(?:\.\w+)*"), "Glibc"),
    (re.compile(r"(?<=import )os\.(?:log|signpost|lock)\b"), "os"),
    # Foundation on Linux has this operator itself, and Swift can't choose between two. SwiftyJSON declares one.
    (re.compile(r"\bfunc < ?(?=\(\s*lhs\s*:\s*NSNumber\s*,\s*rhs\s*:\s*NSNumber\s*\))"), "func _l"),
    # The host's Button is not generic, because every label is a Group.
    (re.compile(r"\bButton<[\w.]+>(?=\()"), "Button"),
    (re.compile(r"(?<=\bextension Button) where Label == [\w.]+(?:<[^{}\n]*>)?(?=\s*\{)"), ""),
]
# What a package adds to the generic form of a type, an app may only call on that form.
GENERIC_CALLS = {"NavigationLink": re.compile(r"(?<![\w.])NavigationLink(?=\s*\((?:[^(){}]*,)?\s*state:)"),
                 "NavigationStack": re.compile(r"(?<![\w.])NavigationStack(?=\s*\(\s*path:)")}
# The host stands for an iPhone simulator. Packages choose their own way on Linux, so this is only for an app's files.
CONDITION = re.compile(r"^[ \t]*#(?:if|elseif)\b.*", re.M)
PLATFORM = re.compile(r"\b(?:os|targetEnvironment)\(\s*(iOS|Linux|simulator)\s*\)")


def managed(text):
    """Give @NSManaged members the bodies that Core Data makes at run time. They go behind the declaration, so that
    messages from the compiler keep their places."""
    if "@NSManaged" not in text:
        return text

    def blank(match, end):
        return " " * len("@NSManaged") + match[0][len("@NSManaged"):end].replace("dynamic", " " * len("dynamic"))

    def variable(match):
        kind = match[3].strip()
        declaration = blank(match, len(match[0].rstrip()))
        if re.fullmatch(r"U?Int\d*", kind):
            value = f'_genInteger("{match[2]}")'
        elif kind in ("Double", "Float", "Bool"):
            value = f'_gen{kind}("{match[2]}")'
        elif kind == "NSNumber?":
            value = f'_genNumber("{match[2]}")'
        else:
            value = f'_genValue("{match[2]}")' + ("" if kind.endswith(("?", "!")) else "!")
        return f'{declaration} {{ get {{ {value} }} set {{ _genSetValue(newValue, "{match[2]}") }} }} '

    def accessor(match):
        action = {"addTo": "_genAdd", "removeFrom": "_genRemove", "insertInto": "_genInsert", "replace": "_genReplace"}[match[2]]
        names = [part.split(":")[0].split() for part in match[4].split(",")]
        values = ", ".join(name[-1] if name[0] == "_" else f"{name[0]}: {name[-1]}" for name in names if name)
        return f'{blank(match, len(match[0]))} {{ {action}({values}, "{match[3][0].lower() + match[3][1:]}") }}'

    return RELATED.sub(accessor, MANAGED.sub(variable, text))


def decimal(match):
    """Xcode makes a decimal attribute an NSDecimalNumber."""
    body = re.sub(r'(_genValue\("\w+"\))', r"(\1 as Decimal?).map { NSDecimalNumber(decimal: $0) }", match[2])
    return match[1] + "NSDecimalNumber?" + body.replace("newValue", "newValue?.decimalValue")


def bought(text):
    """SwiftUI is visible in every file here and has a Transaction, too. On Apple, a file without it gets StoreKit's."""
    if "Transaction" not in text or re.search(r"^\s*(?:@\w+\s+)?import SwiftUI\b", text, re.M):
        return text
    return re.sub(r"^(\s*(?:@\w+\s+)?import StoreKit)\b(?!\.)", r"\1; import struct StoreKit.Transaction", text, count=1, flags=re.M)


def rewrite(text, phone=False):
    """The source as Linux can compile it, or the same text if nothing in it needs that. With `phone`, `#if` sees an iPhone simulator."""
    text = bought(managed(text))
    if not any(pattern.search(text) for pattern, _ in REWRITES) and not (phone and PLATFORM.search(text)):
        return text
    masked = re.sub(COMMENT_OR_STRING, lambda match: re.sub(r"[^\n]", " ", match[0]), text, flags=re.S)
    parts, end = [], 0
    edits = [(m.start(), m.end(), new) for pattern, new in REWRITES for m in pattern.finditer(masked)]
    if phone:
        edits += [(line.start() + m.start(), line.start() + m.end(), "false" if m[1] == "Linux" else "true")
                  for line in CONDITION.finditer(masked) for m in PLATFORM.finditer(line[0])]
    for start, stop, new in sorted(edits):
        gap = re.sub(r"[^\n]", " ", text[start + len(new):stop])
        parts += [text[end:start], new, gap]
        end = stop
    return "".join([*parts, text[end:]])


def needed(text):
    """The modules that this source asks for."""
    names = [name for name, pattern in NEEDS.items() if pattern.search(text)]
    if "VPhoneStrings" not in names and MARKDOWN.search(text):
        literals = (m[0].strip('"#') for m in re.finditer(COMMENT_OR_STRING, text, flags=re.S) if m[0][0] != "/")
        if any(map(MARKDOWN.search, literals)):
            names.append("VPhoneStrings")
    if "VPhoneStrings" not in names and INTERPOLATION.search(text):
        names.append("VPhoneNumbers")
    return names


def visible(text):
    """The modules whose names one package sees. Those of the app or another package could mean something else there, as `Logger` does."""
    names = needed(text)
    return names + [name for name in dict.fromkeys(other for module in names for other in BUILT_ON.get(module, ())) if name not in names]


def shown(names):
    """The compiler's options that let a file use these modules without an import."""
    return [flag for name in names if name not in ("VPhoneResponses", "StoreKit", "CommonCrypto", *C_MODULES) for flag in ("-Xfrontend", "-import-module", "-Xfrontend", name)]


def managed_names(text, module=None):
    """The names that a module with Core Data takes from there in place of Foundation's, and its classes by the names that a model may
    give them. The app finds its own classes unless `@objc` names them otherwise; those of another `module` are all listed."""
    chosen = "import CoreData\n" + "".join(
        f"public typealias {name} = CoreData.{name}\n" for name in COLLECTIONS
        if not re.search(rf"\b(?:class|struct|typealias)\s+{name}\b", text))
    named = re.findall(r"^[ \t]*(?:@objc\((\w+)\)\s*)?(?:(?:public|open|internal|final|@objcMembers)\s+)*class\s+(\w+)\s*:\s*NSManagedObject\b", text, re.M)
    # A model may name a class of another module by its Swift name too.
    if classes := {key: kind for name, kind in named if module or name and name != kind for key in ((kind, name or kind) if module else (name,))}:
        chosen += (f"public enum _VPhoneClassNames{f'_{module}' if module else ': _ObjCClassNames'} {{\n"
                   "    public static var classes: [String: NSManagedObject.Type] { ["
                   + ", ".join(f'"{name}": {kind}.self' for name, kind in classes.items()) + "] }\n}\n")
    return chosen


def module_files(name):
    return sorted(path for part in SOURCES[name].split() for path in HERE.glob(part))


class Support:
    """What one app needs beyond the plain host. Falsy, and without effect on its build, when it needs nothing."""

    def __init__(self, sources, compiled=None, others=()):
        texts = {p: p.read_text(encoding="utf-8", errors="replace") for p in sources}
        text = "\n".join(texts.values())
        self.rewritten = {p: new for p, old in texts.items() if (new := rewrite(old, phone=True)) != old}
        self.compiled = compiled
        for name, pattern in GENERIC_CALLS.items():
            if any(name in other.generic for other in others):
                for path, old in texts.items():
                    if (new := pattern.sub("_" + name, self.rewritten.get(path, old))) != self.rewritten.get(path, old):
                        self.rewritten[path], text = new, text + "\n" + new
        self.rewritten_digests = {str(path): hashlib.sha256(new.encode()).hexdigest() for path, new in self.rewritten.items()}
        self.generic = set()  # Types of which a package extends the generic form.
        self.module = "app"
        self.managed = []  # The modules of packages that hold managed object classes.
        self.modules = needed(text)
        self.view_locale = bool(re.search(r"\\(?:SwiftUI\.)?(?:EnvironmentValues)?\s*\.\s*locale\b", text))
        if compiled:
            for name, file in (("VPhoneAssets", "vphone-assets.json"), ("VPhoneStrings", "vphone-strings.json"),
                               ("VPhoneResponses", "vphone-responses.json"), ("FoundationNetworking", "vphone-responses.json")):
                if (compiled / "bundle" / file).is_file() and name not in self.modules:
                    self.modules.append(name)
            if any((compiled / "bundle").glob("*.lproj")) and "VPhoneStrings" not in self.modules:
                self.modules.append("VPhoneStrings")
        for name in [name for module in self.modules for name in BUILT_ON.get(module, ())]:
            if name not in self.modules:
                self.modules.append(name)
        if "VPhoneStrings" in self.modules and "VPhoneNumbers" in self.modules:
            self.modules.remove("VPhoneNumbers")
        # Both hold the same titles, and Swift shows an app those of its packages, so only one of the two may be there.
        every = [self.modules, *(other.modules for other in others)]
        if others and any("VPhoneStrings" in names for names in every):
            for names in every:
                if "VPhoneNumbers" in names:
                    names[names.index("VPhoneNumbers")] = "VPhoneStrings"
        self.visible = sorted(self.modules)
        for other in others:
            # What only a package or the tests need is built and linked, but not visible in the app's own files.
            other.visible = sorted(other.modules)
            self.modules += [name for name in other.modules if name not in self.modules]
        self.models = sorted((compiled / "models").iterdir()) if compiled and (compiled / "models").is_dir() else []
        self.chosen = managed_names(text) if "CoreData" in self.modules else ""
        if managed := [name for other in others for name in other.managed]:
            made = re.search(r"(?s)public enum _VPhoneClassNames.*", self.chosen)
            own = re.search(r"\{ (\[.*\]) \}", made[0])[1] if made else "[:]"
            self.chosen = "".join(f"import {name}\n" for name in managed) + (self.chosen[:made.start()] if made else self.chosen) + (
                "public enum _VPhoneClassNames: _ObjCClassNames {\n    public static var classes: [String: NSManagedObject.Type] {\n        let own: "
                f"[String: NSManagedObject.Type] = {own}\n        return own" + "".join(
                    f".merging(_VPhoneClassNames_{name}.classes) {{ own, _ in own }}" for name in managed) + "\n    }\n}\n")
        self.identified = set(re.findall(r"\b(?:extension|class)\s+(\w+)\s*:[^{]*\bIdentifiable\b", text))
        self.symbols = compiled and compiled / "AssetSymbols.swift"
        if not (self.symbols and self.symbols.is_file()):
            self.symbols = None
        self.symbols_digest = self.symbols and hashlib.sha256(self.symbols.read_bytes()).hexdigest()

    def add(self, names):
        """Modules that a package needs for its resources."""
        for name in dict.fromkeys(names):
            if name not in self.modules:
                self.modules.append(name)
        if "VPhoneStrings" in self.modules and "VPhoneNumbers" in self.modules:
            self.modules.remove("VPhoneNumbers")

    @property
    def flags(self):
        return shown(self.visible)

    def __bool__(self):
        return bool(self.modules or self.compiled or self.rewritten)

    def built(self):
        """The modules to compile and their files, each after what it is built on."""
        return [(name, module_files(name)) for name in SOURCES if name in self.modules]

    def inputs(self):
        return [path for _, files in self.built() for path in files]

    def identity(self):
        files = [(str(path.relative_to(HERE)), path) for path in self.inputs()]
        if self.compiled:
            files += [(str(p.relative_to(self.compiled)), p) for p in sorted(self.compiled.rglob("*")) if p.is_file()]
        if self.models:
            files.append(("modelgen", HERE / "CoreData/ModelGen/main.swift"))
        if "SwiftData" in self.modules:
            files.append(("macros", MACROS))
        return [(name, hashlib.sha256(path.read_bytes()).hexdigest()) for name, path in files] + list(self.rewritten_digests.items())

    def macros(self, run, once, compiler, identity, cache, folder):
        """The compiler plugin for @Model, compiled once with the SwiftSyntax that every Swift toolchain has."""
        if "SwiftData" not in self.modules:
            return []
        syntax = Path(compiler).resolve().parent.parent / "lib/swift/host"

        def make():
            made = folder / "macros"
            made.mkdir()
            run([compiler, "-O", "-swift-version", "5", "-parse-as-library", "-emit-library", "-module-name", "SwiftDataMacros", "-I", syntax,
                 "-L", syntax, "-lSwiftSyntax", "-lSwiftSyntaxMacros", "-lSwiftDiagnostics", "-lSwiftSyntaxBuilder",
                 "-Xlinker", "-rpath", "-Xlinker", syntax, MACROS, "-o", made / "libSwiftDataMacros.so"])
            return made

        # Another toolchain may later stand under the same path.
        name = hashlib.sha256(MACROS.read_bytes() + json.dumps([str(syntax), identity()]).encode()).hexdigest()
        plugin = once(cache / f"swiftdata-{name}", make) / "libSwiftDataMacros.so"
        return ["-load-plugin-library", plugin]

    def core_data(self, run, compiler, cache, folder):
        """The file that joins the app to Core Data: the names it takes from there, and the classes that Xcode would
        generate from its model files. The generator is compiled once."""
        if not self.chosen:
            return None
        text = self.chosen
        if self.models:
            program = HERE / "CoreData/ModelGen/main.swift"
            tool = cache / f"modelgen-{hashlib.sha256(program.read_bytes() + str(compiler).encode()).hexdigest()}"
            if not tool.exists():
                run([compiler, "-O", program, "-o", folder / "modelgen"])
                (folder / "modelgen").rename(tool)
            run([tool, folder / "Models.swift", self.module, *self.models])
            made = (folder / "Models.swift").read_text(encoding="utf-8")
            made = re.sub(r"\nextension (\w+): Identifiable \{\}", lambda match: "" if match[1] in self.identified else match[0], made)
            text += re.sub(r"(public var \w+: )Decimal\?(.*?\n    \})", decimal, made, flags=re.S)
        path = folder / "CoreDataNames.swift"
        path.write_text(text, encoding="utf-8")
        return path, hashlib.sha256(text.encode()).hexdigest()

    def overlay(self, folder, *, relative=False):
        """Have the compiler read the rewritten text in place of the app's files. The files themselves stay as they are."""
        if not self.rewritten:
            return []
        roots = []
        for index, (path, text) in enumerate(self.rewritten.items()):
            copy = folder / f"rewritten-{index}.swift"
            copy.write_text(text, encoding="utf-8")
            roots.append({"type": "file", "name": str(path), "external-contents": str(copy)})
        overlay = folder / "overlay.json"
        overlay.write_text(json.dumps({"version": 0, "case-sensitive": "true", "use-external-names": "false", "roots": roots}))
        return ["-vfsoverlay", overlay.name if relative else overlay]

    def build(self, name, files, run, flags, clang, library, work, built):
        """Compile one of the small modules that this app imports, once for all apps that import it."""
        work.mkdir()
        if any(path.name == "module.modulemap" for path in files):
            for path in files:
                if path.suffix == ".c":
                    run([clang, "-O2", "-fPIC", "-c", path, "-o", work / f"{name}.o"])
                else:
                    shutil.copyfile(path, work / path.name)
            if name not in C_MODULES:
                return work
            names, package = C_MODULES[name]
            found = (Path(subprocess.check_output([clang, f"-print-file-name={file}"], text=True).strip()) for file in names)
            place = next((path for path in found if path.is_absolute()), None)
            if not place or name == "zlib" and not Path("/usr/include/zlib.h").is_file():
                raise ValueError(f"{name} isn't installed on this computer. On Ubuntu and Debian it is in {package}")
            (work / place.name).symlink_to(place)
            return work
        if files[0].suffix == ".c":
            run([clang, "-O2", "-c", files[0], "-o", work / f"{name}.o"])
            return work
        options = [*flags, "-swift-version", "6", "-Osize", "-wmo", "-I", library / "include",
                   *(flag for other in BUILT_ON.get(name, ()) for flag in ("-I", built[other])), "-module-name", name,
                   "-emit-module", "-emit-module-path", work / f"{name}.swiftmodule", "-emit-object", *files]
        if name == "VPhoneNumbers" and self.view_locale:
            options.extend(["-D", "VPHONE_VIEW_LOCALE"])
        if len(files) == 1:
            run([*options, "-o", work / f"{name}.o"])
            return work
        # One object per file, so that the linker takes only the files that the app uses.
        objects = [work / name / f"{path.stem}.o" for path in files]
        (work / name).mkdir()
        run([*options, "-num-threads", "2", "-working-directory", work / name])
        archiver = shutil.which("ar") or shutil.which("llvm-ar")
        if archiver:
            run([archiver, "rcs", work / f"{name}.a", *objects])
        return work

    def link(self, built, whole=False):
        """Newest first: the linker reads an archive once, so a module comes before those it is built on.
        A --hot patch may need any part of a module, so those apps get all of it."""
        found, libraries = [flag for folder in built.values() for flag in ("-I", folder)], []
        for name, files in reversed(self.built()):
            folder = built[name]
            if name in C_MODULES:
                libraries.append(next(folder.glob("lib*")))
            elif (folder / f"{name}.o").exists():
                found.append(folder / f"{name}.o")
                if name == "VPhoneDurations":
                    found.append("-l_FoundationICU")
            elif not whole and (folder / f"{name}.a").exists():
                found.append(folder / f"{name}.a")
            else:
                found += [folder / name / f"{path.stem}.o" for path in files]
        return found + libraries

    def install(self, target):
        """Put the executable beside its files, where Bundle.main looks, and leave a link in its usual place."""
        if self.compiled:
            shutil.copytree(self.compiled / "bundle", target / "App.app")
            (target / "app").rename(target / "App.app" / "app")
            for path in self.models:  # Bundle.url finds the model, and Core Data has what is in it.
                (target / "App.app" / f"{path.stem}.{'momd' if path.suffix == '.xcdatamodeld' else 'mom'}").mkdir(exist_ok=True)
            (target / "app").symlink_to("App.app/app")


IMAGE_NAME = re.compile(rb'"file":"([0-9a-f]{24}\.(?:png|jpg|svg)(?:\|[0-9a-f]{24}\.(?:png|jpg|svg))?)"')


def copy_images(app, trace, directory):
    """Copy the images one trace shows into the run's assets folder, once each. The app wrote those it made itself."""
    output = directory.parent
    names = {name for match in IMAGE_NAME.findall(trace) for name in match.decode().split("|")}
    for name in names:
        target = output / "assets" / name
        if not target.exists():
            target.parent.mkdir(exist_ok=True)
            part = target.with_name(f"{name}.{os.getpid()}.{id(trace)}")
            made = directory / "vphone-assets" / name
            own = Path(app).resolve().parent / "vphone-assets"
            if name.endswith(".svg") and made.is_file():
                part.write_bytes(drawn(made.read_bytes(), [made.parent, own]))
            else:
                shutil.copyfile(made if made.is_file() else own / name, part)
            part.rename(target)


def drawn(picture, folders):
    """A picture that the app drew, with the views of an `ImageRenderer` in it."""
    from render import app_fonts
    from rendered import drawn

    return drawn(picture, folders, app_fonts(folders[-1]))


def copy_fonts(typefaces, directory):
    """Copy the fonts that one trace was drawn with into the run's assets folder, with the list that names them."""
    for name in ("vphone-fonts.json", *typefaces.used):
        target = directory.parent / "assets" / name
        if not target.exists():
            target.parent.mkdir(exist_ok=True)
            part = target.with_name(f"{name}.{os.getpid()}.{id(typefaces)}")
            shutil.copyfile(typefaces.folder / name, part)
            part.rename(target)

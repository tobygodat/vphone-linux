"""Make the engine's stand-ins say so when an app reaches a call with no device, account or service behind it."""

import re

DECLARE = '\n@_silgen_name("vphone_report") private func _vphoneReport(_ call: String, _ note: String)\n'
HEALTH = "there is no health data"
LOCATION = r'\(_CoreLocationHost.locate == nil ? "there is no location" : "one simulated test location")'
KEYCHAIN = "keychain items are kept only until the app exits"
OFFLINE = "the network always reads as offline"
TRUST = "certificates are never checked, and none is trusted"
MOTION = "there are no motion sensors"
# {file: [(pattern of a declaration up to its brace, what the app reached, what it gets)]}. Each pattern must match.
ENGINE = {
    "Sources/ARKit/ARKit.swift": [
        (r"open func run\(_ configuration: ARConfiguration, options: RunOptions = \[\]\) ", "ARSession.run", "the session always fails"),
        (r"open class var isSupported: Bool ", "ARConfiguration.isSupported", "it is always false"),
    ],
    "Sources/ActivityKit/ActivityKit.swift": [
        (r"public static func request\([^\n]* ", "Activity.request", "it always fails"),
    ],
    "Sources/AuthenticationServices/Authorization.swift": [
        (r"private func perform\(mediation: String\?\) ", "ASAuthorizationController", "sign-in always fails"),
    ],
    "Sources/AuthenticationServices/WebAuthenticationSession.swift": [
        (r"open func start\(\) -> Bool ", "ASWebAuthenticationSession.start", "no sign-in page opens"),
    ],
    "Sources/AVFoundation/AVCapture.swift": [
        (r"open class func requestAccess\(for mediaType: AVMediaType, [^\n]* ", "AVCaptureDevice.requestAccess", "there is no camera or microphone"),
    ],
    "Sources/BackgroundTasks/BackgroundTasks.swift": [
        (r"open func submit\(_ taskRequest: BGTaskRequest\) throws ", "BGTaskScheduler.submit", "background tasks never run"),
    ],
    "Sources/CloudKit/Container.swift": [
        (r"public init\(identifier containerIdentifier: String\) ", "CKContainer", "there is no iCloud account"),
        (r"private init\(defaultIdentifier: String\?\) ", "CKContainer", "there is no iCloud account"),
    ],
    "Sources/Contacts/Contacts.swift": [
        (r"open func requestAccess\([^\n]* ", "CNContactStore.requestAccess", "access is always refused"),
    ],
    "Sources/CoreHaptics/CoreHaptics.swift": [
        (r"public init\(\) throws ", "CHHapticEngine", "no haptics are played"),
        (r"open class func capabilitiesForHardware\(\) -> any CHHapticDeviceCapability ", "CHHapticEngine.capabilitiesForHardware",
         "no haptics are played"),
    ],
    "Sources/CoreLocation/CLLocationManager.swift": [
        (r"static func requestBrowserAuthorization\(\) ", "CLLocationManager", LOCATION),
        (r"open func requestLocation\(\) ", "CLLocationManager.requestLocation", LOCATION),
        (r"open func startUpdatingLocation\(\) ", "CLLocationManager.startUpdatingLocation", LOCATION),
    ],
    "Sources/CoreMotion/CoreMotion.swift": [
        (r"open func start\w*Updates\([^\n]* ", "CoreMotion", MOTION),
        (r"open func queryPedometerData\([^\n]* ", "CMPedometer.queryPedometerData", MOTION),
    ],
    "Sources/CoreTelephony/CoreTelephony.swift": [
        (r"open var (?:serviceSubscriberCellularProviders|serviceCurrentRadioAccessTechnology|dataServiceIdentifier"
         r"|subscriberCellularProvider|currentRadioAccessTechnology): [^{=\n]*", "CTTelephonyNetworkInfo", "there is no phone service"),
    ],
    "Sources/EventKit/EventKit.swift": [
        (r"open func request\w*Access\w*\([^\n]*? (?=\{)", "EKEventStore", "access to calendars is always refused"),
    ],
    "Sources/FoundationModels/SystemLanguageModel.swift": [
        (r"public var availability: Availability ", "SystemLanguageModel", "there is no language model"),
    ],
    "Sources/GameKit/GameKit.swift": [
        (r"open var authenticateHandler: [^\n]*\{\n\s*didSet ", "GKLocalPlayer.authenticateHandler", "sign-in always fails"),
    ],
    "Sources/HealthKit/HealthKit.swift": [
        (r"open class func isHealthDataAvailable\(\) -> Bool ", "HKHealthStore.isHealthDataAvailable", HEALTH),
        (r"open func requestAuthorization\([^{]*", "HKHealthStore.requestAuthorization", HEALTH),
        (r"open func execute\(_ query: HKQuery\) ", "HKHealthStore.execute", HEALTH),
        (r"open func save\([^\n]*? (?=\{)", "HKHealthStore.save", HEALTH),
    ],
    "Sources/MediaPlayer/MediaPlayer.swift": [
        (r"open class func requestAuthorization\([^\n]*? (?=\{)", "MPMediaLibrary.requestAuthorization", "access is always refused"),
    ],
    "Sources/Photos/Photos.swift": [
        (r"open class func requestAuthorization\([^\n]*? (?=\{)", "PHPhotoLibrary.requestAuthorization", "access is given to an empty library"),
    ],
    "Sources/Speech/Speech.swift": [
        (r"public static func requestAuthorization\([^\n]* ", "SFSpeechRecognizer.requestAuthorization", "speech is never recognized"),
        (r"public func recognitionTask\([^\n]* ", "SFSpeechRecognizer.recognitionTask", "speech is never recognized"),
    ],
    "Sources/StoreKit/Product.swift": [
        (r"public static func products<[^{]*", "Product.products", "the store has no products"),
    ],
    "Sources/StoreKit/StoreKit1.swift": [
        (r"open class func canMakePayments\(\) -> Bool ", "SKPaymentQueue.canMakePayments", "it is always false"),
        (r"public init\(productIdentifiers: Set<String>\) ", "SKProductsRequest", "the store has no products"),
    ],
    "Sources/StoreKit/Transaction.swift": [
        (r"public static var currentEntitlements: Transactions ", "Transaction.currentEntitlements", "there are no purchases"),
    ],
    "Sources/Translation/Translation.swift": [
        (r"public func translate\(_ string: String\) async throws -> Response ", "TranslationSession.translate", "nothing is translated"),
    ],
    "Sources/WatchConnectivity/WatchConnectivity.swift": [
        (r"open class func isSupported\(\) -> Bool ", "WCSession.isSupported", "there is no watch"),
        (r"open class var `default`: WCSession ", "WCSession", "there is no watch"),
    ],
    "Sources/WeatherKit/WeatherKit.swift": [
        (r"public func weather\([^{]*", "WeatherService.weather", "it always fails"),
    ],
    "Packages/UIKitWeb/Sources/UIKitWebCore/Controls/UISearchBar.swift": [
        (r"open var enablesReturnKeyAutomatically = false \{\n\s*didSet ", "UISearchBar.enablesReturnKeyAutomatically", "it does nothing"),
    ],
    "Packages/UIKitWeb/Sources/UserNotifications/UserNotifications.swift": [
        (r"public func requestAuthorization\(options: UNAuthorizationOptions = \[\], [^\n]* ",
         "UNUserNotificationCenter.requestAuthorization", "permission is always refused"),
    ],
}
# The same for modules that shims.py builds: {(module, file): [...]}.
MODULES = {
    ("LocalAuthentication", "LocalAuthentication.swift"): [
        (r"open func canEvaluatePolicy\([^\n]* ", "LAContext.canEvaluatePolicy", "it is always false"),
        (r"open func evaluate\w+\([^{]*", "LAContext.evaluatePolicy", "it always fails"),
    ],
    ("MessageUI", "MessageUI.swift"): [(r"open class func canSend\w+\(\) -> Bool ", "Mail and messages", "they can't be sent")],
    ("Metal", "Metal.swift"): [(r"public func MTLCreateSystemDefaultDevice\(\) -> [^{]*", "MTLCreateSystemDefaultDevice", "there is no GPU")],
    ("Network", "Network.swift"): [
        (r"public var currentPath: NWPath ", "NWPathMonitor", OFFLINE),
        (r"public func start\(queue: DispatchQueue\) ", "NWPathMonitor", OFFLINE),
        (r"public func makeAsyncIterator\(\) -> AsyncIterator ", "NWPathMonitor", OFFLINE),
    ],
    ("Network", "Connections.swift"): [
        (r"public func start\(queue: DispatchQueue\) ", "NWConnection or NWListener", "it never connects"),
    ],
    ("Security", "Security.swift"): [
        (r"public func SecItem(?:Add|CopyMatching|Update|Delete)\([^\n]* ", "SecItem functions", KEYCHAIN),
        (r"public func SecAccessControlCreateWithFlags\([^{]*", "SecAccessControlCreateWithFlags", "access control is not enforced"),
        (r"public func Sec(?:Add|Request)SharedWebCredential\([^{]*", "Shared web credentials", "there are none"),
    ],
    ("SystemConfiguration", "SystemConfiguration.swift"): [
        (r"public func SCNetworkReachability(?:GetFlags|SetCallback)\([^{]*", "SCNetworkReachability", OFFLINE),
        (r"public func CNCopy\w+\([^{]*", "CNCopyCurrentNetworkInfo", "there is no Wi-Fi network"),
    ],
    ("SystemConfiguration", "Errors.swift"): [(r"public func SCError\(\) -> Int32 ", "SCError", "it always says that nothing failed")],
    ("Vision", "Vision.swift"): [(r"public func perform\(_ requests: \[VNRequest\]\) throws ", "VNImageRequestHandler.perform", "it always fails")],
    ("VphoneFoundation", "Foundation.swift"): [
        (r"private func name\(_ unit: Unit\) -> String ", "MeasurementFormatter", "units have English short names and are never converted"),
        (r"public func startAccessingSecurityScopedResource\(\) -> Bool ", "URL.startAccessingSecurityScopedResource", "it is always true"),
    ],
    ("VphoneFoundation", "Trust.swift"): [
        (r"public func SecTrust(?:Evaluate\w*|GetTrustResult)\([^{]*", "SecTrust functions", TRUST),
        (r"public func SecTrustCopy(?:Public)?Key\([^{]*", "SecTrust functions", TRUST),
        (r"public func SecKeyIsAlgorithmSupported\([^{]*", "SecKey functions", "no algorithm is supported"),
    ],
}


def outside(text):
    """A declaration without what its parentheses hold."""
    while (shorter := re.sub(r"\([^()]*\)", "", text)) != text:
        text = shorter
    return text


def insert(text, places, name):
    """Add a report at the start of each matching body."""
    for pattern, call, note in places:
        def body(match, call=call, note=note):
            report, rest = f'_vphoneReport("{call}", "{note}")', match[2].strip()
            returned = re.search(r"\bvar\b", match[1]) or "->" in outside(match[1])
            if not rest:
                # One expression alone was the result without saying so.
                line = match[3] or ""
                alone = returned and line and not re.match(r"\s*(?:return|throw|guard|if|switch|let|var|defer)\b", line)
                line = re.sub(r"(\S)", r"return \1", line, count=1) if alone else line
                return f"{match[1]}{{\n{report}" + (f"\n{line}" if line else "")
            inner = rest.removesuffix("}").strip()
            return f"{match[1]}{{ {report}{'; ' if inner else ''}{'return ' if inner and returned else ''}{inner} }}"

        # The third group is the only line of a body.
        text, count = re.subn(rf"({pattern})\{{([^\n]*)(?:(?<=\{{)\n([^\n]+(?=\n\s*\}})))?", body, text)
        if not count:
            raise ValueError(f"{name} no longer has {pattern!r}. Update the engine pin and reports.py together")
    return text + DECLARE

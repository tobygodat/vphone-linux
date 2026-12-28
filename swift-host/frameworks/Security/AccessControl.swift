import Foundation

public let kSecAttrAccessibleAlways = "dk", kSecAttrAccessibleAlwaysThisDeviceOnly = "dku"
public let kSecUseOperationPrompt = "u_OpPrompt", kSecUseNoAuthenticationUI = "u_NoAuthUI", kSecUseItemList = "u_ItemList"
public let kSecUseAuthenticationUIAllow = "u_AuthUIA", kSecUseAuthenticationUIFail = "u_AuthUIF", kSecUseAuthenticationUISkip = "u_AuthUIS"
public let kSecSharedPassword = "spwd"

public let kSecAttrProtocolFTP = "ftp ", kSecAttrProtocolFTPAccount = "ftpa", kSecAttrProtocolHTTP = "http", kSecAttrProtocolIRC = "irc "
public let kSecAttrProtocolNNTP = "nntp", kSecAttrProtocolPOP3 = "pop3", kSecAttrProtocolSMTP = "smtp", kSecAttrProtocolSOCKS = "sox "
public let kSecAttrProtocolIMAP = "imap", kSecAttrProtocolLDAP = "ldap", kSecAttrProtocolAppleTalk = "atlk", kSecAttrProtocolAFP = "afp "
public let kSecAttrProtocolTelnet = "teln", kSecAttrProtocolSSH = "ssh ", kSecAttrProtocolFTPS = "ftps", kSecAttrProtocolHTTPS = "htps"
public let kSecAttrProtocolHTTPProxy = "htpx", kSecAttrProtocolHTTPSProxy = "htsx", kSecAttrProtocolFTPProxy = "ftpx", kSecAttrProtocolSMB = "smb "
public let kSecAttrProtocolRTSP = "rtsp", kSecAttrProtocolRTSPProxy = "rtsx", kSecAttrProtocolDAAP = "daap", kSecAttrProtocolEPPC = "eppc"
public let kSecAttrProtocolIPP = "ipp ", kSecAttrProtocolNNTPS = "ntps", kSecAttrProtocolLDAPS = "ldps", kSecAttrProtocolTelnetS = "tels"
public let kSecAttrProtocolIMAPS = "imps", kSecAttrProtocolIRCS = "ircs", kSecAttrProtocolPOP3S = "pops"
public let kSecAttrAuthenticationTypeNTLM = "ntlm", kSecAttrAuthenticationTypeMSN = "msna", kSecAttrAuthenticationTypeDPA = "dpaa"
public let kSecAttrAuthenticationTypeRPA = "rpaa", kSecAttrAuthenticationTypeHTTPBasic = "http", kSecAttrAuthenticationTypeHTTPDigest = "httd"
public let kSecAttrAuthenticationTypeHTMLForm = "form", kSecAttrAuthenticationTypeDefault = "dflt"

public typealias CFOptionFlags = UInt
public func CFErrorGetDomain(_ error: CFError) -> CFString { error.domain }
public func CFErrorGetCode(_ error: CFError) -> CFIndex { error.code }
public func CFErrorCopyUserInfo(_ error: CFError) -> CFDictionary? { error.userInfo }
public func CFErrorCopyDescription(_ error: CFError) -> CFString? { error.localizedDescription }

public struct SecAccessControlCreateFlags: OptionSet, Sendable {
    public let rawValue: CFOptionFlags
    public init(rawValue: CFOptionFlags) { self.rawValue = rawValue }
    public static let userPresence = Self(rawValue: 1), biometryAny = Self(rawValue: 1 << 1), biometryCurrentSet = Self(rawValue: 1 << 3)
    public static let touchIDAny = biometryAny, touchIDCurrentSet = biometryCurrentSet
    public static let devicePasscode = Self(rawValue: 1 << 4), or = Self(rawValue: 1 << 14), and = Self(rawValue: 1 << 15)
    public static let privateKeyUsage = Self(rawValue: 1 << 30), applicationPassword = Self(rawValue: 1 << 31)
}

/// When an item may be read and what the person must do first. The host gives the item without asking the person.
public final class SecAccessControl: Sendable {
    fileprivate init() {}
}

public func SecAccessControlCreateWithFlags(
    _ allocator: CFAllocator?, _ protection: Any, _ flags: SecAccessControlCreateFlags, _ error: UnsafeMutablePointer<Unmanaged<CFError>?>?
) -> SecAccessControl? {
    let known = [kSecAttrAccessibleWhenUnlocked, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, kSecAttrAccessibleAfterFirstUnlock,
                 kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecAttrAccessibleAlways, kSecAttrAccessibleAlwaysThisDeviceOnly,
                 kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly]
    guard let name = protection as? String, known.contains(name) else {
        error?.pointee = .passRetained(problem(errSecParam, "SecAccessControl: invalid protection: \(protection)"))
        return nil
    }
    return SecAccessControl()
}

public let NSOSStatusErrorDomain = "NSOSStatusErrorDomain"
private func problem(_ status: OSStatus, _ text: String) -> NSError {
    NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: text])
}

/// Safari's passwords belong to a website that names the app. The host has none.
private func noShared(_ status: OSStatus) -> NSError {
    note("Security: there are no passwords shared with a website.")
    return problem(status, SecCopyErrorMessageString(status, nil) ?? "")
}
public func SecAddSharedWebCredential(_ domain: CFString, _ account: CFString, _ password: CFString?, _ completion: @escaping (CFError?) -> Void) {
    completion(noShared(errSecUnimplemented))
}
public func SecRequestSharedWebCredential(_ domain: CFString?, _ account: CFString?, _ completion: @escaping (CFArray?, CFError?) -> Void) {
    completion(nil, noShared(errSecItemNotFound))
}
/// Three characters, four times, with at least one capital, one small letter and one digit.
public func SecCreateSharedWebCredentialPassword() -> CFString? {
    let kinds = ["abcdefghkmnopqrstuvwxy", "ABCDEFGHJKLMNPQRSTUVWXYZ", "3456789"].map(Array.init)
    let characters = (kinds.map { $0.randomElement()! } + (0..<9).map { _ in kinds.joined().randomElement()! }).shuffled()
    return stride(from: 0, to: 12, by: 3).map { String(characters[$0..<$0 + 3]) }.joined(separator: "-")
}

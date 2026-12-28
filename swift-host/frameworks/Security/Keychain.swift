import Foundation
@_spi(Resources) import SwiftUI

// Linux has no Core Foundation types in Swift. These make `query as CFDictionary` and `kSecClass as String` mean the same.
public typealias CFString = String
public typealias CFData = Data
public typealias CFDictionary = [AnyHashable: Any]
public typealias CFTypeRef = AnyObject
public typealias OSStatus = Int32
public let kCFBooleanTrue: Bool! = true
public let kCFBooleanFalse: Bool! = false

// The values are Apple's, because apps save and compare them.
public let kSecClass = "class", kSecClassGenericPassword = "genp", kSecClassInternetPassword = "inet"
public let kSecClassKey = "keys", kSecClassCertificate = "cert", kSecClassIdentity = "idnt"
public let kSecAttrAccount = "acct", kSecAttrService = "svce", kSecAttrGeneric = "gena", kSecAttrAccessGroup = "agrp"
public let kSecAttrServer = "srvr", kSecAttrSecurityDomain = "sdmn", kSecAttrProtocol = "ptcl", kSecAttrAuthenticationType = "atyp"
public let kSecAttrPort = "port", kSecAttrPath = "path", kSecAttrLabel = "labl", kSecAttrDescription = "desc", kSecAttrComment = "icmt"
public let kSecAttrCreator = "crtr", kSecAttrType = "type", kSecAttrIsInvisible = "invi", kSecAttrIsNegative = "nega"
public let kSecAttrCreationDate = "cdat", kSecAttrModificationDate = "mdat"
public let kSecAttrSynchronizable = "sync", kSecAttrSynchronizableAny = "syna", kSecAttrAccessControl = "accc"
public let kSecAttrAccessible = "pdmn", kSecAttrAccessibleWhenUnlocked = "ak", kSecAttrAccessibleAfterFirstUnlock = "ck"
public let kSecAttrAccessibleWhenUnlockedThisDeviceOnly = "aku", kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "cku"
public let kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly = "akpu"
public let kSecValueData = "v_Data", kSecValueRef = "v_Ref", kSecValuePersistentRef = "v_PersistentRef"
public let kSecReturnData = "r_Data", kSecReturnAttributes = "r_Attributes", kSecReturnRef = "r_Ref", kSecReturnPersistentRef = "r_PersistentRef"
public let kSecMatchLimit = "m_Limit", kSecMatchLimitOne = "m_LimitOne", kSecMatchLimitAll = "m_LimitAll"
public let kSecUseDataProtectionKeychain = "nleg", kSecUseAuthenticationContext = "u_AuthCtx", kSecUseAuthenticationUI = "u_AuthUI"

public let errSecSuccess: OSStatus = 0, errSecUnimplemented: OSStatus = -4, errSecParam: OSStatus = -50
public let errSecDuplicateItem: OSStatus = -25299, errSecItemNotFound: OSStatus = -25300, errSecInteractionNotAllowed: OSStatus = -25308
public let errSecUserCanceled: OSStatus = -128, errSecAuthFailed: OSStatus = -25293, errSecNotAvailable: OSStatus = -25291
public let errSecDecode: OSStatus = -26275, errSecMissingEntitlement: OSStatus = -34018, errSecAllocate: OSStatus = -108, errSecIO: OSStatus = -36

/// The passwords of one run, in memory. Each run starts with none.
private final class Keychain: @unchecked Sendable {
    static let shared = Keychain()
    private let lock = NSLock()
    private var items: [[String: Any]] = []

    /// What makes an item the same as another, by its class.
    private static let keys = [
        kSecClassGenericPassword: [kSecAttrAccount, kSecAttrService, kSecAttrAccessGroup, kSecAttrSynchronizable],
        kSecClassInternetPassword: [kSecAttrAccount, kSecAttrServer, kSecAttrSecurityDomain, kSecAttrProtocol, kSecAttrAuthenticationType,
                                    kSecAttrPort, kSecAttrPath, kSecAttrAccessGroup, kSecAttrSynchronizable],
    ]

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        if let a = a as? Data ?? (a as? String).map({ Data($0.utf8) }) {
            return a == (b as? Data ?? (b as? String).map { Data($0.utf8) })
        }
        return (a as? AnyHashable) == (b as? AnyHashable)
    }
    private static func flag(_ value: Any?) -> Bool { value as? Bool ?? false }
    /// What describes an item in a query, without what the query asks for.
    private static func attributes(_ query: [String: Any]) -> [String: Any] {
        query.filter { key, value in
            !key.hasPrefix("r_") && !key.hasPrefix("m_") && !key.hasPrefix("u_") && key != kSecUseDataProtectionKeychain
                && !(key == kSecAttrSynchronizable && !flag(value))
        }
    }

    private func matches(_ query: [String: Any]) -> [Int] {
        var wanted = Self.attributes(query)
        let anySync = Self.same(query[kSecAttrSynchronizable], kSecAttrSynchronizableAny)
        if anySync { wanted[kSecAttrSynchronizable] = nil }
        return items.indices.filter { index in
            let item = items[index]
            return wanted.allSatisfy { Self.same(item[$0], $1) } && (anySync || Self.same(item[kSecAttrSynchronizable], wanted[kSecAttrSynchronizable]))
        }
    }

    /// The keychain holds passwords. Keys, certificates and identities would need a real one.
    private func problem(_ query: [String: Any]) -> OSStatus? {
        guard let kind = query[kSecClass] as? String else { return errSecParam }
        if Self.keys[kind] != nil, query[kSecValueRef] == nil, !Self.flag(query[kSecReturnRef]), !Self.flag(query[kSecReturnPersistentRef]) { return nil }
        note("SecItem: the host's keychain holds only passwords.")
        return errSecUnimplemented
    }

    func add(_ query: [String: Any]) -> (OSStatus, AnyObject?) {
        lock.withLock {
            if let problem = problem(query) { return (problem, nil) }
            note("Keychain: it is kept in memory and is empty when a run starts.")
            var item = Self.attributes(query)
            let keys = Self.keys[item[kSecClass] as! String]!
            guard !items.contains(where: { old in Self.same(old[kSecClass], item[kSecClass]) && keys.allSatisfy { Self.same(old[$0], item[$0]) } }) else {
                return (errSecDuplicateItem, nil)
            }
            (item[kSecAttrCreationDate], item[kSecAttrModificationDate]) = (Date(), Date())
            if item[kSecAttrAccessible] == nil { item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked }
            items.append(item)
            return (errSecSuccess, answer(item, query) as AnyObject?)
        }
    }

    private func answer(_ item: [String: Any], _ query: [String: Any]) -> Any? {
        guard Self.flag(query[kSecReturnAttributes]) else { return Self.flag(query[kSecReturnData]) ? item[kSecValueData] ?? Data() : nil }
        return Self.flag(query[kSecReturnData]) ? item : item.filter { $0.key != kSecValueData }
    }

    func find(_ query: [String: Any]) -> (OSStatus, AnyObject?) {
        lock.withLock {
            if let problem = problem(query) { return (problem, nil) }
            let found = matches(query)
            guard let first = found.first else { return (errSecItemNotFound, nil) }
            let limit = query[kSecMatchLimit]
            if limit as? String == kSecMatchLimitAll || (limit as? Int ?? 1) > 1 {
                let answers = found.prefix(limit as? Int ?? .max).compactMap { answer(items[$0], query) }
                return (errSecSuccess, answers.isEmpty ? nil : answers as AnyObject)
            }
            return (errSecSuccess, answer(items[first], query) as AnyObject?)
        }
    }

    func update(_ query: [String: Any], _ change: [String: Any]) -> OSStatus {
        lock.withLock {
            if let problem = problem(query) { return problem }
            let found = matches(query)
            guard !found.isEmpty else { return errSecItemNotFound }
            for index in found { items[index].merge(change.merging([kSecAttrModificationDate: Date()]) { old, _ in old }) { $1 } }
            return errSecSuccess
        }
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        lock.withLock {
            if let problem = problem(query) { return problem }
            let found = Set(matches(query))
            guard !found.isEmpty else { return errSecItemNotFound }
            items = items.enumerated().filter { !found.contains($0.offset) }.map(\.element)
            return errSecSuccess
        }
    }
}

private func note(_ text: String) {
    let say: @MainActor @Sendable () -> Void = { SideEffects.ignore(text) }
    if Thread.isMainThread { MainActor.assumeIsolated(say) } else { Task { @MainActor in say() } }
}

private func attributes(_ dictionary: CFDictionary) -> [String: Any] {
    dictionary.reduce(into: [:]) { if let key = $1.key as? String { $0[key] = $1.value } }
}

@discardableResult public func SecItemAdd(_ new: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    let (status, item) = Keychain.shared.add(attributes(new))
    if status == errSecSuccess { result?.pointee = item }
    return status
}
@discardableResult public func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    let (status, item) = Keychain.shared.find(attributes(query))
    result?.pointee = item
    return status
}
@discardableResult public func SecItemUpdate(_ query: CFDictionary, _ attributesToUpdate: CFDictionary) -> OSStatus {
    Keychain.shared.update(attributes(query), attributes(attributesToUpdate))
}
@discardableResult public func SecItemDelete(_ query: CFDictionary) -> OSStatus { Keychain.shared.delete(attributes(query)) }

public func SecCopyErrorMessageString(_ status: OSStatus, _ reserved: UnsafeMutableRawPointer?) -> CFString? {
    switch status {
    case errSecSuccess: "No error."
    case errSecUnimplemented: "Function or operation not implemented."
    case errSecParam: "One or more parameters passed to a function were not valid."
    case errSecDuplicateItem: "The specified item already exists in the keychain."
    case errSecItemNotFound: "The specified item could not be found in the keychain."
    default: "OSStatus \(status)"
    }
}

public struct SecRandomRef: Sendable {}
public let kSecRandomDefault: SecRandomRef? = nil
@discardableResult public func SecRandomCopyBytes(_ random: SecRandomRef?, _ count: Int, _ bytes: UnsafeMutableRawPointer) -> Int32 {
    var system = SystemRandomNumberGenerator()
    for index in 0..<count { bytes.storeBytes(of: system.next(), toByteOffset: index, as: UInt8.self) }
    return errSecSuccess
}

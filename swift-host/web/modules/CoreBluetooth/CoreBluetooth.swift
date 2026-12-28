import Foundation

@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)

public let CBCentralManagerOptionRestoreIdentifierKey = "CBCentralManagerOptionRestoreIdentifierKey"
public let CBCentralManagerOptionShowPowerAlertKey = "CBCentralManagerOptionShowPowerAlertKey"
public let CBCentralManagerRestoredStatePeripheralsKey = "CBCentralManagerRestoredStatePeripheralsKey"
public let CBAdvertisementDataLocalNameKey = "kCBAdvDataLocalName"

public final class CBUUID: NSObject, Sendable {
    public let uuidString: String
    public let data: Data

    public init(string: String) {
        if let uuid = UUID(uuidString: string) {
            uuidString = uuid.uuidString
            data = withUnsafeBytes(of: uuid.uuid) { Data($0) }
        } else if string.count == 4, var short = UInt16(string, radix: 16)?.bigEndian {
            uuidString = string.uppercased()
            data = withUnsafeBytes(of: &short) { Data($0) }
        } else if string.count == 8, var long = UInt32(string, radix: 16)?.bigEndian {
            uuidString = string.uppercased()
            data = withUnsafeBytes(of: &long) { Data($0) }
        } else {
            preconditionFailure("Invalid Bluetooth UUID")
        }
    }

    public override var hash: Int { data.hashValue }
    public override func isEqual(_ object: Any?) -> Bool { (object as? CBUUID)?.data == data }
}

public enum CBManagerState: Int, Sendable { case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn }
public enum CBPeripheralState: Int, Sendable { case disconnected, connecting, connected, disconnecting }
public enum CBCharacteristicWriteType: Int, Sendable { case withResponse, withoutResponse }

public struct CBCharacteristicProperties: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let read = Self(rawValue: 2)
    public static let writeWithoutResponse = Self(rawValue: 4)
    public static let write = Self(rawValue: 8)
    public static let notify = Self(rawValue: 16)
    public static let indicate = Self(rawValue: 32)
}

public final class CBCharacteristic: NSObject {
    public let uuid: CBUUID
    public let properties: CBCharacteristicProperties = []
    public var value: Data? { nil }
    fileprivate init(uuid: CBUUID) { self.uuid = uuid }
}

public final class CBService: NSObject {
    public let uuid: CBUUID
    public var characteristics: [CBCharacteristic]? { nil }
    fileprivate init(uuid: CBUUID) { self.uuid = uuid }
}

public protocol CBPeripheralDelegate: AnyObject {}

public final class CBPeripheral: NSObject {
    fileprivate override init() {}
    public weak var delegate: (any CBPeripheralDelegate)?
    public let identifier = UUID()
    public var name: String? { nil }
    public var services: [CBService]? { nil }
    public var state: CBPeripheralState { .disconnected }
    public var canSendWriteWithoutResponse: Bool { false }
    public func maximumWriteValueLength(for type: CBCharacteristicWriteType) -> Int { 0 }
    public func discoverServices(_ serviceUUIDs: [CBUUID]?) {}
    public func discoverCharacteristics(_ characteristicUUIDs: [CBUUID]?, for service: CBService) {}
    public func setNotifyValue(_ enabled: Bool, for characteristic: CBCharacteristic) {}
    public func readRSSI() {}
    public func readValue(for characteristic: CBCharacteristic) {}
    public func writeValue(_ data: Data, for characteristic: CBCharacteristic, type: CBCharacteristicWriteType) {}
}

public protocol CBCentralManagerDelegate: AnyObject {
    func centralManagerDidUpdateState(_ central: CBCentralManager)
}

public final class CBCentralManager: NSObject, @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private weak var listener: (any CBCentralManagerDelegate)?
    public var delegate: (any CBCentralManagerDelegate)? {
        get { lock.withLock { listener } }
        set {
            let changed = lock.withLock {
                let changed = listener !== newValue
                listener = newValue
                return changed
            }
            if changed { notify() }
        }
    }
    public var state: CBManagerState { .unsupported }
    public var isScanning: Bool { false }

    public init(delegate: (any CBCentralManagerDelegate)?, queue: DispatchQueue?, options: [String: Any]? = nil) {
        listener = delegate
        self.queue = queue ?? .main
        super.init()
        report("CBCentralManager", "Bluetooth is unsupported")
        notify()
    }

    private func notify() {
        guard let delegate else { return }
        let id = ObjectIdentifier(delegate)
        queue.async { [weak self] in
            guard let self, let current = self.delegate, ObjectIdentifier(current) == id else { return }
            current.centralManagerDidUpdateState(self)
        }
    }

    public func scanForPeripherals(withServices serviceUUIDs: [CBUUID]?, options: [String: Any]? = nil) {
        report("CBCentralManager", "Bluetooth is unsupported")
    }
    public func stopScan() {}
    public func retrieveConnectedPeripherals(withServices serviceUUIDs: [CBUUID]) -> [CBPeripheral] { [] }
    public func retrievePeripherals(withIdentifiers identifiers: [UUID]) -> [CBPeripheral] { [] }
    public func connect(_ peripheral: CBPeripheral, options: [String: Any]? = nil) {}
    public func cancelPeripheralConnection(_ peripheral: CBPeripheral) {}
}

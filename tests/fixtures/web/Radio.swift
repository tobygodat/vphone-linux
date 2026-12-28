import CoreBluetooth
import SwiftUI

final class Radio: NSObject, CBCentralManagerDelegate {
    let central = CBCentralManager(delegate: nil, queue: nil)
    var update: ((String) -> Void)?

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let service = CBUUID(string: "180d")
        precondition(service == CBUUID(string: "180D"))
        precondition(service.data == Data([0x18, 0x0d]))
        precondition(CBUUID(string: "12abcdef").data == Data([0x12, 0xab, 0xcd, 0xef]))
        let full = CBUUID(string: "12345678-abcd-4321-9801-abcdef001122")
        precondition(full.uuidString == "12345678-ABCD-4321-9801-ABCDEF001122")
        precondition(full.data.count == 16 && full.data.first == 0x12 && full.data.last == 0x22)
        central.scanForPeripherals(withServices: [service])
        precondition(!central.isScanning && central.retrieveConnectedPeripherals(withServices: [service]).isEmpty)
        central.stopScan()
        update?(central.state == .unsupported ? "Unsupported" : "Unexpected")
    }
}

@main struct RadioApp: App {
    private let radio = Radio()
    @State private var message = "Waiting"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(message)
                Button("Scan") {
                    radio.update = { message = $0 }
                    radio.central.delegate = radio
                }
            }
        }
    }
}

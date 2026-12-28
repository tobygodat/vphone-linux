import Foundation
import SwiftUI

@main struct TaskInfo: App {
    var body: some Scene {
        WindowGroup { Text(probe()) }
    }

    func probe() -> String {
        var info = mach_task_basic_info()
        info.resident_size = 123
        let words = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
        var count = words
        let status: kern_return_t = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(words)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return status != KERN_SUCCESS && count == words && info.resident_size == 123 ? "Unavailable" : "Changed"
    }
}

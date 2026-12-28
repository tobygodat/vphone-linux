import Foundation

public typealias kern_return_t = Int32
public typealias integer_t = Int32
public typealias natural_t = UInt32
public typealias mach_msg_type_number_t = UInt32
public typealias mach_port_t = UInt32
public typealias task_flavor_t = UInt32
public let KERN_SUCCESS: kern_return_t = 0, KERN_INVALID_ARGUMENT: kern_return_t = 4
public let MACH_TASK_BASIC_INFO: Int32 = 20
public let mach_task_self_: mach_port_t = 1

public struct time_value_t: Sendable {
    public var seconds: integer_t = 0, microseconds: integer_t = 0
    public init() {}
}
public struct mach_task_basic_info: Sendable {
    public var virtual_size: UInt64 = 0, resident_size: UInt64 = 0, resident_size_max: UInt64 = 0
    public var user_time = time_value_t(), system_time = time_value_t()
    public var policy: Int32 = 0, suspend_count: integer_t = 0
    public init() {}
}
public typealias mach_task_basic_info_data_t = mach_task_basic_info

/// The memory and time that the app takes on this computer. Any other question is refused.
public func task_info(_ task: mach_port_t, _ flavor: task_flavor_t, _ info: UnsafeMutablePointer<integer_t>,
                      _ count: UnsafeMutablePointer<mach_msg_type_number_t>) -> kern_return_t {
    let words = MemoryLayout<mach_task_basic_info>.size / 4
    var usage = rusage()
    guard task == mach_task_self_, flavor == task_flavor_t(MACH_TASK_BASIC_INFO), count.pointee >= words,
          let pages = try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8).split(separator: " ").prefix(2).map({ UInt64($0) ?? 0 }),
          pages.count == 2, getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &usage) == 0 else { return KERN_INVALID_ARGUMENT }
    var found = mach_task_basic_info()
    let page = UInt64(sysconf(Int32(_SC_PAGESIZE)))
    (found.virtual_size, found.resident_size, found.resident_size_max) = (pages[0] * page, pages[1] * page, UInt64(usage.ru_maxrss) * 1024)
    (found.user_time.seconds, found.user_time.microseconds) = (integer_t(usage.ru_utime.tv_sec), integer_t(usage.ru_utime.tv_usec))
    (found.system_time.seconds, found.system_time.microseconds) = (integer_t(usage.ru_stime.tv_sec), integer_t(usage.ru_stime.tv_usec))
    withUnsafeBytes(of: found) { UnsafeMutableRawPointer(info).copyMemory(from: $0.baseAddress!, byteCount: words * 4) }
    count.pointee = mach_msg_type_number_t(words)
    return KERN_SUCCESS
}

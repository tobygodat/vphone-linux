import Foundation

// How much memory and time the app uses, which Darwin tells through task_info. Linux keeps the memory in /proc.
public typealias kern_return_t = Int32
public typealias mach_port_t = UInt32
public typealias mach_msg_type_number_t = UInt32
public typealias task_flavor_t = UInt32
public typealias integer_t = Int32
public typealias natural_t = UInt32
public typealias mach_vm_size_t = UInt64

public let KERN_SUCCESS: kern_return_t = 0
public let KERN_INVALID_ARGUMENT: kern_return_t = 4
public let MACH_TASK_BASIC_INFO: Int32 = 20
public let mach_task_self_: mach_port_t = 1

public struct time_value_t: Sendable {
    public var seconds: integer_t = 0, microseconds: integer_t = 0
    public init() {}
}

public struct mach_task_basic_info: Sendable {
    public var virtual_size: mach_vm_size_t = 0, resident_size: mach_vm_size_t = 0, resident_size_max: mach_vm_size_t = 0
    public var user_time = time_value_t(), system_time = time_value_t()
    public var policy: Int32 = 0, suspend_count: integer_t = 0
    public init() {}
}

public typealias mach_task_basic_info_data_t = mach_task_basic_info

/// Answers only MACH_TASK_BASIC_INFO about the app itself.
public func task_info(_ task: mach_port_t, _ flavor: task_flavor_t, _ info: UnsafeMutablePointer<integer_t>?,
                      _ count: UnsafeMutablePointer<mach_msg_type_number_t>) -> kern_return_t {
    let words = MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size
    var usage = rusage()
    guard task == mach_task_self_, flavor == task_flavor_t(MACH_TASK_BASIC_INFO), let info, count.pointee >= words,
          let text = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
          getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &usage) == 0 else { return KERN_INVALID_ARGUMENT }
    func bytes(_ name: String) -> mach_vm_size_t {
        text.split(separator: "\n").first { $0.hasPrefix(name) }?.split(whereSeparator: \.isWhitespace).dropFirst().first
            .flatMap { mach_vm_size_t($0) }.map { $0 * 1024 } ?? 0
    }
    var found = mach_task_basic_info()
    (found.virtual_size, found.resident_size, found.resident_size_max) = (bytes("VmSize:"), bytes("VmRSS:"), bytes("VmHWM:"))
    (found.user_time.seconds, found.user_time.microseconds) = (integer_t(usage.ru_utime.tv_sec), integer_t(usage.ru_utime.tv_usec))
    (found.system_time.seconds, found.system_time.microseconds) = (integer_t(usage.ru_stime.tv_sec), integer_t(usage.ru_stime.tv_usec))
    UnsafeMutableRawPointer(info).copyMemory(from: &found, byteCount: MemoryLayout<mach_task_basic_info>.size)
    count.pointee = mach_msg_type_number_t(words)
    return KERN_SUCCESS
}

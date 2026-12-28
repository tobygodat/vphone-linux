@_silgen_name("vphone_report") private func reportTaskInfo(_ call: String, _ note: String)

public typealias mach_msg_type_number_t = UInt32
public typealias integer_t = Int32
public typealias kern_return_t = Int32
public typealias task_flavor_t = UInt32
public let MACH_TASK_BASIC_INFO: UInt32 = 20
public let mach_task_self_: UInt32 = 0
public let KERN_SUCCESS: kern_return_t = 0
public let KERN_NOT_SUPPORTED: kern_return_t = 46

public struct mach_task_basic_info {
    public var resident_size: UInt64 = 0
    public init() {}
}

public func task_info(_ task: UInt32, _ flavor: task_flavor_t, _ info: UnsafeMutablePointer<integer_t>?,
                      _ count: UnsafeMutablePointer<mach_msg_type_number_t>?) -> kern_return_t {
    reportTaskInfo("task_info", "Mach task information is unavailable")
    return KERN_NOT_SUPPORTED
}

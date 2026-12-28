import Foundation

// Functions and constants of Darwin's C library that Linux lacks, or has with other parameters.
public typealias vm_size_t = UInt
public typealias vm_address_t = UInt
public typealias mach_vm_address_t = UInt64
public typealias thread_t = mach_port_t
public typealias thread_act_t = mach_port_t
public typealias thread_flavor_t = natural_t
public typealias thread_act_array_t = UnsafeMutablePointer<thread_act_t>

public let KERN_FAILURE: kern_return_t = 5
public let vm_page_size = vm_size_t(getpagesize()), vm_kernel_page_size = vm_size_t(getpagesize())

// MARK: Time

/// Nanoseconds. On an iPhone a tick is longer, which is why apps ask for the timebase.
public func mach_absolute_time() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) }
public func mach_continuous_time() -> UInt64 { clock_gettime_nsec_np(CLOCK_BOOTTIME) }
public func mach_approximate_time() -> UInt64 { mach_absolute_time() }
public struct mach_timebase_info_data_t: Sendable {
    public var numer: UInt32 = 0, denom: UInt32 = 0
    public init() {}
    public init(numer: UInt32, denom: UInt32) { (self.numer, self.denom) = (numer, denom) }
}
/// In C the structure has this name too. Swift can't declare both, but this makes one.
public func mach_timebase_info() -> mach_timebase_info_data_t { .init() }
@discardableResult public func mach_timebase_info(_ info: UnsafeMutablePointer<mach_timebase_info_data_t>!) -> kern_return_t {
    info.pointee = .init(numer: 1, denom: 1)
    return KERN_SUCCESS
}
public let CLOCK_UPTIME_RAW = CLOCK_MONOTONIC, CLOCK_UPTIME_RAW_APPROX = CLOCK_MONOTONIC, CLOCK_MONOTONIC_RAW_APPROX = CLOCK_MONOTONIC_RAW
/// 0 for an unknown clock, as on Apple.
public func clock_gettime_nsec_np(_ clock: clockid_t) -> UInt64 {
    var time = timespec()
    return clock_gettime(clock, &time) == 0 ? UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec) : 0
}

// MARK: Memory and threads

/// The memory that iOS would still give an app: a fixed 1 GB.
public func os_proc_available_memory() -> Int { 1 << 30 }

public let TASK_VM_INFO: Int32 = 22
public struct task_vm_info: Sendable {
    public var virtual_size: mach_vm_size_t = 0, region_count: integer_t = 0, page_size: integer_t = 0
    public var resident_size: mach_vm_size_t = 0, resident_size_peak: mach_vm_size_t = 0, device: mach_vm_size_t = 0, device_peak: mach_vm_size_t = 0
    public var `internal`: mach_vm_size_t = 0, internal_peak: mach_vm_size_t = 0, external: mach_vm_size_t = 0, external_peak: mach_vm_size_t = 0
    public var reusable: mach_vm_size_t = 0, reusable_peak: mach_vm_size_t = 0
    public var purgeable_volatile_pmap: mach_vm_size_t = 0, purgeable_volatile_resident: mach_vm_size_t = 0, purgeable_volatile_virtual: mach_vm_size_t = 0
    public var compressed: mach_vm_size_t = 0, compressed_peak: mach_vm_size_t = 0, compressed_lifetime: mach_vm_size_t = 0
    public var phys_footprint: mach_vm_size_t = 0
    public var min_address: mach_vm_address_t = 0, max_address: mach_vm_address_t = 0
    public var ledger_phys_footprint_peak: Int64 = 0
    public var limit_bytes_remaining: UInt64 = 0
    public init() {}
}
public typealias task_vm_info_data_t = task_vm_info

public let THREAD_BASIC_INFO: Int32 = 3, TH_USAGE_SCALE: Int32 = 1000, TH_FLAGS_IDLE: Int32 = 2, THREAD_INFO_MAX: Int32 = 32
public struct thread_basic_info: Sendable {
    public var user_time = time_value_t(), system_time = time_value_t(), cpu_usage: integer_t = 0, policy: Int32 = 0
    public var run_state: integer_t = 0, flags: integer_t = 0, suspend_count: integer_t = 0, sleep_time: integer_t = 0
    public init() {}
}
public typealias thread_basic_info_data_t = thread_basic_info
/// Fails, because Linux doesn't hand out threads this way. Apps then show no use of the processor.
@discardableResult public func task_threads(_ task: mach_port_t, _ threads: UnsafeMutablePointer<thread_act_array_t?>!, _ count: UnsafeMutablePointer<mach_msg_type_number_t>!) -> kern_return_t {
    threads.pointee = nil
    count.pointee = 0
    return KERN_FAILURE
}
@discardableResult public func thread_info(_ thread: thread_act_t, _ flavor: thread_flavor_t, _ info: UnsafeMutablePointer<integer_t>!, _ count: UnsafeMutablePointer<mach_msg_type_number_t>!) -> kern_return_t { KERN_FAILURE }
@discardableResult public func vm_deallocate(_ task: mach_port_t, _ address: vm_address_t, _ size: vm_size_t) -> kern_return_t { KERN_FAILURE }

@discardableResult public func memset_s(_ bytes: UnsafeMutableRawPointer!, _ room: Int, _ value: Int32, _ count: Int) -> errno_t {
    guard let bytes else { return EINVAL }
    explicit_bzero(bytes, min(room, count))
    if value != 0 { memset(bytes, value, min(room, count)) }
    return count > room ? EOVERFLOW : 0
}
public typealias errno_t = Int32

// MARK: The system

private let system: [String: [UInt8]] = {
    func number<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] { withUnsafeBytes(of: value) { Array($0) } }
    func text(_ value: String) -> [UInt8] { Array(value.utf8) + [0] }
    var name = utsname()
    uname(&name)
    let machine = withUnsafeBytes(of: name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    let cores = Int32(ProcessInfo.processInfo.activeProcessorCount)
    return ["hw.machine": text(machine == "aarch64" ? "arm64" : machine), "hw.model": text("Linux"), "kern.ostype": text("Darwin"), "kern.osversion": text("0A000"),
            "kern.hostname": text(ProcessInfo.processInfo.hostName), "hw.memsize": number(ProcessInfo.processInfo.physicalMemory), "hw.pagesize": number(Int64(getpagesize())),
            "hw.ncpu": number(cores), "hw.activecpu": number(cores), "hw.logicalcpu": number(cores), "hw.physicalcpu": number(cores)]
}()
/// Answers what apps ask about the computer. Any other name is unknown, and nothing can be set.
@discardableResult public func sysctlbyname(_ name: UnsafePointer<CChar>!, _ out: UnsafeMutableRawPointer!, _ size: UnsafeMutablePointer<Int>!, _ new: UnsafeMutableRawPointer!, _ newSize: Int) -> Int32 {
    guard new == nil else { errno = EPERM; return -1 }
    guard let found = system[String(cString: name)] else { errno = ENOENT; return -1 }
    guard let size else { return 0 }
    guard let out else { size.pointee = found.count; return 0 }
    let count = min(size.pointee, found.count)
    out.copyMemory(from: found, byteCount: count)
    size.pointee = count
    if count < found.count { errno = ENOMEM; return -1 }
    return 0
}

// MARK: Files

@_silgen_name("renameat2") private func exchange(_ a: Int32, _ from: UnsafePointer<CChar>?, _ b: Int32, _ to: UnsafePointer<CChar>?, _ flags: UInt32) -> Int32
public let RENAME_SWAP: Int32 = 2, RENAME_EXCL: Int32 = 4
@discardableResult public func renameatx_np(_ fromFolder: Int32, _ from: UnsafePointer<CChar>!, _ toFolder: Int32, _ to: UnsafePointer<CChar>!, _ flags: UInt32) -> Int32 {
    guard flags & ~6 == 0 else { errno = EINVAL; return -1 }
    return exchange(fromFolder, from, toFolder, to, (flags & 2) | (flags & 4) >> 2)
}
@discardableResult public func renamex_np(_ from: UnsafePointer<CChar>!, _ to: UnsafePointer<CChar>!, _ flags: UInt32) -> Int32 { renameatx_np(AT_FDCWD, from, AT_FDCWD, to, flags) }

@_silgen_name("getxattr") private func readAttribute(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>, _ value: UnsafeMutableRawPointer?, _ size: Int) -> Int
@_silgen_name("lgetxattr") private func readLinkAttribute(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>, _ value: UnsafeMutableRawPointer?, _ size: Int) -> Int
@_silgen_name("setxattr") private func writeAttribute(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>, _ value: UnsafeRawPointer?, _ size: Int, _ flags: Int32) -> Int32
@_silgen_name("lsetxattr") private func writeLinkAttribute(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>, _ value: UnsafeRawPointer?, _ size: Int, _ flags: Int32) -> Int32
@_silgen_name("removexattr") private func dropAttribute(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>) -> Int32
@_silgen_name("lremovexattr") private func dropLinkAttribute(_ path: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>) -> Int32

public let XATTR_NOFOLLOW: Int32 = 1, XATTR_CREATE: Int32 = 2, XATTR_REPLACE: Int32 = 4, ENOATTR = ENODATA
/// Linux keeps an app's own attributes under names that start with "user.".
private func user(_ name: UnsafePointer<CChar>) -> String { "user." + String(cString: name) }
@discardableResult public func getxattr(_ path: UnsafePointer<CChar>!, _ name: UnsafePointer<CChar>!, _ value: UnsafeMutableRawPointer!, _ size: Int, _ position: UInt32, _ options: Int32) -> Int {
    (options & XATTR_NOFOLLOW == 0 ? readAttribute : readLinkAttribute)(path, user(name), value, size)
}
@discardableResult public func setxattr(_ path: UnsafePointer<CChar>!, _ name: UnsafePointer<CChar>!, _ value: UnsafeRawPointer!, _ size: Int, _ position: UInt32, _ options: Int32) -> Int32 {
    (options & XATTR_NOFOLLOW == 0 ? writeAttribute : writeLinkAttribute)(path, user(name), value, size, (options & (XATTR_CREATE | XATTR_REPLACE)) >> 1)
}
@discardableResult public func removexattr(_ path: UnsafePointer<CChar>!, _ name: UnsafePointer<CChar>!, _ options: Int32) -> Int32 {
    (options & XATTR_NOFOLLOW == 0 ? dropAttribute : dropLinkAttribute)(path, user(name))
}

// MARK: Sockets

// Linux has these with types of their own. Both can be named, and Swift takes the one that fits.
@_disfavoredOverload public let SOCK_STREAM: Int32 = 1
@_disfavoredOverload public let SOCK_DGRAM: Int32 = 2
@_disfavoredOverload public let SOCK_RAW: Int32 = 3
@_disfavoredOverload public let IPPROTO_IP: Int32 = 0
@_disfavoredOverload public let IPPROTO_ICMP: Int32 = 1
@_disfavoredOverload public let IPPROTO_TCP: Int32 = 6
@_disfavoredOverload public let IPPROTO_UDP: Int32 = 17
@_disfavoredOverload public let IPPROTO_IPV6: Int32 = 41
@_disfavoredOverload public let SHUT_RD: Int32 = 0
@_disfavoredOverload public let SHUT_WR: Int32 = 1
@_disfavoredOverload public let SHUT_RDWR: Int32 = 2
@_disfavoredOverload public let IFF_UP: Int32 = 0x1
@_disfavoredOverload public let IFF_BROADCAST: Int32 = 0x2
@_disfavoredOverload public let IFF_LOOPBACK: Int32 = 0x8
@_disfavoredOverload public let IFF_RUNNING: Int32 = 0x40

/// Linux has no such option for one socket, so writing to a closed one gives EPIPE in the whole app.
public struct _NoSignal: Sendable {}
public let SO_NOSIGPIPE = _NoSignal()
@discardableResult public func setsockopt(_ socket: Int32, _ level: Int32, _ option: _NoSignal, _ value: UnsafeRawPointer!, _ size: socklen_t) -> Int32 {
    signal(SIGPIPE, SIG_IGN)
    return 0
}

/// An address on Linux doesn't hold its length, which follows from its family. Setting it does nothing.
private func length(_ family: sa_family_t) -> UInt8 {
    switch Int32(family) {
    case AF_INET: UInt8(MemoryLayout<sockaddr_in>.size)
    case AF_INET6: UInt8(MemoryLayout<sockaddr_in6>.size)
    case AF_UNIX: UInt8(MemoryLayout<sockaddr_un>.size)
    default: UInt8(MemoryLayout<sockaddr>.size)
    }
}
public extension sockaddr { var sa_len: UInt8 { get { length(sa_family) } set {} } }
public extension sockaddr_in { var sin_len: UInt8 { get { UInt8(MemoryLayout<Self>.size) } set {} } }
public extension sockaddr_in6 { var sin6_len: UInt8 { get { UInt8(MemoryLayout<Self>.size) } set {} } }
public extension sockaddr_un { var sun_len: UInt8 { get { UInt8(MemoryLayout<Self>.size) } set {} } }
public extension sockaddr_storage { var ss_len: UInt8 { get { length(ss_family) } set {} } }

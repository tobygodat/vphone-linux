"""Check the names of Darwin's C library that Linux lacks."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))
from support import needed  # noqa: E402

SOURCE = r"""import SwiftUI
import Darwin

func text(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return "none \(errno == ENOENT)" }
    var bytes = [CChar](repeating: 0, count: size)
    sysctlbyname(name, &bytes, &size, nil, 0)
    return String(cString: bytes)
}
func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}
func files() -> String {
    let folder = NSTemporaryDirectory() + "names-\(getpid())", a = folder + "/a", b = folder + "/b"
    try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: folder) }
    try! "a".write(toFile: a, atomically: false, encoding: .utf8)
    try! "b".write(toFile: b, atomically: false, encoding: .utf8)
    let kept = renamex_np(a, b, UInt32(RENAME_EXCL)) == -1 && errno == EEXIST
    let swapped = renamex_np(a, b, UInt32(RENAME_SWAP)) == 0 && (try? String(contentsOfFile: a, encoding: .utf8)) == "b"
    let missing = getxattr(a, "com.example.mark", nil, 0, 0, 0) == -1
    let written = setxattr(a, "com.example.mark", "yes", 3, 0, 0)
    guard written == 0 || errno != EOPNOTSUPP else { return "\(kept) \(swapped) \(missing) true true" }
    var bytes = [UInt8](repeating: 0, count: 8)
    let read = getxattr(a, "com.example.mark", &bytes, bytes.count, 0, 0) == 3 && bytes.starts(with: "yes".utf8)
    return "\(kept) \(swapped) \(missing) \(read) \(removexattr(a, "com.example.mark", 0) == 0)"
}
func sockets() -> String {
    let server = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    defer { close(server) }
    var on: Int32 = 1, address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    let flags = Int32(IFF_UP | IFF_RUNNING)
    let quiet = setsockopt(server, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    let length = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0.pointee.sa_len } }
    return "\(server >= 0) \(quiet) \(length) \(Int32(IPPROTO_TCP)) \(SOCK_STREAM as Int32) \(flags & IFF_UP != 0) \(shutdown(server, SHUT_RDWR))"
}

struct Root: View {
    @State private var lines: [String] = []
    var body: some View {
        ForEach(lines, id: \.self) { Text(verbatim: $0) }
        Button("Run") {
            var base = mach_timebase_info_data_t()
            mach_timebase_info(&base)
            let start = mach_absolute_time(), seconds = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            usleep(2000)
            let passed = (mach_absolute_time() - start) * UInt64(base.numer) / UInt64(base.denom)
            var secret: [UInt8] = [1, 2, 3]
            memset_s(&secret, 3, 0, 3)
            lines = ["time \(passed >= 2_000_000 && passed < 2_000_000_000) \(seconds >= start)",
                     "machine \(["x86_64", "arm64"].contains(text("hw.machine"))) build \(text("kern.osversion")) other \(text("hw.nothing"))",
                     "memory \(os_proc_available_memory() > 1 << 20) \(footprint() > 1 << 20)", "files \(files())", "sockets \(sockets())", "secret \(secret)"]
        }
    }
}
"""


class Names(unittest.TestCase):
    def test_which_apps_get_the_names(self):
        for line, wanted in (("sysctlbyname(name, nil, &size, nil, 0)", True), ("address.sin_len = 16", True), ("mach_absolute_time()", True), ("close(file)", False)):
            self.assertEqual("VPhoneNames" in needed(line), wanted, line)

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
    def test_they_work(self):
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            (work / "Root.swift").write_text(SOURCE)
            (work / "check.json").write_text(json.dumps({"a": [["tap", "Run"], *(["expect", line] for line in (
                "time true true", "machine true build 0A000 other none true", "memory true true", "files true true true true true",
                "sockets true 0 16 6 1 true -1", "secret [0, 0, 0]"))]}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()

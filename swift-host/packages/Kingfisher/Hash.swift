import Foundation

/// SHA-256 in hexadecimal, for the names of cached files. CryptoKit and CommonCrypto are not on Linux.
func sha256Text(_ data: Data) -> String {
    func turn(_ value: UInt32, _ by: UInt32) -> UInt32 { value >> by | value << (32 - by) }
    var state: [UInt32] = [0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a, 0x510e_527f, 0x9b05_688c, 0x1f83_d9ab, 0x5be0_cd19]
    var bytes = [UInt8](data) + [0x80]
    bytes += [UInt8](repeating: 0, count: (120 - bytes.count % 64) % 64)
    bytes += withUnsafeBytes(of: UInt64(data.count * 8).bigEndian, Array.init)
    for start in stride(from: 0, to: bytes.count, by: 64) {
        var words = (0..<16).map { word in bytes[start + word * 4..<start + word * 4 + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } }
        for i in 16..<64 {
            let (a, b) = (words[i - 15], words[i - 2])
            words.append(words[i - 16] &+ (turn(a, 7) ^ turn(a, 18) ^ a >> 3) &+ words[i - 7] &+ (turn(b, 17) ^ turn(b, 19) ^ b >> 10))
        }
        var s = state
        for i in 0..<64 {
            let choice = (s[4] & s[5]) ^ (~s[4] & s[6])
            let first = s[7] &+ (turn(s[4], 6) ^ turn(s[4], 11) ^ turn(s[4], 25)) &+ choice &+ rounds[i] &+ words[i]
            let second = (turn(s[0], 2) ^ turn(s[0], 13) ^ turn(s[0], 22)) &+ ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]))
            s = [first &+ second, s[0], s[1], s[2], s[3] &+ first, s[4], s[5], s[6]]
        }
        for i in 0..<8 { state[i] &+= s[i] }
    }
    return state.map { String(format: "%08x", $0) }.joined()
}

/// The first 32 bits of the fractions of the cube roots of the first 64 primes, as the standard defines them.
private let rounds: [UInt32] = {
    let primes = (2...311).filter { n in !(2..<n).contains { n % $0 == 0 } }
    return primes.map { prime in
        // The largest whole r with r³ ≤ prime · 2⁹⁶ is the cube root times 2³².
        var root: UInt64 = 0
        for bit in (0..<35).reversed() {
            let next = root | 1 << UInt64(bit)
            let square = next.multipliedFullWidth(by: next)
            let low = square.low.multipliedFullWidth(by: next)
            let (high, isOver) = square.high.multipliedReportingOverflow(by: next)
            let (top, carries) = high.addingReportingOverflow(low.high)
            let limit = UInt64(prime) << 32
            if !isOver, !carries, top < limit || (top == limit && low.low == 0) { root = next }
        }
        return UInt32(truncatingIfNeeded: root)
    }
}()

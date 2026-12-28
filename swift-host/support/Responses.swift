import Foundation
import FoundationNetworking
import Glibc

/// Answers URLSession requests from the file given to --responses. Linked only into apps that use it.
/// An answer reaches the app only when nothing else in the app can run, one at a time, so that how fast
/// threads run never decides what a screen shows.
private final class Responses: @unchecked Sendable {
    struct Entry: Decodable {
        let request: String
        let answers: [Answer]
    }
    struct Answer: Decodable {
        var status: Int?
        var headers: [String: String]?
        var body: String?
        var error: Int?
        var wait = 0
    }
    struct Waiting {
        let load: Load
        let answer: Answer
        let due: Int
        let rank: Int
        let name: String
    }

    static let shared = Responses()

    private let lock = NSCondition()
    private let folder = Bundle.main.bundleURL.appendingPathComponent("vphone-responses")
    private var entries: [String: (rank: Int, answers: [Answer])] = [:]
    private var used: [String: Int] = [:]
    private var waiting: [Waiting] = []
    private var unanswered: Set<String> = []
    private var clock = 0
    private var origin = 0
    private var horizon = 0
    private var before: [String: [UInt8]] = [:]
    private var watchdog: String?

    func start() {
        do {
            let data = try Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("vphone-responses.json"))
            for (rank, entry) in try JSONDecoder().decode([Entry].self, from: data).enumerated() {
                entries[entry.request] = (rank, entry.answers)
            }
            try takeOverHTTP()
        } catch {
            fatalError("Cannot use the --responses file: \(error)")
        }
        _ = URLProtocol.registerClass(Load.self)
        Thread.detachNewThread { self.watch() }
    }

    // MARK: Requests

    static func name(_ request: URLRequest) -> String {
        let method = request.httpMethod ?? "GET"
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return method }
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        let scheme = parts.scheme?.lowercased() ?? ""
        parts.scheme = scheme
        parts.percentEncodedHost = parts.percentEncodedHost?.lowercased()
        if parts.port == (scheme == "http" ? 80 : 443) { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        let query = parts.percentEncodedQuery ?? ""
        parts.percentEncodedQuery = query.isEmpty ? nil : query.split(separator: "&", omittingEmptySubsequences: false)
            .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.joined(separator: "&")
        return "\(method) \(parts.string ?? url.absoluteString)"
    }

    func begin(_ load: Load) {
        let request = Self.name(load.request)
        let any = request.prefix { $0 != "?" } + "?*"
        #if VPHONE_WEB
        let name = requestForReport(request)
        #else
        let name = request
        #endif
        lock.withLock {
            var answer = Answer(error: URLError.Code.cannotFindHost.rawValue)
            var rank = entries.count
            if load.task is URLSessionDownloadTask {
                note(name + " (a download, which --responses does not support)")
            } else if let key = [request, String(any)].first(where: { entries[$0] != nil }), let entry = entries[key] {
                let count = used[key, default: 0]
                used[key] = count + 1
                answer = entry.answers[min(count, entry.answers.count - 1)]
                rank = entry.rank
            } else {
                note(name)
            }
            waiting.append(Waiting(load: load, answer: answer, due: clock + answer.wait, rank: rank, name: name))
            lock.signal()
        }
    }

    private func note(_ name: String) {
        if unanswered.insert(name).inserted { try? FileHandle.standardError.write(contentsOf: Data("No answer for \(name)\n".utf8)) }
    }

    func cancel(_ load: Load) {
        lock.withLock { waiting.removeAll { $0.load === load } }
    }

    /// Hands over the next answer that is due. Answers due at the same time follow the order of the file.
    private func deliver() -> Bool {
        let next: Waiting? = lock.withLock {
            let due = waiting.indices.filter { waiting[$0].due <= horizon }
            guard let index = due.min(by: { order(waiting[$0]) < order(waiting[$1]) }) else { return nil }
            clock = max(clock, waiting[index].due)
            return waiting.remove(at: index)
        }
        guard let next, let client = next.load.client, let url = next.load.request.url else { return next != nil }
        if let code = next.answer.error {
            client.urlProtocol(next.load, didFailWithError: URLError(URLError.Code(rawValue: code) ?? .unknown, userInfo: [NSURLErrorFailingURLErrorKey: url]))
            return true
        }
        guard let body = next.answer.body, let data = try? Data(contentsOf: folder.appendingPathComponent(body)),
              let response = HTTPURLResponse(url: url, statusCode: next.answer.status ?? 200, httpVersion: "HTTP/1.1",
                                             headerFields: next.answer.headers) else {
            fatalError("Cannot read the answer for \(next.name)")
        }
        client.urlProtocol(next.load, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(next.load, didLoad: data)
        client.urlProtocolDidFinishLoading(next.load)
        return true
    }

    private func order(_ item: Waiting) -> (Int, Int, String) { (item.due, item.rank, item.name) }

    // MARK: Host

    /// Lets the app finish all it can do, delivers at most one answer and lets the app finish again. The clock for
    /// delayed answers moves only while the host waits in eventually, which passes the milliseconds since it began.
    /// Returns 3 after an answer, 2 when the app did something else and 1 when it was idle.
    func settle(_ elapsed: Int) -> Int32 {
        lock.withLock {
            if elapsed == 0 { origin = clock }
            horizon = max(clock, origin + elapsed)
        }
        let changed = rest()
        if deliver() {
            _ = rest()
            return 3
        }
        lock.withLock { clock = horizon }
        return changed ? 2 : 1
    }

    /// Runs the main queue until it is empty and every other thread sleeps.
    private func rest() -> Bool {
        var changed = false
        while true {
            let first = threads(except: [String(getpid())])
            var main = pollfd(fd: mainQueue(), events: Int16(POLLIN), revents: 0)
            let queued = poll(&main, 1, 0) > 0
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            if queued || poll(&main, 1, 0) > 0 {
                changed = true
                continue
            }
            if let first, first == threads(except: [String(getpid())]) {
                defer { before = first }
                return changed || first != before
            }
            changed = true
            usleep(50)
        }
    }

    /// How often each thread has slept and woken, or nil while one can run. Two equal results in a row mean
    /// that no thread ran in between, because one that wakes and sleeps again adds to its count.
    private func threads(except ignored: Set<String>) -> [String: [UInt8]]? {
        let ignored = lock.withLock { ignored.union(watchdog.map { [$0] } ?? []) }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task") else {
            fatalError("--responses needs /proc")
        }
        var found: [String: [UInt8]] = [:]
        // This runs several times per action, so it looks at the bytes. As text, it took more time than many apps do.
        let isFound = withUnsafeTemporaryAllocation(byteCount: 8192, alignment: 1) { text in
            for name in names where !ignored.contains(name) {
                let file = open("/proc/self/task/\(name)/status", O_RDONLY | O_CLOEXEC)
                guard file >= 0 else { return false }
                defer { close(file) }
                let size = read(file, text.baseAddress!, text.count)
                guard size > 0, let state = memmem(text.baseAddress!, size, "\nState:\t", 8), state.load(fromByteOffset: 8, as: UInt8.self) == UInt8(ascii: "S"),
                      let counts = memmem(text.baseAddress!, size, "\nvoluntary_ctxt_switches", 24) else { return false }
                found[name] = Array(text[(counts - UnsafeMutableRawPointer(text.baseAddress!))..<size])
            }
            return true
        }
        return isFound ? found : nil
    }

    /// Delivers answers to code that blocks the main thread for them, such as Data(contentsOf:).
    private func watch() {
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/thread-self"))?.split(separator: "/").last
        lock.withLock { watchdog = me.map(String.init) }
        while true {
            lock.withLock { while waiting.isEmpty { lock.wait() } }
            let first = threads(except: [])
            usleep(60_000)
            if let first, first == threads(except: []) { _ = deliver() }
        }
    }

    func note(_ kind: Int32) -> String? {
        lock.withLock {
            let late = waiting.map { "\($0.name) (\($0.answer.wait) ms)" }.sorted()
            var text: [String] = kind == 0 ? unanswered.sorted() : []
            if kind == 1, !unanswered.isEmpty { text.append("not in the responses file: " + unanswered.sorted().joined(separator: ", ")) }
            if kind == 1, !late.isEmpty { text.append("still waiting, use eventually: " + late.joined(separator: ", ")) }
            return text.isEmpty ? nil : text.joined(separator: kind == 0 ? "\n" : "; ")
        }
    }
}

extension Responses {
    /// Makes Foundation's own HTTP loader decline every request. A session made from URLSessionConfiguration asks that
    /// loader before the registered ones, and Foundation has no public way to change this for all sessions.
    func takeOverHTTP() throws {
        func words(_ type: AnyClass) -> UnsafeMutablePointer<UInt> {
            UnsafeMutablePointer(mutating: unsafeBitCast(type, to: UnsafePointer<UInt>.self))
        }
        let (plain, other, declining) = (words(Plain.self), words(Other.self), words(Declining.self))
        // After the first seven words, a class lists its methods. Only the slot that all but Declining share is canInit.
        let size = UnsafeRawPointer(plain).load(fromByteOffset: 32, as: UInt32.self)
        let start = UnsafeRawPointer(plain).load(fromByteOffset: 36, as: UInt32.self)
        let slots = (7..<Int(size - start) / 8).filter { plain[$0] == other[$0] && plain[$0] != declining[$0] }
        guard slots.count == 1, let loader = URLSessionConfiguration.default.protocolClasses?.first,
              (loader as? URLProtocol.Type)?.canInit(with: Self.probe) == true else { throw CocoaError(.featureUnsupported) }
        let slot = words(loader) + slots[0], page = sysconf(Int32(_SC_PAGESIZE))
        let address = UnsafeMutableRawPointer(bitPattern: UInt(bitPattern: slot) & ~UInt(page - 1))
        guard mprotect(address, page, PROT_READ | PROT_WRITE) == 0 else { throw CocoaError(.featureUnsupported) }
        slot.pointee = declining[slots[0]]
        guard (loader as? URLProtocol.Type)?.canInit(with: Self.probe) == false else { throw CocoaError(.featureUnsupported) }
    }
    private static let probe = URLRequest(url: URL(string: "https://example.com/")!)
}

private class Plain: URLProtocol {}
private class Other: URLProtocol {}
private class Declining: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { false }
}

private final class Load: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        ["http", "https"].contains(request.url?.scheme?.lowercased() ?? "")
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Responses.shared.begin(self) }
    override func stopLoading() { Responses.shared.cancel(self) }
}

@_silgen_name("_dispatch_get_main_queue_handle_4CF") private func mainQueue() -> Int32

@_cdecl("swift_host_start") public func start() { Responses.shared.start() }
@_cdecl("swift_host_settle") public func settle(_ elapsed: Int32) -> Int32 { Responses.shared.settle(Int(elapsed)) }
@_cdecl("swift_host_note") public func note(_ kind: Int32) -> UnsafePointer<CChar>? {
    Responses.shared.note(kind).flatMap { UnsafePointer(strdup($0)) }
}

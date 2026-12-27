import Combine
import Foundation

// The host moves Combine's clock and serves the run loop only while a check waits. A program without a view has no checks.
// On Apple's systems such a program serves its run loop whenever it waits. Swift on Linux serves only the main queue.

@_cdecl("conformance_start") func start() {
    _ = CombineClock.shared.start(milliseconds: 1)
}

@_cdecl("conformance_serve") func serve() {
    while true {
        while CombineClock.shared.wait(before: .max) == 0 { _ = CombineClock.shared.fire {} }
        _ = RunLoop.main.run(mode: .default, before: Date())
        usleep(1000)
    }
}

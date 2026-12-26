@_cdecl("compare_rule")
public func compareRule(_ input: UInt32) -> UInt32 {
    evaluate(input)
}

#if os(Linux)
import Glibc

@main
struct RuleMain {
    static func main() {
        guard CommandLine.arguments.count == 2, let input = UInt32(CommandLine.arguments[1]) else {
            exit(2)
        }
        print(compareRule(input))
    }
}
#endif

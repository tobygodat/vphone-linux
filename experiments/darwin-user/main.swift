import Glibc

let failure = checkoutChecks()
if failure != 0 {
    print("checkout: case \(failure) failed")
    exit(failure)
}
print("checkout: 6/6 passed")
#if HOLD
fflush(nil)
if getchar() == EOF { exit(70) }
#endif

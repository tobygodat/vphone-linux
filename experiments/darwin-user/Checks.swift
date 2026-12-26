@_cdecl("checkout_checks")
public func checkoutChecks() -> Int32 {
    if Basket(subtotal: 0, member: false, coupon: 0).totalCents() != 0 { return 1 }
    if Basket(subtotal: 4999, member: false, coupon: 0).totalCents() != 5498 { return 2 }
    if Basket(subtotal: 5000, member: false, coupon: 0).totalCents() != 5000 { return 3 }
    if Basket(subtotal: 5000, member: true, coupon: 0).totalCents() != 4999 { return 4 }
    if Basket(subtotal: 5111, member: true, coupon: 100).totalCents() != 4999 { return 5 }
    if Basket(subtotal: 800, member: true, coupon: 900).totalCents() != 0 { return 6 }
    return 0
}

struct Basket {
    let subtotal: UInt32
    let member: Bool
    let coupon: UInt32

    @inline(never)
    func totalCents() -> UInt32 {
        let discount = member ? subtotal / 10 : 0
        let afterDiscount = subtotal - discount
        let merchandise = afterDiscount - min(coupon, afterDiscount)
        let shipping: UInt32 = merchandise == 0 || merchandise >= 5000 ? 0 : 499
        return merchandise + shipping
    }
}

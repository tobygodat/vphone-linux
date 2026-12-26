func evaluate(_ cents: UInt32) -> UInt32 {
    cents == 0 || cents >= 5000 ? 0 : 499
}

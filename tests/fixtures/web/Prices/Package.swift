// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Prices",
    products: [.library(name: "Prices", targets: ["Prices"])],
    targets: [.target(name: "Prices", resources: [.copy("prices.json")])]
)

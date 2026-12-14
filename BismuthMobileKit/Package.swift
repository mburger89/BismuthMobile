// swift-tools-version: 6.1
import Foundation
import PackageDescription

// BismuthWire lives in the Bismuth repository; BISMUTH_WIRE_PATH points at another checkout of it.
let wirePath = ProcessInfo.processInfo.environment["BISMUTH_WIRE_PATH"] ?? "../../Bismuth/Packages/BismuthWire"

let package = Package(
    name: "BismuthMobileKit",
    platforms: [.iOS("26.0"), .macOS(.v14)],
    products: [.library(name: "BismuthMobileKit", targets: ["BismuthMobileKit"])],
    dependencies: [.package(path: wirePath)],
    targets: [
        .target(name: "BismuthMobileKit", dependencies: [.product(name: "BismuthWire", package: "BismuthWire")]),
        .testTarget(name: "BismuthMobileKitTests", dependencies: ["BismuthMobileKit"]),
    ],
    swiftLanguageModes: [.v6]
)

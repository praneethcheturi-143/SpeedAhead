// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "SpeedAheadCore", platforms: [.iOS(.v17), .macOS(.v13)], products: [.library(name: "SpeedAheadCore", targets: ["SpeedAheadCore"])], targets: [.target(name: "SpeedAheadCore"), .testTarget(name: "SpeedAheadCoreTests", dependencies: ["SpeedAheadCore"])])

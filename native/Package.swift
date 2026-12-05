// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "GasTrackCore", platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "GasTrackCore", targets: ["GasTrackCore"])],
    targets: [.target(name: "GasTrackCore"), .testTarget(name: "GasTrackCoreTests", dependencies: ["GasTrackCore"])])

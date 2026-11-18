// swift-tools-version:6.2
// Pure alert logic shared by the iPhone app: format, prompt, parse, check.
// Inputs are the JSON files in ../../shared, passed in as Data.
import PackageDescription

let package = Package(
    name: "HandoffCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [.library(name: "HandoffCore", targets: ["HandoffCore"])],
    targets: [
        .target(name: "HandoffCore"),
        .testTarget(name: "HandoffCoreTests", dependencies: ["HandoffCore"]),
    ]
)

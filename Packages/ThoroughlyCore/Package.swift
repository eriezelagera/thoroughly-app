// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ThoroughlyCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ThoroughlyCore", targets: ["ThoroughlyCore"])],
    targets: [
        .target(name: "ThoroughlyCore", resources: [.copy("Plugins/builtin")]),
        .executableTarget(name: "ValidateContribution", dependencies: ["ThoroughlyCore"]),
        .testTarget(name: "ThoroughlyCoreTests", dependencies: ["ThoroughlyCore"])
    ]
)

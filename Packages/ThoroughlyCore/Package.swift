// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ThoroughlyCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "ThoroughlyCore", targets: ["ThoroughlyCore"])],
    targets: [
        .target(name: "CatalogAnchor", exclude: ["approval.json", "plugins.json", "exclusions.json"]),
        .target(name: "ThoroughlyCore", dependencies: ["CatalogAnchor"], resources: [.copy("Plugins/builtin"), .copy("Intelligence/Prompts")]),
        .executableTarget(name: "ValidateContribution", dependencies: ["ThoroughlyCore"]),
        .testTarget(name: "ThoroughlyCoreTests", dependencies: ["ThoroughlyCore"], resources: [.copy("Fixtures")])
    ]
)

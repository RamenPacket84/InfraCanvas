// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "InfraCanvas",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "InfraCanvas", targets: ["InfraCanvas"])
    ],
    dependencies: [.package(path: "Packages/TerraformImport")],
    targets: [
        .executableTarget(
            name: "InfraCanvas",
            dependencies: ["TerraformImport"],
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "InfraCanvasTests",
            dependencies: ["InfraCanvas", "TerraformImport"],
            resources: [.copy("Fixtures")]
        )
    ]
)

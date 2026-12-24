// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TerraformImport",
    platforms: [.macOS(.v14)],
    products: [.library(name: "TerraformImport", targets: ["TerraformImport"])],
    dependencies: [
        .package(url: "https://github.com/tree-sitter/tree-sitter", exact: "0.25.10"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-hcl", exact: "1.2.0")
    ],
    targets: [.target(name: "TerraformImport", dependencies: [
        .product(name: "TreeSitter", package: "tree-sitter"),
        .product(name: "TreeSitterHCL", package: "tree-sitter-hcl")
    ], resources: [.copy("Licenses")])]
)

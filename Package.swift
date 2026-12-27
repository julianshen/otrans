// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OTrans",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0", traits: []),
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.3.0")
    ],
    targets: [
        .target(name: "OTransCore"),
        .target(name: "OTransMLX", dependencies: [
            "OTransCore",
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXLLM", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
            .product(name: "Tokenizers", package: "swift-transformers")
        ]),
        .executableTarget(name: "OTrans", dependencies: ["OTransCore", "OTransMLX"]),
        .executableTarget(name: "HyBenchmark", dependencies: ["OTransCore", "OTransMLX"],
                          path: "Benchmarks/HyBenchmark"),
        .testTarget(name: "OTransCoreTests", dependencies: ["OTransCore", "OTransMLX"])
    ],
    swiftLanguageModes: [.v5]
)

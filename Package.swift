// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Cantovellum",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "ScoreCore", targets: ["ScoreCore"]),
        .library(name: "Orchestra", targets: ["Orchestra"]),
        .library(name: "Interchange", targets: ["Interchange"]),
        .executable(name: "Cantovellum", targets: ["Cantovellum"]),
        .executable(name: "canto", targets: ["canto"])
    ],
    targets: [
        .target(name: "ScoreCore"),
        .target(name: "Orchestra", dependencies: ["ScoreCore"], resources: [.copy("Impulses")]),
        .target(name: "Interchange", dependencies: ["ScoreCore"]),
        .executableTarget(name: "Cantovellum", dependencies: ["ScoreCore", "Orchestra", "Interchange"]),
        .executableTarget(name: "canto", dependencies: ["ScoreCore", "Orchestra", "Interchange"]),
        .testTarget(name: "ScoreCoreTests", dependencies: ["ScoreCore"]),
        .testTarget(name: "OrchestraTests", dependencies: ["Orchestra", "ScoreCore"]),
        .testTarget(name: "CantovellumTests", dependencies: ["Cantovellum", "ScoreCore", "Interchange", "Orchestra"]),
        .testTarget(name: "InterchangeTests", dependencies: ["Interchange", "ScoreCore"])
    ],
    swiftLanguageModes: [.v5]
)

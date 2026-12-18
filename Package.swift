// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FilmSim",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FilmSim", targets: ["FilmSim"]),
        .executable(name: "filmsim-cli", targets: ["filmsim-cli"]),
    ],
    dependencies: [
        // In-app updates from the GitHub releases feed (appcast.xml).
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4"),
    ],
    targets: [
        // Film model, spectral compiler, Metal engine, RAW loading, export. No UI.
        .target(name: "FilmCore", path: "Sources/FilmCore"),
        // The macOS app.
        .executableTarget(name: "FilmSim", dependencies: ["FilmCore", .product(name: "Sparkle", package: "Sparkle")], path: "Sources/FilmSim"),
        // Headless batch / diagnostics tool.
        .executableTarget(name: "filmsim-cli", dependencies: ["FilmCore"], path: "Sources/filmsim-cli"),
    ]
)

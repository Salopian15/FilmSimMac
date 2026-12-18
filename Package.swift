// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FilmSim",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FilmSim", targets: ["FilmSim"]),
        .executable(name: "filmsim-cli", targets: ["filmsim-cli"]),
    ],
    targets: [
        // Film model, spectral compiler, Metal engine, RAW loading, export. No UI.
        .target(name: "FilmCore", path: "Sources/FilmCore"),
        // The macOS app.
        .executableTarget(name: "FilmSim", dependencies: ["FilmCore"], path: "Sources/FilmSim"),
        // Headless batch / diagnostics tool.
        .executableTarget(name: "filmsim-cli", dependencies: ["FilmCore"], path: "Sources/filmsim-cli"),
    ]
)

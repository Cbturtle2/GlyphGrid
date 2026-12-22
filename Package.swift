// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GlyphGrid",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "GlyphCore", targets: ["GlyphCore"]),
        .executable(name: "glyph-session", targets: ["GlyphSession"]),
        .executable(name: "glyphgrid", targets: ["GlyphCLI"])
    ],
    targets: [
        .systemLibrary(name: "GlyphCompression"),
        .target(name: "GlyphCore", dependencies: ["GlyphCompression"], resources: [.process("Fonts")]),
        .executableTarget(name: "GlyphCLI", dependencies: ["GlyphCore"]),
        .executableTarget(name: "GlyphSession", dependencies: ["GlyphCore"]),
        .executableTarget(name: "GlyphCoreChecks", dependencies: ["GlyphCore"], path: "Tests/GlyphCoreTests")
    ]
)

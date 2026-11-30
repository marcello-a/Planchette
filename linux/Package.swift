// swift-tools-version: 5.9
import PackageDescription

// Planchette for Linux: a GTK4 frontend with VTE terminals.
// The logic is shared with the macOS app: Sources/PlanchetteLinux/Shared holds
// symlinks into macos/Planchette/Sources/Planchette (see shared-sources.txt).
// libghostty's embedded runtime does not render on Linux yet (OpenGL.zig:
// "libghostty is strictly broken for rendering on this platforms"), so the
// terminal widget is VTE until it does.
let package = Package(
    name: "PlanchetteLinux",
    targets: [
        .systemLibrary(
            name: "CGtk",
            pkgConfig: "gtk4 vte-2.91-gtk4",
            providers: [.apt(["libgtk-4-dev", "libvte-2.91-gtk4-dev"])]
        ),
        // Named like the macOS module, so the shared tests' `@testable import Planchette`
        // finds it.
        .executableTarget(
            name: "Planchette",
            dependencies: ["CGtk"],
            path: "Sources/PlanchetteLinux",
            swiftSettings: [.unsafeFlags(["-suppress-warnings"])]
        ),
        .testTarget(
            name: "PlanchetteTests",
            dependencies: ["Planchette"],
            path: "Tests/PlanchetteTests",
            swiftSettings: [.unsafeFlags(["-suppress-warnings"])]
        ),
    ]
)

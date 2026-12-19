// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TokenSidebar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "TokenSidebar", path: "Sources", resources: [.copy("Assets")]),
        .testTarget(
            name: "TokenSidebarTests",
            dependencies: ["TokenSidebar"],
            path: "Tests",
            exclude: ["ReaderChecks.swift", "WindowChecks.swift"]
        ),
    ]
)

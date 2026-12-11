// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AgentSeer",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure logic: states, placement, sessions, tunables. No AppKit/SwiftUI.
        .target(name: "AgentSeerCore"),
        // The menu bar app: overlay panel + rendering.
        .executableTarget(name: "AgentSeer", dependencies: ["AgentSeerCore"]),
        .testTarget(name: "AgentSeerCoreTests", dependencies: ["AgentSeerCore"]),
    ]
)

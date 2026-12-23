// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VitorBotManager",
    platforms: [.iOS(.v16)],
    products: [.executable(name: "VitorBotManager", targets: ["VitorBotManager"])],
    targets: [.executableTarget(name: "VitorBotManager", path: "App")]
)

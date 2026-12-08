// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DownloadVideo",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "DownloadVideo", targets: ["DownloadVideo"])],
    targets: [.executableTarget(name: "DownloadVideo")]
)

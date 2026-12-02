// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "DomainDnsMac", platforms: [.macOS(.v13)],
    products: [.executable(name: "DomainDns", targets: ["DomainDnsMac"])],
    targets: [.executableTarget(name: "DomainDnsMac"),
              .testTarget(name: "DomainDnsMacTests", dependencies: ["DomainDnsMac"])])

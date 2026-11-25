// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WorkHub",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WorkHub", targets: ["WorkHub"]),
        .executable(name: "WorkHubAudioSample", targets: ["WorkHubAudioSample"]),
        .library(name: "WorkHubCore", targets: ["WorkHubCore"]),
        .executable(name: "WorkHubCredentialService", targets: ["WorkHubCredentialService"]),
        .executable(name: "WorkHubCoreChecks", targets: ["WorkHubCoreChecks"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", revision: "9f99b5cb6a907730543823ad271b82532782a899")
    ],
    targets: [
        .target(name: "WorkHubCredentialProtocol"),
        .target(name: "WorkHubCore", dependencies: ["WorkHubCredentialProtocol"]),
        .executableTarget(name: "WorkHubCredentialService", dependencies: ["WorkHubCredentialProtocol"]),
        .executableTarget(name: "WorkHub", dependencies: ["WorkHubCore", .product(name: "WhisperKit", package: "argmax-oss-swift")]),
        .executableTarget(name: "WorkHubAudioSample", dependencies: ["WorkHubCore"]),
        .executableTarget(name: "WorkHubCoreChecks", dependencies: ["WorkHubCore"], path: "Tests/WorkHubCoreChecks")
    ]
)

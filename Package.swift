// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PerfLimiter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PerfLimiter", targets: ["PerfLimiter"]),
        .executable(name: "com.perflimiter.helper", targets: ["PerfLimiterHelper"]),
        .executable(name: "plctl", targets: ["plctl"]),
        .executable(name: "plbench", targets: ["plbench"]),
        .executable(name: "plwallets", targets: ["plwallets"]),
    ],
    targets: [
        .target(name: "DonationKit"),
        .target(name: "PerfLimiterCore"),
        .target(name: "PerfLimiterShared", dependencies: ["PerfLimiterCore"], linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Metal")]),
        .executableTarget(name: "PerfLimiter", dependencies: ["PerfLimiterShared", "PerfLimiterCore", "DonationKit"],
                          linkerSettings: [.linkedFramework("ServiceManagement")]),
        .executableTarget(name: "PerfLimiterHelper", dependencies: ["PerfLimiterShared", "PerfLimiterCore"]),
        .executableTarget(name: "plctl", dependencies: ["PerfLimiterShared", "PerfLimiterCore"]),
        .executableTarget(name: "plbench", linkerSettings: [.linkedFramework("Metal")]),
        .executableTarget(name: "plwallets", dependencies: ["DonationKit"]),
        .testTarget(name: "PerfLimiterCoreTests", dependencies: ["PerfLimiterCore", "PerfLimiterShared"]),
    ],
    swiftLanguageModes: [.v5]
)

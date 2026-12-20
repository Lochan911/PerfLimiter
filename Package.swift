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
    ],
    targets: [
        .target(name: "PerfLimiterShared", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Metal")]),
        .executableTarget(name: "PerfLimiter", dependencies: ["PerfLimiterShared"],
                          linkerSettings: [.linkedFramework("ServiceManagement")]),
        .executableTarget(name: "PerfLimiterHelper", dependencies: ["PerfLimiterShared"]),
        .executableTarget(name: "plctl", dependencies: ["PerfLimiterShared"]),
        .executableTarget(name: "plbench", linkerSettings: [.linkedFramework("Metal")]),
    ],
    swiftLanguageModes: [.v5]
)

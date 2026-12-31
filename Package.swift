// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "KnowType",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "KnowTypeCore", targets: ["KnowTypeCore"]),
        .library(name: "KnowTypeDesignSystem", targets: ["KnowTypeDesignSystem"]),
        .library(name: "KnowTypeProviders", targets: ["KnowTypeProviders"]),
        .library(name: "KnowTypeAI", targets: ["KnowTypeAI"]),
        .library(name: "KnowTypeSettingsUI", targets: ["KnowTypeSettingsUI"]),
        .library(name: "KnowTypeInputMethod", targets: ["KnowTypeInputMethod"]),
        .library(name: "KnowTypeInputSourceSupport", targets: ["KnowTypeInputSourceSupport"]),
        .executable(name: "KnowTypeInputMethodApp", targets: ["KnowTypeInputMethodApp"]),
        .executable(name: "knowtype-inputsource-tool", targets: ["KnowTypeInputSourceTool"]),
        .executable(name: "knowtype-diagnostics-tool", targets: ["KnowTypeDiagnosticsTool"]),
        .executable(name: "knowtype-accepted-learning-tool", targets: ["KnowTypeAcceptedLearningTool"])
    ],
    targets: [
        .target(
            name: "KnowTypeCore",
            path: "Sources/KnowTypeCore"
        ),
        .target(
            name: "KnowTypeDesignSystem",
            path: "Sources/KnowTypeDesignSystem",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("SwiftUI", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "KnowTypeProviders",
            dependencies: ["KnowTypeCore"],
            path: "Sources/KnowTypeProviders",
            linkerSettings: [
                .linkedFramework("Security", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "KnowTypeAI",
            dependencies: ["KnowTypeCore", "KnowTypeProviders"],
            path: "Sources/KnowTypeAI",
            linkerSettings: [
                .linkedFramework("ApplicationServices", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "KnowTypeRimeBridge",
            path: "Sources/KnowTypeRimeBridge",
            publicHeadersPath: "include"
        ),
        .target(
            name: "KnowTypeInputMethod",
            dependencies: ["KnowTypeCore", "KnowTypeDesignSystem", "KnowTypeProviders", "KnowTypeAI", "KnowTypeSettingsUI", "KnowTypeRimeBridge"],
            path: "Sources/KnowTypeInputMethod",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("ApplicationServices", .when(platforms: [.macOS])),
                .linkedFramework("InputMethodKit", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "KnowTypeSettingsUI",
            dependencies: ["KnowTypeCore", "KnowTypeDesignSystem", "KnowTypeProviders", "KnowTypeAI"],
            path: "Sources/KnowTypeSettingsUI",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("SwiftUI", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "KnowTypeInputSourceSupport",
            path: "Sources/KnowTypeInputSourceSupport",
            linkerSettings: [
                .linkedFramework("Carbon", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "KnowTypeInputMethodApp",
            dependencies: ["KnowTypeCore", "KnowTypeInputMethod", "KnowTypeInputSourceSupport"],
            path: "Sources/KnowTypeInputMethodApp",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("InputMethodKit", .when(platforms: [.macOS])),
                .unsafeFlags(
                    ["-Xlinker", "-rpath", "-Xlinker", "@loader_path/../Frameworks"],
                    .when(platforms: [.macOS])
                )
            ]
        ),
        .executableTarget(
            name: "KnowTypeInputSourceTool",
            dependencies: ["KnowTypeInputSourceSupport"],
            path: "Sources/KnowTypeInputSourceTool",
            linkerSettings: [
                .linkedFramework("Carbon", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "KnowTypeDiagnosticsTool",
            dependencies: ["KnowTypeAI"],
            path: "Sources/KnowTypeDiagnosticsTool"
        ),
        .executableTarget(
            name: "KnowTypeAcceptedLearningTool",
            dependencies: ["KnowTypeAI"],
            path: "Sources/KnowTypeAcceptedLearningTool"
        ),
        .testTarget(
            name: "KnowTypeCoreTests",
            dependencies: ["KnowTypeCore"],
            path: "Tests/KnowTypeCoreTests"
        ),
        .testTarget(
            name: "KnowTypeDesignSystemTests",
            dependencies: ["KnowTypeDesignSystem"],
            path: "Tests/KnowTypeDesignSystemTests"
        ),
        .testTarget(
            name: "KnowTypeProvidersTests",
            dependencies: ["KnowTypeCore", "KnowTypeProviders"],
            path: "Tests/KnowTypeProvidersTests"
        ),
        .testTarget(
            name: "KnowTypeAITests",
            dependencies: ["KnowTypeCore", "KnowTypeProviders", "KnowTypeAI", "KnowTypeAcceptedLearningTool"],
            path: "Tests/KnowTypeAITests"
        ),
        .testTarget(
            name: "KnowTypeSettingsAppTests",
            dependencies: ["KnowTypeCore", "KnowTypeDesignSystem", "KnowTypeSettingsUI", "KnowTypeProviders", "KnowTypeAI"],
            path: "Tests/KnowTypeSettingsAppTests"
        ),
        .testTarget(
            name: "KnowTypeInputMethodTests",
            dependencies: [
                "KnowTypeCore",
                "KnowTypeDesignSystem",
                "KnowTypeInputMethod",
                "KnowTypeInputSourceSupport",
                "KnowTypeDiagnosticsTool",
                "KnowTypeInputSourceTool"
            ],
            path: "Tests/KnowTypeInputMethodTests",
            exclude: [
                "__Snapshots__"
            ]
        )
    ]
)

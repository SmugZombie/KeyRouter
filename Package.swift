// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KeyRouter",
    platforms: [.macOS(.v13)],
    targets: [
        // The XPC protocol shared by the app and the helper.
        .target(name: "KeyRouterShared", path: "Sources/KeyRouterShared"),
        // The menu-bar app: config, layers, sending keys, UI.
        .executableTarget(
            name: "KeyRouter",
            dependencies: ["KeyRouterShared"],
            path: "Sources/KeyRouter",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        // The root launchd daemon: seizes the keyboard and forwards its keys to the app.
        .executableTarget(
            name: "KeyRouterHelper",
            dependencies: ["KeyRouterShared"],
            path: "Sources/KeyRouterHelper",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Security"),
            ]
        ),
    ]
)

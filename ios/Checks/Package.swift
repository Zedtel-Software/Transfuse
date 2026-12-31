// swift-tools-version:5.9
// Compiles and tests the app's Foundation-only networking code (Diffuse, Jellyfin, …) with
// a Linux or macOS Swift toolchain — no Xcode or Simulator needed. Sources are symlinks into
// ../Transfuse/Services, so this checks the exact files the app builds.
//   docker run --rm -v "$PWD/..:/w" -w /w/ios/Checks --network host swift:6.2 swift test
// Integration tests run when JELLYFIN_TEST_SERVER / TRANSFUSE_TEST_SERVER are set (see Tests).
import PackageDescription

let package = Package(
    name: "TransfuseChecks",
    // The app's code expects a recent system; without this a Mac build assumes a very old one.
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "TransfuseAPI", swiftSettings: [.unsafeFlags(["-swift-version", "5"])]),
        .testTarget(name: "TransfuseAPITests", dependencies: ["TransfuseAPI"], resources: [.copy("Fixtures")]),
    ]
)

// swift-tools-version:6.0
// Whitespring for Mac: a menu-bar app for a Whitespring installation. No third-party dependencies.
// Build the app bundle with scripts/build-app.sh; run the tests with scripts/test.sh (works without Xcode).
import PackageDescription

let package = Package(
  name: "Whitespring",
  defaultLocalization: "ca",
  platforms: [.macOS(.v15)],
  products: [.executable(name: "Whitespring", targets: ["Whitespring"])],
  targets: [
    // What the app knows without a screen: the API, signing in, the session and formats. Tested.
    .target(name: "WhitespringKit"),
    // The menu-bar app itself (SwiftUI and AppKit).
    .executableTarget(name: "Whitespring", dependencies: ["WhitespringKit"]),
    .testTarget(name: "WhitespringKitTests", dependencies: ["WhitespringKit"]),
  ]
)

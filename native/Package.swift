// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "KhulumaNative",
  platforms: [
    .macOS(.v14),
  ],
  products: [
    .executable(
      name: "khulumad",
      targets: ["khulumad"]
    ),
    // Shared engine, protocol, and socket server for the daemon and the
    // app's integration tests.
    .library(
      name: "KhulumaDaemonKit",
      targets: ["KhulumaDaemonKit"]
    ),
    // `khuluma transcribe`, bundled as Khuluma.app/Contents/Helpers/khuluma.
    // Named khuluma-cli here: `khuluma` would collide with `Khuluma` on a
    // case-insensitive disk.
    .executable(
      name: "khuluma-cli",
      targets: ["khuluma-cli"]
    ),
    // Dev-only "transcribe while recording" simulation over files (the same
    // command as khuluma-cli). Never bundled: tools/build-khuluma-app.sh
    // copies only khulumad, khuluma-cli and Khuluma.
    .executable(
      name: "khuluma-live-sim",
      targets: ["khuluma-live-sim"]
    ),
    // A standalone, in-memory preview. The daily app never bundles it.
    .executable(name: "KhulumaLab", targets: ["KhulumaLab"]),
    // Khuluma: the native menu-bar dictation app (assembled into
    // Khuluma.app by tools/build-khuluma-app.sh).
    .executable(
      name: "Khuluma",
      targets: ["Khuluma"]
    ),
  ],
  dependencies: [
    // Pinned to a commit, not a release: Cohere Transcribe 2.0 Nano
    // (CoherePipeline, cohere-transcribe-2.0-nano-coreml q8/) landed on main
    // after 0.15.6 and has no tag yet. It reads the same Parakeet v3 folder
    // (JointDecisionv3) as FluidAudio's own cache, so one model copy can serve
    // other apps too.
    .package(
      url: "https://github.com/FluidInference/FluidAudio.git",
      revision: "5ce731476a5e815c42635ea79e58bf37642fcb5c"
    ),
  ],
  targets: [
    // khulumad's wire types (requests, responses, version), shared by the
    // daemon and the app's client. Foundation only: keeps FluidAudio out of
    // KhulumaCore.
    .target(
      name: "KhulumaProtocol",
      path: "Sources/KhulumaProtocol"
    ),
    .target(
      name: "KhulumaDaemonKit",
      dependencies: [
        "KhulumaProtocol",
        .product(name: "FluidAudio", package: "FluidAudio"),
      ],
      path: "Sources/KhulumaDaemonKit",
      cSettings: [.define("ACCELERATE_NEW_LAPACK")]
    ),
    .executableTarget(
      name: "khulumad",
      dependencies: ["KhulumaDaemonKit"],
      path: "Sources/khulumad"
    ),
    // What the file-transcription executables share: model and settings,
    // the in-process engine, signals, cleanup and the command's plumbing.
    .target(
      name: "KhulumaCLIKit",
      dependencies: ["KhulumaCore", "KhulumaDaemonKit", .product(name: "FluidAudio", package: "FluidAudio")],
      path: "Sources/KhulumaCLIKit"
    ),
    .executableTarget(
      name: "khuluma-cli",
      dependencies: ["KhulumaCLIKit", "KhulumaCore"],
      path: "Sources/khuluma-cli"
    ),
    .executableTarget(
      name: "khuluma-live-sim",
      dependencies: ["KhulumaCLIKit", "KhulumaCore", "KhulumaDaemonKit"],
      path: "Sources/khuluma-live-sim"
    ),
    .target(name: "KhulumaTestSupport", path: "Tests/KhulumaTestSupport"),
    // Only the two macOS UIs share the explicit audio review and T3 handoff.
    .target(
      name: "KhulumaAudioLab",
      dependencies: ["KhulumaCore"],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .executableTarget(
      name: "KhulumaLab",
      dependencies: ["KhulumaCore", "KhulumaAudioLab", "KhulumaDaemonKit"],
      path: "Sources/KhulumaLab",
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
      name: "KhulumaLabTests",
      dependencies: ["KhulumaLab", "KhulumaAudioLab", "KhulumaCore", "KhulumaDaemonKit", "KhulumaTestSupport"],
      path: "Tests/KhulumaLabTests"
    ),
    .testTarget(
      name: "KhulumaDaemonKitTests",
      dependencies: ["KhulumaDaemonKit", "KhulumaTestSupport"],
      path: "Tests/KhulumaDaemonKitTests"
    ),
    // Catches Objective-C exceptions (AVAudioEngine raises them), which
    // Swift can't.
    .target(
      name: "KhulumaObjC",
      path: "Sources/KhulumaObjC"
    ),
    // Pure, testable logic for the app (no AppKit).
    .target(
      name: "KhulumaCore",
      dependencies: ["KhulumaObjC", "KhulumaProtocol"],
      path: "Sources/KhulumaCore"
    ),
    .executableTarget(
      name: "Khuluma",
      // FluidAudio only for the first-run model download and its cache path;
      // transcription itself runs in the bundled khulumad.
      dependencies: ["KhulumaCore", "KhulumaAudioLab", .product(name: "FluidAudio", package: "FluidAudio")],
      path: "Sources/Khuluma",
      // AppKit/Carbon/AVAudioEngine callbacks predate strict concurrency;
      // the app shell uses Swift 5 mode, the core stays in Swift 6 mode.
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
      name: "KhulumaCoreTests",
      // KhulumaDaemonKit only to check DaemonClient against the real server.
      dependencies: ["KhulumaCore", "KhulumaDaemonKit", "KhulumaTestSupport"],
      path: "Tests/KhulumaCoreTests"
    ),
  ]
)

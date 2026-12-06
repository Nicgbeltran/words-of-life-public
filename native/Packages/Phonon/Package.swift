// swift-tools-version:6.0
import PackageDescription

// Phonon, the on-device voice that reads any Bible or book aloud (lane read-aloud; Model/ReadAloudVoice.swift).
// Sources/PhononTTS is Gradium's PhononTTS Swift wrapper copied unchanged from xn-ptts v0.8.0
// (ios/PhononTTS/Sources/PhononTTS; MIT or Apache-2.0, LICENSE-* here). Its compiled core and the
// Core ML model of Phonon 31m (Apache-2.0) come from that release, fetched and checked by SHA-256
// by `bash native/tools/fetch-phonon.sh` (not in git): SwiftPM's own binary download hangs in
// sandboxed shells, as llama.cpp's did.
let package = Package(
    name: "Phonon",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "PhononTTS", targets: ["PhononTTS"])],
    targets: [
        .binaryTarget(name: "PhononCore", path: "PhononCore.xcframework"),
        .target(
            name: "PhononTTS",
            dependencies: ["PhononCore"],
            linkerSettings: [
                .linkedFramework("CoreML"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
            ]
        ),
    ]
)

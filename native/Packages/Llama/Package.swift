// swift-tools-version:5.9
import PackageDescription

// llama.cpp's own prebuilt framework, for search by meaning without Ollama (Model/LlamaEmbedder.swift):
// iPhone and iPad run the Mac's embedding model in the app. `bash native/tools/fetch-llama.sh` puts
// it here (build b10456, checked by SHA-256; not in git) before the first build.
let package = Package(
    name: "Llama",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "llama", targets: ["llama"])],
    targets: [.binaryTarget(name: "llama", path: "llama.xcframework")])

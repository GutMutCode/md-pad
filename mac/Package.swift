// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MdPad",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MdPadCore"),
        // Resources/preview.js는 build.sh가 앱에 넣고, swift run에서는 소스 폴더에서 읽는다.
        .executableTarget(name: "MdPad", dependencies: ["MdPadCore"], exclude: ["Resources"]),
        // XCTest는 Xcode가 있어야 하므로 Windows의 tests/logic처럼 직접 실행해서 확인한다.
        .executableTarget(name: "MdPadChecks", dependencies: ["MdPadCore"]),
    ]
)

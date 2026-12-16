// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MdPad",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MdPadCore"),
        .executableTarget(name: "MdPad", dependencies: ["MdPadCore"]),
        // AI 에이전트가 글 폴더와 열린 편집기를 다루는 MCP 서버. Windows의 mcp/와 같다.
        .target(name: "MdPadMcpKit", dependencies: ["MdPadCore"]),
        .executableTarget(name: "MdPadMcp", dependencies: ["MdPadMcpKit"]),
        // XCTest는 Xcode가 있어야 하므로 Windows의 tests/logic처럼 직접 실행해서 확인한다.
        .executableTarget(name: "MdPadChecks", dependencies: ["MdPadCore", "MdPadMcpKit"]),
    ]
)

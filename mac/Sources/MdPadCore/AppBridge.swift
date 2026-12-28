import Foundation

// 실행 중인 MdPad 창과 로컬 MCP 서버(MdPadMcp)가 주고받는 요청과 응답. 한 줄 JSON 요청에 한 줄 JSON 응답이다.
// Windows의 AppBridge.cs와 같은 모양이고, Named Pipe 자리에 유닉스 소켓을 쓴다.
public struct BridgeRequest: Codable, Equatable {
    public var action: String
    public var path: String?
    public var text: String?
    public var mode: String?
    public var splitPane: Bool?
    // 사용자가 고친 것이 있어도 하는가(초안 닫기).
    public var force: Bool?
    public var heading: String?

    public init(_ action: String, path: String? = nil, text: String? = nil, mode: String? = nil, splitPane: Bool? = nil, force: Bool? = nil, heading: String? = nil) {
        (self.action, self.path, self.text, self.mode, self.splitPane, self.force, self.heading) = (action, path, text, mode, splitPane, force, heading)
    }
}

public struct BridgeDocumentSummary: Codable, Equatable {
    public var path: String?
    public var name: String
    public var isDirty: Bool
    public var isCurrent: Bool

    public init(path: String?, name: String, isDirty: Bool, isCurrent: Bool) {
        (self.path, self.name, self.isDirty, self.isCurrent) = (path, name, isDirty, isCurrent)
    }
}

// 자리(offset)와 길이는 Windows와 같이 UTF-16 단위다.
public struct BridgeResponse: Codable, Equatable {
    public var ok: Bool
    public var error: String?
    public var message: String?
    public var path: String?
    public var name: String?
    public var isDirty: Bool?
    public var isImage: Bool?
    public var isNarrowed: Bool?
    public var newline: String?
    public var caretOffset: Int?
    public var selectionStart: Int?
    public var selectionLength: Int?
    public var selectedText: String?
    public var content: String?
    public var textLength: Int?
    public var visibleFirstLine: Int?
    public var visibleLastLine: Int?
    public var mode: String?
    public var reloaded: Bool?
    public var openDocuments: [BridgeDocumentSummary]?

    public init(ok: Bool, error: String? = nil, message: String? = nil, path: String? = nil, name: String? = nil) {
        (self.ok, self.error, self.message, self.path, self.name) = (ok, error, message, path, name)
    }

    public static func failure(_ error: String) -> BridgeResponse {
        BridgeResponse(ok: false, error: error)
    }
}

public enum AppBridge {
    static let maxLineLength = 64 * 1024 * 1024

    // 앱과 MCP 서버가 함께 쓰는 자료 폴더. 확인 프로그램은 MDPAD_DATA_DIR로 바꾼다.
    public static var dataFolder: URL {
        if let custom = ProcessInfo.processInfo.environment["MDPAD_DATA_DIR"], !custom.isEmpty { return URL(fileURLWithPath: custom) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MdPad")
    }

    // 소켓 파일은 자료 폴더에 둔다. 그 폴더는 사용자만 쓸 수 있고, 소켓도 사용자만 쓰게 만든다.
    public static func socketPath(in dataFolder: URL = AppBridge.dataFolder) -> String {
        if let custom = ProcessInfo.processInfo.environment["MDPAD_BRIDGE_SOCKET"], !custom.isEmpty { return custom }
        return dataFolder.appendingPathComponent("bridge.sock").path
    }

    // 실행 중인 MdPad에 요청을 보낸다. 앱이 꺼져 있거나 응답이 없으면 nil.
    public static func send(_ request: BridgeRequest, timeout: TimeInterval = 0.8, socketPath: String = AppBridge.socketPath()) -> BridgeResponse? {
        guard var address = address(socketPath) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        prepare(fd, timeout: timeout)

        let connected = withSockaddr(&address) { connect(fd, $0, $1) }
        guard connected == 0, let line = try? JSONEncoder().encode(request), write(fd, line + [10]),
              let answer = readLine(fd) else { return nil }
        return try? JSONDecoder().decode(BridgeResponse.self, from: answer)
    }

    // MARK: 소켓

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        // 끝의 0까지 들어가야 한다. 경로가 길면(104바이트) 소켓을 만들 수 없다.
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func withSockaddr<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    // 상대가 먼저 끊은 소켓에 써도 프로그램이 죽지 않게 하고(SIGPIPE), 답이 없으면 timeout 뒤에 그만둔다.
    static func prepare(_ fd: Int32, timeout: TimeInterval) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - Double(Int(timeout))) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    }

    static func write(_ fd: Int32, _ data: Data) -> Bool {
        var sent = 0
        return data.withUnsafeBytes { bytes in
            while sent < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { return false }
                sent += count
            }
            return true
        }
    }

    // 줄바꿈까지 읽는다. 줄바꿈 없이 끊기거나 너무 길면 nil.
    static func readLine(_ fd: Int32) -> Data? {
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while line.count < maxLineLength {
            let count = read(fd, &chunk, chunk.count)
            if count <= 0 { return nil }
            if let end = chunk[..<count].firstIndex(of: 10) {
                line.append(contentsOf: chunk[..<end])
                return line
            }
            line.append(contentsOf: chunk[..<count])
        }
        return nil
    }
}

// MdPad 창 쪽의 소켓 서버. 요청마다 handler를 부르고 한 줄 JSON으로 답한다.
// handler는 뒤 스레드에서 부르므로, 앱은 그 안에서 메인 스레드로 넘어가 처리한다.
public final class AppBridgeServer {
    public let socketPath: String
    let handler: (BridgeRequest) -> BridgeResponse
    let listener: Int32
    let lock = NSLock()
    var stopped = false

    // 소켓을 만들지 못하면 nil. 다른 MdPad 창이 이미 받고 있으면 그 창을 밀어내지 않는다.
    public init?(socketPath: String = AppBridge.socketPath(), handler: @escaping (BridgeRequest) -> BridgeResponse) {
        guard var address = AppBridge.address(socketPath) else { return nil }
        if FileManager.default.fileExists(atPath: socketPath) {
            if AppBridge.send(BridgeRequest("ping"), timeout: 0.3, socketPath: socketPath) != nil { return nil }
            // 받는 창이 없는 소켓 파일은 지난번에 꺼지면서 남은 것이다.
            unlink(socketPath)
        }
        try? FileManager.default.createDirectory(atPath: (socketPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let bound = AppBridge.withSockaddr(&address) { bind(fd, $0, $1) }
        guard bound == 0, chmod(socketPath, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            return nil
        }
        self.socketPath = socketPath
        self.handler = handler
        listener = fd
        Thread.detachNewThread { [weak self, fd] in AppBridgeServer.acceptLoop(fd) { self } }
    }

    deinit {
        stop()
    }

    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        if stopped { return }
        stopped = true
        close(listener)
        unlink(socketPath)
    }

    static func acceptLoop(_ listener: Int32, _ server: @escaping () -> AppBridgeServer?) {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                // 닫힌 소켓이면 끝낸다. 신호로 깨어난 것이면 다시 기다린다.
                if errno == EINTR { continue }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                defer { close(client) }
                AppBridge.prepare(client, timeout: 5)
                guard let server = server(), let line = AppBridge.readLine(client) else { return }
                let response: BridgeResponse
                if let request = try? JSONDecoder().decode(BridgeRequest.self, from: line) {
                    response = server.handler(request)
                } else {
                    response = .failure("잘못된 요청입니다.")
                }
                if let answer = try? JSONEncoder().encode(response) { _ = AppBridge.write(client, answer + [10]) }
            }
        }
    }
}

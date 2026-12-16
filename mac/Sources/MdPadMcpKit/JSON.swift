import Foundation

// MCP 응답에 쓰는 JSON 값. 키를 쓴 순서대로 내보내야 읽기 좋아서 객체는 순서 있는 목록으로 둔다.
public indirect enum JSON {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSON])
    case object([(key: String, value: JSON)])

    public init(_ text: String?) {
        self = text.map(JSON.string) ?? .null
    }

    // JSONSerialization이 읽은 값을 옮긴다. id처럼 받은 그대로 돌려줘야 하는 값에 쓴다.
    public init(any: Any?) {
        switch any {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if let whole = Int(exactly: number.doubleValue) {
                self = .int(whole)
            } else {
                self = .double(number.doubleValue)
            }
        case let text as String: self = .string(text)
        case let list as [Any]: self = .array(list.map { JSON(any: $0) })
        case let map as [String: Any]: self = .object(map.keys.sorted().map { ($0, JSON(any: map[$0])) })
        default: self = .null
        }
    }

    public subscript(key: String) -> JSON? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.first { $0.key == key }?.value
    }

    public var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    public var arrayValue: [JSON]? {
        if case .array(let list) = self { return list }
        return nil
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    // pretty면 두 칸씩 들여 쓴다. 한글과 /는 그대로 쓴다.
    public func text(pretty: Bool = false) -> String {
        var out = ""
        write(&out, pretty, 0)
        return out
    }

    func write(_ out: inout String, _ pretty: Bool, _ depth: Int) {
        func line(_ depth: Int) {
            if pretty { out += "\n" + String(repeating: "  ", count: depth) }
        }
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .int(let value): out += String(value)
        case .double(let value): out += value.isFinite ? String(value) : "null"
        case .string(let text): JSON.quote(text, &out)
        case .array(let list):
            if list.isEmpty { out += "[]"; return }
            out += "["
            for (i, item) in list.enumerated() {
                if i > 0 { out += "," }
                line(depth + 1)
                item.write(&out, pretty, depth + 1)
            }
            line(depth)
            out += "]"
        case .object(let pairs):
            if pairs.isEmpty { out += "{}"; return }
            out += "{"
            for (i, pair) in pairs.enumerated() {
                if i > 0 { out += "," }
                line(depth + 1)
                JSON.quote(pair.key, &out)
                out += pretty ? ": " : ":"
                pair.value.write(&out, pretty, depth + 1)
            }
            line(depth)
            out += "}"
        }
    }

    static func quote(_ text: String, _ out: inout String) {
        out += "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

extension JSON: ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByStringLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByNilLiteral {
    public init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(elements.map { ($0.0, $0.1) })
    }

    public init(arrayLiteral elements: JSON...) {
        self = .array(elements)
    }

    public init(stringLiteral value: String) {
        self = .string(value)
    }

    public init(integerLiteral value: Int) {
        self = .int(value)
    }

    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }

    public init(nilLiteral: ()) {
        self = .null
    }
}

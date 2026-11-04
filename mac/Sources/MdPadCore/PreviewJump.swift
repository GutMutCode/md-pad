import Foundation

// 미리보기에서 두 번 누른 자리를 원본의 글자 위치로 바꾼다. 미리보기는 블록마다 원본 줄을 알고(line, 다음 블록의 줄 end),
// 누른 자리 앞뒤의 보이는 글(before, after)을 보낸다. 원본에는 **, [](주소), ` 같은 표시가 섞여 있으므로 그 블록 안에서
// after의 앞부분을 찾고, 여럿이면 앞의 글이 before와 가장 많이 맞는 곳을 고른다. 찾지 못하면 그 줄의 글이 시작하는 곳이다.
public enum PreviewJump {
    static let keyLength = 8
    static let markup = Set("*_`[]()~=+#>!|\\".utf16)

    public static func caret(_ text: String, line: Int, end: Int, before: String, after: String) -> Int {
        let all = Array(text.utf16)
        let from = lineStart(all, line)
        let to = end > line ? lineStart(all, end) : all.count
        let block = Array(all[from..<to])
        let head = Array(before.utf16)
        let tail = Array(after.utf16)

        // 누른 글자부터 찾는다.
        for length in stride(from: min(keyLength, tail.count), through: 1, by: -1) {
            let key = Array(tail[0..<length])
            if key.allSatisfy(isSpace) { continue }
            if let at = best(occurrences(block, key), head, block) { return from + at }
        }

        // 블록 끝을 누르면 앞의 글로 찾고 그 뒤에 둔다.
        for length in stride(from: min(keyLength, head.count), through: 1, by: -1) {
            let key = Array(head[(head.count - length)...])
            if key.allSatisfy(isSpace) { continue }
            if let at = best(occurrences(block, key).map { $0 + length }, head, block) { return from + at }
        }
        return from + contentStart(block)
    }

    static func lineStart(_ text: [UInt16], _ line: Int) -> Int {
        var remaining = line
        var i = 0
        while remaining > 0 {
            guard let newline = text[i...].firstIndex(of: 10) else { return text.count }
            i = newline + 1
            remaining -= 1
        }
        return i
    }

    static func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 || c == 0xA0 }

    static func same(_ a: UInt16, _ b: UInt16) -> Bool { a == b || isSpace(a) && isSpace(b) }

    static func occurrences(_ block: [UInt16], _ key: [UInt16]) -> [Int] {
        guard key.count <= block.count else { return [] }
        return (0...(block.count - key.count)).filter { at in key.indices.allSatisfy { same(block[at + $0], key[$0]) } }
    }

    // 앞의 글이 before와 가장 많이 맞는 곳. 같으면 앞의 것이다.
    static func best(_ candidates: [Int], _ head: [UInt16], _ block: [UInt16]) -> Int? {
        var found: Int?
        var bestScore = -1
        for at in candidates {
            let score = matchBefore(at, head, block)
            if score > bestScore { (found, bestScore) = (at, score) }
        }
        return found
    }

    // 원본의 표시와 들여쓰기는 건너뛰고, 거꾸로 몇 글자가 맞는지 센다.
    static func matchBefore(_ at: Int, _ head: [UInt16], _ block: [UInt16]) -> Int {
        var i = at - 1
        var j = head.count - 1
        var score = 0
        while i >= 0 && j >= 0 {
            if same(block[i], head[j]) {
                score += 1
                i -= 1
                j -= 1
            } else if markup.contains(block[i]) || isSpace(block[i]) {
                i -= 1
            } else if isSpace(head[j]) {
                j -= 1
            } else {
                break
            }
        }
        return score
    }

    // 들여쓰기, 인용 >, 목록 기호(-, *, +, 1.), 체크박스, 제목 # 다음.
    static func contentStart(_ block: [UInt16]) -> Int {
        var i = 0
        func skipSpaces() { while i < block.count && (block[i] == 32 || block[i] == 9) { i += 1 } }
        func skip(_ marker: String) -> Bool {
            let chars = Array(marker.utf16)
            guard i + chars.count <= block.count, Array(block[i..<(i + chars.count)]) == chars else { return false }
            i += chars.count
            return true
        }
        skipSpaces()
        while skip("> ") || skip(">") { skipSpaces() }
        if skip("- ") || skip("* ") || skip("+ ") {
            skipSpaces()
        } else {
            let digits = i
            while i < block.count && block[i] >= 48 && block[i] <= 57 { i += 1 }
            if i > digits && (skip(". ") || skip(") ")) { skipSpaces() } else { i = digits }
        }
        if skip("[ ] ") || skip("[x] ") || skip("[X] ") { skipSpaces() }
        let hashes = i
        while i < block.count && block[i] == 35 { i += 1 }
        if i > hashes && skip(" ") { skipSpaces() } else { i = hashes }
        return i
    }
}

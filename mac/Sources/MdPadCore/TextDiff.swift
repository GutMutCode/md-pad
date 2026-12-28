import Foundation

// 두 글에서 서로 다른 자리(UTF-16). 줄을 먼저 맞추고, 바뀐 줄 안에서는 단어까지 맞춘다. 공백만 다른 곳은 알리지 않는다.
// Windows의 TextDiff.cs와 같은 규칙이다.
public enum TextDiff {
    // 이보다 크면 하나하나 맞추지 않고 모두 바뀐 것으로 본다. 화면이 멈추지 않게 한다.
    static let maxCells = 4_000_000
    // 바뀐 줄에서 같은 글자가 이보다 적으면 새로 쓴 것으로 보고 통째로 알린다. 우연히 같은 단어만 비면 읽기 어렵다.
    static let minShared = 0.3
    static let tokenPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{N}_]+|\s+|[^\p{L}\p{N}_\s]"#)

    struct Piece {
        let start: Int
        let text: String
        let utf16Length: Int
        var end: Int { start + utf16Length }

        init(start: Int, text: String) {
            self.start = start
            self.text = text
            self.utf16Length = (text as NSString).length
        }
    }

    public static func changes(_ first: NSString, _ second: NSString) -> (first: [NSRange], second: [NSRange]) {
        var inFirst: [NSRange] = []
        var inSecond: [NSRange] = []
        for (a, b) in hunks(lines(first), lines(second)) {
            let wordsA = tokens(a)
            let wordsB = tokens(b)
            var wordHunks = hunks(wordsA, wordsB)
            let changed = wordHunks.reduce(0) { $0 + size($1.first) + size($1.second) }
            let total = size(wordsA) + size(wordsB)
            if total == 0 { continue }
            if Double(total - changed) < Double(total) * minShared { wordHunks = [(wordsA, wordsB)] }
            for (x, y) in wordHunks {
                mark(first, x, &inFirst)
                mark(second, y, &inSecond)
            }
        }
        return (inFirst, inSecond)
    }

    static func lines(_ text: NSString) -> [Piece] {
        Outline.lineSpans(text).map { span in
            let raw = text.substring(with: NSRange(location: span.start, length: span.end - span.start))
            let trimmed = String(raw.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
            return Piece(start: span.start, text: trimmed)
        }
    }

    static func tokens(_ lines: [Piece]) -> [Piece] {
        var result: [Piece] = []
        for line in lines {
            let ns = line.text as NSString
            for match in tokenPattern.matches(in: line.text, range: NSRange(location: 0, length: ns.length)) {
                result.append(Piece(start: line.start + match.range.location, text: ns.substring(with: match.range)))
            }
        }
        return result
    }

    static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    static func size(_ pieces: [Piece]) -> Int {
        pieces.reduce(0) { $0 + (isBlank($1.text) ? 0 : $1.utf16Length) }
    }

    // 이어진 조각은 한 자리로 묶는다. 사이에 공백만 있으면 이어진 것이다.
    static func mark(_ text: NSString, _ pieces: [Piece], _ marks: inout [NSRange]) {
        for piece in pieces where !isBlank(piece.text) {
            if let last = marks.last {
                let end = NSMaxRange(last)
                if end <= piece.start && onlyHorizontalSpaces(text, from: end, to: piece.start) {
                    marks[marks.count - 1] = NSRange(location: last.location, length: piece.end - last.location)
                    continue
                }
            }
            marks.append(NSRange(location: piece.start, length: piece.utf16Length))
        }
    }

    static func onlyHorizontalSpaces(_ text: NSString, from: Int, to: Int) -> Bool {
        var i = from
        while i < to {
            let c = text.character(at: i)
            if c != 32 && c != 9 { return false }
            i += 1
        }
        return true
    }

    // 가장 긴 공통 부분을 맞추고, 그 사이의 다른 조각들을 묶어 차례대로 돌려준다.
    static func hunks(_ a: [Piece], _ b: [Piece]) -> [(first: [Piece], second: [Piece])] {
        var top = 0
        while top < a.count && top < b.count && a[top].text == b[top].text { top += 1 }
        var endA = a.count
        var endB = b.count
        while endA > top && endB > top && a[endA - 1].text == b[endB - 1].text {
            endA -= 1
            endB -= 1
        }

        let rows = endA - top
        let columns = endB - top
        if rows == 0 && columns == 0 { return [] }
        if rows == 0 || columns == 0 || Int64(rows) * Int64(columns) > Int64(maxCells) {
            return [(Array(a[top..<endA]), Array(b[top..<endB]))]
        }

        let stride = columns + 1
        var shared = [Int](repeating: 0, count: (rows + 1) * stride)
        for i in (0..<rows).reversed() {
            let ai = a[top + i].text
            for j in (0..<columns).reversed() {
                if ai == b[top + j].text {
                    shared[i * stride + j] = shared[(i + 1) * stride + (j + 1)] + 1
                } else {
                    shared[i * stride + j] = max(shared[(i + 1) * stride + j], shared[i * stride + (j + 1)])
                }
            }
        }

        var result: [([Piece], [Piece])] = []
        var first: [Piece] = []
        var second: [Piece] = []
        func close() {
            if !first.isEmpty || !second.isEmpty { result.append((first, second)) }
            first = []
            second = []
        }
        var x = 0
        var y = 0
        while x < rows || y < columns {
            if x < rows && y < columns && a[top + x].text == b[top + y].text {
                close()
                x += 1
                y += 1
            } else if y >= columns || (x < rows && shared[(x + 1) * stride + y] >= shared[x * stride + (y + 1)]) {
                first.append(a[top + x])
                x += 1
            } else {
                second.append(b[top + y])
                y += 1
            }
        }
        close()
        return result
    }
}

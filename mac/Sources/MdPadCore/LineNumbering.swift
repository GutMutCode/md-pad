import Foundation

// Vim의 number와 relativenumber. Windows의 LineNumbers.cs와 같다. 줄은 1부터 센다.
// 상대 줄 번호는 접혀서 숨은 줄을 세지 않는다. 접힌 구역은 j 한 번에 넘어가므로 5j가 '5'라고 적힌 줄로 간다.
public enum LineNumbering {
    // 줄 번호 칸에 쓸 글. 둘 다 켜면 커서 줄만 진짜 번호이고 나머지는 거리다. 상대 줄 번호만 켜면 커서 줄은 0이다.
    public static func label(_ line: Int, caretLine: Int, distance: Int, number: Bool, relative: Bool) -> String {
        if line == caretLine { return number ? "\(line)" : relative ? "0" : "" }
        if relative { return "\(distance)" }
        return number ? "\(line)" : ""
    }

    // 두 줄 사이를 j로 몇 번 가야 하는지. hidden은 숨은 줄의 범위 [시작, 끝)이고, 두 줄은 보이는 줄이다.
    public static func distance(_ hidden: RangeSet, _ from: Int, _ to: Int) -> Int {
        let (low, high) = from < to ? (from, to) : (to, from)
        var skipped = 0
        for range in hidden.ranges {
            if range.start >= high { break }
            skipped += max(0, min(range.end, high) - max(range.start, low + 1))
        }
        return high - low - skipped
    }

    // 숨은 줄에 있는 커서는 그 줄을 덮은 접힌 제목 줄에 있는 것으로 센다.
    public static func visibleLine(_ hidden: RangeSet, _ line: Int) -> Int {
        guard let range = hidden.rangeAround(line), line < range.end else { return line }
        return range.start - 1
    }

    // 번호 칸에 둘 자리 수. 문서가 짧아도 두 자리는 둔다.
    public static func digits(_ lines: Int) -> Int {
        max(2, "\(lines)".count)
    }

    // 접힌 곳마다 제목 줄 아래부터 숨긴 마지막 줄까지 숨는다. 접힘은 제목 줄의 끝에서 숨긴 마지막 줄의 끝까지다.
    public static func hiddenLines(_ folds: [Span], _ lines: LineIndex) -> RangeSet {
        RangeSet(folds.map { (lines.line($0.start) + 1, lines.line($0.end) + 1) })
    }
}

// 글자 위치가 몇째 줄인지 이진 탐색으로 찾는다. 줄은 1부터 센다.
public struct LineIndex {
    public let starts: [Int]

    public init(_ text: NSString) {
        starts = Outline.lineSpans(text).map(\.start)
    }

    public var count: Int { starts.count }

    public func line(_ index: Int) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= index { low = mid + 1 } else { high = mid }
        }
        return max(low, 1)
    }
}

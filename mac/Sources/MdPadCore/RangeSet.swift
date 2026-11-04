import Foundation

// 겹치거나 맞닿은 범위를 합쳐 정렬해 두고, 위치가 들어 있는지 이진 탐색으로 찾는다. 범위는 [시작, 끝)이다.
// 접힌 곳이 많을 때 글자마다 모든 접힘을 훑으면 접힘 수 × 글 길이만큼 걸린다.
public struct RangeSet {
    public private(set) var ranges: [Span] = []

    public init(_ spans: [Span]) {
        for span in spans.filter({ $0.start < $0.end }).sorted(by: { $0.start < $1.start }) {
            if let last = ranges.last, span.start <= last.end {
                ranges[ranges.count - 1].end = max(last.end, span.end)
            } else {
                ranges.append(span)
            }
        }
    }

    public var isEmpty: Bool { ranges.isEmpty }

    public func contains(_ index: Int) -> Bool {
        guard let range = rangeAround(index) else { return false }
        return index < range.end
    }

    // [start, end)가 통째로 들어 있는가.
    public func covers(_ start: Int, _ end: Int) -> Bool {
        guard let range = rangeAround(start) else { return false }
        return start < range.end && end <= range.end
    }

    // 시작이 index 이하인 마지막 범위.
    func rangeAround(_ index: Int) -> Span? {
        var low = 0
        var high = ranges.count
        while low < high {
            let mid = (low + high) / 2
            if ranges[mid].start <= index { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? ranges[low - 1] : nil
    }
}

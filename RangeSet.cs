namespace MdPad;

// 겹치거나 맞닿은 범위를 합쳐 정렬해 두고, 위치가 들어 있는지 이진 탐색으로 찾는다. 범위는 [시작, 끝)이다.
// 접힌 곳이 많을 때 제목마다 모든 접힘을 훑으면 제목 수 × 접힘 수만큼 걸린다.
sealed class RangeSet
{
    readonly List<(int Start, int End)> _ranges = [];

    public RangeSet(IEnumerable<(int Start, int End)> spans)
    {
        foreach (var span in spans.Where(span => span.Start < span.End).OrderBy(span => span.Start))
        {
            if (_ranges.Count > 0 && span.Start <= _ranges[^1].End)
            {
                _ranges[^1] = (_ranges[^1].Start, Math.Max(_ranges[^1].End, span.End));
            }
            else
            {
                _ranges.Add(span);
            }
        }
    }

    public IReadOnlyList<(int Start, int End)> Ranges => _ranges;

    public bool Contains(int index) => RangeAround(index) is { } range && index < range.End;

    // [start, end)가 통째로 들어 있는가.
    public bool Covers(int start, int end) => RangeAround(start) is { } range && start < range.End && end <= range.End;

    // 시작이 index 이하인 마지막 범위.
    (int Start, int End)? RangeAround(int index)
    {
        int low = 0, high = _ranges.Count;
        while (low < high)
        {
            var mid = (low + high) / 2;
            if (_ranges[mid].Start <= index) low = mid + 1;
            else high = mid;
        }
        return low > 0 ? _ranges[low - 1] : null;
    }
}

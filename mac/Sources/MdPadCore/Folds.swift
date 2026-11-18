import Foundation

// org-mode와 Doom Emacs의 접기. 화면에서 줄을 숨길 뿐 문서는 그대로다. 위치는 모두 EditorBuffer의 글 기준이다.
public final class Folds {
    unowned let buffer: EditorBuffer
    // 문서 전체 기준. 시작은 제목 줄의 끝, 끝은 숨긴 마지막 줄의 끝이다.
    var folds: [Span] = []
    var cycleStep = 0

    init(_ buffer: EditorBuffer) {
        self.buffer = buffer
    }

    public var closed: [Span] {
        folds.map { ($0.start - buffer.base, $0.end - buffer.base) }
    }

    // 문서 전체 기준의 접힘. 화면을 그릴 때 쓴다.
    public var closedInDocument: [Span] { folds }

    // 위치가 접혀서 보이지 않으면 그 접힘을 돌려준다. 겹쳐 있으면 가장 바깥쪽이다.
    public func around(_ index: Int) -> Span? {
        var found: Span?
        for fold in closed where fold.start < index && index <= fold.end {
            if found == nil || fold.start < found!.start { found = fold }
        }
        return found
    }

    // 줄 끝에서 시작하는 접힘이 끝나는 위치.
    public func endOwned(by lineEnd: Int) -> Int? {
        closed.first { $0.start == lineEnd }?.end
    }

    // TAB, za: 접혀 있으면 한 단계 펴고(Doom Emacs처럼 하위 제목은 접힌 채로), 아니면 접는다. 접을 것이 없으면 false.
    @discardableResult
    public func toggle(_ index: Int) -> Bool {
        cycleStep = 0
        let map = OutlineMap(buffer.text)
        let line = map.locate(index)
        if isClosed(map, line) {
            openOneLevel(map, line)
            changed()
            return true
        }
        guard let owner = map.foldTarget(line, stopAtItem: true) else { return false }
        return close(map, owner)
    }

    // zc, zC: 커서가 있는 구역을 접는다. 접을 것이 없으면 false.
    @discardableResult
    public func close(_ index: Int) -> Bool {
        cycleStep = 0
        let map = OutlineMap(buffer.text)
        guard let owner = map.foldTarget(map.locate(index), stopAtItem: false) else { return false }
        return close(map, owner)
    }

    // zo: 접힌 줄을 한 단계 편다.
    public func open(_ index: Int) {
        cycleStep = 0
        let map = OutlineMap(buffer.text)
        let line = map.locate(index)
        if isClosed(map, line) {
            openOneLevel(map, line)
            changed()
        }
    }

    // zO: 하위까지 모두 편다.
    public func openSubtree(_ index: Int) {
        cycleStep = 0
        let map = OutlineMap(buffer.text)
        let line = map.locate(index)
        let start = map.spans[line].end
        let last = map.foldEnd(line).map { map.spans[$0].end } ?? start
        let end = max(endOwned(by: start) ?? start, last)
        let base = buffer.base
        folds.removeAll { $0.start - base >= start && $0.end - base <= end }
        changed()
    }

    // zM: 맨 위 제목만 남긴다.
    public func closeAll() { showLevels(1) }

    // zR
    public func openAll() {
        cycleStep = 0
        removeInsideBuffer()
        changed()
    }

    // zr: 제목을 한 단계 더 보여 준다.
    public func showMoreLevels() {
        let map = OutlineMap(buffer.text)
        let next = visibleLevel(map) + 1
        if next > maxLevel(map) { openAll() } else { showLevels(next, map) }
    }

    // zm: 제목을 한 단계 덜 보여 준다.
    public func showFewerLevels() {
        let map = OutlineMap(buffer.text)
        showLevels(max(1, visibleLevel(map) - 1), map)
    }

    // zA, Shift+Tab: org-mode의 전체 순환. 맨 위 제목만 → 제목 전체 → 모두 펼침.
    public func cycleAll() {
        let step = (cycleStep + 1) % 3
        if step == 1 {
            showLevels(1)
        } else if step == 2 {
            let map = OutlineMap(buffer.text)
            showLevels(maxLevel(map), map)
        } else {
            openAll()
        }
        cycleStep = step
    }

    // 구역만 보기 전에 부른다. 구역 자신이 접혀 있으면 제목만 보이므로 펴고, 구역 끝을 넘는 접힘은 구역 끝까지로 줄인다.
    func prepareToNarrow(_ start: Int, _ end: Int) {
        open(start)
        let limit = end + buffer.base
        folds = folds.map { $0.start < limit && $0.end > limit ? ($0.start, limit) : $0 }
    }

    // 위치가 보이도록 그곳을 숨긴 접힘을 편다.
    // 커서가 움직일 때마다 부르므로, 편 것이 없으면 화면을 다시 그리지 않는다. 그리면 키마다 문서 전체를 다시 배치한다.
    public func reveal(_ index: Int) {
        guard around(index) != nil else { return }
        while let fold = around(index) { remove(fold.start) }
        changed()
    }

    func documentChanged(_ offset: Int, _ removed: Int, _ inserted: Int) {
        if folds.isEmpty { return }

        let count = folds.count
        // 제목 줄 끝에 쓴 글은 접힘 앞에, 숨긴 글 바로 뒤에 쓴 글은 접힘 밖에 놓인다.
        folds = folds.map {
            (EditorBuffer.moved($0.start, offset, removed, inserted, afterInsertion: true),
             EditorBuffer.moved($0.end, offset, removed, inserted, afterInsertion: false))
        }.filter { $0.start < $0.end }
        if folds.count != count { changed() }
    }

    func showLevels(_ level: Int, _ map: OutlineMap? = nil) {
        cycleStep = 0
        removeInsideBuffer()
        let map = map ?? OutlineMap(buffer.text)
        let base = buffer.base
        // 위에서 버퍼 안의 접힘을 모두 지웠고 제목마다 줄이 다르므로, 같은 곳에서 시작하는 접힘을 찾아 지울 필요가 없다.
        for heading in map.headings where heading.level <= level {
            let last = heading.level == level ? map.foldEnd(heading.line) : map.bodyEnd(heading.line)
            if let last { folds.append((map.spans[heading.line].end + base, map.spans[last].end + base)) }
        }
        changed()
    }

    // Doom Emacs의 +org--get-foldlevel: 접힌 제목 중 가장 깊은 단계. 접힌 것이 없으면 모두 보이는 상태다.
    func visibleLevel(_ map: OutlineMap) -> Int {
        let base = buffer.base
        let starts = Set(folds.map { $0.start - base })
        // around()와 같이 접힘 시작 바로 뒤부터 끝까지가 숨은 곳이다.
        let hidden = RangeSet(folds.map { ($0.start - base + 1, $0.end - base + 1) })
        var deepest = 0
        for heading in map.headings
        where starts.contains(map.spans[heading.line].end) && !hidden.contains(map.spans[heading.line].start) {
            deepest = max(deepest, heading.level)
        }
        return deepest > 0 ? deepest : maxLevel(map) + 1
    }

    func maxLevel(_ map: OutlineMap) -> Int {
        map.headings.map(\.level).max() ?? 0
    }

    func isClosed(_ map: OutlineMap, _ line: Int) -> Bool {
        endOwned(by: map.spans[line].end) != nil
    }

    func close(_ map: OutlineMap, _ owner: Int) -> Bool {
        guard let last = map.foldEnd(owner) else { return false }
        create(map.spans, owner, last)
        changed()
        return true
    }

    // 화면은 부른 쪽에서 한 번만 다시 그린다. 하위 제목마다 그리면 그 수만큼 문서 전체를 다시 배치한다.
    func openOneLevel(_ map: OutlineMap, _ line: Int) {
        remove(map.spans[line].end)
        for child in map.childHeadings(line) {
            if let last = map.foldEnd(child) { create(map.spans, child, last) }
        }
    }

    func create(_ spans: [Span], _ owner: Int, _ last: Int) {
        remove(spans[owner].end)
        folds.append((spans[owner].end + buffer.base, spans[last].end + buffer.base))
    }

    func remove(_ start: Int) {
        folds.removeAll { $0.start == start + buffer.base }
    }

    func removeInsideBuffer() {
        let length = buffer.text.length
        let base = buffer.base
        folds.removeAll { $0.start - base >= 0 && $0.end - base <= length }
    }

    func changed() {
        buffer.onVisibilityChanged?()
    }

    // 기억해 둔 접힘(문서 기준 위치)을 되살린다(FoldMemory).
    public func restore(_ spans: [Span]) {
        let length = buffer.store.text.length
        let valid = spans.filter { $0.end <= length && $0.start < $0.end }
        if valid.isEmpty { return }
        folds.append(contentsOf: valid)
        changed()
    }
}

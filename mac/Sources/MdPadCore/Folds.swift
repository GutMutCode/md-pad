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
        let text = buffer.text
        let line = Outline.locate(text, index).line
        let spans = Outline.lineSpans(text)
        if isClosed(spans, line) {
            openOneLevel(text, spans, line)
            changed()
            return true
        }
        guard let owner = Outline.foldTarget(text, line, stopAtItem: true) else { return false }
        return close(text, spans, owner)
    }

    // zc, zC: 커서가 있는 구역을 접는다. 접을 것이 없으면 false.
    @discardableResult
    public func close(_ index: Int) -> Bool {
        cycleStep = 0
        let text = buffer.text
        let line = Outline.locate(text, index).line
        guard let owner = Outline.foldTarget(text, line, stopAtItem: false) else { return false }
        return close(text, Outline.lineSpans(text), owner)
    }

    // zo: 접힌 줄을 한 단계 편다.
    public func open(_ index: Int) {
        cycleStep = 0
        let text = buffer.text
        let line = Outline.locate(text, index).line
        let spans = Outline.lineSpans(text)
        if isClosed(spans, line) {
            openOneLevel(text, spans, line)
            changed()
        }
    }

    // zO: 하위까지 모두 편다.
    public func openSubtree(_ index: Int) {
        cycleStep = 0
        let text = buffer.text
        let line = Outline.locate(text, index).line
        let spans = Outline.lineSpans(text)
        let start = spans[line].end
        let last = Outline.foldEnd(text, line).map { spans[$0].end } ?? start
        let end = max(endOwned(by: start) ?? start, last)
        for fold in closed where fold.start >= start && fold.end <= end { remove(fold.start) }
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
        let next = visibleLevel() + 1
        if next > maxLevel() { openAll() } else { showLevels(next) }
    }

    // zm: 제목을 한 단계 덜 보여 준다.
    public func showFewerLevels() { showLevels(max(1, visibleLevel() - 1)) }

    // zA, Shift+Tab: org-mode의 전체 순환. 맨 위 제목만 → 제목 전체 → 모두 펼침.
    public func cycleAll() {
        let step = (cycleStep + 1) % 3
        if step == 1 { showLevels(1) } else if step == 2 { showLevels(maxLevel()) } else { openAll() }
        cycleStep = step
    }

    // 구역만 보기 전에 부른다. 구역 자신이 접혀 있으면 제목만 보이므로 펴고, 구역 끝을 넘는 접힘은 구역 끝까지로 줄인다.
    func prepareToNarrow(_ start: Int, _ end: Int) {
        open(start)
        let limit = end + buffer.base
        folds = folds.map { $0.start < limit && $0.end > limit ? ($0.start, limit) : $0 }
    }

    // 위치가 보이도록 그곳을 숨긴 접힘을 편다.
    public func reveal(_ index: Int) {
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

    func showLevels(_ level: Int) {
        cycleStep = 0
        removeInsideBuffer()
        let text = buffer.text
        let spans = Outline.lineSpans(text)
        for heading in Outline.headings(text) where heading.level <= level {
            let last = heading.level == level ? Outline.foldEnd(text, heading.line) : Outline.bodyEnd(text, heading.line)
            if let last { create(spans, heading.line, last) }
        }
        changed()
    }

    // Doom Emacs의 +org--get-foldlevel: 접힌 제목 중 가장 깊은 단계. 접힌 것이 없으면 모두 보이는 상태다.
    func visibleLevel() -> Int {
        let text = buffer.text
        let spans = Outline.lineSpans(text)
        var deepest = 0
        for heading in Outline.headings(text) where isClosed(spans, heading.line) && around(spans[heading.line].start) == nil {
            deepest = max(deepest, heading.level)
        }
        return deepest > 0 ? deepest : maxLevel() + 1
    }

    func maxLevel() -> Int {
        Outline.headings(buffer.text).map(\.level).max() ?? 0
    }

    func isClosed(_ spans: [Span], _ line: Int) -> Bool {
        endOwned(by: spans[line].end) != nil
    }

    func close(_ text: NSString, _ spans: [Span], _ owner: Int) -> Bool {
        guard let last = Outline.foldEnd(text, owner) else { return false }
        create(spans, owner, last)
        changed()
        return true
    }

    func openOneLevel(_ text: NSString, _ spans: [Span], _ line: Int) {
        remove(spans[line].end)
        for child in Outline.childHeadings(text, line) { _ = close(text, spans, child) }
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
}

import AppKit
import Carbon.HIToolbox
import MdPadCore

// 글 속 이미지 하나와 그 주소가 가리키는 파일(InlineImages). 위치는 문서 전체 기준이다.
struct InlineImage: Equatable {
    let start: Int
    let end: Int
    let path: String
}

// 접힘과 구역 밖의 글을 화면에서 숨긴다. TextKit 2에는 글리프를 숨기는 길이 없어서 TextKit 1을 쓴다.
final class HidingLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    weak var editor: EditorBuffer?
    private(set) var hidden: [NSRange] = []
    // 배치할 때 글자마다 묻는다. 접힌 곳이 수백 개여도 빨리 찾도록 합쳐서 정렬해 둔다.
    private var hiddenSet = RangeSet([])
    var placeholderColor = NSColor.secondaryLabelColor
    // 글이 바뀔 때마다 는다. 줄 번호 칸이 줄을 다시 셀 때를 안다.
    private(set) var editVersion = 0

    // 커서가 없는 줄에서 숨길 꾸밈 기호(문서 전체 기준, 차례대로). 꺼 두면 비어 있다(EditorLook).
    private(set) var marks: [MarkdownHighlight.Mark] = []
    // 기호를 보여 주는 줄(문서 전체 기준). 보통은 커서 줄이다.
    private(set) var shownLine = NSRange(location: NSNotFound, length: 0)
    // 기호 글자는 한 칸 폭이라 한글(두 칸) 옆에서 작아 보이므로 이만큼 키워 그린다. Windows와 같다.
    static let symbolScale: CGFloat = 1.4

    // 글 속 이미지(InlineImages). 그릴 수 있는 주소의 것만 차례대로 둔다. 꺼 두면 비어 있다(EditorLook).
    private(set) var images: [InlineImage] = []
    // 꾸밈 기호 숨기기가 켜져 있는가. 켜져 있으면 커서가 없는 줄의 그림은 글 대신 그 자리에 그린다.
    private(set) var hideMarkup = false
    // 그림이 차지해도 되는 높이를 정하는 편집기 높이. 칸 크기가 바뀌면 EditorDocumentView가 알려 준다.
    private(set) var viewportHeight: CGFloat = 0
    // 그림 위아래의 틈과, 그림이 편집기 높이에서 차지해도 되는 몫. Windows와 같다.
    static let picturePad: CGFloat = 4
    static let heightShare: CGFloat = 0.8
    static let leastMaxHeight: CGFloat = 120

    // 읽기 메모가 붙은 자리의 밑줄(ReadingNotes).
    private(set) var readingNotes: [ReadingNote] = []
    var readingMarkColor = NSColor.systemOrange

    func setReadingNotes(_ notes: [ReadingNote]) {
        guard notes != readingNotes else { return }
        readingNotes = notes
        for view in textContainers.compactMap(\.textView) { view.needsDisplay = true }
    }

    override init() {
        super.init()
        delegate = self
        allowsNonContiguousLayout = true
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions, range newCharRange: NSRange, changeInLength delta: Int, invalidatedRange invalidatedCharRange: NSRange) {
        if editMask.contains(.editedCharacters) { editVersion += 1 }
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    func isHidden(_ index: Int) -> Bool {
        hiddenSet.contains(index)
    }

    // 꾸밈 기호를 바꾼다. 앞뒤가 같은 기호는 그대로 두고, 달라진 곳만 다시 배치한다.
    // 글이 바뀐 곳 뒤의 기호는 글 끝에서의 거리가 같으므로 그것으로 맞춰 본다.
    func setMarks(_ new: [MarkdownHighlight.Mark]) {
        let old = marks
        let oldLength = marksTextLength
        marks = new
        guard let storage = textStorage else { return }
        marksTextLength = storage.length
        guard old != new || oldLength != storage.length else { return }

        var prefix = 0
        while prefix < old.count && prefix < new.count && old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix && suffix < new.count - prefix {
            let a = old[old.count - 1 - suffix], b = new[new.count - 1 - suffix]
            guard a.symbol == b.symbol, a.end - a.start == b.end - b.start, oldLength - a.start == storage.length - b.start else { break }
            suffix += 1
        }
        let changed = old[prefix..<(old.count - suffix)].map { ($0.start, $0.end) } + new[prefix..<(new.count - suffix)].map { ($0.start, $0.end) }
        guard let from = changed.map(\.0).min(), let to = changed.map(\.1).max() else { return }
        invalidate(NSRange(location: from, length: to - from))
    }

    // setMarks가 글 끝에서의 거리를 재려고 기억하는 글 길이.
    private var marksTextLength = 0

    // 커서 줄이 바뀌면 그 줄의 모양이 바뀌는가. 숨긴 기호나, 글 대신 그리는 그림이 있을 때다.
    var changesWithShownLine: Bool { !marks.isEmpty || (hideMarkup && !images.isEmpty) }

    // 글 속 이미지를 바꾼다. 달라진 그림의 줄만 다시 배치한다. 글이 바뀐 곳 뒤의 그림은 글 끝에서의 거리로 맞춰 본다.
    func setImages(_ new: [InlineImage], hideMarkup hides: Bool) {
        let old = images
        let oldLength = imagesTextLength
        let oldHides = hideMarkup
        images = new
        hideMarkup = hides
        guard let storage = textStorage else { return }
        imagesTextLength = storage.length
        if oldHides != hides {
            invalidateImageLines(old + new)
            return
        }
        guard old != new || oldLength != storage.length else { return }

        var prefix = 0
        while prefix < old.count && prefix < new.count && old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix && suffix < new.count - prefix {
            let a = old[old.count - 1 - suffix], b = new[new.count - 1 - suffix]
            guard a.path == b.path, a.end - a.start == b.end - b.start, oldLength - a.start == storage.length - b.start else { break }
            suffix += 1
        }
        let changed = Array(old[prefix..<(old.count - suffix)]) + Array(new[prefix..<(new.count - suffix)])
        invalidateImageLines(changed.filter { $0.end <= storage.length })
    }

    private var imagesTextLength = 0

    // 그림을 다 읽었거나 파일이 바뀌었다. 그림이 든 줄을 모두 다시 배치한다.
    func picturesChanged() {
        invalidateImageLines(images)
    }

    // 편집기 높이가 바뀌면 그림이 차지해도 되는 높이도 바뀐다.
    func setViewportHeight(_ height: CGFloat) {
        guard height != viewportHeight else { return }
        viewportHeight = height
        if !images.isEmpty { DispatchQueue.main.async { [weak self] in self?.picturesChanged() } }
    }

    // 다른 프로그램에서 그림을 바꿨을 수 있다. 다시 보게 하면 바뀐 그림이 있을 때 ImageCache가 알려 준다.
    func recheckPictures() {
        for image in images { _ = ImageCache.get(image.path) }
    }

    private func invalidateImageLines(_ list: [InlineImage]) {
        guard let storage = textStorage, !list.isEmpty else { return }
        let text = storage.string as NSString
        for image in list where image.start < text.length {
            invalidate(text.lineRange(for: NSRange(location: image.start, length: 0)))
        }
        // 줄 높이가 바뀌므로 편집기 높이도 다시 맞춘다. 글을 고치는 도중일 수 있으므로 끝난 뒤에 한다.
        DispatchQueue.main.async { [weak self] in
            for view in self?.textContainers.compactMap(\.textView) ?? [] { view.sizeToFit() }
        }
    }

    // 그림과 화면에 그릴 크기. 아직 읽지 못했거나 그릴 수 없으면 nil이다. 글의 폭과 편집기 높이 안에 들어가게 줄인다.
    // 그림의 점 하나를 화면의 한 단위로 본다(웹 브라우저와 같다).
    func picture(_ image: InlineImage) -> (picture: ImageCache.Picture, size: NSSize)? {
        guard let picture = ImageCache.get(image.path) else { return nil }
        let container = textContainers.first
        let width = (container?.size.width ?? 0) - 2 * (container?.lineFragmentPadding ?? 0)
        let maxWidth = width > 0 && width < 32000 ? width.rounded(.down) - 1 : 600
        let maxHeight = viewportHeight > 0 ? max(HidingLayoutManager.leastMaxHeight, (viewportHeight * HidingLayoutManager.heightShare).rounded(.down)) : .infinity
        let fitted = MarkdownImages.fit(Double(picture.width), Double(picture.height), Double(maxWidth), Double(maxHeight))
        return fitted.width > 0 ? (picture, NSSize(width: fitted.width, height: fitted.height)) : nil
    }

    // Start가 index 이상인 첫 이미지. 이미지는 차례대로 들어 있다.
    func firstImage(startingAt index: Int) -> Int {
        var low = 0
        var high = images.count
        while low < high {
            let mid = (low + high) / 2
            if images[mid].start < index { low = mid + 1 } else { high = mid }
        }
        return low
    }

    // index를 덮은 이미지(글 대신 그림을 그리는 줄의 것만).
    func inlineImage(at index: Int) -> InlineImage? {
        guard hideMarkup, !images.isEmpty else { return nil }
        var low = 0
        var high = images.count
        while low < high {
            let mid = (low + high) / 2
            if images[mid].end <= index { low = mid + 1 } else { high = mid }
        }
        guard low < images.count, images[low].start <= index, !NSLocationInRange(images[low].start, shownLine) else { return nil }
        return images[low]
    }

    // 글을 그대로 보여 주는 줄의 맨 앞에 늘어놓을 그림과 자리(줄 조각의 왼쪽 위 기준). 폭이 넘치면 다음 줄로 내린다.
    // 글 사이에 끼우지 않는 것은, 그림 바로 앞뒤의 글자가 화면의 같은 자리를 놓고 다투어 커서가 제 글자 위에 서지 못하기 때문이다(Windows와 같다).
    func topPictures(_ line: NSRange) -> (height: CGFloat, items: [(picture: ImageCache.Picture, rect: NSRect)]) {
        // 꾸밈 기호를 숨기는 줄에서는 그림이 글 자리를 차지하므로 여기에 늘어놓지 않는다.
        guard !images.isEmpty, !hideMarkup || NSLocationInRange(line.location, shownLine) else { return (0, []) }
        let pad = HidingLayoutManager.picturePad
        let container = textContainers.first
        let maxX = (container?.size.width ?? 0) - 2 * (container?.lineFragmentPadding ?? 0)
        var items: [(picture: ImageCache.Picture, rect: NSRect)] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        var index = firstImage(startingAt: line.location)
        while index < images.count && images[index].start < NSMaxRange(line) {
            defer { index += 1 }
            guard let (picture, size) = picture(images[index]) else { continue }
            if x > 0 && x + size.width > maxX {
                y += rowHeight
                x = 0
                rowHeight = 0
            }
            items.append((picture, NSRect(x: x, y: y + pad, width: size.width, height: size.height)))
            x += size.width
            rowHeight = max(rowHeight, size.height + 2 * pad)
        }
        return (y + rowHeight, items)
    }

    // 기호를 보여 줄 줄을 바꾼다. 떠난 줄과 들어온 줄만 다시 배치한다.
    func showLine(_ line: NSRange) {
        guard line != shownLine else { return }
        let previous = shownLine
        shownLine = line
        guard changesWithShownLine else { return }
        if previous.location != NSNotFound { invalidate(previous) }
        if line.location != NSNotFound { invalidate(line) }
    }

    private func invalidate(_ range: NSRange) {
        guard let storage = textStorage else { return }
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        guard clipped.length > 0 || range.length == 0 else { return }
        invalidateGlyphs(forCharacterRange: clipped, changeInLength: 0, actualCharacterRange: nil)
        invalidateLayout(forCharacterRange: clipped, actualCharacterRange: nil)
        // 편집기 전체를 다시 그리게 하면 NSTextView가 글 전체를 배치하므로 그 줄만 다시 그린다.
        invalidateDisplay(forCharacterRange: clipped)
    }

    // index를 덮은 기호(커서 줄의 것은 빼고). 기호는 차례대로 겹치지 않게 들어 있다.
    func mark(at index: Int) -> MarkdownHighlight.Mark? {
        var low = 0
        var high = marks.count
        while low < high {
            let mid = (low + high) / 2
            if marks[mid].end <= index { low = mid + 1 } else { high = mid }
        }
        guard low < marks.count, marks[low].start <= index, !NSLocationInRange(marks[low].start, shownLine) else { return nil }
        return marks[low]
    }

    // 숨긴 줄은 줄바꿈까지 통째로 숨겨야 빈 줄이 남지 않는다. 글이 거기서 끝나면 제목 줄의 줄바꿈을 대신 숨긴다.
    func recalculate() {
        guard let editor else { return }
        let text = editor.store.text
        var ranges: [NSRange] = []
        for fold in editor.folds.closedInDocument {
            let after = HidingLayoutManager.newlineLength(text, fold.end)
            let start = after > 0 ? fold.start + HidingLayoutManager.newlineLength(text, fold.start) : fold.start
            ranges.append(NSRange(location: start, length: fold.end + after - start))
        }
        if let narrow = editor.narrow {
            ranges.append(NSRange(location: 0, length: narrow.start))
            ranges.append(NSRange(location: narrow.end, length: text.length - narrow.end))
        }
        hidden = ranges.filter { $0.length > 0 }
        hiddenSet = RangeSet(hidden.map { ($0.location, NSMaxRange($0)) })
    }

    static func newlineLength(_ text: NSString, _ i: Int) -> Int {
        guard i < text.length else { return 0 }
        let c = text.character(at: i)
        if c == 10 { return 1 }
        return c == 13 && i + 1 < text.length && text.character(at: i + 1) == 10 ? 2 : 0
    }

    func refresh() {
        recalculate()
        guard let storage = textStorage else { return }

        // 글을 지우다 접힘이 사라진 경우다. 편집이 끝나기 전에는 배치를 건드릴 수 없다.
        if !storage.editedMask.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
            return
        }

        let all = NSRange(location: 0, length: storage.length)
        invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        for view in textContainers.compactMap(\.textView) {
            view.needsDisplay = true
            view.sizeToFit()
        }
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange range: NSRange
    ) -> Int {
        let drawsInline = hideMarkup && !images.isEmpty
        if hidden.isEmpty && marks.isEmpty && !drawsInline { return 0 }

        var changed = Array(UnsafeBufferPointer(start: properties, count: range.length))
        var replaced = Array(UnsafeBufferPointer(start: glyphs, count: range.length))
        var space: CGGlyph?
        // 한 이미지의 글자는 이어져 있으므로 그림이 있는지 한 번만 본다.
        var lastImage: (start: Int, drawn: Bool)?
        func drawn(_ image: InlineImage) -> Bool {
            if lastImage?.start != image.start { lastImage = (image.start, picture(image) != nil) }
            return lastImage!.drawn
        }
        for i in 0..<range.length {
            let index = characterIndexes[i]
            // 줄바꿈은 남긴다. 함께 숨기면 앞뒤 줄이 한 줄로 붙어 다음에 보이는 줄이 엉뚱한 곳에서 꺾인다.
            if changed[i].contains(.controlCharacter) { continue }
            if isHidden(index) {
                changed[i] = .null
            } else if drawsInline, let image = inlineImage(at: index), drawn(image) {
                // 그림이 그 글의 자리를 차지한다. 첫 글자는 그림 폭의 빈칸이 되고(shouldUse, boundingBoxForControlGlyphAt) 나머지는 숨긴다.
                changed[i] = index == image.start ? .controlCharacter : .null
            } else if let mark = mark(at: index) {
                // 기호(◉ , ☐)를 그릴 자리는 그 글자 수만큼 빈칸을 두고 drawGlyphs가 그 위에 그린다. 나머지는 폭 없이 숨긴다.
                if let symbol = mark.symbol, index - mark.start < (symbol as NSString).length {
                    if space == nil {
                        var unit: UniChar = 32
                        var glyph: CGGlyph = 0
                        CTFontGetGlyphsForCharacters(font as CTFont, &unit, &glyph, 1)
                        space = glyph
                    }
                    replaced[i] = space!
                    changed[i] = []
                } else {
                    changed[i] = .null
                }
            }
        }
        layoutManager.setGlyphs(replaced, properties: changed, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }

    // 글리프를 숨겨도 줄의 높이는 남으므로 없앤다.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        let chars = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard chars.length > 0 else { return false }
        if hiddenSet.covers(chars.location, NSMaxRange(chars)) {
            lineFragmentRect.pointee.size.height = 0
            lineFragmentUsedRect.pointee.size = .zero
            baselineOffset.pointee = 0
            return true
        }
        guard !images.isEmpty, let storage = textStorage else { return false }

        // 글 대신 그린 그림은 밑이 글의 기준선에 닿게 올라앉는다(Windows의 TextEmbeddedObject와 같다). 줄은 가장 큰 그림만큼 높아진다.
        let pad = HidingLayoutManager.picturePad
        var inline: CGFloat = 0
        var index = firstImage(startingAt: chars.location)
        while index < images.count && images[index].start < NSMaxRange(chars) {
            if inlineImage(at: images[index].start) != nil, let (_, size) = picture(images[index]) { inline = max(inline, size.height + 2 * pad) }
            index += 1
        }

        // 글을 그대로 보여 주는 줄은 첫 조각 위에 그림을 늘어놓고 글을 그 아래로 내린다.
        let line = (storage.string as NSString).lineRange(for: NSRange(location: chars.location, length: 0))
        let top = line.location == chars.location ? topPictures(line).height : 0
        guard inline > 0 || top > 0 else { return false }

        var baseline = baselineOffset.pointee
        var grow: CGFloat = 0
        if inline > baseline {
            grow += inline - baseline
            baseline = inline
        }
        grow += top
        baseline += top
        lineFragmentRect.pointee.size.height += grow
        lineFragmentUsedRect.pointee.size.height += grow
        baselineOffset.pointee = baseline
        return true
    }

    // 글 대신 그림을 그리는 이미지의 첫 글자는 그림 폭만큼의 빈칸이다.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction, forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let image = inlineImage(at: charIndex), image.start == charIndex else { return action }
        return .whitespace
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        boundingBoxForControlGlyphAt glyphIndex: Int,
        for textContainer: NSTextContainer,
        proposedLineFragment proposedRect: NSRect,
        glyphPosition: NSPoint,
        characterIndex charIndex: Int
    ) -> NSRect {
        guard let image = inlineImage(at: charIndex), let (_, size) = picture(image) else { return .zero }
        // 높이는 줄 조각을 정할 때(shouldSetLineFragmentRect) 따로 늘리므로 여기서는 폭만 잡는다.
        return NSRect(x: glyphPosition.x, y: glyphPosition.y, width: size.width, height: 0)
    }

    // 접힌 줄 끝에 `...`을 그린다. 글에는 넣지 않으므로 저장에도 들어가지 않는다.
    override func drawGlyphs(forGlyphRange range: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: range, at: origin)
        guard let editor, let font = textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return }

        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: placeholderColor]
        // 그리는 범위에 든 접힘만 본다. 접힘마다 글리프 위치를 찾으면 그만큼 배치를 다시 묻는다.
        let chars = characterRange(forGlyphRange: range, actualGlyphRange: nil)
        for fold in editor.folds.closedInDocument
        where fold.start > chars.location && fold.start <= NSMaxRange(chars) && !isHidden(fold.start - 1) {
            let glyph = glyphIndexForCharacter(at: fold.start - 1)
            guard NSLocationInRange(glyph, range) else { continue }

            let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            ("..." as NSString).draw(at: NSPoint(x: origin.x + used.maxX, y: origin.y + used.minY), withAttributes: attributes)
        }
        drawSymbols(chars, at: origin)
        drawPictures(chars, at: origin)
        drawReadingMarks(chars, at: origin)
    }

    // 읽기 메모가 붙은 글자에 밑줄을 긋는다. 화면에만 그리므로 글은 그대로다.
    private func drawReadingMarks(_ chars: NSRange, at origin: NSPoint) {
        guard !readingNotes.isEmpty, let storage = textStorage, let container = textContainers.first, chars.location < storage.length else { return }
        let text = storage.string as NSString
        let visibleEnd = NSMaxRange(chars)
        readingMarkColor.setStroke()
        for (note, start) in ReadingNotes.locate(readingNotes, in: text) {
            let length = (note.quote as NSString).length
            guard start >= 0, length > 0, start < visibleEnd, start + length > chars.location, start + length <= storage.length else { continue }
            let glyphs = glyphRange(forCharacterRange: NSRange(location: start, length: length), actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let path = NSBezierPath()
                path.lineWidth = 2
                let y = origin.y + rect.maxY - 1
                path.move(to: NSPoint(x: origin.x + rect.minX, y: y))
                path.line(to: NSPoint(x: origin.x + rect.maxX, y: y))
                path.stroke()
            }
        }
    }

    // 글 속 이미지를 그린다. 글 대신 그리는 그림은 빈칸 자리에, 글을 보여 주는 줄의 그림은 그 줄의 첫 조각 위에 그린다.
    private func drawPictures(_ chars: NSRange, at origin: NSPoint) {
        guard !images.isEmpty, let storage = textStorage, chars.location < storage.length else { return }
        let text = storage.string as NSString
        let pad = HidingLayoutManager.picturePad
        let first = text.lineRange(for: NSRange(location: chars.location, length: 0)).location
        var drawnLines = Set<Int>()
        var index = firstImage(startingAt: first)
        while index < images.count && images[index].start < NSMaxRange(chars) {
            defer { index += 1 }
            let image = images[index]
            guard image.start < storage.length, !isHidden(image.start) else { continue }

            // 그리는 범위 밖까지 그려도 화면은 그 범위만 다시 칠하므로 해가 없다.
            if inlineImage(at: image.start) != nil {
                guard let (picture, size) = picture(image) else { continue }
                let glyph = glyphIndexForCharacter(at: image.start)
                let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let location = location(forGlyphAt: glyph)
                let bottom = origin.y + fragment.minY + location.y - pad
                draw(picture, in: NSRect(x: origin.x + fragment.minX + location.x, y: bottom - size.height, width: size.width, height: size.height))
                continue
            }

            let line = text.lineRange(for: NSRange(location: image.start, length: 0))
            guard drawnLines.insert(line.location).inserted else { continue }
            let pictures = topPictures(line)
            guard !pictures.items.isEmpty else { continue }
            let fragment = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: line.location), effectiveRange: nil)
            let left = origin.x + fragment.minX + (textContainers.first?.lineFragmentPadding ?? 0)
            for (picture, rect) in pictures.items {
                draw(picture, in: rect.offsetBy(dx: left, dy: origin.y + fragment.minY))
            }
        }
    }

    // 화면의 점에 맞춰 그려야 흐려지지 않는다.
    private func draw(_ picture: ImageCache.Picture, in rect: NSRect) {
        let box = NSRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width, height: rect.height)
        picture.image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    }

    // 제목의 단계 아이콘과 체크박스를 비워 둔 칸에 키워 그린다. 키운 글자는 원래 글자 칸의 가운데에 맞춘다.
    private func drawSymbols(_ chars: NSRange, at origin: NSPoint) {
        guard !marks.isEmpty, let storage = textStorage else { return }
        var low = 0
        var high = marks.count
        while low < high {
            let mid = (low + high) / 2
            if marks[mid].end <= chars.location { low = mid + 1 } else { high = mid }
        }
        for mark in marks[low...] {
            if mark.start >= NSMaxRange(chars) { break }
            guard let symbol = mark.symbol, mark.start < storage.length, !NSLocationInRange(mark.start, shownLine), !isHidden(mark.start),
                  let font = storage.attribute(.font, at: mark.start, effectiveRange: nil) as? NSFont else { continue }
            let glyph = glyphIndexForCharacter(at: mark.start)
            let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            guard fragment.height > 0 else { continue }

            let baseline = origin.y + fragment.minY + location(forGlyphAt: glyph).y
            let x = origin.x + fragment.minX + location(forGlyphAt: glyph).x
            let center = baseline - (font.ascender + font.descender) / 2
            let big = NSFontManager.shared.convert(font, toSize: font.pointSize * HidingLayoutManager.symbolScale)
            let color = temporaryAttribute(.foregroundColor, atCharacterIndex: mark.start, effectiveRange: nil) as? NSColor
                ?? storage.attribute(.foregroundColor, at: mark.start, effectiveRange: nil) as? NSColor ?? .textColor
            let icon = String(symbol.prefix(1)) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: big, .foregroundColor: color]
            let width = icon.size(withAttributes: attributes).width
            let cell = (" " as NSString).size(withAttributes: [.font: font]).width
            let bigBaseline = center + (big.ascender + big.descender) / 2
            icon.draw(at: NSPoint(x: x + (cell - width) / 2, y: bigBaseline - big.ascender), withAttributes: attributes)
        }
    }
}

// 문서 하나의 글. 글(NSTextStorage)과 실행 취소 기록을 문서마다 따로 갖고, 편집기에 올라와 있을 때는 NSTextView를 거쳐 고친다.
final class TextViewStore: NSObject, TextStore, NSTextStorageDelegate {
    // 이 글을 고치는 편집기. 같은 글을 여러 칸에 띄우면 지금 칸의 편집기다(EditorPane).
    unowned var view: NSTextView
    let storage = NSTextStorage()
    let undoManager = UndoManager()
    var onChange: ((Int, Int, Int) -> Void)?
    // 편집기에 올라와 있지 않을 때의 선택.
    var savedSelection = NSRange(location: 0, length: 0)

    init(_ view: NSTextView) {
        self.view = view
        super.init()
        storage.delegate = self
    }

    var isShown: Bool { view.textStorage === storage }
    var text: NSString { storage.string as NSString }

    var selection: NSRange {
        get { isShown ? view.selectedRange() : savedSelection }
        set {
            guard isShown else {
                savedSelection = newValue
                return
            }
            view.setSelectedRange(newValue)
            view.scrollRangeToVisible(newValue)
        }
    }

    func replace(_ range: NSRange, with value: String) {
        let attributed = NSAttributedString(string: value, attributes: view.typingAttributes)
        guard isShown else {
            storage.replaceCharacters(in: range, with: attributed)
            return
        }
        guard view.shouldChangeText(in: range, replacementString: value) else { return }
        storage.replaceCharacters(in: range, with: attributed)
        view.didChangeText()
        // NSTextView는 이어진 변경을 입력처럼 한 번에 되돌리므로, 명령으로 바꾼 글은 따로 되돌리게 끊는다.
        view.breakUndoCoalescing()
    }

    // 한 키의 편집은 NSUndoManager가 이벤트 단위로 묶어 준다.
    func beginChange() {}
    func endChange() {}

    var canUndo: Bool { undoManager.canUndo }
    var canRedo: Bool { undoManager.canRedo }

    func sealUndo() {
        if isShown { view.breakUndoCoalescing() }
    }

    func load(_ text: String) {
        storage.setAttributedString(NSAttributedString(string: text, attributes: view.typingAttributes))
        undoManager.removeAllActions()
        selection = NSRange(location: 0, length: 0)
    }

    func undo() -> Bool {
        guard undoManager.canUndo else { return false }
        undoManager.undo()
        return true
    }

    func redo() -> Bool {
        guard undoManager.canRedo else { return false }
        undoManager.redo()
        return true
    }

    // 입력기의 조합과 실행 취소도 여기로 지나간다.
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        onChange?(editedRange.location, editedRange.length - delta, editedRange.length)
        for layout in storage.layoutManagers { (layout as? HidingLayoutManager)?.recalculate() }
    }
}

// 키보드의 물리 키를 영문 배열의 글자로 바꾼다. 한글 입력 상태에서도 Vim 명령이 그대로 동작하는 이유다.
enum PhysicalKeys {
    // Normal·Visual 모드의 키. Ctrl 조합은 따로 받는다.
    static func character(_ event: NSEvent) -> Character? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(event.keyCode) {
        case kVK_Escape: return VimMode.escape
        case kVK_Return, kVK_ANSI_KeypadEnter: return VimMode.enter
        case kVK_Tab: return flags.contains(.shift) ? VimMode.backTab : VimMode.tab
        case kVK_LeftArrow, kVK_Delete: return "h"
        case kVK_DownArrow: return "j"
        case kVK_UpArrow: return "k"
        case kVK_RightArrow: return "l"
        case kVK_ForwardDelete: return "x"
        case kVK_Home: return "0"
        case kVK_End: return "$"
        case kVK_PageDown: return VimMode.pageDown
        case kVK_PageUp: return VimMode.pageUp
        default: break
        }

        guard let c = translate(event.keyCode, shift: flags.contains(.shift)) else { return nil }
        return flags.contains(.capsLock) && c.isLetter ? Character(c.isUppercase ? c.lowercased() : c.uppercased()) : c
    }

    // Normal·Visual 모드의 Ctrl 조합. Vim이 쓰지 않는 조합이면 nil이다.
    static func control(_ event: NSEvent, vim: VimMode) -> Character? {
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        guard let c = translate(event.keyCode, shift: false) else { return nil }
        // Vim처럼 Ctrl+W 뒤의 키는 Ctrl을 누른 채여도 같다(Ctrl+W Ctrl+V, Ctrl+W Ctrl+W).
        if vim.waitingFor == "Ctrl+W", c.isLetter { return flags.contains(.shift) ? Character(c.uppercased()) : c }
        switch c {
        case "r": return VimMode.ctrlR
        case "w": return VimMode.ctrlW
        case "o" where !vim.isVisual && flags == .control: return VimMode.ctrlO
        case "i" where !vim.isVisual && flags == .control: return VimMode.ctrlI
        // 칸 옮기기.
        case "h" where !vim.isVisual && flags == .control: return VimMode.ctrlH
        case "j" where !vim.isVisual && flags == .control: return VimMode.ctrlJ
        case "k" where !vim.isVisual && flags == .control: return VimMode.ctrlK
        case "l" where !vim.isVisual && flags == .control: return VimMode.ctrlL
        case "d": return VimMode.ctrlD
        case "u": return VimMode.ctrlU
        case "[": return VimMode.escape
        default: return nil
        }
    }

    // 글자가 아니라 편집이나 이동을 하는 키.
    static func isControlKey(_ keyCode: UInt16) -> Bool {
        [kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape, kVK_Delete, kVK_ForwardDelete, kVK_Tab, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow,
         kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9,
         kVK_F10, kVK_F11, kVK_F12].contains(Int(keyCode))
    }

    static func translate(_ keyCode: UInt16, shift: Bool) -> Character? {
        guard
            let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!,
                keyCode,
                UInt16(kUCKeyActionDown),
                shift ? UInt32(shiftKey >> 8) : 0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &dead,
                chars.count,
                &length,
                &chars
            )
        }
        guard status == noErr, length == 1 else { return nil }
        return String(utf16CodeUnits: chars, count: 1).first
    }
}

final class EditorView: NSTextView {
    var editor: EditorBuffer!
    var vim: VimMode?
    var onVimChanged: (() -> Void)?
    // 마우스를 놓았다. 꾸밈 기호를 보여 줄 줄은 놓은 뒤에 바꾼다(EditorLook).
    var onMouseUp: (() -> Void)?
    // 키보드 포커스를 받았다. 그 칸이 지금 칸이 된다(EditorPane).
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus?() }
        return became
    }
    var onEscapeWithoutVim: (() -> Bool)?
    // Vim이 키를 처리하는 동안 바뀌는 선택은 Vim이 직접 정한 것이다.
    var isProcessingKey = false
    // Option 조합의 구조 편집 키. 처리했으면 true. Option+글자는 특수 문자가 되므로 메뉴보다 먼저 물리 키로 받는다.
    var onOptionKey: ((NSEvent) -> Bool)?

    // 조합 중인 글자를 확정한 뒤 Normal 모드로 간다. 입력기는 그대로 두므로 입력 모드로 돌아오면 한글 상태가 유지된다.
    func stopInsert() {
        if hasMarkedText() {
            unmarkText()
            inputContext?.discardMarkedText()
        }
        vim?.process(VimMode.escape)
        breakUndoCoalescing()
        needsDisplay = true
        onVimChanged?()
    }

    // NSTextView는 누른 뒤 놓을 때까지 여기서 돌아오지 않는다.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onMouseUp?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateReadingToolTip(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if toolTip != nil { toolTip = nil }
    }

    // 마우스가 읽기 메모 밑줄 위에 있으면 메모를 툴팁으로 보여 준다.
    func updateReadingToolTip(at point: NSPoint) {
        guard let hiding = layoutManager as? HidingLayoutManager, !hiding.readingNotes.isEmpty,
              let storage = textStorage, let container = textContainer else {
            if toolTip != nil { toolTip = nil }
            return
        }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = hiding.glyphIndex(for: containerPoint, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let rect = hiding.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        guard rect.insetBy(dx: -2, dy: -2).contains(containerPoint) else {
            if toolTip != nil { toolTip = nil }
            return
        }
        let offset = hiding.characterIndexForGlyph(at: glyph)
        let comments = ReadingNotes.locate(hiding.readingNotes, in: storage.string as NSString)
            .filter { found in
                let len = (found.note.quote as NSString).length
                return found.start >= 0 && offset >= found.start && offset <= found.start + len
            }
            .map(\.note.comment)
        let nextTip = comments.isEmpty ? nil : comments.joined(separator: "\n")
        if toolTip != nextTip { toolTip = nextTip }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        func addItem(_ title: String, _ selector: Selector) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            menu.addItem(item)
        }
        menu.addItem(.separator())
        addItem("템플릿 넣기…", #selector(AppDelegate.insertTemplate))
        addItem("구역을 새 노트로 빼기…", #selector(AppDelegate.extractNote))
        menu.addItem(.separator())
        addItem("읽기 메모 남기기…", #selector(AppDelegate.addReadingNote))
        addItem("설정에서 찾기…", #selector(AppDelegate.pickSetting))
        menu.addItem(.separator())
        addItem("장면의 버전 남기기", #selector(AppDelegate.saveVersion))
        addItem("장면의 버전과 견주기…", #selector(AppDelegate.compareVersion))
        return menu
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.option), !flags.contains(.command), !hasMarkedText(), onOptionKey?(event) == true {
            needsDisplay = true
            onVimChanged?()
            return
        }
        // Vim 모드가 아니면 Esc로 집중 모드를 나간다.
        if vim == nil, event.keyCode == UInt16(kVK_Escape), !hasMarkedText(), onEscapeWithoutVim?() == true { return }
        guard let vim, !flags.contains(.command) else {
            if vim == nil, !flags.contains(.command), !hasMarkedText(), event.keyCode == UInt16(kVK_Tab), toggleFoldWithTab(event) { return }
            super.keyDown(with: event)
            return
        }

        isProcessingKey = true
        defer { isProcessingKey = false }

        if vim.state == .insert {
            let ctrl = flags.contains(.control)
            let key = PhysicalKeys.translate(event.keyCode, shift: false)
            // 평소 Ctrl+W는 문서를 닫지만, Insert에서는 Vim에 익은 손이 눌러도 아무 일이 없게 한다.
            if ctrl && key == "w" { return }
            if event.keyCode == UInt16(kVK_Escape) || (ctrl && key == "[") { stopInsert() } else { super.keyDown(with: event) }
            onVimChanged?()
            return
        }

        // Normal 모드의 키는 입력기에 넘기지 않는다.
        let c = flags.contains(.control) ? PhysicalKeys.control(event, vim: vim) : PhysicalKeys.character(event)
        if let c { vim.process(c) }
        needsDisplay = true
        onVimChanged?()
    }

    // Vim 모드가 아니어도 제목에서 Tab은 접고 펴고, Shift+Tab은 전체를 순환한다.
    func toggleFoldWithTab(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.shift) {
            editor.folds.cycleAll()
        } else if !editor.folds.toggle(editor.selectionStart) {
            return false
        }
        moveCaretOutOfFold()
        return true
    }

    func moveCaretOutOfFold() {
        if let fold = editor.folds.around(editor.selectionStart) { editor.select(fold.start) }
    }

    // 짝 글자(AutoPairs). 입력기가 글자를 조합하는 중에는 하지 않는다. Vim의 Normal 모드 키는 여기까지 오지 않는다.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = Array(((string as? NSAttributedString)?.string ?? string as? String ?? "").utf16)
        if replacementRange.location == NSNotFound, typed.count == 1, typePair(typed[0]) { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func insertNewline(_ sender: Any?) {
        if typePair(10) { return }
        super.insertNewline(sender)
    }

    override func deleteBackward(_ sender: Any?) {
        if !hasMarkedText(), applyPair(AutoPairs.backspace(editor.text, editor.selectionStart, editor.selectionLength)) { return }
        super.deleteBackward(sender)
    }

    func typePair(_ c: unichar) -> Bool {
        guard !hasMarkedText(), AutoPairs.handles(c) else { return false }
        return applyPair(AutoPairs.type(editor.text, editor.selectionStart, editor.selectionLength, c))
    }

    func applyPair(_ edit: AutoPairs.Edit?) -> Bool {
        guard let edit else { return false }
        editor.replace(edit.start, edit.length, edit.text)
        editor.select(edit.caret, edit.selected)
        return true
    }

    // 구역 밖은 고칠 수 없다.
    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        if let narrow = editor?.narrow, range.location < narrow.start || NSMaxRange(range) > narrow.end { return false }
        return super.shouldChangeText(in: range, replacementString: replacementString)
    }

    // 숨긴 곳에는 커서를 두지 않는다.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        guard
            let editor, ranges.count == 1, let range = ranges.first?.rangeValue, range.length == 0
        else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            return
        }

        var at = range.location
        if let narrow = editor.narrow { at = min(max(at, narrow.start), narrow.end) }
        if let fold = editor.folds.around(at - editor.base) { at = fold.start + editor.base }
        super.setSelectedRanges([NSValue(range: NSRange(location: at, length: 0))], affinity: affinity, stillSelecting: stillSelecting)
    }

    // 마지막 줄 아래에 둘 빈 공간. 화면 높이에서 한 줄과 위 여백을 뺀 만큼이라, 마지막 줄까지 화면 맨 위로 올릴 수 있다
    // (Vim의 zt, Windows의 AllowScrollBelowDocument). 편집기 뷰는 글 높이 그대로 두고 빈 공간은 감싸는 뷰(EditorDocumentView)에 둔다.
    var scrollRoomBelow: CGFloat {
        guard let clip = enclosingScrollView?.contentView else { return 0 }
        let line = layoutManager?.defaultLineHeight(for: font ?? .systemFont(ofSize: 15)) ?? 18
        return max(0, clip.bounds.height - line * 1.2 - textContainerInset.height)
    }

    // 굴릴 수 있는 문서 전체의 높이. 글 아래 빈 공간까지 들어간다.
    var scrollableHeight: CGFloat {
        enclosingScrollView?.documentView?.frame.height ?? frame.height
    }

    override var font: NSFont? {
        didSet { (superview as? EditorDocumentView)?.fit() }
    }

    // 꾸밈 기호가 나타나거나 숨어 줄의 글이 밀렸다. NSTextView는 커서 자리를 재어 기억해 두고, 글이 고쳐지거나 선택이 바뀔 때만 다시 잰다.
    // 선택을 바꾸는 도중(손쉬운 사용으로 옮기거나 마우스로 누를 때)에 먼저 잰 자리가 남으면, 커서가 #이 숨은 때의 자리에 그려진다.
    // 그 줄의 글자 모양이 바뀐 것으로 알려 다시 재게 한다. 글자는 그대로라 실행 취소와 저장에는 들어가지 않는다.
    func remeasureCaret(_ line: NSRange) {
        guard let storage = textStorage, storage.editedMask.isEmpty, line.location != NSNotFound else { return }
        let clipped = NSIntersectionRange(line, NSRange(location: 0, length: storage.length))
        guard clipped.length > 0 else { return }
        storage.beginEditing()
        storage.edited(.editedAttributes, range: clipped, changeInLength: 0)
        storage.endEditing()
    }

    // Normal 모드에서는 글자를 덮는 커서로 그린다.
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        let rect = textHeight(rect)
        guard vim?.state == .normal else {
            super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
            return
        }
        guard flag else {
            setNeedsDisplay(blockRect(rect), avoidAdditionalLayout: true)
            return
        }
        color.withAlphaComponent(0.45).setFill()
        blockRect(rect).fill(using: .sourceOver)
    }

    // 그림(InlineImages)이 든 줄은 줄이 그림만큼 높다. 커서는 그 줄의 맨 아래에 있는 글자의 높이로 그린다.
    // 본문 줄 높이의 2.5배를 넘으면 그림이 든 줄로 본다. 가장 큰 제목(1.4배)은 넘지 않는다. Windows의 EditorBuffer.CharacterRect와 같다.
    func textHeight(_ rect: NSRect) -> NSRect {
        guard let layoutManager, let textStorage else { return rect }
        let body = font ?? .systemFont(ofSize: 15)
        let normal = layoutManager.defaultLineHeight(for: body) * 1.2
        guard rect.height > normal * 2.5 else { return rect }
        let index = min(selectedRange().location, textStorage.length - 1)
        let here = index >= 0 ? textStorage.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? body : body
        let height = layoutManager.defaultLineHeight(for: here) * 1.2
        return NSRect(x: rect.minX, y: rect.maxY - height, width: rect.width, height: height)
    }

    // 커서 아래 글자의 폭으로 그린다. 글꼴의 가장 넓은 글자 폭(두 칸짜리 글자)으로 그리면 영문 위에서 두 배로 넓다.
    func blockRect(_ rect: NSRect) -> NSRect {
        var block = rect
        block.size.width = characterWidth(at: selectedRange().location)
        return block
    }

    // 줄 끝이나 글의 끝에서는 영문 한 글자 폭이다. 한글처럼 여러 코드로 된 글자는 한 글자로 잰다.
    func characterWidth(at index: Int) -> CGFloat {
        let fallback = ("a" as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: 15)]).width
        let text = string as NSString
        guard let layoutManager, let textContainer, index < text.length, text.character(at: index) != 10, text.character(at: index) != 13 else { return fallback }
        let glyphs = layoutManager.glyphRange(forCharacterRange: text.rangeOfComposedCharacterSequence(at: index), actualCharacterRange: nil)
        let width = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).width
        return width > 0 ? width : fallback
    }

    // 켜 둔 동안에는 다시 그리기, 커서 깜박임 자리, 커서로 굴리기를 미룬다. 셋 다 그때마다 보이는 글의 글자를 다시 놓기 때문이다.
    // endDeferredLayout이 미룬 것을 한 번에 한다.
    var defersLayout = false

    private var deferredScroll: NSRange?

    override func scrollRangeToVisible(_ range: NSRange) {
        if defersLayout {
            deferredScroll = range
            return
        }
        super.scrollRangeToVisible(range)
    }

    func endDeferredLayout() {
        defersLayout = false
        if let range = deferredScroll { super.scrollRangeToVisible(NSRange(location: min(range.location, (string as NSString).length), length: 0)) }
        deferredScroll = nil
        needsDisplay = true
        updateInsertionPointStateAndRestartTimer(true)
    }

    override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
        if defersLayout { return }
        super.updateInsertionPointStateAndRestartTimer(restartFlag)
    }

    override func setNeedsDisplay(_ invalidRect: NSRect, avoidAdditionalLayout flag: Bool) {
        var rect = invalidRect
        if vim?.state == .normal { rect.size.width += (font ?? .systemFont(ofSize: 15)).maximumAdvancement.width }
        if defersLayout { return }
        super.setNeedsDisplay(rect, avoidAdditionalLayout: flag)
    }
}

// 편집기를 담는 문서 뷰. 편집기 아래에 빈 공간을 둔다. 폭은 화면을 따르고, 높이는 편집기 높이에 빈 공간을 더한 만큼이다.
final class EditorDocumentView: NSView {
    unowned let editor: EditorView

    init(_ editor: EditorView) {
        self.editor = editor
        super.init(frame: editor.frame)
        autoresizingMask = .width
        // 편집기의 폭은 fit이 맞춘다. 자동으로 맞추게 두면 TextKit 1이 배치하는 도중 편집기 크기가 바뀌어 AppKit이 앱을 멈춘다.
        autoresizesSubviews = false
        editor.autoresizingMask = []
        addSubview(editor)
        editor.postsFrameChangedNotifications = true
    }

    required init?(coder: NSCoder) {
        fatalError("코드에서만 만든다")
    }

    override var isFlipped: Bool { true }

    @objc func resized() { fit() }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: editor)
        if let clip = superview as? NSClipView {
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: clip)
        }
        fit()
    }

    func fit() {
        guard let clip = superview as? NSClipView else { return }
        // 줄 번호 칸은 클립 뷰 위에 겹쳐 놓이고 그만큼 왼쪽 여백(contentInsets)을 둔다. 글은 그 오른쪽에 둔다.
        let insets = clip.contentInsets
        let width = max(0, clip.bounds.width - insets.left - insets.right)
        if editor.frame.origin != .zero { editor.setFrameOrigin(.zero) }
        if editor.frame.width != width { editor.setFrameSize(NSSize(width: width, height: editor.frame.height)) }
        // 글 속 그림은 편집기 높이의 80%까지 차지한다.
        (editor.layoutManager as? HidingLayoutManager)?.setViewportHeight(clip.bounds.height)
        let size = NSSize(width: width, height: max(editor.frame.height + editor.scrollRoomBelow, clip.bounds.height))
        if frame.size != size { setFrameSize(size) }
        // 여백이 바뀌면 클립 뷰가 왼쪽 여백만큼 앞으로 굴러 있어야 글이 줄 번호 칸 밑에 깔리지 않는다.
        let origin = clip.constrainBoundsRect(clip.bounds).origin
        if clip.bounds.origin != origin {
            clip.setBoundsOrigin(origin)
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    // 글 아래 빈 곳을 누르면 마지막 줄에 커서를 둔다.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        editor.backgroundColor.setFill()
        dirtyRect.fill()
    }
}

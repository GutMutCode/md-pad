import AppKit
import MdPadCore

// 편집기 안의 글 모양. Doom의 markdown-header-scaling, markdown-hide-markup, org-superstar, org-appear와 같고
// Windows의 MarkdownColorizer·MarkupHider와 같다. 화면에만 그리므로 파일, 실행 취소, Vim의 글자 세기는 그대로다.
// - 제목 크게: 1단계 1.4배, 2단계 1.2배, 나머지는 본문 크기. 크기가 여러 가지면 오히려 구분하기 어렵다.
// - 굵게는 굵은 글꼴, 기울임은 기울인 글꼴로 그린다. 겹치면 굵은 기울임이다.
// - 꾸밈 기호 숨기기: 커서가 없는 줄의 기호(MarkdownHighlight.marks)를 숨기고, 제목의 #은 단계 아이콘, 체크박스는 ☐ ☑로 그린다.
// - Vim 입력 모드에서는 커서 줄의 제목도 본문 크기로 보여 주어, 고치는 줄은 원래 글자 그대로 보인다.
enum EditorLook {
    struct Style: Hashable {
        var scale: CGFloat = 1
        var bold = false
        var italic = false
    }

    static func headingScale(_ kind: MarkdownHighlight.Kind) -> CGFloat {
        switch kind {
        case .heading1: 1.4
        case .heading2: 1.2
        default: 1
        }
    }

    // 글 전체를 글꼴 모양이 같은 구간으로 나눈다. 꾸밈이 없는 구간은 기본 모양이다.
    static func segments(_ spans: [MarkdownHighlight.Span], length: Int, scaleHeadings: Bool, rawLine: NSRange?) -> [(range: NSRange, style: Style)] {
        var events: [(at: Int, kind: MarkdownHighlight.Kind, delta: Int, scale: CGFloat)] = []
        for span in spans where NSMaxRange(span.range) <= length {
            var scale: CGFloat = 1
            if MarkdownHighlight.headingLevel(span.kind) != nil {
                guard scaleHeadings, rawLine.map({ NSIntersectionRange($0, span.range).length == 0 }) ?? true else { continue }
                scale = headingScale(span.kind)
                if scale == 1 { continue }
            } else if span.kind != .strong && span.kind != .emphasis {
                continue
            }
            events.append((span.range.location, span.kind, 1, scale))
            events.append((NSMaxRange(span.range), span.kind, -1, scale))
        }
        events.sort { $0.at < $1.at }

        var result: [(range: NSRange, style: Style)] = []
        var strong = 0, emphasis = 0
        var scales: [CGFloat: Int] = [:]
        var position = 0
        var i = 0
        while position < length || i < events.count {
            let next = i < events.count ? min(events[i].at, length) : length
            if next > position {
                var style = Style()
                style.bold = strong > 0
                style.italic = emphasis > 0
                style.scale = scales.filter { $0.value > 0 }.keys.max() ?? 1
                if let last = result.last, last.style == style, NSMaxRange(last.range) == position {
                    result[result.count - 1].range.length += next - position
                } else {
                    result.append((NSRange(location: position, length: next - position), style))
                }
                position = next
            }
            guard i < events.count else { break }
            while i < events.count && events[i].at == position {
                let event = events[i]
                switch event.kind {
                case .strong: strong += event.delta
                case .emphasis: emphasis += event.delta
                default: scales[event.scale, default: 0] += event.delta
                }
                i += 1
            }
            if i >= events.count && position >= length { break }
        }
        return result
    }
}

extension AppDelegate {
    static let headingSizeKey = "EditorHeadingSize"
    static let hideMarkupKey = "EditorHideMarkup"
    static let imagesKey = "EditorImages"

    @objc func toggleImages() {
        showImages.toggle()
        imagesMenuItem.state = showImages ? .on : .off
        UserDefaults.standard.set(showImages, forKey: AppDelegate.imagesKey)
        for pane in panes { applySyntax(pane) }
        notice(showImages ? "글 속 이미지를 그 자리에 그립니다." : "글 속 이미지를 글 그대로 보여 줍니다.")
    }

    // 문서에 적힌 이미지 주소가 가리키는 파일. 문서의 폴더를 기준으로 하고, /로 시작하면 링크처럼 작업 폴더를 기준으로 한다.
    func imageFile(_ document: OpenDocument?, _ target: String) -> String? {
        let folder = document?.path?.deletingLastPathComponent().path
        let fromRoot = folder != nil && target.hasPrefix("/")
        return MarkdownImages.filePath(target, documentFolder: folder, projectRoot: fromRoot ? scopeFor(folder!) : nil)
    }

    @objc func toggleHeadingSize() {
        setEditorLook(scaleHeadings: !scaleHeadings, hideMarkup: hideMarkup)
        UserDefaults.standard.set(scaleHeadings, forKey: AppDelegate.headingSizeKey)
        notice(scaleHeadings ? "제목을 크게 보여 줍니다." : "제목을 본문 크기로 보여 줍니다.")
    }

    @objc func toggleHideMarkup() {
        setEditorLook(scaleHeadings: scaleHeadings, hideMarkup: !hideMarkup)
        UserDefaults.standard.set(hideMarkup, forKey: AppDelegate.hideMarkupKey)
        notice(hideMarkup ? "커서가 없는 줄의 꾸밈 기호를 숨깁니다." : "꾸밈 기호를 모두 보여 줍니다.")
    }

    func setEditorLook(scaleHeadings: Bool, hideMarkup: Bool) {
        self.scaleHeadings = scaleHeadings
        self.hideMarkup = hideMarkup
        headingSizeMenuItem.state = scaleHeadings ? .on : .off
        hideMarkupMenuItem.state = hideMarkup ? .on : .off
        applySyntax()
    }

    // 마크다운 자리가 새로 칠해졌다. 꾸밈 기호와 글꼴 모양을 맞춘다.
    func applyLook(_ spans: [MarkdownHighlight.Span], _ pane: EditorPane) {
        guard let storage = pane.view.textStorage else { return }
        updateShownLine(pane)
        pane.layout.setMarks(hideMarkup ? MarkdownHighlight.marks(storage.string as NSString, spans) : [])
        let images = showImages && pane.document?.isImage != true ? MarkdownImages.find(storage.string as NSString, spans).compactMap { image in
            imageFile(pane.document, image.target).map { InlineImage(start: image.start, end: image.end, path: $0) }
        } : []
        pane.layout.setImages(images, hideMarkup: hideMarkup)
        applyLookFonts(storage, spans: spans, rawLine: pane.rawLine)
        if pane === focused { lookSpans = spans }
    }

    // 글자마다 있어야 할 글꼴과 지금 글꼴이 다른 곳만 바꾼다. 글을 고치면 글꼴은 글자를 따라 옮겨 가므로 바뀌는 곳은 고친 줄 근처뿐이다.
    // 글을 통째로 바꾸는 도중에(파일 다시 읽기) 커서가 옮겨져 불리면 lookSpans는 아직 옛 글의 것이다.
    // 새 글보다 긴 범위로 글꼴을 고치면 예외가 나므로 그때는 건너뛴다. 바꾼 뒤에 applyLook이 전체를 다시 맞춘다.
    func applyLookFonts() {
        guard let storage = view.textStorage, lookSpans.allSatisfy({ NSMaxRange($0.range) <= storage.length }) else { return }
        applyLookFonts(storage, spans: lookSpans, rawLine: focused.rawLine)
    }

    func applyLookFonts(_ storage: NSTextStorage, spans: [MarkdownHighlight.Span], rawLine: NSRange?) {
        guard storage.length > 0 else { return }
        let base = AppDelegate.writingFont(fontSize)
        if lookFonts[EditorLook.Style()]?.pointSize != base.pointSize { lookFonts = [EditorLook.Style(): base] }
        func font(_ style: EditorLook.Style) -> NSFont {
            if let made = lookFonts[style] { return made }
            let manager = NSFontManager.shared
            var made = style.scale == 1 ? base : manager.convert(base, toSize: base.pointSize * style.scale)
            if style.bold { made = manager.convert(made, toHaveTrait: .boldFontMask) }
            if style.italic { made = manager.convert(made, toHaveTrait: .italicFontMask) }
            lookFonts[style] = made
            return made
        }

        let segments = EditorLook.segments(spans, length: storage.length, scaleHeadings: scaleHeadings, rawLine: rawLine)
        var changes: [(NSRange, NSFont)] = []
        let text = storage.string as NSString
        var index = 0
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, run, _ in
            let current = value as? NSFont
            while index < segments.count && NSMaxRange(segments[index].range) <= run.location { index += 1 }
            var i = index
            while i < segments.count && segments[i].range.location < NSMaxRange(run) {
                let wanted = font(segments[i].style)
                if current != wanted {
                    let overlap = NSIntersectionRange(segments[i].range, run)
                    if overlap.length > 0 {
                        // 한자처럼 글꼴에 없는 글자는 시스템이 다른 글꼴로 바꿔 두었다. 크기가 맞으면 그대로 둔다.
                        // 글을 고칠 때마다 원래 글꼴로 되돌리면 이미 만든 글리프가 다른 글꼴로 그려져 엉뚱한 글자가 나온다.
                        let substituted = current?.pointSize == wanted.pointSize
                        for part in substituted ? AppDelegate.covered(text, overlap, by: wanted) : [overlap] { changes.append((part, wanted)) }
                    }
                }
                i += 1
            }
        }
        let symbols = symbolRunChanges(storage, spans: spans)
        guard !changes.isEmpty || !symbols.isEmpty else { return }
        storage.beginEditing()
        for (range, font) in changes {
            storage.addAttribute(.font, value: font, range: range)
            // 바꾼 글꼴에 없는 글자는 여기서 바로 대신할 글꼴을 정한다. 미뤄 두면 글리프와 글꼴이 어긋난 채 그려질 수 있다.
            storage.fixFontAttribute(in: range)
        }
        for (range, on) in symbols {
            if on { storage.addAttribute(AppDelegate.languageKey, value: "en", range: range) } else { storage.removeAttribute(AppDelegate.languageKey, range: range) }
        }
        storage.endEditing()
    }

    // range에서 font에 글리프가 있는 글자들의 구간. 짝 글자(서러게이트)는 앞 글자를 따른다.
    static func covered(_ text: NSString, _ range: NSRange, by font: NSFont) -> [NSRange] {
        var characters = [unichar](repeating: 0, count: range.length)
        text.getCharacters(&characters, range: range)
        var glyphs = [CGGlyph](repeating: 0, count: range.length)
        if CTFontGetGlyphsForCharacters(font, characters, &glyphs, range.length) { return [range] }
        var found: [NSRange] = []
        var start = -1
        for i in 0..<range.length {
            let low = i > 0 && UTF16.isTrailSurrogate(characters[i])
            let has = low ? start >= 0 : glyphs[i] != 0
            if has, start < 0 { start = i }
            if !has, start >= 0 {
                found.append(NSRange(location: range.location + start, length: i - start))
                start = -1
            }
        }
        if start >= 0 { found.append(NSRange(location: range.location + start, length: range.length - start)) }
        return found
    }

    static let languageKey = NSAttributedString.Key(kCTLanguageAttributeName as String)
    // 합자(->, => 등)가 되는 기호 묶음. 두 글자 이상 이어진 ASCII 기호다. Windows의 MarkdownColorizer.Symbols와 같다.
    static let symbolRun = try! NSRegularExpression(pattern: "[!#-&*+\\-./:-@\\\\^|~]{2,}")

    // 글자는 옆 글자의 문자 체계로 모양을 잡으므로, 한글 옆의 ->는 한글로 다뤄져 합자가 되지 않는다.
    // 앱에 넣은 Maple Mono NF KR은 한글 체계에 합자를 걸어 두지 않았다. 기호 묶음을 영문으로 잡게 언어를 정한다.
    // 숨기는 글(꾸밈 기호와 글 속 이미지)도 영문으로 잡아 앞 글과 따로 배치되게 한다. 앞 글과 한 묶음이면, 숨긴 글 안에서
    // 기호나 공백 뒤에 오는 한글은 배치할 때(NSATSTypesetter) 글리프와 폭을 되찾아 "[할 일](할일.md)"의 주소 자리가 비고 그림 옆에 틈이 생긴다.
    // 이미 정해 둔 곳은 그대로 두고 달라진 곳만 돌려준다(true는 정하기, false는 지우기).
    func symbolRunChanges(_ storage: NSTextStorage, spans: [MarkdownHighlight.Span]) -> [(NSRange, Bool)] {
        let all = NSRange(location: 0, length: storage.length)
        let text = storage.string as NSString
        let runs = NSMutableIndexSet()
        for match in AppDelegate.symbolRun.matches(in: storage.string, range: all) { runs.add(in: match.range) }
        if hideMarkup { for mark in MarkdownHighlight.marks(text, spans) where mark.end <= text.length { runs.add(in: NSRange(location: mark.start, length: mark.end - mark.start)) } }
        if showImages { for image in MarkdownImages.find(text, spans) { runs.add(in: NSRange(location: image.start, length: image.end - image.start)) } }
        var wanted: [NSRange] = []
        runs.enumerateRanges(options: []) { range, _ in wanted.append(range) }
        var have: [NSRange] = []
        storage.enumerateAttribute(AppDelegate.languageKey, in: all) { value, range, _ in
            if value != nil { have.append(range) }
        }
        let wantedSet = Set(wanted.map { [$0.location, $0.length] })
        let haveSet = Set(have.map { [$0.location, $0.length] })
        return have.filter { !wantedSet.contains([$0.location, $0.length]) }.map { ($0, false) }
            + wanted.filter { !haveSet.contains([$0.location, $0.length]) }.map { ($0, true) }
    }

    // 꾸밈 기호를 보여 줄 줄(커서 줄)과 제목을 본문 크기로 둘 줄(Vim 입력 모드의 커서 줄)을 맞춘다.
    // 마우스를 누르는 동안에는 바꾸지 않는다. 누르자마자 기호가 나타나면 글이 밀려 놓기 전에 선택이 생긴다.
    func updateShownLine(_ pane: EditorPane? = nil) {
        let pane = pane ?? focused!
        guard let storage = pane.view.textStorage else { return }
        if NSEvent.pressedMouseButtons & 1 != 0 { return }
        let caret = min(pane.view.selectedRange().location, storage.length)
        let line = (storage.string as NSString).lineRange(for: NSRange(location: caret, length: 0))
        if line != pane.layout.shownLine {
            pane.layout.showLine(line)
            // 기호나 그림이 나타나 글이 밀렸다. 커서를 밀린 글자 위에 다시 그린다.
            if pane.layout.changesWithShownLine { pane.view.remeasureCaret(line) }
        }

        // 입력 모드는 지금 칸에만 있다.
        let raw = pane === focused && pane.view.vim?.state == .insert ? line : nil
        if raw != pane.rawLine {
            pane.rawLine = raw
            if scaleHeadings && pane === focused { applyLookFonts() }
        }
    }
}

import AppKit
import Carbon.HIToolbox
import ImageIO
import MdPadCore

// 명세로 확인할 수 없는 부분을 실제 NSTextView에서 확인한다: 숨긴 줄의 배치, 입력기 경로, 물리 키, 실행 취소. 포커스를 가져가지 않는다.
final class SelfTest {
    unowned let app: AppDelegate
    var passed = 0
    var failed = 0

    init(_ app: AppDelegate) {
        self.app = app
    }

    var view: EditorView { app.view }
    var editor: EditorBuffer { app.editor }
    var layout: HidingLayoutManager { app.layout }

    func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () -> String = "") {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("FAIL \(name) \(detail())")
        }
    }

    func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    }

    func keyEvent(_ keyCode: Int, _ characters: String, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: app.window.windowNumber, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode))!
    }

    func press(_ keyCode: Int, characters: String, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: app.window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: UInt16(keyCode)
        )!
        view.keyDown(with: event)
        settle()
    }

    func lineTop(_ index: Int) -> CGFloat {
        layout.ensureLayout(for: view.textContainer!)
        return layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: index), effectiveRange: nil).minY
    }

    // 화면에 높이를 가진 줄의 글과 위치. 숨긴 글리프는 다음 글리프로 연결되므로 글자 위치로는 물을 수 없다.
    func visibleLines() -> [(text: String, top: CGFloat, height: CGFloat)] {
        layout.ensureLayout(for: view.textContainer!)
        let text = editor.store.text
        var lines: [(String, CGFloat, CGFloat)] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, glyphs, _ in
            guard rect.height > 0 else { return }

            let chars = self.layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let shown = (chars.location..<NSMaxRange(chars)).filter { !self.layout.isHidden($0) }
            let body = shown.map { text.substring(with: NSRange(location: $0, length: 1)) }.joined()
            lines.append((body.trimmingCharacters(in: .newlines), rect.minY, rect.height))
        }
        return lines
    }

    // 보이는 줄이 사이 빈틈 없이 차례대로 붙어 있다. 제목은 크게 그리므로 줄마다 높이가 다를 수 있다.
    func checkLines(_ name: String, _ expected: [String]) {
        let lines = visibleLines()
        check("\(name) 보이는 줄", lines.map(\.text) == expected, "\(lines.map(\.text))")
        var top: CGFloat = 0
        for (n, line) in lines.enumerated() {
            if abs(line.top - top) > 0.5 { check("\(name) \(n)번째 줄의 위치", false, "\(line.top), 앞 줄 끝 \(top)") }
            top = line.top + line.height
        }
    }

    // 글꼴에 없는 글자(한자)는 시스템이 다른 글꼴로 바꿔 둔다. 글을 고쳐도 그 글꼴이 남아야 글자가 깨지지 않는다.
    func substitutedFonts() {
        let base = AppDelegate.writingFont(app.fontSize)
        func name(_ index: Int) -> String { (view.textStorage!.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.fontName ?? "nil" }
        app.load("天命之謂性\n\n率性之謂道\n")
        view.vim?.enterNormal()
        layout.ensureLayout(for: view.textContainer!)
        let before = name(0)
        guard before != base.fontName else { return }   // 한자를 대신 그릴 글꼴이 없는 환경
        editor.select(4)
        press(kVK_ANSI_A, characters: "a")
        view.insertText(" 하늘 abc", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
        check("한자 뒤에 글을 써도 한자의 글꼴은 그대로", name(0) == before && name(4) == before && name(16) == before, "\(name(0)) \(name(4)) \(name(16))")
        check("새로 쓴 한글과 영문은 본문 글꼴", name(6) == base.fontName && name(9) == base.fontName, "\(name(6)) \(name(9))")
        press(kVK_Escape, characters: "\u{1b}")
        // 한자 줄을 제목으로 만들면 크기가 바뀐다. 이때도 한자는 대신할 글꼴로 남는다.
        editor.select(0)
        press(kVK_ANSI_I, characters: "I", flags: .shift)
        view.insertText("# ", replacementRange: NSRange(location: NSNotFound, length: 0))
        press(kVK_Escape, characters: "\u{1b}")
        editor.select(editor.text.length - 1)
        app.updateShownLine()
        settle()
        let heading = view.textStorage!.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        check("제목이 된 한자도 대신할 글꼴", heading?.fontName == before && (heading?.pointSize ?? 0) > base.pointSize, "\(String(describing: heading))")
    }

    func run() -> Bool {
        if app.lineNumbers.isShown { app.setLineNumbers(number: false, relative: false) }
        if app.themeID != Theme.defaultID { app.setTheme(Theme.defaultID) }
        setbuf(stdout, nil)
        fonts()
        hiding()
        editorLook()
        substitutedFonts()
        inlineImages()
        largeFolds()
        narrowing()
        composition()
        normalKeysInHangul()
        undo()
        fontSize()
        sessionRestore()
        dashboard()
        themes()
        blockCursor()
        format()
        pairs()
        screenLines()
        lineNumbers()
        findBar()
        commandLine()
        pickers()
        documents()
        panes()
        quickNotes()
        templatesAndBridge()
        writingFeatures()
        fileWatch()
        gitSync()
        sidebar()
        sidebarLongNames()
        zenAndRecovery()
        keys()
        print("\(passed) passed, \(failed) failed")
        return failed == 0
    }

    // 글 속 이미지와 이미지 파일 열기. Windows ui-features 14와 같은 것을 본다.
    func inlineImages() {
        if !app.scaleHeadings || !app.hideMarkup { app.setEditorLook(scaleHeadings: true, hideMarkup: true) }
        if !app.showImages { app.toggleImages() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-images-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // 가로 200점, 세로 100점의 그림.
        let png = folder.appendingPathComponent("사진.png")
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let destination = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)

        let text = "첫 줄\n![사진](사진.png)\n앞 ![사진](사진.png) 뒤\n![없음](없는.png)\n끝"
        let note = folder.appendingPathComponent("노트.md")
        try? text.write(to: note, atomically: true, encoding: .utf8)
        view.vim?.enterNormal()
        app.open(note)
        editor.select(0)
        app.updateShownLine()
        check("그림을 읽음", waitUntil { ImageCache.get(png.path) != nil })
        settle()

        let ns = text as NSString
        let alone = ns.range(of: "![사진](사진.png)").location
        let sentence = ns.range(of: "앞 ").location
        let inside = sentence + 2
        let insideEnd = NSMaxRange(ns.range(of: "![사진](사진.png)", range: NSRange(location: inside, length: ns.length - inside)))
        let missing = ns.range(of: "![없음]").location
        func glyph(_ index: Int) -> Int {
            layout.ensureLayout(for: view.textContainer!)
            return layout.glyphIndexForCharacter(at: index)
        }
        func height(_ index: Int) -> CGFloat { layout.lineFragmentRect(forGlyphAt: glyph(index), effectiveRange: nil).height }
        func property(_ index: Int) -> NSLayoutManager.GlyphProperty { layout.propertyForGlyph(at: glyph(index)) }
        func x(_ index: Int) -> CGFloat { layout.location(forGlyphAt: glyph(index)).x }
        func baseline(_ index: Int) -> CGFloat { layout.location(forGlyphAt: glyph(index)).y }
        let normal = height(0)
        // 화면에 그린 것을 읽어 그 점이 그림의 색(빨강)인가 본다.
        func red(_ target: NSView, _ point: NSPoint) -> Bool {
            guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return false }
            target.cacheDisplay(in: target.bounds, to: rep)
            let x = Int(point.x * CGFloat(rep.pixelsWide) / target.bounds.width)
            let y = Int((target.isFlipped ? point.y : target.bounds.height - point.y) * CGFloat(rep.pixelsHigh) / target.bounds.height)
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
            // 화면의 색 공간으로 바뀌어 (0.8, 0.2, 0.2)가 조금 밝게 나온다. 빨강이 뚜렷이 큰가로 본다.
            return color.redComponent > 0.6 && color.redComponent - color.greenComponent > 0.3 && color.redComponent - color.blueComponent > 0.3
        }
        // 글 대신 그린 그림의 가운데. 밑이 글의 기준선에서 틈만큼 위에 있다.
        func inlineCenter(_ index: Int) -> NSPoint {
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph(index), effectiveRange: nil)
            let origin = view.textContainerOrigin
            return NSPoint(x: origin.x + fragment.minX + x(index) + 100, y: origin.y + fragment.minY + baseline(index) - HidingLayoutManager.picturePad - 50)
        }
        // 줄 맨 앞에 늘어놓은 그림의 가운데.
        func topCenter(_ index: Int) -> NSPoint {
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph(index), effectiveRange: nil)
            let origin = view.textContainerOrigin
            return NSPoint(x: origin.x + fragment.minX + view.textContainer!.lineFragmentPadding + 100, y: origin.y + fragment.minY + HidingLayoutManager.picturePad + 50)
        }

        check("그림만 있는 줄은 그림만큼 높음", height(alone) >= 108 && height(alone) < 108 + normal, "\(height(alone)), 보통 \(normal)")
        check("그림의 글은 숨기고 첫 글자가 그림 자리", property(alone).contains(.controlCharacter)
            && (alone + 1..<NSMaxRange(ns.range(of: "![사진](사진.png)"))).allSatisfy { property($0).contains(.null) })
        check("문장 속 그림은 그림 폭만큼 자리를 차지", abs(x(insideEnd) - x(inside) - 200) < 1, "\(x(insideEnd) - x(inside))")
        check("문장의 글은 그림 밑에 맞춤", baseline(sentence) >= 108, "\(baseline(sentence))")
        check("없는 그림은 글 그대로", abs(height(missing) - normal) < 0.5 && property(missing) == [])
        check("그림을 그 자리에 그림", red(view, inlineCenter(alone)) && red(view, inlineCenter(inside)))

        // 커서가 들어온 줄은 그림을 줄 맨 앞에 두고 원래 글을 그 아래에 보여 준다.
        editor.select(alone + 2)
        app.updateShownLine()
        settle()
        check("커서 줄은 글을 보여 줌", property(alone) == [] && property(alone + 1) == [])
        check("커서 줄의 글은 그림 아래", baseline(alone) > 108 && height(alone) > 108 + normal * 0.9, "\(baseline(alone)) \(height(alone))")
        check("커서 줄의 그림은 줄 맨 앞에 그림", red(view, topCenter(alone)))
        let tall = NSRect(x: 0, y: 0, width: 2, height: height(alone))
        check("커서는 글자 높이로 그림", view.textHeight(tall).height < normal * 1.1 && view.textHeight(tall).maxY == tall.maxY, "\(view.textHeight(tall))")
        check("보통 줄의 커서는 그대로", view.textHeight(NSRect(x: 0, y: 0, width: 2, height: normal)).height == normal)

        // 꾸밈 기호를 숨기지 않으면 모든 줄이 글을 보여 준다.
        app.setEditorLook(scaleHeadings: true, hideMarkup: false)
        check("기호를 숨기지 않으면 그림 아래에 글", property(inside) == [] && baseline(sentence) > 108 && height(sentence) > 108 + normal * 0.9)
        app.setEditorLook(scaleHeadings: true, hideMarkup: true)

        // Space t i로 끄고 켠다. 다음 실행에도 기억한다.
        press(kVK_Space, characters: " ")
        press(kVK_ANSI_T, characters: "t")
        press(kVK_ANSI_I, characters: "i")
        check("Space t i는 그림을 끔", !app.showImages && app.imagesMenuItem.state == .off && UserDefaults.standard.object(forKey: AppDelegate.imagesKey) as? Bool == false)
        check("끄면 줄이 보통 높이", abs(height(alone) - normal) < 0.5 && abs(height(inside) - normal) < 0.5, "\(height(alone))")
        check("끄면 그림을 그리지 않음", !red(view, topCenter(alone)) && !red(view, topCenter(inside)))
        app.toggleImages()
        check("다시 켬", app.showImages && height(inside) >= 108)

        // 그림 파일을 열면 칸에 그림과 크기를 보여 주고, 글을 쳐도 그림 파일은 그대로다.
        let original = try? Data(contentsOf: png)
        app.open(png)
        check("그림 파일은 그림 문서로 엶", app.current.isImage && !app.focused.cover.isHidden && app.current.name == "사진.png")
        check("그림의 크기를 보여 줌", waitUntil { app.focused.cover.note.stringValue == "200 × 100" }, app.focused.cover.note.stringValue)
        let cover = app.focused.cover
        cover.layoutSubtreeIfNeeded()
        check("칸에 그림을 그림", red(cover, NSPoint(x: cover.imageView.frame.midX, y: cover.imageView.frame.midY)))
        check("그림 문서는 고칠 수 없음", !view.isEditable && editor.readOnly)
        press(kVK_ANSI_I, characters: "i")
        view.insertText("글", replacementRange: NSRange(location: NSNotFound, length: 0))
        press(kVK_Escape, characters: "\u{1b}")
        press(kVK_ANSI_P, characters: "p")
        check("그림 문서에는 글이 들어가지 않음", editor.store.text.length == 0 && !app.current.isDirty, editor.store.text as String)
        _ = app.save(app.current)
        check("저장해도 그림 파일은 그대로", (try? Data(contentsOf: png)) == original)
        check("저장하지 않는다고 알림", waitUntil { app.status.stringValue == "이미지는 저장하지 않습니다." }, app.status.stringValue)
        let image = app.current!

        // 글 문서로 돌아오면 그림을 걷고 다시 고칠 수 있다.
        app.open(note)
        check("글 문서로 가면 그림을 걷음", app.focused.cover.isHidden && view.isEditable && !editor.readOnly)
        app.removeDocument(image)
        app.removeDocument(app.current)
    }

    // 서식 명령과 Option 키. 한글 입력 상태에서도 물리 키로 받는다.
    func format() {
        app.load("- a\n- b")
        view.vim?.enterNormal()
        press(kVK_Return, characters: "\r", flags: .option)
        check("Option+Return은 아래에 새 항목", editor.store.text as String == "- a\n- \n- b", editor.store.text as String)
        check("새 항목에서는 입력 모드", view.vim?.state == .insert)
        check("커서는 새 항목의 공백 뒤", view.selectedRange().location == 6, "\(view.selectedRange())")
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        check("새 항목에 쓴 글은 공백 뒤에 들어감", editor.store.text as String == "- a\n- x\n- b", editor.store.text as String)
        press(kVK_Escape, characters: "\u{1b}")

        app.load("- a\n- b")
        view.vim?.enterNormal()
        press(kVK_ANSI_J, characters: "∆", flags: .option)
        check("Option+J는 항목을 아래로", editor.store.text as String == "- b\n- a", editor.store.text as String)
        check("옮긴 뒤에는 Normal 모드", view.vim?.state == .normal)
        press(kVK_ANSI_L, characters: "¬", flags: .option)
        check("Option+L은 단계 내리기", editor.store.text as String == "- b\n  - a", editor.store.text as String)

        // 메뉴(⌘↩)로 추가해도 같다. 빈 글에서는 새 제목 "# " 뒤에 쓴다.
        app.load("- a")
        view.vim?.enterNormal()
        app.addSibling()
        view.insertText("b", replacementRange: NSRange(location: NSNotFound, length: 0))
        check("⌘↩로 만든 항목에 쓴 글", editor.store.text as String == "- a\n- b", editor.store.text as String)
        app.load("")
        view.vim?.enterNormal()
        app.toggleHeading()
        view.insertText("제목", replacementRange: NSRange(location: NSNotFound, length: 0))
        check("빈 줄을 제목으로 바꾸고 쓴 글", editor.store.text as String == "# 제목", editor.store.text as String)
        press(kVK_Escape, characters: "\u{1b}")

        app.load("word")
        view.setSelectedRange(NSRange(location: 0, length: 4))
        app.bold()
        check("굵게", editor.store.text as String == "**word**", editor.store.text as String)
        check("고른 글을 굵게 한 뒤에는 고른 채로 둠", view.vim?.state == .visual && editor.selectedText == "word")
    }

    // 긴 문서는 끝까지 굴러가고, zt zz zb는 커서 줄을 화면 맨 위·가운데·맨 아래로 굴린다. 커서는 그대로다.
    func screenLines() {
        app.load((0..<300).map { "줄 \($0)" }.joined(separator: "\n"))
        view.vim?.enterNormal()
        let scroll = view.enclosingScrollView!
        press(kVK_ANSI_G, characters: "G", flags: .shift)
        let lastLine = lineTop(editor.text.length - 1) + view.textContainerOrigin.y
        check("G로 문서 끝이 보임", scroll.contentView.bounds.contains(NSPoint(x: 20, y: lastLine + 2)) && view.frame.height > 7000, "\(scroll.contentView.bounds) \(lastLine)")

        let target = (editor.text as NSString).range(of: "줄 150").location + 2
        editor.select(target)
        view.vim?.syncFromEditor()
        let line = app.layout.lineFragmentRect(forGlyphAt: app.layout.glyphIndexForCharacter(at: target), effectiveRange: nil)
        let visible = scroll.contentView.bounds.height
        for (key, code, place) in [("t", kVK_ANSI_T, 0.0), ("z", kVK_ANSI_Z, 0.5), ("b", kVK_ANSI_B, 1.0)] {
            press(kVK_ANSI_Z, characters: "z")
            press(code, characters: key)
            let top = line.minY + view.textContainerOrigin.y - scroll.contentView.bounds.minY
            let expected = CGFloat(place) * (visible - line.height)
            check("z\(key)", abs(top - expected) < 2 && editor.selectionStart == target, "top \(top), expected \(expected)")
        }

        // 마지막 줄 아래에 빈 공간이 있어 문서 끝 가까이에서도 커서 줄이 맨 위로 온다.
        func zt(_ at: Int, _ name: String) {
            editor.select(at)
            view.vim?.syncFromEditor()
            press(kVK_ANSI_Z, characters: "z")
            press(kVK_ANSI_T, characters: "t")
            let top = lineTop(at) + view.textContainerOrigin.y - scroll.contentView.bounds.minY
            check(name, abs(top) < 2, "top \(top)")
        }
        zt((editor.text as NSString).range(of: "줄 298").location, "문서 끝 가까이의 zt도 맨 위로")
        zt((editor.text as NSString).range(of: "줄 299").location, "마지막 줄의 zt도 맨 위로")

        // 접어서 짧아진 문서의 끝 가까운 제목에서도 맨 위로 온다.
        app.load((0..<40).map { "## 제목 \($0)\n\n" + (0..<20).map { "본문 \($0)" }.joined(separator: "\n") }.joined(separator: "\n\n"))
        view.vim?.enterNormal()
        editor.folds.closeAll()
        zt((editor.text as NSString).range(of: "## 제목 36").location, "접힌 문서 끝 가까운 제목의 zt도 맨 위로")
        editor.folds.openAll()

        // 거의 다 접어 글이 한 줄뿐이어도 그 줄을 맨 위에 올리는 데까지만 굴러간다.
        app.load("# 제목\n\n" + (0..<200).map { "본문 \($0)" }.joined(separator: "\n") + "\n")
        view.vim?.enterNormal()
        editor.folds.closeAll()
        settle()
        let clipHeight = scroll.contentView.bounds.height
        let onlyLine = lineTop(0) + view.textContainerOrigin.y
        // 글 끝 줄바꿈 뒤의 빈 줄 한 칸까지는 굴러간다.
        let oneLine = (app.layout.defaultLineHeight(for: view.font!) * 1.2).rounded(.up)
        check("다 접은 글은 남은 줄을 맨 위에 올리는 데까지만 굴러감", view.scrollableHeight - clipHeight <= onlyLine + oneLine + 1,
              "굴릴 수 있는 곳 \(view.scrollableHeight - clipHeight), 남은 줄 \(onlyLine), 편집기 높이 \(view.frame.height)")

        // 글 아래 빈 곳을 누르면 마지막으로 보이는 줄에 커서를 둔다. Normal 모드의 커서는 줄 끝을 넘지 않으므로 `# 제목`의 마지막 글자다.
        let documentView = scroll.documentView!
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: documentView.convert(NSPoint(x: 40, y: view.frame.height + 200), to: nil),
                                       modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 1)!
        documentView.mouseDown(with: event)
        check("빈 곳을 누르면 마지막으로 보이는 줄에 커서", editor.selectionStart == 3, "\(editor.selectionStart)")
        editor.folds.openAll()
    }

    // 짝 글자는 실제 편집기의 입력과 Backspace에서도 같다(사례는 spec/typing/pairs.json).
    func pairs() {
        let typing = NSRange(location: NSNotFound, length: 0)
        app.load("")
        view.vim?.enterNormal()
        press(kVK_ANSI_I, characters: "i")
        view.insertText("(", replacementRange: typing)
        check("(를 치면 )를 붙임", editor.store.text as String == "()" && view.selectedRange().location == 1, editor.store.text as String)
        view.deleteBackward(nil)
        check("빈 괄호는 Backspace로 함께 지움", editor.store.text as String == "", editor.store.text as String)
        for c in ["\"", "a", "\""] { view.insertText(c, replacementRange: typing) }
        check("닫는 따옴표를 치면 건너뜀", editor.store.text as String == "\"a\"" && view.selectedRange().location == 3, editor.store.text as String)
        press(kVK_Escape, characters: "\u{1b}")
    }

    // Vim의 : 와 / 명령 줄.
    func commandLine() {
        app.load("a\nb\nc\nneedle")
        view.vim?.enterNormal()
        press(kVK_ANSI_Semicolon, characters: ":", flags: .shift)
        check(": 는 명령 줄을 엶", !app.commandRow.isHidden && app.commandLabel.stringValue == ":")
        app.commandField.stringValue = "3"
        let editorField = app.commandField.currentEditor() as? NSTextView ?? NSTextView()
        _ = app.control(app.commandField, textView: editorField, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check("명령 줄을 닫음", app.commandRow.isHidden)
        check(":3 은 셋째 줄로", editor.selectionStart == 4, "\(editor.selectionStart)")

        // 한글 입력 상태여도 : 명령은 영문으로 받는다. ㅈ 자리의 키는 w다.
        press(kVK_ANSI_Semicolon, characters: ":", flags: .shift)
        for (code, typed) in [(kVK_ANSI_W, "ㅈ"), (kVK_ANSI_Q, "ㅂ")] { _ = app.handleCommandLineKey(keyEvent(code, typed)) }
        check("한글 상태의 :ㅈㅂ은 :wq", app.commandField.stringValue == "wq", app.commandField.stringValue)
        check("Return은 입력기 대신 명령 줄이 받음", !app.handleCommandLineKey(keyEvent(kVK_Return, "\r")))
        _ = app.control(app.commandField, textView: editorField, doCommandBy: #selector(NSResponder.cancelOperation(_:)))

        press(kVK_ANSI_Slash, characters: "/")
        check("/ 찾기는 한글을 그대로 받음", !app.handleCommandLineKey(keyEvent(kVK_ANSI_W, "ㅈ")))
        _ = app.control(app.commandField, textView: editorField, doCommandBy: #selector(NSResponder.cancelOperation(_:)))

        press(kVK_ANSI_Slash, characters: "/")
        check("/ 는 찾기 줄을 엶", !app.commandRow.isHidden && app.commandLabel.stringValue == "/")
        app.commandField.stringValue = "needle"
        app.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: app.commandField))
        check("입력하는 대로 찾은 곳을 표시", editor.highlighted == "needle")
        _ = app.control(app.commandField, textView: editorField, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check("Return이면 찾은 곳으로", editor.selectionStart == 6, "\(editor.selectionStart)")

        press(kVK_ANSI_Slash, characters: "/")
        _ = app.control(app.commandField, textView: editorField, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        check("Esc는 명령 줄을 닫음", app.commandRow.isHidden && window.firstResponder === view)
    }

    var window: NSWindow { app.window }

    func type(_ text: String) {
        app.picker.input.stringValue = text
        app.picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: app.picker.input))
    }

    func waitUntil(_ condition: () -> Bool) -> Bool {
        let limit = Date().addingTimeInterval(5)
        while !condition() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return condition()
    }

    // 메뉴의 키를 표에 적은 대로 쓴다. ⌃⌥⇧⌘ 순서는 macOS 메뉴와 같다.
    func menuKey(_ item: NSMenuItem) -> String? {
        let key = item.keyEquivalent
        if key.isEmpty { return nil }
        var text = ""
        let flags = item.keyEquivalentModifierMask
        // macOS 15는 전체 화면 키 ⌃⌘F를 fn F(지구본 F)로 바꿔 두기도 한다.
        if flags == .function && key == "f" { return "⌃⌘F" }
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        let names: [String: String] = ["\r": "↩", "\t": "Tab", String(UnicodeScalar(NSLeftArrowFunctionKey)!): "←", String(UnicodeScalar(NSRightArrowFunctionKey)!): "→", String(UnicodeScalar(NSUpArrowFunctionKey)!): "↑", String(UnicodeScalar(NSDownArrowFunctionKey)!): "↓", String(UnicodeScalar(NSF1FunctionKey)!): "F1"]
        return text + (names[key] ?? key.uppercased())
    }

    // 단축키 찾기와 다음 키 안내.
    func keys() {
        // 메뉴에 묶은 키는 모두 표에 있고, 표의 키는 모두 어딘가에 묶여 있다.
        // 시스템이 메뉴에 더하는 항목(이모지, 받아쓰기 등)은 뺀다.
        let commands = Set(KeyGuide.entries.compactMap(\.command))
        let ours = (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }.filter { $0.action.map { commands.contains(NSStringFromSelector($0)) } ?? false }
        let bound = Set(ours.compactMap(menuKey))
        let listed = Set(KeyGuide.entries.filter { $0.place == .editor }.flatMap(\.alwaysKeys))
        check("메뉴의 키는 모두 표에 있음", bound.subtracting(listed).sorted().joined(separator: " ") == "", bound.subtracting(listed).sorted().joined(separator: " "))
        // 메뉴가 아니라 편집기가 받는 키: Option+글자와 Option+Return, Tab.
        let handled: Set = ["⌥H", "⌥L", "⌥⇧H", "⌥⇧L", "⌥K", "⌥J", "⌥⇧K", "⌥⇧J", "⌥↩", "Tab", "⇧Tab"]
        check("표의 키는 모두 묶여 있음", listed.subtracting(bound).subtracting(handled).sorted().joined(separator: " ") == "", listed.subtracting(bound).subtracting(handled).sorted().joined(separator: " "))
        window.makeFirstResponder(view)
        // 실행 취소는 창이, 잘라내기·복사는 편집기가 받는다.
        let responders: [NSObject] = [app, view, window, NSApp]
        let missing = KeyGuide.entries.compactMap(\.command).filter { command in !responders.contains { $0.responds(to: Selector(command)) } }
        check("표의 명령은 모두 앱에 있음", missing.isEmpty, missing.joined(separator: " "))

        app.load("word\n둘째 줄")
        view.vim?.enterNormal()
        app.openKeySearch()
        check("단축키 찾기 창", app.picker.isOpen && app.picker.title.stringValue == KeyGuide.searchTitle)
        type("줄 지우기")
        app.picker.acceptSelected()
        check("Vim 키를 실행", editor.store.text as String == "둘째 줄", editor.store.text as String)

        editor.select(0, 2)
        app.openKeySearch()
        type("굵게")
        app.picker.acceptSelected()
        check("명령을 실행", (editor.store.text as String).hasPrefix("**둘째**"), editor.store.text as String)

        app.openKeySearch()
        type("문서 전체에서 바꾸기")
        app.picker.acceptSelected()
        check(": 명령은 입력 줄에 넣음", !app.commandRow.isHidden && app.commandField.stringValue == "%s/")
        app.cancelCommandLine()

        // 키를 누르다 멈추면 다음 키를 알려 준다.
        view.vim?.enterNormal()
        press(kVK_Space, characters: " ")
        check("바로는 안내하지 않음", app.keyHint.isHidden)
        check("잠시 뒤 안내", waitUntil { !app.keyHint.isHidden })
        check("안내의 제목", app.keyHint.title.stringValue.hasPrefix("Space  명령"), app.keyHint.title.stringValue)
        check("안내의 키", app.keyHint.shownHints.contains { $0.label == "파일 사이드바" })
        press(kVK_ANSI_S, characters: "s")
        check("다음 단계는 바로 보여 줌", app.keyHint.title.stringValue.hasPrefix("Space s"))
        // 앞 안내(Space)의 글자가 남아 겹치지 않는다. 칸마다 키와 할 일 두 글자다.
        check("앞 안내의 글자가 남지 않음", app.keyHint.grid.subviews.count == app.keyHint.shownHints.count * 2,
              "\(app.keyHint.grid.subviews.count) / \(app.keyHint.shownHints.count * 2)")
        press(kVK_Escape, characters: "\u{1b}")
        check("Esc로 닫음", app.keyHint.isHidden)

        // 화면을 그림으로 남긴다. 다음 키 안내가 어떻게 보이는지 볼 때 쓴다.
        if let folder = ProcessInfo.processInfo.environment["MDPAD_SNAPSHOT_DIR"] {
            window.setContentSize(NSSize(width: 900, height: 640))
            press(kVK_ANSI_D, characters: "d")
            _ = waitUntil { !app.keyHint.isHidden }
            settle()
            let content = window.contentView!
            if let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("hint-d.png"))
            }
            press(kVK_Escape, characters: "\u{1b}")
        }
    }

    // 집중 모드와 자동 복구.
    func zenAndRecovery() {
        app.load("# 집중\n글")
        app.toggleZen(fullscreen: false)
        check("집중 모드는 글을 가운데에", app.isZen && view.textContainerInset.height == 32)
        app.toggleZen(fullscreen: false)
        check("집중 모드를 나가면 돌아옴", !app.isZen && view.textContainerInset.height == 12)

        // 저장하지 않은 글은 복사본으로 남고, 주인이 없어지면 다음 실행에서 살린다.
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        // 앞선 검사에서 고친 문서는 이미 복사본을 잠가 두었으므로 새 문서에서 시작한다.
        let used = app.current!
        app.showDocument(app.makeDocument())
        app.removeDocument(used)
        try? FileManager.default.removeItem(at: AppDelegate.recoveryFolder)
        editor.replace(0, 0, "살릴 글")
        app.saveRecoveryCopy(app.current)
        let store = app.recovery(app.current)
        store.flush()
        let copies = ((try? FileManager.default.contentsOfDirectory(atPath: AppDelegate.recoveryFolder.path)) ?? []).filter { $0.hasSuffix(".md") }
        check("저장하지 않은 글의 복사본", copies.count == 1, "\(copies)")
        check("살아 있는 창의 복사본은 복구하지 않음", RecoveryStore.findOrphans(AppDelegate.recoveryFolder).isEmpty)

        // 창이 꺼진 것처럼 잠금을 푼다.
        store.dispose()
        app.recoveries[ObjectIdentifier(app.current)] = nil
        app.current.savedText = app.current.text
        let orphans = RecoveryStore.findOrphans(AppDelegate.recoveryFolder)
        check("꺼진 창의 복사본을 찾음", orphans.count == 1 && orphans.first?.text == "살릴 글")
        if let orphan = orphans.first { app.restoreDocument(orphan) }
        check("복구한 글은 저장하지 않은 문서", app.current.text == "살릴 글" && app.current.isDirty && app.current.path == nil)
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: AppDelegate.recoveryFolder.path)) ?? []).filter { $0.hasSuffix(".md") }
        check("옛 복사본은 새 복사본으로 바뀜", left.count == 1, "\(left)")
        app.current.savedText = app.current.text
        app.clearRecovery(app.current)
    }

    // 사이드바보다 긴 이름은 한 줄에서 …로 자른다. 예전에는 둘째 줄로 넘어가 줄 높이 밖으로 잘려, 이름이 아예 보이지 않기도 했다.
    func sidebarLongNames() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-long-\(UUID().uuidString)").standardizedFileURL
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let names = ["very_long_english_file_name_without_spaces_for_the_sidebar.md", "아주 길게 늘어진 파일 이름입니다 회의록 정리본 최종.md", "가.md"]
        for name in names { try? "글".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        app.closeSidebar()
        app.open(folder.appendingPathComponent("가.md"))
        app.openSidebar()
        app.mainSplit.setPosition(220, ofDividerAt: 0)
        settle()
        let pane = app.sidebarPane
        for (row, item) in pane.sidebar.tree.items.enumerated() where names.dropLast().contains(item.name) {
            for selected in [false, true] {
                pane.sidebar.tree.select(selected ? row : 0)
                pane.sync()
                settle()
                guard let view = pane.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarRowView else {
                    check("긴 이름 줄이 그려짐", false, item.name)
                    continue
                }
                let label = view.label
                let needed = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: 1000)).height
                check("긴 이름은 한 줄로 자름(\(selected ? "고른 줄" : "다른 줄"))", label.intrinsicContentSize.width > label.frame.width && needed <= label.frame.height + 0.5,
                      "\(item.name): 필요한 높이 \(needed), 줄 높이 \(label.frame.height)")
            }
        }
        app.closeSidebar()
    }

    // 파일 사이드바.
    func sidebar() {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../tests/fixtures").standardized
        let pane = app.sidebarPane
        app.open(fixtures.appendingPathComponent("sample.md"))
        app.openSidebar()
        check("사이드바가 열림", app.isSidebarOpen && window.firstResponder === pane.table)
        check("지금 문서를 찾아 고름", pane.sidebar.tree.selectedItem?.name == "sample.md" && pane.sidebar.tree.selectedItem?.isCurrent == true)
        check("프로젝트 폴더에서 시작", pane.sidebar.tree.root.hasSuffix("md-pad"), pane.sidebar.tree.root)
        check("목록이 그려짐", pane.table.numberOfRows == pane.sidebar.tree.items.count && pane.table.numberOfRows > 3)

        pane.sidebar.tree.reveal(fixtures.appendingPathComponent("media.md").path)
        pane.sidebar.process(FileSidebar.enter)
        check("Return으로 파일을 엶", app.current.name == "media.md" && window.firstResponder === view)
        view.vim?.enterNormal()
        press(kVK_ANSI_W, characters: "\u{17}", flags: .control)
        press(kVK_ANSI_H, characters: "\u{8}", flags: .control)
        check("Ctrl+W h로 사이드바로", window.firstResponder === pane.table)
        pane.sidebar.process(FileSidebar.escape)
        check("Esc로 편집기로", window.firstResponder === view && app.isSidebarOpen)

        // 열린 문서의 이름을 바꾸면 문서도 따라간다.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-sidebar-\(UUID().uuidString)").standardizedFileURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = folder.appendingPathComponent("note.md")
        try? "글".write(to: note, atomically: true, encoding: .utf8)
        app.open(note)

        // Git 저장소 밖의 파일이면 그 폴더에서 시작한다. 예전에는 디스크 맨 위를 지나 끝없이 올라갔다.
        app.closeSidebar()
        app.openSidebar()
        check("Git 저장소 밖의 파일에서도 사이드바가 열림", app.isSidebarOpen && pane.sidebar.tree.root == folder.path, pane.sidebar.tree.root)
        check("Git 저장소 밖에서 파일 찾기", app.searchRoot().path == folder.path, app.searchRoot().path)
        pane.sidebar.tree.setRoot(folder.path)
        pane.sidebar.tree.reveal(note.path)
        pane.sidebar.process("R")
        check("이름 바꾸기 입력 줄", !pane.prompt.isHidden && pane.promptField.stringValue == "note.md")
        pane.promptField.stringValue = "renamed.md"
        _ = pane.control(pane.promptField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check("파일 이름이 바뀜", FileManager.default.fileExists(atPath: folder.appendingPathComponent("renamed.md").path))
        check("문서가 새 이름을 따라감", app.current.name == "renamed.md", app.current.name)

        pane.sidebar.process("d")
        pane.sidebar.process("y")
        check("휴지통으로 보내면 문서도 닫힘", !app.documents.items.contains { $0.name == "renamed.md" })

        // 깊은 곳의 커서 줄은 들여쓰기를 줄여서라도 이름을 다 보여 주고, 다른 줄은 트리 모양을 지킨다.
        let deep = (1...12).reduce(folder) { $0.appendingPathComponent("폴더\($1)") }
        try? FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let deepNote = deep.appendingPathComponent("메모.md")
        try? "글".write(to: deepNote, atomically: true, encoding: .utf8)
        // 실제로 쓰는 차례대로: 문서를 열고 사이드바를 연다. 사이드바는 Git 저장소의 맨 위에서 시작한다.
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent(".git"), withIntermediateDirectories: true)
        app.closeSidebar()
        app.open(deepNote)
        app.openSidebar()
        // 이름이 넘칠 만큼 좁은 사이드바에서 본다.
        app.mainSplit.setPosition(220, ofDividerAt: 0)
        // 표가 줄을 만들고 폭을 정하는 차례 그대로 본다. 직접 배치를 부르면 폭이 정해지기 전의 잘못을 놓친다.
        let rowOf = { (row: Int) -> SidebarRowView? in
            self.settle()
            return pane.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarRowView
        }
        let selectedRow = pane.sidebar.tree.selected
        if let row = rowOf(selectedRow), let parent = rowOf(selectedRow - 1) {
            let full = Double(row.depth) * SidebarRowView.step
            check("깊은 커서 줄은 이름이 다 보임", row.label.frame.width >= row.label.intrinsicContentSize.width - 0.5 && row.label.frame.maxX <= row.bounds.width + 0.5, "\(row.label.frame) \(row.label.intrinsicContentSize) \(row.bounds)")
            check("줄인 들여쓰기 자리에 …", !row.marker.isHidden && row.label.frame.minX < full, "\(row.label.frame.minX) < \(full)")
            check("다른 줄은 들여쓰기를 지킴", parent.label.frame.minX == Double(parent.depth) * SidebarRowView.step && parent.marker.isHidden)
            check("한 단계는 14", row.depth == 13 && SidebarRowView.step == 14, "\(row.depth)")
            // 폴더 이름 앞의 ▸ ▾를 누르면 펴고 접는다. 이름이나 파일 줄을 누른 것은 아니다.
            let y = parent.label.frame.midY
            check("폴더의 화살표를 누름", parent.arrowContains(NSPoint(x: parent.label.frame.minX + 3, y: y)))
            check("폴더 이름은 화살표가 아님", !parent.arrowContains(NSPoint(x: parent.label.frame.minX + parent.label.intrinsicContentSize.width - 3, y: y)))
            check("파일 줄에는 화살표가 없음", !row.arrowContains(NSPoint(x: row.label.frame.minX + 3, y: y)))
            pane.sidebar.tree.select(selectedRow - 1)
            pane.sync()
            let moved = rowOf(selectedRow)!
            check("커서가 떠나면 트리 모양으로 돌아감", moved.label.frame.minX == full && moved.marker.isHidden, "\(moved.label.frame.minX)")
        } else {
            check("깊은 줄이 그려짐", false, "\(selectedRow) / \(pane.table.numberOfRows)")
        }

        // 작업 폴더: 사이드바의 맨 위 폴더가 파일 찾기와 링크의 기준이고, 오른쪽 클릭 메뉴로도 바꾼다.
        let work = pane.sidebar.tree.root
        check("작업 폴더는 사이드바의 맨 위 폴더", app.workFolder() == work && app.searchRoot().path == work, "\(work) \(app.searchRoot().path)")
        func menu(_ title: String) {
            guard let item = pane.contextMenu().items.first(where: { $0.title.hasPrefix(title) }) else { return check("메뉴에 \(title)", false) }
            pane.menuChosen(item)
        }
        menu("위 폴더 보기")
        let parent = (work as NSString).deletingLastPathComponent
        check("메뉴로 위 폴더를 맨 위로", pane.sidebar.tree.root == parent && app.workFolder() == parent && UserDefaults.standard.string(forKey: SidebarPane.rootKey) == parent, pane.sidebar.tree.root)
        check("하위 폴더의 글도 작업 폴더에서 찾음", app.searchRoot().path == parent)
        check("올라온 폴더에 커서", pane.sidebar.tree.selectedItem?.fullPath == work)
        menu("이 폴더를 맨 위로")
        check("메뉴로 고른 폴더를 맨 위로", pane.sidebar.tree.root == work, pane.sidebar.tree.root)
        // 작업 폴더 밖의 파일은 그 파일의 Git 저장소 맨 위를 기준으로 삼고, 사이드바도 다시 열 때 그리로 바뀐다.
        app.open(fixtures.appendingPathComponent("sample.md"))
        let repository = FileTreeModel.normalize(fixtures.deletingLastPathComponent().deletingLastPathComponent().path)
        check("작업 폴더 밖의 파일은 그 저장소에서 찾음", app.searchRoot().path == repository, app.searchRoot().path)
        app.closeSidebar()
        app.openSidebar()
        check("사이드바도 그 저장소로", pane.sidebar.tree.root == repository && pane.sidebar.tree.selectedItem?.name == "sample.md", pane.sidebar.tree.root)

        // 글 폴더 열기(⌥⌘N, Space n o): 보던 문서는 그대로 두고 글 폴더를 작업 폴더로 삼아 사이드바에 연다.
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-selftest-notes-\(UUID().uuidString)").standardizedFileURL
        setenv("MDPAD_NOTES_DIR", notes.path, 1)
        defer {
            unsetenv("MDPAD_NOTES_DIR")
            try? FileManager.default.removeItem(at: notes)
        }
        app.closeSidebar()
        let viewing = app.current
        press(kVK_Space, characters: " ")
        press(kVK_ANSI_N, characters: "n")
        press(kVK_ANSI_O, characters: "o")
        check("Space n o로 글 폴더를 엶", app.isSidebarOpen && pane.sidebar.tree.root == FileTreeModel.normalize(notes.path) && window.firstResponder === pane.table, pane.sidebar.tree.root)
        check("보던 문서는 그대로", app.current === viewing)
        check("글 폴더가 작업 폴더", app.workFolder() == FileTreeModel.normalize(notes.path) && UserDefaults.standard.string(forKey: SidebarPane.rootKey) == FileTreeModel.normalize(notes.path))
        let item = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first { $0.action == #selector(AppDelegate.openNotesFolder) }
        check("파일 메뉴에 ⌥⌘N", item?.keyEquivalent == "n" && item?.keyEquivalentModifierMask == [.command, .option])
        // 실제 키처럼 메뉴에 ⌥⌘N을 보내 본다. ⌥를 누르면 글자는 ˜가 되지만 메뉴는 누른 키(n)로 찾는다.
        app.closeSidebar()
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: window.windowNumber,
                                        context: nil, characters: "˜", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: UInt16(kVK_ANSI_N))!
        check("⌥⌘N으로 글 폴더를 엶", NSApp.mainMenu?.performKeyEquivalent(with: shortcut) == true && app.isSidebarOpen && pane.sidebar.tree.root == FileTreeModel.normalize(notes.path))

        pane.sidebar.process("q")
        check("q로 닫음", !app.isSidebarOpen && window.firstResponder === view)

        // 사이드바와 편집기 사이 경계: 열면 1pt 줄(테마의 border 색) + 5pt 끌기 자리, 닫으면 경계와 끌기 자리 모두 숨긴다.
        window.setContentSize(NSSize(width: 900, height: 640))
        app.mainSplit.sidebarWidth = SidebarSplitView.defaultSidebarWidth
        window.contentView?.layoutSubtreeIfNeeded()
        check("사이드바를 닫으면 경계도 숨김", app.mainSplit.dividerThickness == 0 && app.paneHost.frame.minX == 0 && abs(app.paneHost.frame.width - app.mainSplit.bounds.width) < 0.5,
              "\(app.paneHost.frame) / \(app.mainSplit.bounds)")
        check("숨긴 경계는 마우스에 잡히지 않음", app.mainSplit.hitTest(NSPoint(x: 0, y: 100)) !== app.mainSplit)

        // 여러 번 열고 닫아도 폭이 줄어들지 않고, 경계선이 실제로 그려진다.
        for cycle in 1...4 {
            app.toggleSidebarPane()
            settle()
            window.contentView?.layoutSubtreeIfNeeded()
            check("사이드바 \(cycle)번째 열기 폭 유지", abs(app.sidebarPane.frame.width - 220) < 0.5, "\(app.sidebarPane.frame.width)")
            if cycle == 1 {
                let gap = app.paneHost.frame.minX - app.sidebarPane.frame.maxX
                check("보이는 경계는 1pt 줄", app.mainSplit.dividerThickness == 1 && abs(gap - 1) < 0.5, "thickness=\(app.mainSplit.dividerThickness), gap=\(gap)")
                let dividerX = app.sidebarPane.frame.maxX
                let hits = (-3...3).map { app.mainSplit.hitTest(NSPoint(x: dividerX + CGFloat($0), y: 100)) === app.mainSplit }
                check("끌어서 폭을 바꾸는 자리는 5pt", hits == [false, true, true, true, true, true, false], "\(hits)")
                check("경계 색은 테마의 border 색", app.mainSplit.dividerColor == app.color("border", .separatorColor))
                // 평소에는 경계선이 숨고(패널 색으로 이어짐), 마우스를 올리면 1pt 경계선이 그려진다.
                func pixelMatches(_ color: NSColor?, _ expected: NSColor?) -> Bool {
                    guard let c = color?.usingColorSpace(.sRGB), let e = expected?.usingColorSpace(.sRGB) else { return false }
                    return abs(c.redComponent - e.redComponent) < 0.05
                        && abs(c.greenComponent - e.greenComponent) < 0.05
                        && abs(c.blueComponent - e.blueComponent) < 0.05
                }
                if let rep = app.mainSplit.bitmapImageRepForCachingDisplay(in: app.mainSplit.bounds) {
                    app.mainSplit.cacheDisplay(in: app.mainSplit.bounds, to: rep)
                    let scale = CGFloat(rep.pixelsWide) / app.mainSplit.bounds.width
                    let idle = rep.colorAt(x: Int(dividerX * scale), y: Int(100 * scale))
                    check("평소에는 경계선 없이 패널 색으로 이어짐", !app.mainSplit.showsDivider && pixelMatches(idle, app.color("panel", .windowBackgroundColor)), "\(String(describing: idle))")

                    app.mainSplit.setHoveringDivider(true)
                    app.mainSplit.cacheDisplay(in: app.mainSplit.bounds, to: rep)
                    let hovered = rep.colorAt(x: Int(dividerX * scale), y: Int(100 * scale))
                    check("마우스를 올리면 경계선이 그려짐", app.mainSplit.showsDivider && pixelMatches(hovered, app.color("border", .separatorColor)), "\(String(describing: hovered))")
                    app.mainSplit.setHoveringDivider(false)
                }
            }
            app.toggleSidebarPane()
            settle()
            window.contentView?.layoutSubtreeIfNeeded()
            check("사이드바 \(cycle)번째 닫기 경계 숨김", app.mainSplit.dividerThickness == 0 && app.paneHost.frame.minX == 0 && abs(app.paneHost.frame.width - app.mainSplit.bounds.width) < 0.5
                  && app.mainSplit.hitTest(NSPoint(x: 0, y: 100)) !== app.mainSplit, "\(app.paneHost.frame)")
            // 닫은 뒤에는 경계선 픽셀이 전혀 남지 않아야 한다.
            if let rep = app.mainSplit.bitmapImageRepForCachingDisplay(in: app.mainSplit.bounds) {
                app.mainSplit.cacheDisplay(in: app.mainSplit.bounds, to: rep)
                let scale = CGFloat(rep.pixelsWide) / app.mainSplit.bounds.width
                let edge = rep.colorAt(x: 0, y: Int(100 * scale))?.usingColorSpace(.sRGB)
                let bg = app.color("background", .textBackgroundColor).usingColorSpace(.sRGB)
                let matchesBg = edge != nil && bg != nil
                    && abs(edge!.redComponent - bg!.redComponent) < 0.05
                    && abs(edge!.greenComponent - bg!.greenComponent) < 0.05
                    && abs(edge!.blueComponent - bg!.blueComponent) < 0.05
                check("사이드바 \(cycle)번째 닫기 왼쪽 끝이 편집기 배경", matchesBg, "edge=\(String(describing: edge)) bg=\(String(describing: bg))")
            }
        }

        // 사용자가 바꾼 폭과 창 크기 변경에서도 사이드바 폭을 지킨다.
        app.openSidebar()
        app.mainSplit.setPosition(300, ofDividerAt: 0)
        settle()
        app.closeSidebar()
        app.openSidebar()
        settle()
        check("닫았다 다시 열어도 바꾼 폭(300) 유지", abs(app.sidebarPane.frame.width - 300) < 0.5, "\(app.sidebarPane.frame.width)")
        window.setContentSize(NSSize(width: 700, height: 500))
        settle()
        check("창 크기를 바꿔도 사이드바 폭 유지", abs(app.sidebarPane.frame.width - 300) < 0.5, "\(app.sidebarPane.frame.width)")
        app.closeSidebar()
        window.setContentSize(NSSize(width: 900, height: 640))
        settle()
        check("닫힌 채 창 크기를 바꿔도 경계 없음", app.paneHost.frame.minX == 0 && abs(app.paneHost.frame.width - app.mainSplit.bounds.width) < 0.5, "\(app.paneHost.frame)")
        check("사이드바 스크롤 배경은 테마 panel 색", app.sidebarPane.scroll.drawsBackground && app.sidebarPane.scroll.backgroundColor == app.color("panel", .windowBackgroundColor))
        app.mainSplit.sidebarWidth = SidebarSplitView.defaultSidebarWidth
    }

    // 편집 칸(Vim의 창): 나누고, 옮겨 다니고, 닫는다. 같은 문서를 두 칸에 띄우면 한쪽에서 고친 글이 다른 쪽에도 보인다.
    func panes() {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../tests/fixtures").standardized
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.load("# 칸\n하나\n둘")
        view.vim?.enterNormal()
        let first = app.focused!
        func ctrlW(_ keyCode: Int, _ c: String, shift: Bool = false) {
            press(kVK_ANSI_W, characters: "\u{17}", flags: .control)
            press(keyCode, characters: c, flags: shift ? .shift : [])
            settle()
        }

        ctrlW(kVK_ANSI_V, "v")
        let right = app.focused!
        check("Ctrl+W v로 좌우로 나눔", app.panes.count == 2 && right !== first && window.firstResponder === right.view)
        let split = app.paneHost.subviews.first as? SplitGrid
        split?.layoutSubtreeIfNeeded()
        check("나눈 칸은 나란히", split?.sideBySide == true && split?.items.count == 2 && split?.frame.size == app.paneHost.bounds.size)
        let widths = split?.items.map(\.frame.width) ?? []
        check("새 칸과 반씩", widths.count == 2 && abs(widths[0] - widths[1]) < 3, "\(widths)")
        check("새 칸은 같은 문서", right.document === first.document && right.view.textStorage === first.view.textStorage)
        check("칸이 둘이면 이름을 보여 줌", !first.label.isHidden && !right.label.isHidden && right.label.stringValue == app.current.name)

        // 한쪽에서 고친 글이 다른 칸에도 보인다.
        press(kVK_ANSI_G, characters: "G", flags: .shift)
        press(kVK_ANSI_O, characters: "o")
        view.insertText("셋", replacementRange: view.selectedRange())
        press(kVK_Escape, characters: "\u{1b}")
        check("고친 글이 다른 칸에도 보임", first.view.string.hasSuffix("셋"), first.view.string)
        check("칸마다 커서가 따로", first.view.selectedRange().location != right.view.selectedRange().location)

        ctrlW(kVK_ANSI_H, "h")
        check("Ctrl+W h로 왼쪽 칸", app.focused === first && window.firstResponder === first.view && view.vim?.editor === first.editor)
        // Ctrl을 누른 채로 Ctrl+W Ctrl+W.
        press(kVK_ANSI_W, characters: "\u{17}", flags: .control)
        press(kVK_ANSI_W, characters: "\u{17}", flags: .control)
        settle()
        check("Ctrl+W Ctrl+W로 다음 칸", app.focused === right)
        ctrlW(kVK_ANSI_P, "p")
        check("Ctrl+W p로 바로 전 칸", app.focused === first)

        // :sp 파일은 위아래로 나누고 새 칸에 그 파일을 연다. 다른 칸은 그대로다.
        view.vim?.executeCommandLine(":", "sp " + fixtures.appendingPathComponent("sample.md").path)
        settle()
        let below = app.focused!
        check(":sp 파일로 위아래로 나눔", app.panes.count == 3 && below !== first && below.document.name == "sample.md" && first.document.name != "sample.md", below.document.name)
        check("위아래 칸은 왼쪽 칸 안에", (below.root.superview as? SplitGrid)?.sideBySide == false && below.root.superview?.superview === split)
        check("탭과 제목은 지금 칸의 문서", window.title.hasPrefix("sample.md"), window.title)
        check("칸 차례는 왼쪽 위부터", app.orderedPanes().map { $0 === first ? "a" : $0 === below ? "b" : "c" }.joined() == "abc")
        ctrlW(kVK_ANSI_K, "k")
        check("Ctrl+W k로 위 칸", app.focused === first)
        ctrlW(kVK_ANSI_L, "l")
        check("Ctrl+W l로 오른쪽 칸", app.focused === right)

        // 칸을 닫으면 문서는 남는다. :q도 칸만 닫는다.
        ctrlW(kVK_ANSI_C, "c")
        check("Ctrl+W c로 칸을 닫음", app.panes.count == 2 && !app.panes.contains { $0 === right } && app.documents.items.count == 2)
        view.vim?.executeCommandLine(":", "q")
        settle()
        check(":q는 칸만 닫음", app.panes.count == 1 && app.documents.items.count == 2, "\(app.panes.count) \(app.documents.items.count) \(window.isVisible) \(view.vim?.message ?? "")")
        check("칸이 하나면 이름을 감춤", app.focused.label.isHidden && app.paneHost.subviews.first === app.focused.root)

        // Ctrl+W o는 지금 칸만 남긴다.
        ctrlW(kVK_ANSI_V, "v")
        ctrlW(kVK_ANSI_S, "s")
        check("세 칸", app.panes.count == 3)
        let keep = app.focused!
        ctrlW(kVK_ANSI_O, "o")
        check("Ctrl+W o로 지금 칸만 남김", app.panes.count == 1 && app.focused === keep && app.paneHost.subviews.first === keep.root)
        check("남은 칸에서 고칠 수 있음", window.firstResponder === keep.view && view.vim?.editor === keep.editor)
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
    }

    // 템플릿 넣기(Space n t)와, MCP 서버가 실행 중인 편집기에 하는 부탁(handleBridge).
    func templatesAndBridge() {
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-selftest-templates-\(UUID().uuidString)").standardizedFileURL
        setenv("MDPAD_NOTES_DIR", notes.path, 1)
        defer {
            unsetenv("MDPAD_NOTES_DIR")
            try? FileManager.default.removeItem(at: notes)
        }
        func reset(_ text: String) {
            while app.panes.count > 1 { _ = app.closePane() }
            while app.documents.items.count > 1 { app.removeDocument(app.current) }
            app.load(text)
            view.vim?.enterNormal()
        }
        func pressTemplateKeys() {
            press(kVK_Space, characters: " ")
            press(kVK_ANSI_N, characters: "n")
            press(kVK_ANSI_T, characters: "t")
        }

        // 템플릿이 없으면 샘플을 만들어 바로 넣게 한다.
        reset("첫 줄\n")
        pressTemplateKeys()
        check("Space n t는 템플릿이 없으면 샘플을 권함", app.picker.isOpen && app.picker.model.results.count == 3, "\(app.picker.model.results.count)")
        app.picker.acceptSelected(shift: false)
        let sample = notes.appendingPathComponent("\(Templates.folderName)/\(Templates.sampleFileName)").path
        check("샘플 템플릿을 만들어 커서 자리에 넣고 이어 씀", FileManager.default.fileExists(atPath: sample) && (editor.text as String).hasPrefix("## 게임 메모 (20") && (editor.text as String).hasSuffix("첫 줄\n") && view.vim?.state == .insert, editor.text as String)
        check("날짜와 시간을 채움", !(editor.text as String).contains("{{"))
        view.vim?.enterNormal()
        _ = editor.undo()
        check("넣은 템플릿은 실행 취소 한 번으로 되돌아감", editor.text as String == "첫 줄\n", editor.text as String)

        // 고른 템플릿을 Shift+Return으로 문서 맨 아래에 붙인다.
        try? "## 회의 {{date}}".write(toFile: (Templates.folder(notes.path) as NSString).appendingPathComponent("회의.md"), atomically: true, encoding: .utf8)
        reset("첫 줄\n\n")
        pressTemplateKeys()
        check("있는 템플릿을 이름순으로 보여 줌", app.picker.model.results.map(\.label) == ["게임_메모", "회의", "작품_분석"], app.picker.model.results.map(\.label).joined(separator: ","))
        app.picker.model.setQuery("ㅎㅇ")
        app.picker.showResults()
        app.picker.acceptSelected(shift: true)
        let meeting = Templates.render("## 회의 {{date}}", Date())
        check("Shift+Return은 문서 맨 아래에 구분선과 함께 붙임", editor.text as String == "첫 줄\n\n---\n\n\(meeting)", editor.text as String)
        app.insertTemplate()
        check("메뉴로도 템플릿 찾기 창을 엶", app.picker.isOpen)
        app.picker.close()

        // MCP 서버가 지금 열린 글과 고른 글을 읽는다.
        // 입력 모드에서 제목이 있는 긴 글을 짧은 글로 통째로 바꿔도 옛 글의 범위로 글꼴을 고치지 않는다(예외가 나면 검사가 멈춘다).
        view.vim?.afterExternalEdit(enterInsert: true)
        reset("가나다")
        check("입력 모드에서 더 짧은 글로 바꿔도 됨", editor.text as String == "가나다", editor.text as String)
        editor.select(1, 1)
        let active = app.handleBridge(BridgeRequest("get_active"))
        check("열린 글과 고른 글을 알려 줌", active.ok && active.content == "가나다" && active.selectedText == "나" && active.caretOffset == 1 && active.isDirty == false && active.openDocuments?.count == 1,
              "\(active.content ?? "nil") \(active.selectedText ?? "nil") \(active.caretOffset ?? -1)")

        // 커서 자리에 넣으면 고른 글이 바뀌고, 줄바꿈은 문서의 것으로 맞춘다.
        let inserted = app.handleBridge(BridgeRequest("insert", text: "X\r\nY", mode: "cursor"))
        check("커서 자리에 넣음", inserted.ok && inserted.mode == "cursor" && editor.text as String == "가X\nY다" && inserted.caretOffset == 4, editor.text as String)
        _ = editor.undo()
        check("넣은 글은 실행 취소 한 번으로 되돌아감", editor.text as String == "가나다", editor.text as String)
        let appended = app.handleBridge(BridgeRequest("insert", text: "끝", mode: "append"))
        check("문서 맨 아래에 붙임", appended.ok && appended.mode == "append" && editor.text as String == "가나다\n\n---\n\n끝", editor.text as String)

        // 초안은 지금 글을 건드리지 않고 오른쪽 칸의 새 문서로 띄운다.
        let original = app.current!
        let draft = app.handleBridge(BridgeRequest("insert", text: "고친 초안", mode: "split_draft"))
        check("초안을 오른쪽 칸의 새 문서로 엶", draft.ok && draft.mode == "split_draft" && app.panes.count == 2 && app.current !== original && editor.text as String == "고친 초안" && app.documents.items.count == 2,
              "\(app.panes.count) \(app.documents.items.count) \(editor.text)")
        check("원래 글은 그대로", original.text == "가나다\n\n---\n\n끝", original.text)

        // 초안을 적용한 뒤에는 초안과 그 칸을 닫고 원래 칸으로 돌아간다. 사용자가 고친 초안은 함부로 버리지 않는다.
        editor.replace(0, 0, "내가 ")
        let refused = app.handleBridge(BridgeRequest("close_draft"))
        check("사용자가 고친 초안은 닫지 않음", !refused.ok && app.panes.count == 2 && editor.text as String == "내가 고친 초안", refused.message ?? "")
        editor.replace(0, 3, "")
        let closed = app.handleBridge(BridgeRequest("close_draft"))
        check("초안과 그 칸을 닫고 원래 글로 돌아감", closed.ok && app.panes.count == 1 && app.documents.items.count == 1 && app.current === original && editor.text as String == "가나다\n\n---\n\n끝",
              "\(app.panes.count) \(app.documents.items.count)")
        check("닫을 초안이 없어도 괜찮음", app.handleBridge(BridgeRequest("close_draft")).ok)
        _ = app.handleBridge(BridgeRequest("insert", text: "둘째 초안", mode: "split_draft"))
        editor.replace(0, 0, "고침 ")
        let forced = app.handleBridge(BridgeRequest("close_draft", force: true))
        check("버려도 된다고 하면 고친 초안도 닫음", forced.ok && app.panes.count == 1 && app.current === original, "\(app.panes.count)")

        // 노트를 열고, 파일이 바뀌면 다시 읽는다. 고치는 중인 글은 그대로 둔다.
        reset("")
        let note = notes.appendingPathComponent("열 글.md")
        try? "처음 글\n".write(to: note, atomically: true, encoding: .utf8)
        let opened = app.handleBridge(BridgeRequest("open", path: note.path))
        check("노트를 엶", opened.ok && app.current.path?.path == note.path && editor.text as String == "처음 글\n", opened.error ?? "")
        check("고치지 않은 글은 저장 안 한 글이 아님", app.handleBridge(BridgeRequest("check_dirty", path: note.path)).isDirty == false)
        editor.replace(0, 0, "쓰는 중 ")
        check("고치는 중인 글을 알림", app.handleBridge(BridgeRequest("check_dirty", path: note.path)).isDirty == true)
        try? "밖에서 고친 글\n".write(to: note, atomically: true, encoding: .utf8)
        let kept = app.handleBridge(BridgeRequest("reload_if_clean", path: note.path))
        check("고치는 중인 글은 다시 읽지 않음", kept.ok && kept.reloaded == false && kept.isDirty == true && editor.text as String == "쓰는 중 처음 글\n", editor.text as String)
        _ = editor.undo()
        let reloaded = app.handleBridge(BridgeRequest("reload_if_clean", path: note.path))
        check("고치지 않은 글은 바뀐 파일로 다시 읽음", reloaded.reloaded == true && editor.text as String == "밖에서 고친 글\n" && !app.current.isDirty, editor.text as String)
        check("열리지 않은 글은 저장 안 한 글이 아님", app.handleBridge(BridgeRequest("check_dirty", path: notes.appendingPathComponent("없음.md").path)).isDirty == false)
        check("모르는 부탁은 거절", !app.handleBridge(BridgeRequest("erase_everything")).ok)
        let split = app.handleBridge(BridgeRequest("open", path: notes.appendingPathComponent("노트/새 글.md").path, splitPane: true))
        check("없는 노트는 오른쪽 칸에 새 글로 엶", split.ok && app.panes.count == 2 && app.current.path?.lastPathComponent == "새 글.md", split.error ?? "")
        reset("")
    }

    // 앱 밖에서 파일을 고치거나 만들면 닫았다 다시 열지 않아도 바로 반영된다. 고치는 중인 글은 덮어쓰지 않는다.
    func fileWatch() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-watch-\(UUID().uuidString)").standardizedFileURL
        let sub = root.appendingPathComponent("하위")
        let sibling = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-watch-\(UUID().uuidString)-extra").standardizedFileURL
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        setenv("MDPAD_NOTES_DIR", root.path, 1)
        defer {
            app.stopFileWatch()
            if app.isSidebarOpen { app.closeSidebar() }
            app.onlyPane()
            while app.documents.items.count > 1 { app.removeDocument(app.current) }
            app.load("")
            unsetenv("MDPAD_NOTES_DIR")
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: sibling)
        }

        // 겹치는 하위 폴더는 상위 폴더 하나로 합치고, 이름 앞부분만 같은 형제 폴더는 따로 둔다.
        let minimal = FolderWatcher.minimalRoots([sub.path, root.path, sibling.path])
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedSibling = sibling.resolvingSymlinksInPath().standardizedFileURL.path
        check("파일 감시 상위 폴더 정리", minimal == [resolvedRoot, resolvedSibling].sorted(), "\(minimal)")
        check(".git 내부 경로 무시", FolderWatcher.isGitInternal(root.path + "/.git/index.lock") && !FolderWatcher.isGitInternal(root.path + "/글.md"))

        func waitUntil(_ timeout: TimeInterval = 2.5, _ condition: () -> Bool) -> Bool {
            let limit = Date().addingTimeInterval(timeout)
            while Date() < limit {
                if condition() { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            return condition()
        }

        app.onlyPane()
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        let note = sub.appendingPathComponent("장면2.md")
        try? "처음 문장\n둘째 줄\n".write(to: note, atomically: true, encoding: .utf8)
        app.open(note)
        view.setSelectedRange(NSRange(location: 4, length: 0))
        app.openNotesFolder()
        app.sidebarPane.sidebar.tree.reveal(note.path)
        app.sidebarPane.sync()
        app.initFileWatch()
        // FSEventStream이 시작 시점을 잡도록 아주 잠깐 둔다.
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        // 1. 고치지 않은 문서를 밖에서 atomic 저장하면 바로 다시 읽고 커서도 지킨다.
        try? "바뀐 문장\n둘째 줄 수정\n".write(to: note, atomically: true, encoding: .utf8)
        let autoReloaded = waitUntil { self.editor.text as String == "바뀐 문장\n둘째 줄 수정\n" }
        check("외부 수정 즉시 자동 리로드", autoReloaded && !app.current.isDirty, editor.text as String)
        check("자동 리로드 뒤 커서 유지", view.selectedRange().location == 4, "\(view.selectedRange())")

        // 2. 고치는 중인 문서는 밖에서 바뀌어도 덮어쓰지 않는다.
        editor.replace(0, 0, "내 편집 ")
        check("고치는 중 상태", app.current.isDirty)
        try? "외부 덮어쓰기 시도\n".write(to: note, atomically: true, encoding: .utf8)
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        check("고치는 중인 문서는 외부 수정으로 덮지 않음", editor.text as String == "내 편집 바뀐 문장\n둘째 줄 수정\n" && app.current.isDirty, editor.text as String)

        // 3. 분할 칸의 비활성 문서도 밖에서 바뀌면 바로 반영된다.
        let other = sub.appendingPathComponent("결정로그.md")
        try? "로그 1\n".write(to: other, atomically: true, encoding: .utf8)
        _ = app.splitPane(sideBySide: true, path: other.path)
        let otherDoc = app.current!
        _ = app.focusPane("w")
        check("다른 칸으로 이동", app.current !== otherDoc)
        try? "로그 1\n로그 2\n".write(to: other, atomically: true, encoding: .utf8)
        let splitReloaded = waitUntil { otherDoc.text == "로그 1\n로그 2\n" }
        check("분할 칸의 다른 문서도 외부 수정 즉시 반영", splitReloaded && !otherDoc.isDirty, otherDoc.text)

        // 4. 밖에서 새 파일이 생기면 사이드바 목록에도 자동으로 나타난다.
        let added = sub.appendingPathComponent("새장면.md")
        try? "# 새장면\n".write(to: added, atomically: true, encoding: .utf8)
        let sidebarUpdated = waitUntil {
            self.app.sidebarPane.sidebar.tree.items.contains { FileTree.samePath($0.fullPath, added.path) }
        }
        check("외부에서 만든 파일이 사이드바에 자동 반영", sidebarUpdated)

        // 5. 감시가 꺼져 있어도 창 복귀(checkExternalChanges) 안전망이 바뀐 글을 다시 읽는다.
        app.stopFileWatch()
        try? "복귀 때 읽은 글\n".write(to: other, atomically: true, encoding: .utf8)
        app.checkExternalChanges()
        check("창 복귀 안전망 리로드", otherDoc.text == "복귀 때 읽은 글\n" && !otherDoc.isDirty, otherDoc.text)
    }

    // 오늘 노트(Space n d)와 제목으로 새 노트(Space n n). 파일은 저장할 때 생긴다.
    func quickNotes() {
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-selftest-quick-\(UUID().uuidString)").standardizedFileURL
        setenv("MDPAD_NOTES_DIR", notes.path, 1)
        defer {
            unsetenv("MDPAD_NOTES_DIR")
            try? FileManager.default.removeItem(at: notes)
        }
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.load("")
        view.vim?.enterNormal()

        press(kVK_Space, characters: " ")
        press(kVK_ANSI_N, characters: "n")
        press(kVK_ANSI_D, characters: "d")
        let today = NotesFolder.dailyNote(notes.path, Date())
        check("Space n d로 오늘 노트", app.current.path?.path == today && !FileManager.default.fileExists(atPath: today) && !app.current.isDirty, app.current.path?.path ?? "nil")
        editor.replace(0, 0, "오늘 쓴 글")
        _ = app.save(app.current)
        app.openTodayNote()
        // Normal 모드의 커서는 마지막 글자 위에 선다.
        check("있는 오늘 노트는 열고 글 끝에 커서", app.current.path?.path == today && editor.selectionStart >= editor.text.length - 1 && app.documents.items.count == 1, "\(editor.selectionStart)/\(editor.text.length) \(app.documents.items.count)")

        // 제목으로 새 노트: 지금 노트의 폴더에 만들고, 첫 줄은 제목, 커서는 그 아래(입력 모드).
        press(kVK_Space, characters: " ")
        press(kVK_ANSI_N, characters: "n")
        press(kVK_ANSI_N, characters: "n")
        check("Space n n은 제목을 묻고 개수를 쓰지 않음", app.picker.isOpen && app.picker.count.stringValue.isEmpty, app.picker.count.stringValue)
        app.picker.input.stringValue = "카론의 노래"
        app.picker.acceptSelected()
        let made = (notes.path as NSString).appendingPathComponent("노트/카론의_노래.md")
        check("지금 노트의 폴더에 새 노트", app.current.path?.path == made && editor.text as String == "# 카론의 노래\n\n" && view.vim?.state == .insert, app.current.path?.path ?? "nil")
        check("새 노트는 저장할 때 생기고 묻지 않음", !FileManager.default.fileExists(atPath: made) && !app.current.isDirty)
        view.vim?.enterNormal()
        app.removeDocument(app.current)
        while app.documents.items.count > 1 { app.removeDocument(app.current) }

        // 접어 둔 곳은 문서를 닫았다 다시 열어도 되살아난다.
        let folded = (notes.path as NSString).appendingPathComponent("접기.md")
        try? "# 하나\n가\n나\n# 둘\n다".write(toFile: folded, atomically: true, encoding: .utf8)
        app.open(URL(fileURLWithPath: folded))
        editor.folds.close(0)
        check("접어 둠", editor.folds.closed.count == 1)
        app.removeDocument(app.current)
        app.open(URL(fileURLWithPath: folded))
        check("다시 열면 접힘이 되살아남", editor.folds.closed.count == 1 && editor.folds.closed[0].start == 4, "\(editor.folds.closed)")
        editor.folds.openAll()
        app.removeDocument(app.current)
        app.open(URL(fileURLWithPath: folded))
        check("다 펴고 닫으면 잊음", editor.folds.closed.isEmpty)
        app.removeDocument(app.current)
    }

    // 글 폴더의 Git 동기화. 임시 원격 저장소와 "다른 컴퓨터" 복제본으로 저장하면 올라가고, 받으면 열린 문서를 다시 읽는지 본다.
    func gitSync() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-selftest-sync-\(UUID().uuidString)").standardizedFileURL.path
        defer { try? FileManager.default.removeItem(atPath: root) }
        @discardableResult
        func git(_ folder: String, _ args: String...) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["git"] + args
            process.currentDirectoryURL = URL(fileURLWithPath: folder)
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try? process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        func path(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }
        func clone(_ name: String) -> String {
            git(root, "clone", "-q", path(root, "remote.git"), name)
            git(path(root, name), "config", "user.name", "test")
            git(path(root, name), "config", "user.email", "test@example.com")
            return path(root, name)
        }
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        git(root, "init", "-q", "--bare", "-b", "main", "remote.git")
        let notes = clone("notes")
        try? "- [ ] 장보기\n".write(toFile: path(notes, "할일.md"), atomically: true, encoding: .utf8)
        git(notes, "add", "-A")
        git(notes, "commit", "-q", "-m", "first")
        git(notes, "push", "-q", "-u", "origin", "main")
        let other = clone("other")

        let previous = (app.sync, app.syncOn)
        app.sync = GitSync.at(notes)
        app.syncOn = true
        defer { (app.sync, app.syncOn) = previous }
        check("글 폴더를 동기화함", app.syncActive)

        // 저장하면 올릴 것이 생기고, 올리면 다른 컴퓨터가 받는다.
        app.open(URL(fileURLWithPath: path(notes, "할일.md")))
        editor.replace(0, 0, "# 할 일\n")
        _ = app.save(app.current)
        check("글 폴더의 글을 저장하면 올릴 것이 생김", app.pushPending && app.pushTimer?.isValid == true)
        // 저장할 때마다 올리지 않고 5분 동안 더 저장이 없을 때 올린다.
        check("글쓰기를 멈추면 올림(5분)", abs((app.pushTimer?.fireDate.timeIntervalSinceNow ?? 0) - 300) < 5)
        // 다른 앱으로 넘어가 1분 동안 돌아오지 않으면 올리고, 그 전에 돌아오면 그만둔다.
        app.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
        check("다른 앱으로 넘어가면 1분 뒤 올림", app.leaveTimer?.isValid == true && abs((app.leaveTimer?.fireDate.timeIntervalSinceNow ?? 0) - 60) < 5)
        app.lastPull = Date()
        app.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        check("돌아오면 그만둠", app.leaveTimer?.isValid == false && app.pushTimer?.isValid == true)
        app.pushTimer?.invalidate()
        app.pushNow()
        check("올림", waitUntil { !app.syncBusy } && !app.pushPending, app.status.stringValue)
        git(other, "pull", "-q")
        check("다른 컴퓨터가 받음", (try? String(contentsOfFile: path(other, "할일.md"), encoding: .utf8)) == "# 할 일\n- [ ] 장보기\n")
        check("커밋 메시지에 글 이름", git(notes, "log", "-1", "--format=%s").hasPrefix("MdPad 자동 저장: 할일 ("))

        // 다른 컴퓨터가 고친 글을 받으면 열린 문서를 다시 읽는다.
        try? "# 할 일\n- [x] 장보기\n".write(toFile: path(other, "할일.md"), atomically: true, encoding: .utf8)
        git(other, "commit", "-q", "-am", "other")
        git(other, "push", "-q")
        app.pullNow()
        check("받은 글로 문서를 다시 읽음", waitUntil { !app.syncBusy } && app.current.text == "# 할 일\n- [x] 장보기\n" && !app.current.isDirty, app.current.text)

        // 고치는 중인 문서는 다시 읽지 않고 알린다.
        editor.replace(0, 0, "고치는 중 ")
        try? "# 할 일\n- [x] 장보기\n- [ ] 빨래\n".write(toFile: path(other, "할일.md"), atomically: true, encoding: .utf8)
        git(other, "commit", "-q", "-am", "other 2")
        git(other, "push", "-q")
        app.pullNow()
        check("고치는 중인 문서는 그대로", waitUntil { !app.syncBusy } && app.current.text.hasPrefix("고치는 중 ") && app.status.stringValue.contains("할일.md"), app.status.stringValue)
        app.current.savedText = app.current.text
        app.removeDocument(app.current)

        // 끝낼 때 올릴 글이 있으면 덮개를 띄우고 뒤에서 올린 뒤 닫는다. 화면은 멈추지 않는다.
        app.open(URL(fileURLWithPath: path(notes, "할일.md")))
        editor.replace(editor.text.length, 0, "- [ ] 끝내기 전에 쓴 줄\n")
        _ = app.save(app.current)
        var closed = false
        check("올릴 글이 있으면 끝내기를 미룸", app.pushThenClose { closed = true })
        check("올리는 중임을 덮개로 보여 줌", app.closingOverlay?.superview === window.contentView && app.closingOverlay?.title.stringValue == "글을 Git에 올리는 중입니다…")
        check("다 올리면 닫음", waitUntil { closed } && app.closingOverlay == nil && !app.pushPending)
        git(other, "pull", "-q")
        check("끝내기 전에 쓴 글이 올라감", ((try? String(contentsOfFile: path(other, "할일.md"), encoding: .utf8)) ?? "").contains("끝내기 전에 쓴 줄"))
        check("올릴 글이 없으면 그대로 끝냄", !app.pushThenClose {})
        app.removeDocument(app.current)

        // 글 폴더 밖에 저장한 글은 올리지 않는다.
        app.pushPending = false
        app.pushLater(path(root, "밖.md"))
        check("글 폴더 밖은 올리지 않음", !app.pushPending)

        // 사이드바에서 만들거나 지운 파일도 저장처럼 올리므로, 다른 컴퓨터에도 생기고 지워진다.
        let scratch = path(notes, "지울 글.md")
        FileManager.default.createFile(atPath: scratch, contents: Data())
        app.filesChanged(scratch)
        check("사이드바에서 만들면 올릴 것이 생김", app.pushPending && app.pushTimer?.isValid == true)
        app.pushTimer?.invalidate()
        app.pushNow()
        check("만든 것을 올림", waitUntil { !app.syncBusy } && !app.pushPending, app.status.stringValue)
        git(other, "pull", "-q")
        check("다른 컴퓨터에도 생김", FileManager.default.fileExists(atPath: path(other, "지울 글.md")))
        try? FileManager.default.removeItem(atPath: scratch)
        app.filesChanged(scratch)
        check("사이드바에서 지우면 올릴 것이 생김", app.pushPending && app.pushTimer?.isValid == true)
        app.pushTimer?.invalidate()
        app.pushNow()
        check("지운 것을 올림", waitUntil { !app.syncBusy } && !app.pushPending, app.status.stringValue)
        git(other, "pull", "-q")
        check("다른 컴퓨터에서도 지워짐", !FileManager.default.fileExists(atPath: path(other, "지울 글.md")))

        // Git 동기화 설정: 빈 폴더를 글 폴더로 고르고 주소를 넣으면 원격의 글을 받아 와 동기화한다.
        let chosenBefore = NotesFolder.chosen
        defer { NotesFolder.chosen = chosenBefore }
        let fresh = path(root, "새 글 폴더")
        var problem: String?? = .none
        app.applySyncSetup(folder: fresh, remote: path(root, "remote.git"), name: "test", email: "test@example.com") { problem = .some($0) }
        check("설정이 끝남", waitUntil { problem != nil } && problem! == nil, "\(String(describing: problem))")
        check("고른 폴더가 글 폴더", NotesFolder.current.path == fresh, NotesFolder.current.path)
        check("원격의 글을 받아 옴", FileManager.default.fileExists(atPath: path(fresh, "할일.md")))
        check("고른 글 폴더를 동기화함", app.syncActive && app.sync?.folder == fresh && app.syncMenuItem.state == .on)
        check("작성자를 저장소에 정함", GitSetup.identity(fresh).name == "test")

        // 주소를 비우면 글 폴더만 바꾼다. Git 저장소가 아니면 동기화하지 않는다.
        let plain = path(root, "그냥 폴더")
        problem = .none
        app.applySyncSetup(folder: plain, remote: "", name: "", email: "") { problem = .some($0) }
        check("글 폴더만 바꿈", waitUntil { problem != nil } && NotesFolder.current.path == plain && FileManager.default.fileExists(atPath: plain) && app.sync == nil)

        // 원격에 닿지 않으면 바꾸지 않고 이유를 알린다.
        problem = .none
        app.applySyncSetup(folder: fresh, remote: path(root, "없는.git"), name: "test", email: "test@example.com") { problem = .some($0) }
        check("잘못된 주소는 이유를 알림", waitUntil { problem != nil } && (problem!)?.hasPrefix("원격 저장소를 찾을 수 없습니다") == true && NotesFolder.current.path == plain, "\(String(describing: problem))")
    }

    // 여러 문서와 탭.
    func documents() {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../tests/fixtures").standardized
        while app.documents.items.count > 1 { app.removeDocument(app.current) }

        // 다른 문서 모두 닫기와 모든 문서 닫기. 저장할 것이 없으면 묻지 않는다.
        app.load("남길 글")
        app.open(fixtures.appendingPathComponent("sample.md"))
        app.open(fixtures.appendingPathComponent("media.md"))
        let keep = app.current!
        check("세 문서를 엶", app.documents.items.count == 3)
        press(kVK_Space, characters: " ")
        press(kVK_ANSI_B, characters: "b")
        press(kVK_ANSI_O, characters: "O", flags: .shift)
        check("Space b O는 지금 문서만 남김", app.documents.items.count == 1 && app.current === keep && app.tabs.isHidden, "\(app.documents.items.map(\.name))")
        app.open(fixtures.appendingPathComponent("sample.md"))
        let tab = app.tabs.arrangedSubviews.first { ($0 as? NSButton)?.title == keep.name } as? NSButton
        let others = tab?.menu?.items.first { $0.title == "다른 문서 모두 닫기" }
        check("탭 메뉴에 다른 문서 닫기", others != nil)
        if let others { app.tabMenuChosen(others) }
        check("탭 메뉴는 누른 탭을 남김", app.documents.items.count == 1 && app.current === keep)
        app.closeAllDocuments()
        check("모든 문서를 닫으면 빈 문서 하나", app.documents.items.count == 1 && app.current !== keep && editor.text.length == 0)

        app.load("첫 글")
        check("문서가 하나면 탭이 없음", app.tabs.isHidden)

        app.open(fixtures.appendingPathComponent("sample.md"))
        check("파일을 열면 새 탭", app.documents.items.count == 2 && !app.tabs.isHidden)
        check("연 파일이 보임", app.current.name == "sample.md" && editor.text.hasPrefix("# MdPad"))
        view.vim?.enterNormal()
        press(kVK_ANSI_X, characters: "x")
        check("고친 문서는 탭에 * 표시", app.tabLabels.contains("*sample.md"), "\(app.tabLabels)")
        check("창에도 표시", window.isDocumentEdited)

        app.previousDocument()
        check("이전 문서로", app.current.name == "제목 없음" && editor.text as String == "첫 글")
        check("다른 문서는 실행 취소 기록이 따로", !editor.canUndo)
        check("고치지 않은 문서는 창에 표시가 없음", !window.isDocumentEdited)
        app.nextDocument()
        check("다시 다음 문서로", app.current.name == "sample.md" && editor.text.hasPrefix(" MdPad"))
        check("돌아온 문서의 실행 취소 기록", editor.canUndo)

        app.open(fixtures.appendingPathComponent("sample.md"))
        check("이미 열린 파일을 다시 열면 그 문서로", app.documents.items.count == 2)
        check(":e는 없는 파일을 새 문서로 엶", app.openPath("새 글.md") == nil && app.current.name == "새 글.md" && app.documents.items.count == 3)
        app.removeDocument(app.current)
        check("문서를 닫으면 바로 전 문서로", app.documents.items.count == 2 && app.current.name == "sample.md")
        app.removeDocument(app.current)
        app.removeDocument(app.current)
        check("마지막 문서를 닫으면 빈 문서", app.documents.items.count == 1 && app.current.isBlank)
    }

    // 찾기 창: 제목, 줄, 폴더에서 찾기.
    func pickers() {
        let picker = app.picker
        app.load("# 첫째\n가\n## 둘째\n나\n# 셋째")
        view.vim?.enterNormal()
        editor.select(5)
        app.pickHeading()
        check("제목 목록", picker.model.results.map(\.label) == ["◉ 첫째", "  ○ 둘째", "◉ 셋째"], "\(picker.model.results.map(\.label))")
        check("지금 구역의 제목에서 시작", picker.model.selected == 0)
        type("ㅅ")
        check("초성으로 찾음", picker.model.results.map(\.label) == ["◉ 셋째"], "\(picker.model.results.map(\.label))")
        picker.acceptSelected()
        check("고른 제목으로 감", editor.selectionStart == 15 && !picker.isOpen, "\(editor.selectionStart)")
        press(kVK_ANSI_O, characters: "\u{1d}", flags: .control)
        check("Ctrl+O로 돌아옴", editor.selectionStart == 5, "\(editor.selectionStart)")

        app.pickLine()
        type("나")
        picker.acceptSelected()
        check("줄 찾기", editor.selectionStart == 13, "\(editor.selectionStart)")

        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../tests/fixtures").standardized
        app.open(fixtures.appendingPathComponent("sample.md"))
        app.pickFolderSearch()
        type("인용문")
        // 프로젝트 폴더(.git이 있는 곳)인 저장소 전체에서 찾는다.
        let media = "tests/fixtures/media.md"
        check("폴더에서 찾음", waitUntil { picker.model.results.contains { $0.label.hasPrefix(media) } }, "\(picker.model.results.map(\.label))")
        if let index = picker.model.results.firstIndex(where: { $0.label.hasPrefix(media) }) { picker.select(index) }
        picker.acceptSelected()
        check("찾은 파일을 엶", app.path?.lastPathComponent == "media.md" && editor.selectedText.isEmpty)
        check("찾은 곳에 커서", (editor.text as NSString).substring(from: editor.selectionStart).hasPrefix("인용문"), "\(editor.selectionStart) \(app.current.name) \(String((editor.text as NSString).substring(from: min(editor.selectionStart, editor.text.length)).prefix(20)))")

        app.pickFile()
        check("파일 목록을 읽음", waitUntil { picker.model.results.count >= 3 }, "\(picker.model.results.count)")
        type("fixtures pic")
        check("파일 이름으로 찾음", picker.model.results.first?.label == "tests/fixtures/pic.svg", "\(picker.model.results.prefix(3).map(\.label))")
        picker.close()
        check("Esc로 닫음", !picker.isOpen)

        // 창 밖을 누르면 닫고, 후보 목록을 누르는 것은 창 안이라 그대로 둔다.
        app.openKeySearch()
        window.makeFirstResponder(picker.table)
        settle()
        check("후보 목록을 눌러도 열려 있음", picker.isOpen)
        window.makeFirstResponder(picker.input)
        settle()
        check("입력칸으로 돌아와도 열려 있음", picker.isOpen)
        window.makeFirstResponder(view)
        check("편집기를 누르면 닫힘", waitUntil { !picker.isOpen } && window.firstResponder === view)
    }

    func findBar() {
        let bar = app.findBar
        app.load("one two one\nONE")
        view.setSelectedRange(NSRange(location: 4, length: 3))
        bar.open(replace: true)
        check("고른 글을 찾음", bar.query == "two")
        check("찾은 곳으로 감", editor.selectionStart == 4)

        bar.findField.stringValue = "one"
        bar.update(jumpFromOrigin: true)
        check("찾기를 시작한 곳 뒤의 첫 일치", bar.count.stringValue == "2/3", bar.count.stringValue)
        check("찾은 곳 표시", editor.highlightRanges().count == 3)
        bar.step(forward: true)
        check("소문자는 대소문자를 가리지 않음", editor.selectionStart == 12, "\(editor.selectionStart)")
        bar.step(forward: true)
        check("끝에서 처음으로 돌아감", editor.selectionStart == 0, "\(editor.selectionStart)")

        bar.replaceField.stringValue = "1"
        bar.replaceOne()
        check("하나 바꿈", editor.store.text as String == "1 two one\nONE", editor.store.text as String)
        check("다음 곳으로 감", editor.selectionStart == 6, "\(editor.selectionStart)")
        bar.replaceAll()
        check("모두 바꿈", editor.store.text as String == "1 two 1\n1", editor.store.text as String)
        check("바꾼 수", bar.count.stringValue == "2곳 바꿈", bar.count.stringValue)

        // 실행 취소 묶음은 키를 누를 때마다 나뉘는데, 이 검사는 한 번의 이벤트 안에서 돌므로 새 글에서 확인한다.
        app.load("a a a")
        bar.findField.stringValue = "a"
        bar.replaceField.stringValue = "b"
        bar.replaceAll()
        press(kVK_ANSI_U, characters: "u")
        check("모두 바꾸기는 한 번에 되돌림", editor.store.text as String == "a a a", editor.store.text as String)

        bar.close()
        check("닫으면 표시를 지움", editor.highlight == nil && !bar.isOpen)
    }

    // 앱에 넣은 Maple Mono NF KR로 영문, 한글, 아이콘을 그리고, 굵게·기울임 모양도 앱 글꼴에 있다.
    func fonts() {
        let font = AppDelegate.writingFont(15)
        check("앱 글꼴", font.familyName == "Maple Mono NF KR", font.familyName ?? "nil")
        let glyphs = { (text: String) -> Bool in
            let units = Array(text.utf16)
            var found = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(font as CTFont, units, &found, units.count) && !found.contains(0)
        }
        check("앱 글꼴에 한글이 있음", glyphs("한글"))
        check("앱 글꼴에 아이콘이 있음", glyphs("\u{F07B}"))
        let manager = NSFontManager.shared
        for (name, traits) in [("굵게", NSFontTraitMask.boldFontMask), ("기울임", .italicFontMask), ("굵은 기울임", [.boldFontMask, .italicFontMask])] {
            let converted = manager.convert(font, toHaveTrait: traits)
            check("앱 글꼴의 \(name)", converted.familyName == "Maple Mono NF KR" && manager.traits(of: converted).contains(traits), converted.fontName)
        }
    }

    // 줄 번호와 상대 줄 번호. 상대 줄 번호는 접혀서 숨은 줄을 세지 않고, 구역만 보기 중에는 구역의 첫 줄이 1이다.
    // 글자 크기를 바꾸고 다음 실행에도 기억한다.
    func fontSize() {
        let before = app.fontSize
        app.setFontSize(before + 2)
        check("편집기 글자", Int(app.view.font?.pointSize ?? 0) == before + 2 && UserDefaults.standard.integer(forKey: AppDelegate.fontSizeKey) == before + 2)
        app.setFontSize(before)
    }

    func lineNumbers() {
        let ruler = app.lineNumbers!
        let scroll = view.enclosingScrollView!
        app.load("# A\na\nb\n# B\nc\n## C\nd\ne\n# D\nf")
        func labels() -> String {
            ruler.display()
            return ruler.visibleLabels().map(\.text).joined(separator: " ")
        }
        func caretLabel() -> String { ruler.visibleLabels().first { $0.isCaretLine }?.text ?? "" }
        check("처음에는 줄 번호 칸이 없음", !scroll.rulersVisible && labels().isEmpty)

        app.setLineNumbers(number: true, relative: nil)
        check("줄 번호", labels() == "1 2 3 4 5 6 7 8 9 10", labels())
        check("줄 번호 칸이 보임", scroll.rulersVisible && ruler.ruleThickness > 0, "\(ruler.ruleThickness)")
        // 글은 줄 번호 칸 오른쪽에서 시작하고, 폭도 그만큼 줄어든다.
        let clip = scroll.contentView
        let textLeft = view.convert(NSPoint(x: view.textContainerOrigin.x, y: 0), to: scroll).x
        check("글이 줄 번호 칸에 가리지 않음", textLeft >= ruler.frame.maxX + 4, "\(textLeft) \(ruler.frame)")
        check("글 폭이 줄 번호 칸만큼 줄어듦", abs(view.frame.width - (clip.bounds.width - ruler.ruleThickness)) < 0.5, "\(view.frame.width) \(clip.bounds)")
        check("줄 번호를 기억", UserDefaults.standard.bool(forKey: AppDelegate.lineNumbersKey) && app.lineNumbersMenuItem?.state == .on)
        let lines = ruler.visibleLabels()
        check("번호는 줄마다 아래로", zip(lines, lines.dropFirst()).allSatisfy { $0.baseline < $1.baseline })
        // 번호의 기준선이 그 줄 글자의 기준선과 같다.
        let glyph = layout.glyphIndexForCharacter(at: (editor.text as NSString).range(of: "# B").location)
        let textBaseline = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y + view.textContainerOrigin.y
        check("번호가 글과 같은 높이", abs(lines[3].baseline - textBaseline) < 0.5, "\(lines[3].baseline) \(textBaseline)")

        editor.select((editor.text as NSString).range(of: "c").location)
        view.vim?.syncFromEditor()
        app.setLineNumbers(number: false, relative: true)
        check("상대 줄 번호", labels() == "4 3 2 1 0 1 2 3 4 5", labels())
        check("상대 줄 번호의 커서 줄은 0", caretLabel() == "0")
        app.setLineNumbers(number: true, relative: true)
        check("둘 다 켜면 커서 줄만 진짜 번호", labels() == "4 3 2 1 5 1 2 3 4 5", labels())

        // 커서가 움직이면 번호가 바뀐다.
        editor.select((editor.text as NSString).range(of: "f").location)
        settle()
        check("커서를 따라 바뀜", labels() == "9 8 7 6 5 4 3 2 1 10", labels())

        // 접힌 줄은 세지 않는다. 5j가 '5'라고 적힌 줄로 간다.
        editor.select(0)
        editor.folds.close(0)
        editor.folds.close((editor.text as NSString).range(of: "## C").location)
        settle()
        check("접힌 줄은 번호가 없고 세지 않음", labels() == "1 1 2 3 4 5", labels())
        app.setLineNumbers(number: true, relative: false)
        check("접혀도 줄 번호는 진짜 번호", labels() == "1 4 5 6 9 10", labels())
        app.setLineNumbers(number: false, relative: true)
        editor.folds.openAll()

        // 구역만 보기 중에는 구역의 첫 줄이 1이다.
        app.setLineNumbers(number: true, relative: false)
        editor.select((editor.text as NSString).range(of: "c").location)
        app.toggleNarrow()
        settle()
        check("구역만 보기는 구역의 첫 줄이 1", labels() == "1 2 3 4 5", labels())
        app.toggleNarrow()

        // 줄이 늘면 번호도 는다. 자리 수가 바뀌면 칸이 넓어진다.
        let narrow = ruler.ruleThickness
        app.load((1...120).map { "줄 \($0)" }.joined(separator: "\n"))
        settle()
        check("세 자리면 칸이 넓어짐", ruler.ruleThickness > narrow, "\(narrow) → \(ruler.ruleThickness)")
        editor.select(editor.text.length)
        editor.scrollIntoView(editor.text.length)
        settle()
        check("굴려도 보이는 줄의 번호", labels().hasSuffix("119 120"), labels())
        app.load((1...120).map { "줄 \($0)" }.joined(separator: "\n") + "\n")
        editor.select(editor.text.length)
        editor.scrollIntoView(editor.text.length)
        settle()
        check("글 끝의 빈 줄도 번호", labels().hasSuffix("120 121"), labels())

        // :set으로 켜고 끈다.
        view.vim?.executeCommandLine(":", "set nonu rnu")
        check(":set nonu rnu", !ruler.number && ruler.relative && app.relativeLineNumbersMenuItem?.state == .on && app.lineNumbersMenuItem?.state == .off)
        view.vim?.executeCommandLine(":", "set rnu!")
        check(":set rnu!는 끔", !ruler.isShown && !scroll.rulersVisible)
        check("끄면 글 폭이 돌아옴", abs(view.frame.width - clip.bounds.width) < 0.5 && clip.bounds.minX == 0, "\(view.frame.width) \(clip.bounds)")
        check("끈 것을 기억", !UserDefaults.standard.bool(forKey: AppDelegate.relativeLineNumbersKey))
    }

    // 끝낼 때의 문서, 커서, 사이드바, 집중 모드를 저장하고 다시 연다. 없어진 파일은 건너뛰고 알린다.
    func sessionRestore() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-session-\(UUID().uuidString)").standardizedFileURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("가.md")
        let second = folder.appendingPathComponent("나.md")
        try? "# 가\n첫 줄\n둘째 줄".write(to: first, atomically: true, encoding: .utf8)
        try? "# 나\n글".write(to: second, atomically: true, encoding: .utf8)

        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.load("")
        app.open(first)
        app.goTo(6, record: false)
        app.open(second)
        app.goTo(4, record: false)
        app.open(first)
        let saved = app.currentSession()
        check("열린 문서와 커서를 기억", saved.documents == [Session.Document(path: first.path, caret: 6), Session.Document(path: second.path, caret: 4)] && saved.current == 0, "\(saved)")
        app.saveSession()
        check("끝낼 때의 상태를 파일에 씀", Session.load(AppDelegate.sessionFile) == saved)

        // 다 닫은 뒤 다시 연다. 그사이 없어진 파일이 하나 있고, 사이드바와 집중 모드도 켜져 있었다.
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.removeDocument(app.current)
        var last = saved
        last.documents.insert(Session.Document(path: folder.appendingPathComponent("없어진.md").path, caret: 0), at: 1)
        last.sidebarOpen = true
        last.zen = true
        app.restore(last)
        check("열려 있던 문서를 다시 엶", app.documents.items.compactMap { $0.path?.lastPathComponent } == ["가.md", "나.md"], "\(app.documents.items.map(\.name))")
        check("보던 문서와 커서로 돌아감", app.current.path == first && app.view.selectedRange().location == 6, "\(app.current.name) \(app.view.selectedRange().location)")
        check("다른 문서의 커서도 돌아감", app.documents.items.first { $0.path == second }?.state.caret == 4)
        check("없어진 파일은 건너뛰고 알림", app.status.stringValue.contains("1개"), app.status.stringValue)
        check("집중 모드로 돌아감", app.isZen && app.sidebarBeforeZen)
        app.toggleZen(fullscreen: false)
        check("집중 모드를 나가면 사이드바가 열려 있음", app.isSidebarOpen)
        app.closeSidebar()
    }

    // 시작 대시보드: 빠른 실행, 최근 파일, 지난 세션 이어하기, 키보드 이동, 세션 보호를 본다.
    func dashboard() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-dashboard-\(UUID().uuidString)").standardizedFileURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let noteA = folder.appendingPathComponent("알파.md")
        let noteB = folder.appendingPathComponent("베타.md")
        try? "# 알파\n첫째 문서".write(to: noteA, atomically: true, encoding: .utf8)
        try? "# 베타\n둘째 문서".write(to: noteB, atomically: true, encoding: .utf8)

        // 지난 세션 파일과 최근 파일을 준비한다.
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.load("")
        app.open(noteA)
        app.open(noteB)
        app.saveSession()
        let savedOnDisk = Session.load(AppDelegate.sessionFile)
        check("대시보드 검사 전 세션을 저장함", savedOnDisk?.documents.count == 2)

        // 모든 문서를 닫고 빈 상태에서 대시보드를 연다.
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.removeDocument(app.current)
        app.pendingSession = savedOnDisk
        app.showDashboard()
        settle()
        check("대시보드가 열리고 포커스를 받음", app.isDashboardOpen && window.firstResponder === app.dashboard && window.title == "MdPad", window.title)
        check("지난 세션 이어하기 항목이 맨 위", app.dashboard.items.first?.id == "restore-session", "\(app.dashboard.items.map(\.id))")
        check("최근 파일 목록에 베타·알파가 들어감", app.dashboard.items.contains { $0.title == "베타.md" } && app.dashboard.items.contains { $0.title == "알파.md" })

        // 대시보드만 보고 종료해도 지난 세션 파일(session.json)이 빈 세션으로 덮어써지지 않는다.
        app.saveSession()
        check("대시보드 상태에서 saveSession은 지난 세션을 보존", Session.load(AppDelegate.sessionFile) == savedOnDisk)

        // j / k 키로 선택 이동.
        app.dashboard.keyDown(with: keyEvent(kVK_ANSI_J, "j"))
        check("j로 다음 항목 이동", app.dashboard.selectedIndex == 1, "\(app.dashboard.selectedIndex)")
        app.dashboard.keyDown(with: keyEvent(kVK_ANSI_K, "k"))
        check("k로 이전 항목 이동", app.dashboard.selectedIndex == 0, "\(app.dashboard.selectedIndex)")

        // Esc로 닫으면 편집기로 돌아간다.
        app.dashboard.keyDown(with: keyEvent(kVK_Escape, "\u{1b}"))
        check("Esc로 대시보드 닫기", !app.isDashboardOpen && window.firstResponder === view)
        check("종료 항목은 q", app.dashboard.items.first { $0.id == "quit" }?.key == "q", "\(app.dashboard.items.map(\.id))")

        // 다시 열어 '1' 키로 첫 번째 최근 파일(베타.md)을 바로 연다.
        app.showDashboard()
        app.dashboard.keyDown(with: keyEvent(kVK_ANSI_1, "1"))
        settle()
        check("숫자 1로 최근 파일 바로 열기", !app.isDashboardOpen && app.current.path == noteB && window.firstResponder === view, app.current.name)

        // 다시 빈 문서로 만들고 대시보드에서 'r' 키로 지난 세션을 이어한다.
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.removeDocument(app.current)
        app.pendingSession = savedOnDisk
        app.showDashboard()
        app.dashboard.keyDown(with: keyEvent(kVK_ANSI_R, "r"))
        settle()
        check("r 키로 지난 세션 복원", !app.isDashboardOpen && app.documents.items.compactMap { $0.path?.lastPathComponent } == ["알파.md", "베타.md"], "\(app.documents.items.map(\.name))")

        // 'e' 키나 ⌘N은 빈 문서로 시작한다.
        while app.documents.items.count > 1 { app.removeDocument(app.current) }
        app.removeDocument(app.current)
        app.pendingSession = savedOnDisk
        app.showDashboard()
        if let folder = ProcessInfo.processInfo.environment["MDPAD_SNAPSHOT_DIR"] {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            window.setContentSize(NSSize(width: 900, height: 640))
            for (theme, name) in [("catppuccin-mocha", "dashboard-dark.png"), (Theme.defaultID, "dashboard-light.png")] {
                app.setTheme(theme)
                settle()
                window.contentView?.layoutSubtreeIfNeeded()
                let target = app.dashboard
                if let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) {
                    target.cacheDisplay(in: target.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                }
            }
        }
        app.newDocument()
        check("⌘N으로 대시보드를 닫고 빈 문서 시작", !app.isDashboardOpen && window.firstResponder === view)
    }

    // 테마를 고르면 편집기, 화면 둘레, 미리보기가 테마 색이 되고 편집기의 마크다운에 색을 칠한다.
    func themes() {
        check("테마를 읽음", app.themes.count >= 9 && app.themes.first?.id == Theme.defaultID, "\(app.themes.map(\.id))")
        app.load("# 제목\n\n본문 **굵게** 와 `코드`\n\n- [링크](a.md)\n")
        app.setTheme("tokyonight-night")
        let night = app.themes.first { $0.id == "tokyonight-night" }!
        func same(_ color: Any?, _ key: String) -> Bool {
            guard let a = (color as? NSColor)?.usingColorSpace(.sRGB), let b = NSColor(night, key)?.usingColorSpace(.sRGB) else { return false }
            return abs(a.redComponent - b.redComponent) < 0.01 && abs(a.greenComponent - b.greenComponent) < 0.01 && abs(a.blueComponent - b.blueComponent) < 0.01
        }
        func painted(_ at: Int) -> Any? { app.layout.temporaryAttribute(.foregroundColor, atCharacterIndex: at, effectiveRange: nil) }
        let text = { self.editor.text as NSString }
        check("편집기 배경과 글자", same(view.backgroundColor, "background") && same(view.typingAttributes[.foregroundColor], "foreground"))
        check("어두운 테마는 어두운 화면", NSApp.appearance?.name == .darkAqua)
        check("제목에 색", same(painted(0), "heading1"))
        check("굵게와 인라인 코드에 색", same(painted(text().range(of: "**굵게**").location), "strong") && same(painted(text().range(of: "`코드`").location), "code"))
        check("링크와 목록 기호에 색", same(painted(text().range(of: "[링크]").location), "link") && same(painted(text().range(of: "- [").location), "marker"))
        app.load("# 제목\n\n본문 **굵게** 와 `코드`\n\n- [링크](a.md)\n")
        check("테마를 고른 뒤 연 글도 테마 글자색", same(view.textStorage?.attribute(.foregroundColor, at: 3, effectiveRange: nil), "foreground") && same(painted(0), "heading1"))
        editor.replace(0, 0, "## 둘\n")
        check("글을 고치면 다시 칠함", same(painted(0), "heading2") && same(painted(text().range(of: "# 제목").location), "heading1"))

        // 고르는 동안 바로 바뀌고, 고르지 않고 닫으면 돌아온다. 고르면 기억한다.
        app.pickTheme()
        app.picker.move(1)
        check("고르는 동안 바로 바뀜", app.themeID != "tokyonight-night" && app.theme?.id == app.themeID, app.themeID)
        app.picker.close()
        check("고르지 않고 닫으면 돌아옴", waitUntil { app.themeID == "tokyonight-night" } && UserDefaults.standard.string(forKey: AppDelegate.themeKey) == "tokyonight-night")
        app.pickTheme()
        app.picker.move(2)
        let picked = app.themeID
        app.picker.acceptSelected()
        settle()
        check("고른 테마를 기억", app.themeID == picked && picked != "tokyonight-night" && UserDefaults.standard.string(forKey: AppDelegate.themeKey) == picked, picked)

        app.setTheme(Theme.systemID)
        check("시스템 따라가기는 Latte나 Mocha", [Theme.systemLight, Theme.systemDark].contains(app.theme?.id ?? "") && NSApp.appearance == nil, app.theme?.id ?? "")
        check("메뉴의 고른 테마에 체크 표시", app.themeMenu.items.first { $0.representedObject as? String == Theme.systemID }?.state == .on)

        // 테마마다 화면을 그림으로 남긴다.
        if let folder = ProcessInfo.processInfo.environment["MDPAD_SNAPSHOT_DIR"] {
            if app.isSidebarOpen { app.closeSidebar() }
            window.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 680), display: true)
            app.load("# 테마 미리보기\n\n## 둘째 제목\n\n본문에 **굵은 글**, *기울인 글*, `인라인 코드`, [링크](https://example.com)가 있습니다.\n\n- [ ] 할 일\n- [x] 끝낸 일\n  1. 번호 목록\n\n> 인용한 글\n\n### 셋째 제목\n\n```swift\nlet answer = 42\n```\n")
            for theme in app.themes {
                app.setTheme(theme.id)
                editor.select(0)
                view.enclosingScrollView?.contentView.scroll(to: .zero)
                settle()
                let content = window.contentView!
                if let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                    content.cacheDisplay(in: content.bounds, to: image)
                    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("theme-\(theme.id).png"))
                }
            }
        }
        app.setTheme(Theme.defaultID)
    }

    // Normal 모드의 블록 커서는 커서 아래 글자의 폭이다. 글꼴의 가장 넓은 글자 폭이 아니다.
    func blockCursor() {
        app.load("ab가😀\n")
        view.vim?.enterNormal()
        let a = ("a" as NSString).size(withAttributes: [.font: view.font!]).width
        let widest = view.font!.maximumAdvancement.width
        editor.select(0)
        check("영문 위의 커서는 영문 한 글자 폭", abs(view.blockRect(NSRect(x: 0, y: 0, width: 1, height: 10)).width - a) < 0.5 && a < widest - 1, "\(view.blockRect(NSRect(x: 0, y: 0, width: 1, height: 10)).width) / \(a) / \(widest)")
        let hangul = view.characterWidth(at: 2)
        // Maple Mono NF KR의 한글은 영문 두 칸 폭이다.
        check("한글 위의 커서는 한글 한 글자 폭", abs(hangul - 2 * a) < 0.5, "\(hangul) / \(a)")
        check("두 코드로 된 글자도 한 글자로 잼", view.characterWidth(at: 3) > a, "\(view.characterWidth(at: 3))")
        check("줄 끝의 커서는 영문 한 글자 폭", abs(view.characterWidth(at: 5) - a) < 0.5 && abs(view.characterWidth(at: 6) - a) < 0.5)
    }

    // 편집기 안의 글 모양. 커서가 없는 줄의 꾸밈 기호를 숨기고, 제목은 크게, 굵게·기울임은 그 글꼴로 그린다.
    func editorLook() {
        if !app.scaleHeadings || !app.hideMarkup { app.setEditorLook(scaleHeadings: true, hideMarkup: true) }
        view.vim?.enterNormal()
        let text = "# 제목\n\n앞 **굵게** *기울임* 뒤\n- [ ] 할 일\n끝 -> 줄"
        app.load(text)
        let ns = text as NSString
        editor.select(ns.length)
        settle()
        layout.ensureLayout(for: view.textContainer!)
        func glyphHidden(_ index: Int) -> Bool { layout.propertyForGlyph(at: layout.glyphIndexForCharacter(at: index)).contains(.null) }
        func font(_ index: Int) -> NSFont { view.textStorage!.attribute(.font, at: index, effectiveRange: nil) as! NSFont }
        let strong = ns.range(of: "**굵게**").location
        let emphasis = ns.range(of: "*기울임*").location
        let checkbox = ns.range(of: "[ ]").location
        let base = AppDelegate.writingFont(app.fontSize).pointSize

        check("커서가 없는 줄의 별표를 숨김", glyphHidden(strong) && glyphHidden(strong + 1) && glyphHidden(strong + 4) && !glyphHidden(strong + 2))
        check("기울임의 별표를 숨김", glyphHidden(emphasis) && glyphHidden(emphasis + 4))
        check("제목의 #은 아이콘 자리로 남음", !glyphHidden(0) && !glyphHidden(1) && layout.mark(at: 0)?.symbol == "◉ ")
        check("체크박스는 기호 한 칸만 남음", !glyphHidden(checkbox) && glyphHidden(checkbox + 1) && glyphHidden(checkbox + 2) && layout.mark(at: checkbox)?.symbol == "☐")
        check("제목은 크게", abs(font(2).pointSize - base * 1.4) < 0.1, "\(font(2).pointSize)")
        check("제목 줄이 본문 줄보다 높음", lineTop(ns.range(of: "앞").location) - lineTop(0) > (lineTop(ns.range(of: "끝").location) - lineTop(checkbox)) + 2)
        let manager = NSFontManager.shared
        check("굵게는 굵은 글꼴", manager.traits(of: font(strong + 2)).contains(.boldFontMask))
        check("기울임은 기울인 글꼴", manager.traits(of: font(emphasis + 1)).contains(.italicFontMask))
        check("나머지는 본문 글꼴", font(ns.range(of: "뒤").location) == AppDelegate.writingFont(app.fontSize))
        let arrow = ns.range(of: "->")
        var languageRange = NSRange()
        let language = view.textStorage!.attribute(AppDelegate.languageKey, at: arrow.location, effectiveRange: &languageRange) as? String
        check("한글 옆의 ->도 영문으로 잡아 합자가 됨", language == "en" && languageRange == arrow, "\(String(describing: language)) \(languageRange)")
        check("한글은 그대로", view.textStorage!.attribute(AppDelegate.languageKey, at: arrow.location - 2, effectiveRange: nil) == nil)

        // 배치할 때 글꼴이 글리프 모양을 바꿔도, 여는 괄호 뒤의 한글처럼 숨긴 글자는 숨긴 채로 둔다.
        app.load("첫\n[할 일](할일.md) 끝")
        editor.select(0)
        app.updateShownLine()
        settle()
        layout.ensureLayout(for: view.textContainer!)
        let address = (editor.store.text).range(of: "(할일.md)")
        func x(_ index: Int) -> CGFloat { layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: index)).x }
        check("링크의 한글 주소도 숨김", (address.location..<NSMaxRange(address)).allSatisfy(glyphHidden), "\((address.location..<NSMaxRange(address)).map(glyphHidden))")
        check("숨긴 한글 주소는 자리를 차지하지 않음", abs(x(NSMaxRange(address)) - x(address.location)) < 0.5, "\(x(NSMaxRange(address)) - x(address.location))")
        app.load(text)
        editor.select(ns.length)
        settle()

        // 커서가 들어온 줄은 기호를 다시 보여 주고, 떠난 줄은 숨긴다.
        editor.select(strong + 3)
        settle()
        check("커서 줄은 기호를 보여 줌", !glyphHidden(strong) && !glyphHidden(strong + 1))
        editor.select(0)
        settle()
        check("커서가 떠난 줄은 다시 숨김", glyphHidden(strong))
        check("커서가 들어온 제목 줄은 #을 보여 줌", layout.mark(at: 0) == nil)

        // Vim 입력 모드에서는 커서 줄의 제목도 본문 크기다. 일반 모드로 돌아오면 다시 키운다.
        view.keyDown(with: keyEvent(kVK_ANSI_A, "a"))
        settle()
        check("입력 모드의 커서 줄 제목은 본문 크기", abs(font(2).pointSize - base) < 0.1, "\(font(2).pointSize)")
        view.keyDown(with: keyEvent(kVK_Escape, "\u{1b}"))
        settle()
        check("일반 모드에서는 다시 크게", abs(font(2).pointSize - base * 1.4) < 0.1, "\(font(2).pointSize)")

        // 글을 고쳐도 꾸밈이 따라온다.
        editor.select(ns.length)
        app.load(text + " **새 굵게**")
        settle()
        let added = (editor.text as NSString).range(of: "새 굵게").location
        check("새로 쓴 굵게도 굵은 글꼴", manager.traits(of: font(added)).contains(.boldFontMask))

        // 끄고 켜기. 다음 실행에도 기억한다.
        app.toggleHideMarkup()
        check("꾸밈 기호 숨기기를 끔", !glyphHidden(strong) && !app.hideMarkup && app.hideMarkupMenuItem.state == .off && UserDefaults.standard.object(forKey: AppDelegate.hideMarkupKey) as? Bool == false)
        app.toggleHeadingSize()
        check("제목 크게를 끔", abs(font(2).pointSize - base) < 0.1 && app.headingSizeMenuItem.state == .off && UserDefaults.standard.object(forKey: AppDelegate.headingSizeKey) as? Bool == false)
        check("제목을 작게 해도 굵게는 굵은 글꼴", manager.traits(of: font(strong + 2)).contains(.boldFontMask))
        app.setEditorLook(scaleHeadings: true, hideMarkup: true)
        check("다시 켬", glyphHidden(strong) && abs(font(2).pointSize - base * 1.4) < 0.1)
    }

    func hiding() {
        app.load("# A\na\n\n# B\nb")
        let line = lineTop(4) - lineTop(0)
        check("줄 높이가 있음", line > 0)
        checkLines("펼친 상태", ["# A", "a", "", "# B", "b"])

        editor.folds.toggle(0)
        checkLines("# A를 접음", ["# A", "# B", "b"])
        check("저장되는 글은 그대로", editor.store.text as String == "# A\na\n\n# B\nb")

        view.setSelectedRange(NSRange(location: 5, length: 0))
        // Normal 모드의 커서는 줄 끝을 넘지 않으므로 접힌 제목의 마지막 글자에 선다.
        check("숨긴 곳에 커서를 두지 않음", view.selectedRange().location == 2, "\(view.selectedRange())")

        editor.folds.openAll()
        checkLines("다시 폄", ["# A", "a", "", "# B", "b"])

        // 글 끝까지 접어도 제목 줄이 남는다.
        editor.select(7)
        editor.folds.toggle(7)
        checkLines("마지막 구역을 접음", ["# A", "a", "", "# B"])
        editor.folds.openAll()

        // CRLF 파일에서도 빈 줄이 남지 않는다.
        app.load("# A\r\na\r\n\r\n# B\r\nb")
        editor.folds.toggle(0)
        checkLines("CRLF", ["# A", "# B", "b"])
        check("CRLF는 그대로", editor.store.text as String == "# A\r\na\r\n\r\n# B\r\nb")
        editor.folds.openAll()
    }

    // 제목이 1,220개인 큰 문서. 접는 데 제목 수 × 글 길이만큼 걸리면 몇 초씩 멈춘다.
    func largeFolds() {
        var text = ""
        for a in 0..<20 {
            text += "# Part \(a)\n\nintro\n\n"
            for b in 0..<10 {
                text += "## Chapter \(a).\(b)\n\nsome text here\n\n"
                for c in 0..<5 {
                    text += "### Section \(a).\(b).\(c)\n\n- item\n  - sub\n- item\n\n```\ncode\n```\n\nparagraph line one\nline two\n\n"
                }
            }
        }
        app.load(text)
        func timed(_ name: String, _ action: () -> Void) -> Double {
            let start = Date()
            action()
            layout.ensureLayout(for: view.textContainer!)
            let ms = Date().timeIntervalSince(start) * 1000
            if ProcessInfo.processInfo.environment["MDPAD_TIMING"] != nil { print("TIME \(name) \(Int(ms)) ms") }
            return ms
        }
        var slowest = 0.0
        slowest = max(slowest, timed("zM") { editor.folds.closeAll() })
        check("zM 뒤 맨 위 제목만 보임", visibleLines().count == 20, "\(visibleLines().count)")
        slowest = max(slowest, timed("zr") { editor.folds.showMoreLevels() })
        slowest = max(slowest, timed("zr") { editor.folds.showMoreLevels() })
        check("zr 두 번 뒤 제목 전체가 보임", visibleLines().count == 1220, "\(visibleLines().count)")
        slowest = max(slowest, timed("zm") { editor.folds.showFewerLevels() })
        slowest = max(slowest, timed("za") { editor.folds.toggle(0) })
        slowest = max(slowest, timed("zR") { editor.folds.openAll() })
        check("큰 문서의 접기가 1초 안에 끝남", slowest < 1000, "\(Int(slowest)) ms")

        // 접힌 큰 문서에서 j, k. 키마다 화면까지 그린다.
        editor.folds.closeAll()
        editor.folds.showMoreLevels()
        editor.folds.showMoreLevels()
        view.vim?.enterNormal()
        editor.select(0)
        func moves(_ name: String, _ keyCode: Int, _ c: String, _ count: Int) -> Double {
            let start = Date()
            for _ in 0..<count {
                view.keyDown(with: keyEvent(keyCode, c))
                app.window.displayIfNeeded()
            }
            let ms = Date().timeIntervalSince(start) * 1000 / Double(count)
            if ProcessInfo.processInfo.environment["MDPAD_TIMING"] != nil { print("TIME \(name) \(String(format: "%.1f", ms)) ms/key") }
            return ms
        }
        let down = moves("folded j", kVK_ANSI_J, "j", 200)
        let up = moves("folded k", kVK_ANSI_K, "k", 200)
        check("접힌 큰 문서에서 j, k가 키마다 100ms 안에 끝남", max(down, up) < 100, "\(down), \(up) ms")
        editor.folds.openAll()
        editor.select(0)
        let open = moves("open j", kVK_ANSI_J, "j", 200)
        check("펼친 큰 문서에서 j가 키마다 100ms 안에 끝남", open < 100, "\(open) ms")

        // 상대 줄 번호는 j마다 보이는 줄의 번호를 모두 다시 그린다. 접힌 곳이 많아도 느려지지 않는다.
        app.setLineNumbers(number: true, relative: true)
        editor.folds.closeAll()
        editor.folds.showMoreLevels()
        editor.folds.showMoreLevels()
        editor.select(0)
        let numbered = moves("folded j with relative numbers", kVK_ANSI_J, "j", 200)
        check("상대 줄 번호를 켜도 j가 키마다 100ms 안에 끝남", numbered < 100, "\(numbered) ms")
        app.setLineNumbers(number: false, relative: false)
        editor.folds.openAll()
    }

    func narrowing() {
        app.load("# A\na\n\n# B\nb\n\n# C\nc")
        editor.narrow(7, 12)
        checkLines("구역만 보기", ["# B", "b"])

        check("구역 밖은 고칠 수 없음", !view.shouldChangeText(in: NSRange(location: 0, length: 1), replacementString: "x"))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        check("구역 밖에 커서를 두지 않음", view.selectedRange().location == 7, "\(view.selectedRange())")
        editor.widen()
        checkLines("넓힘", ["# A", "a", "", "# B", "b", "", "# C", "c"])
    }

    // 입력기가 NSTextView에 보내는 호출 순서 그대로 한글을 조합한다.
    func composition() {
        app.load("")
        view.vim?.process("i")
        let whole = NSRange(location: NSNotFound, length: 0)
        view.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
        view.setMarkedText("하", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
        view.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
        check("조합 중", view.hasMarkedText())
        check("조합 중인 글자는 본문 안에 있음", editor.store.text as String == "한", editor.store.text as String)
        view.insertText("한", replacementRange: whole)
        view.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
        view.setMarkedText("글", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
        check("다음 글자도 조합", editor.store.text as String == "한글", editor.store.text as String)

        press(kVK_Escape, characters: "\u{1b}")
        check("Esc는 조합을 버리지 않음", editor.store.text as String == "한글", editor.store.text as String)
        check("조합이 끝남", !view.hasMarkedText())
        check("Normal 모드", view.vim?.state == .normal)
        check("커서는 마지막 글자 위", view.selectedRange().location == 1, "\(view.selectedRange())")

        // 조합 중에 글이 바뀌어도 접힘이 맞게 움직인다.
        app.load("# A\na\n\n# B\nb")
        editor.folds.toggle(0)
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.vim?.process("A")
        view.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: whole)
        check("조합 글자는 접힘 앞", editor.folds.closed.first?.start == 4, "\(String(describing: editor.folds.closed.first))")
        view.insertText("가", replacementRange: whole)
        check("확정해도 접힘 앞", editor.folds.closed.first?.start == 4, "\(String(describing: editor.folds.closed.first))")
        check("숨은 글은 그대로", editor.store.text as String == "# A가\na\n\n# B\nb", editor.store.text as String)
        press(kVK_Escape, characters: "\u{1b}")
        editor.folds.openAll()
    }

    // 한글 입력 상태에서 h를 누르면 키 이벤트의 글자는 ㅗ다. 물리 키로 판단하므로 h로 동작해야 한다.
    func normalKeysInHangul() {
        app.load("abc\ndef")
        view.vim?.enterNormal()
        press(kVK_ANSI_L, characters: "ㅣ")
        check("ㅣ 키가 l로 동작", view.selectedRange().location == 1, "\(view.selectedRange())")
        press(kVK_ANSI_J, characters: "ㅓ")
        check("ㅓ 키가 j로 동작", view.selectedRange().location == 5, "\(view.selectedRange())")
        press(kVK_ANSI_X, characters: "ㅌ")
        check("ㅌ 키가 x로 동작", editor.store.text as String == "abc\ndf", editor.store.text as String)
        press(kVK_ANSI_X, characters: "X", flags: .shift)
        check("Shift도 읽음: X는 앞 글자를 지움", editor.store.text as String == "abc\nf", editor.store.text as String)
    }

    // 실제 NSUndoManager로 되돌린다.
    func undo() {
        app.load("# A\na\n\n# B\nb")
        view.vim?.enterNormal()
        press(kVK_ANSI_X, characters: "x")
        check("x", editor.store.text as String == " A\na\n\n# B\nb", editor.store.text as String)
        press(kVK_ANSI_U, characters: "u")
        check("u", editor.store.text as String == "# A\na\n\n# B\nb", editor.store.text as String)
        press(kVK_ANSI_R, characters: "\u{12}", flags: .control)
        check("Ctrl+R", editor.store.text as String == " A\na\n\n# B\nb", editor.store.text as String)
        press(kVK_ANSI_U, characters: "u")

        editor.folds.toggle(0)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        press(kVK_ANSI_D, characters: "d")
        press(kVK_ANSI_D, characters: "d")
        check("접힌 줄 dd", editor.store.text as String == "# B\nb", editor.store.text as String)
        check("접힘이 사라짐", editor.folds.closed.isEmpty)
        press(kVK_ANSI_U, characters: "u")
        check("dd를 u로 되돌림", editor.store.text as String == "# A\na\n\n# B\nb", editor.store.text as String)

        // 구역 밖의 변경은 되돌리지 않는다.
        app.load("# A\na\n\n# B\nb")
        view.vim?.enterNormal()
        press(kVK_ANSI_X, characters: "x")
        editor.narrow(6, 11)
        view.setSelectedRange(NSRange(location: 6, length: 0))
        press(kVK_ANSI_U, characters: "u")
        check("구역 밖은 되돌리지 않음", editor.store.text as String == " A\na\n\n# B\nb", editor.store.text as String)
        check("구역이 그대로", editor.isNarrowed && editor.text as String == "# B\nb", editor.text as String)
        // 거부한 이유를 알리는 것은 spec/cases/narrow.json이 본다. 이 검사는 한 이벤트 안에서 돌아 x와 u가 한 실행 취소 묶음이 된다.
        editor.widen()
    }

    // 노트 잇기, 읽기 메모, 장면 버전 비교, 글쓰기 규칙 패널, (AI) 색 구분, 브리지 확장을 실제 창에서 확인한다.
    func writingFeatures() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mdpad-writing-ui-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let prevNotes = NotesFolder.chosen
        NotesFolder.chosen = folder.path
        defer {
            if app.isRulesOpen { app.showRules(false) }
            while app.panes.count > 1 { _ = app.closePane() }
            NotesFolder.chosen = prevNotes
            try? FileManager.default.removeItem(at: folder)
        }

        // 1. (AI) 색 구분: AI 줄은 marker 색, 그 안의 링크는 link 색을 지킨다.
        app.load("- 내 말\n- (AI) 꺼낸 [링크](a.md) 말\n")
        app.applySyntax()
        let storage = view.textStorage!
        let aiTextAt = (storage.string as NSString).range(of: "꺼낸").location
        let linkAt = (storage.string as NSString).range(of: "[링크]").location
        let aiColor = app.layout.temporaryAttribute(.foregroundColor, atCharacterIndex: aiTextAt, effectiveRange: nil) as? NSColor
        let linkColor = app.layout.temporaryAttribute(.foregroundColor, atCharacterIndex: linkAt, effectiveRange: nil) as? NSColor
        let expectedMarker = app.theme.flatMap { NSColor($0, "marker") }
        let expectedLink = app.theme.flatMap { NSColor($0, "link") }
        check("writing: AI 말에 marker 색을 입힘", aiColor == expectedMarker, "\(String(describing: aiColor))")
        check("writing: AI 말 안의 링크는 link 색을 지킴", linkColor == expectedLink, "\(String(describing: linkColor))")

        // 2. 구역을 새 노트로 빼기
        let srcURL = folder.appendingPathComponent("원고.md")
        try? "# 원고\n\n## 장면 1\n도현은 문을 열었다.\n\n## 장면 2\n끝.\n".write(to: srcURL, atomically: true, encoding: .utf8)
        _ = app.openFile(srcURL)
        let secAt = (editor.text as NSString).range(of: "도현은").location
        let section = NoteLinks.sectionAt(editor.text, secAt)!
        let movedURL = folder.appendingPathComponent("장면_1.md")
        app.moveSection(document: app.current, source: srcURL.path, section: section, notePath: movedURL.path, title: "장면 1")
        check("writing: 새 노트 파일이 생기고 열림", FileManager.default.fileExists(atPath: movedURL.path) && app.current.path?.standardizedFileURL == movedURL.standardizedFileURL)
        let leftText = (try? String(contentsOf: srcURL, encoding: .utf8)) ?? ""
        check("writing: 원래 글에 링크가 남고 자동 저장됨", leftText.contains("[장면 1](장면_1.md)") && !leftText.contains("도현은 문을 열었다."))

        // 3. 읽기 메모 남기기와 밑줄 로드 + get_active visible lines
        _ = app.openFile(movedURL)
        app.saveReadingNote(source: movedURL.path, sourceText: app.current.text, quote: "도현은 문을 열었다.", comment: "조금 급하다")
        check("writing: 읽기 메모 파일이 생기고 밑줄 대상이 올라옴", app.layout.readingNotes.count == 1 && app.layout.readingNotes[0].comment == "조금 급하다")
        let activeResp = app.handleBridge(BridgeRequest("get_active"))
        check("writing: get_active가 화면 줄 범위를 알려 줌", (activeResp.visibleFirstLine ?? 0) >= 1 && (activeResp.visibleLastLine ?? 0) >= (activeResp.visibleFirstLine ?? 0))

        // 4. 장면 버전 남기기와 나란히 비교(diff) + 브리지 open(heading) & compare
        app.saveVersion()
        let versions = SceneVersions.list(movedURL.path)
        check("writing: 장면 버전이 남음", versions.count == 1)
        let editRange = (app.current.text as NSString).range(of: "열었다")
        app.externalEdit { editor.replace(editRange.location, editRange.length, "닫았다") }
        let compProblem = app.compareWith(versions[0].path)
        check("writing: 버전 비교가 오른쪽 칸을 열고 양쪽에 다른 곳을 칠함",
              compProblem == nil && app.panes.count == 2 && app.panes.allSatisfy { !$0.changeMarks.isEmpty })
        while app.panes.count > 1 { _ = app.closePane() }
        check("writing: 칸을 닫으면 비교 표시가 사라짐", app.panes[0].changeMarks.isEmpty)

        let bridgeComp = app.handleBridge(BridgeRequest("compare", path: versions[0].path))
        check("writing: 브리지 compare가 나란히 띄움", bridgeComp.ok && app.panes.count == 2)
        while app.panes.count > 1 { _ = app.closePane() }

        let openHeading = app.handleBridge(BridgeRequest("open", path: srcURL.path, heading: "장면 2"))
        let expectedHeadingAt = NoteLinks.headingStart(editor.text, query: "장면 2")
        check("writing: 브리지 open이 heading으로 이동", openHeading.ok && editor.selectionStart == expectedHeadingAt)

        // 5. 글쓰기 규칙 사이드 패널: 구역 표시, 접기, 체크, 링크 이동
        let rulesURL = folder.appendingPathComponent("문장_규칙.md")
        try? "# 규칙\n\n## 문장 규칙\n[원고](원고.md#장면-2)에서 뽑음\n\n1. 짧게 쓰기\n   - 한 문장에 하나만\n\n## 이야기 규칙\n1. 이유 먼저\n".write(to: rulesURL, atomically: true, encoding: .utf8)
        _ = app.openFile(movedURL)
        app.showRules(true)
        // 비동기 로드 대기
        for _ in 0..<40 {
            if !app.rulesData.isEmpty { break }
            settle()
        }
        check("writing: 규칙 패널이 열리고 2개 구역을 읽음", app.isRulesOpen && app.rulesData.count == 2, "\(app.rulesData.count)")
        app.setRuleChecked("짧게 쓰기", true)
        app.countRules()
        check("writing: 규칙 체크 수가 제목에 반영됨", app.rulesPanel.titleLabel.stringValue == "글쓰기 규칙 1/2", app.rulesPanel.titleLabel.stringValue)
        let firstKey = AppDelegate.ruleKey(app.rulesData[1].file, app.rulesData[1].section)
        app.foldedRules.insert(firstKey)
        app.buildRules()
        check("writing: 접은 구역은 총 개수에서 빠짐", app.rulesPanel.titleLabel.stringValue == "글쓰기 규칙 1/1", app.rulesPanel.titleLabel.stringValue)
        let linkErr = app.linkProblem("원고.md#장면-2", from: rulesURL)
        check("writing: 규칙 패널 링크가 대상 노트와 제목으로 이동", linkErr == nil && app.current.path?.standardizedFileURL == srcURL.standardizedFileURL)
        app.foldedRules.remove(firstKey)
        app.showRules(false)
    }
}

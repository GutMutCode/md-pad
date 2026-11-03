import AppKit
import Carbon.HIToolbox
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
    func visibleLines() -> [(text: String, top: CGFloat)] {
        layout.ensureLayout(for: view.textContainer!)
        let text = editor.store.text
        var lines: [(String, CGFloat)] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, glyphs, _ in
            guard rect.height > 0 else { return }

            let chars = self.layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let shown = (chars.location..<NSMaxRange(chars)).filter { !self.layout.isHidden($0) }
            let body = shown.map { text.substring(with: NSRange(location: $0, length: 1)) }.joined()
            lines.append((body.trimmingCharacters(in: .newlines), rect.minY))
        }
        return lines
    }

    func checkLines(_ name: String, _ expected: [String], lineHeight: CGFloat) {
        let lines = visibleLines()
        check("\(name) 보이는 줄", lines.map(\.text) == expected, "\(lines.map(\.text))")
        for (n, line) in lines.enumerated() where abs(line.top - CGFloat(n) * lineHeight) > 0.5 {
            check("\(name) \(n)번째 줄의 위치", false, "\(line.top), 줄 높이 \(lineHeight)")
        }
    }

    func run() -> Bool {
        hiding()
        narrowing()
        composition()
        normalKeysInHangul()
        undo()
        print("\(passed) passed, \(failed) failed")
        return failed == 0
    }

    func hiding() {
        app.load("# A\na\n\n# B\nb")
        let line = lineTop(4) - lineTop(0)
        check("줄 높이가 있음", line > 0)
        checkLines("펼친 상태", ["# A", "a", "", "# B", "b"], lineHeight: line)

        editor.folds.toggle(0)
        checkLines("# A를 접음", ["# A", "# B", "b"], lineHeight: line)
        check("저장되는 글은 그대로", editor.store.text as String == "# A\na\n\n# B\nb")

        view.setSelectedRange(NSRange(location: 5, length: 0))
        check("숨긴 곳에 커서를 두지 않음", view.selectedRange().location == 3, "\(view.selectedRange())")

        editor.folds.openAll()
        checkLines("다시 폄", ["# A", "a", "", "# B", "b"], lineHeight: line)

        // 글 끝까지 접어도 제목 줄이 남는다.
        editor.select(7)
        editor.folds.toggle(7)
        checkLines("마지막 구역을 접음", ["# A", "a", "", "# B"], lineHeight: line)
        editor.folds.openAll()

        // CRLF 파일에서도 빈 줄이 남지 않는다.
        app.load("# A\r\na\r\n\r\n# B\r\nb")
        editor.folds.toggle(0)
        checkLines("CRLF", ["# A", "# B", "b"], lineHeight: line)
        check("CRLF는 그대로", editor.store.text as String == "# A\r\na\r\n\r\n# B\r\nb")
        editor.folds.openAll()
    }

    func narrowing() {
        app.load("# A\na\n\n# B\nb\n\n# C\nc")
        let line = lineTop(4) - lineTop(0)
        editor.narrow(7, 12)
        checkLines("구역만 보기", ["# B", "b"], lineHeight: line)

        check("구역 밖은 고칠 수 없음", !view.shouldChangeText(in: NSRange(location: 0, length: 1), replacementString: "x"))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        check("구역 밖에 커서를 두지 않음", view.selectedRange().location == 7, "\(view.selectedRange())")
        editor.widen()
        checkLines("넓힘", ["# A", "a", "", "# B", "b", "", "# C", "c"], lineHeight: line)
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
        check("Shift도 읽음", view.vim?.message.contains("X") == true, view.vim?.message ?? "")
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
        check("이유를 알려 줌", view.vim?.message.isEmpty == false)
        editor.widen()
    }
}

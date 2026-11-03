import AppKit
import Carbon.HIToolbox
import MdPadCore

// 서식 메뉴: 굵게·기울임과 org-mode식 구조 편집. Windows의 Ctrl은 Cmd, Alt는 Option이다.
extension AppDelegate {
    func formatMenuItems(_ item: (String, Selector, String, NSEvent.ModifierFlags) -> NSMenuItem) -> [NSMenuItem] {
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        return [
            item("굵게", #selector(bold), "b", .command),
            item("기울임", #selector(italic), "i", .command),
            .separator(),
            item("구역 끝에 제목 추가", #selector(addHeading), "", []),
            item("아래에 같은 종류 추가", #selector(addSibling), "\r", .command),
            item("위에 같은 종류 추가", #selector(addAbove), "\r", [.command, .shift]),
            item("하위 제목·항목 추가", #selector(addSubheading), "\r", [.command, .option]),
            item("체크박스 항목 추가", #selector(addCheckboxItem), "\r", [.option, .shift]),
            .separator(),
            item("목록으로 바꾸기", #selector(toggleListItem), "l", [.command, .shift]),
            item("제목으로 바꾸기", #selector(toggleHeading), "h", [.command, .shift]),
            item("체크박스 켜고 끄기", #selector(toggleCheckbox), "x", [.command, .shift]),
            .separator(),
            item("단계 올리기", #selector(promote), left, .option),
            item("단계 내리기", #selector(demote), right, .option),
            item("하위까지 단계 올리기", #selector(promoteWithChildren), left, [.option, .shift]),
            item("하위까지 단계 내리기", #selector(demoteWithChildren), right, [.option, .shift]),
            .separator(),
            item("구역·항목 위로 옮기기", #selector(moveUp), up, .option),
            item("구역·항목 아래로 옮기기", #selector(moveDown), down, .option),
            item("줄만 위로 옮기기", #selector(moveLineUp), up, [.option, .shift]),
            item("줄만 아래로 옮기기", #selector(moveLineDown), down, [.option, .shift]),
        ]
    }

    // Option 조합은 입력기와 특수 문자보다 먼저 여기서 받는다. H J K L은 화살표와 같다.
    func handleOptionKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.option, .shift, .control, .command])
        let shift = flags == [.option, .shift]
        guard flags == .option || shift else { return false }

        switch Int(event.keyCode) {
        case kVK_LeftArrow, kVK_ANSI_H: shift ? promoteWithChildren() : promote()
        case kVK_RightArrow, kVK_ANSI_L: shift ? demoteWithChildren() : demote()
        case kVK_UpArrow, kVK_ANSI_K: shift ? moveLineUp() : moveUp()
        case kVK_DownArrow, kVK_ANSI_J: shift ? moveLineDown() : moveDown()
        case kVK_Return: shift ? addCheckboxItem() : addSibling()
        default: return false
        }
        return true
    }

    // 앱 명령이 글과 커서를 바꾸는 동안에는 Vim이 커서를 따라가지 않게 한다. 따라가면 Normal 모드처럼 줄 끝의 커서를
    // 마지막 글자 위로 당겨서, 새 항목 "- " 뒤가 아니라 "-"와 공백 사이에 글이 들어간다.
    func externalEdit<T>(_ body: () -> T) -> T {
        let before = view.isProcessingKey
        view.isProcessingKey = true
        defer { view.isProcessingKey = before }
        return body()
    }

    func afterFormat(enterInsert: Bool) {
        view.vim?.afterExternalEdit(enterInsert: enterInsert)
        view.needsDisplay = true
        window.makeFirstResponder(view)
        updateStatus()
    }

    @objc func bold() { emphasis(Emphasis.bold) }
    @objc func italic() { emphasis(Emphasis.italic) }

    func emphasis(_ stars: Int) {
        let hadSelection = editor.selectionLength > 0
        externalEdit { Emphasis.apply(editor, stars) }
        afterFormat(enterInsert: !hadSelection)
    }

    @objc func addHeading() {
        externalEdit { Outline.addHeading(editor) }
        afterFormat(enterInsert: true)
    }

    @objc func addSibling() {
        externalEdit { Outline.addSibling(editor) }
        afterFormat(enterInsert: true)
    }

    @objc func addAbove() {
        externalEdit { Outline.addAbove(editor) }
        afterFormat(enterInsert: true)
    }

    @objc func addSubheading() {
        externalEdit { Outline.addSubheading(editor) }
        afterFormat(enterInsert: true)
    }

    @objc func addCheckboxItem() {
        externalEdit { Outline.addCheckboxItem(editor) }
        afterFormat(enterInsert: true)
    }

    @objc func toggleListItem() { afterFormat(enterInsert: externalEdit { Outline.toggleListItem(editor) }) }
    @objc func toggleHeading() { afterFormat(enterInsert: externalEdit { Outline.toggleHeading(editor) }) }
    @objc func toggleCheckbox() { afterFormat(enterInsert: externalEdit { Outline.toggleCheckbox(editor) }) }

    @objc func promote() { changeLevel(-1, withChildren: false) }
    @objc func demote() { changeLevel(1, withChildren: false) }
    @objc func promoteWithChildren() { changeLevel(-1, withChildren: true) }
    @objc func demoteWithChildren() { changeLevel(1, withChildren: true) }

    func changeLevel(_ delta: Int, withChildren: Bool) {
        let changed = externalEdit { Outline.changeLevel(editor, delta, withChildren: withChildren) }
        if !changed { notice("단계를 바꿀 수 없습니다.") }
        afterFormat(enterInsert: false)
    }

    @objc func moveUp() { moveBlock(externalEdit { Outline.move(editor, -1) }) }
    @objc func moveDown() { moveBlock(externalEdit { Outline.move(editor, 1) }) }
    @objc func moveLineUp() { moveBlock(externalEdit { Outline.moveLines(editor, -1) }) }
    @objc func moveLineDown() { moveBlock(externalEdit { Outline.moveLines(editor, 1) }) }

    func moveBlock(_ moved: Bool) {
        if !moved { notice("더 옮길 수 없습니다.") }
        afterFormat(enterInsert: false)
    }
}

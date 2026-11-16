import Foundation
import MdPadCore

// tests/logic/Program.cs의 KeySearchList, KeyGuideMatchesVim, KeyHints를 옮겼다. 앱의 키는 macOS의 키다.

func keySearchResults(_ query: String, vim: Bool = false) -> [String] {
    let picker = PickerModel()
    picker.setItems(KeyGuide.items(vim: vim, here: .editor))
    picker.setQuery(query)
    return picker.results.map(\.label)
}

func keySearchList() {
    // 사용자가 자기 말로 입력해도 찾는다. 앱의 말은 "제목", "구역", "단계"이고 사용자의 말은 "헤딩", "섹션", "위계"다.
    func finds(_ query: String, _ expected: String...) {
        let top = keySearchResults(query).prefix(expected.count)
        check("searching \(query)", top.sorted().joined(separator: ","), expected.sorted().joined(separator: ","))
    }

    finds("헤딩 추가", "아래에 같은 종류 추가", "위에 같은 종류 추가", "하위 제목·항목 추가", "구역 끝에 제목 추가")
    finds("목록 추가", "아래에 같은 종류 추가", "위에 같은 종류 추가", "하위 제목·항목 추가")
    finds("섹션 이동", "구역·항목 위로 옮기기", "구역·항목 아래로 옮기기")
    finds("위계", "단계 올리기", "단계 내리기", "하위까지 단계 올리기", "하위까지 단계 내리기")
    finds("헤딩으로", "제목으로 바꾸기")
    finds("파일 탐색기", "파일 사이드바")
    finds("글자 크기", "글자 크게", "글자 작게", "기본 글자 크기")
    finds("폴드", "이 구역 접기·펴기", "문서 전체 접기·펴기")
    finds("저장", "저장")
    finds("ㅈㅈ", "저장")
    finds("찾아 바꾸기", "찾아 바꾸기")
    finds("도움말", "단축키 찾기")

    // 영어 이름과 키 자체로도 찾는다. Windows의 키 이름으로 입력해도 맞는 Mac 키를 찾는다.
    finds("bold", "굵게")
    finds("cmd+k", "링크 넣기")
    // Mac에서 ctrl+k는 찾기 창의 ⌃K이기도 하므로 두 줄 안에 있으면 된다.
    check("searching ctrl+k", keySearchResults("ctrl+k").prefix(2).contains("링크 넣기"))
    finds("cmd+shift+h", "제목으로 바꾸기")
    finds("ctrl+shift+h", "제목으로 바꾸기")
    finds("option+up", "구역·항목 위로 옮기기")
    finds("alt+up", "구역·항목 위로 옮기기")
    finds("alt+shift+left", "하위까지 단계 올리기")
    finds("f11", "전체 화면 집중 모드")
    check("vim keys are found in vim mode", keySearchResults("gx", vim: true).first ?? "", "커서 위의 링크 따라가기")
    check("a leader key is found in vim mode", keySearchResults("space s k", vim: true).contains("구역 위로 옮기기"))
    check("vim keys are not found without vim mode", !keySearchResults("zM").contains("맨 위 제목만 보기"))

    // Vim을 쓰지 않으면 지금 누를 수 없는 키를 보여 주지 않는다.
    let plain = KeyGuide.items(vim: false, here: .editor)
    let withVim = KeyGuide.items(vim: true, here: .editor)
    func keysOf(_ items: [PickerItem], _ label: String) -> String { items.first { $0.label == label }?.detail ?? "(없음)" }

    check("vim-only rows are hidden without vim mode", plain.allSatisfy { $0.label != "왼쪽으로" })
    check("vim-only rows are shown in vim mode", withVim.contains { $0.label == "왼쪽으로" })
    check("no editor row offers a vim key without vim mode", plain.filter { ($0.value as! KeyEntry).place == .editor }.allSatisfy { !$0.detail.contains("Space") && !$0.detail.contains(":") })
    check("plain keys", keysOf(plain, "제목으로 바꾸기"), "⇧⌘H")
    check("vim keys come first", keysOf(withVim, "제목으로 바꾸기"), "Space h · Space * · ⇧⌘H")
    check("a keyless command says so", keysOf(plain, "구역 끝에 제목 추가"), "키 없음")
    check("a vim key comes with the Mac key", keysOf(withVim, "최근 파일"), "Space f r · ⌘E")
    check("a following key is told", keysOf(withVim, "감싸기"), "ys + 범위 + 글자")

    // Mac의 앱 키는 Cmd라서 Vim의 Ctrl 키와 겹치지 않는다.
    check("Cmd+W closes a document", keysOf(plain, "문서 닫기"), "⌘W")
    check("Cmd+W stays in vim mode", keysOf(withVim, "문서 닫기"), "Space b d · Space b k · :bd · ⌘W")
    check("Ctrl+O in vim mode is the jump", keysOf(withVim, "점프 뒤로"), "Ctrl+O")

    // 지금 있는 곳의 키가 먼저 나온다.
    check("in the sidebar its keys come first", KeyGuide.items(vim: false, here: .sidebar)[0].label.hasPrefix("사이드바:"))
    check("in the find bar its keys come first", KeyGuide.items(vim: false, here: .findBar)[0].label.hasPrefix("찾기 막대:"))
    check("in a picker its keys come first", KeyGuide.items(vim: false, here: .picker)[0].label.hasPrefix("찾기 창:"))
    check("in the editor the file keys come first", plain[0].label, "새 문서")

    // 표 전체가 잘리지 않고 보인다.
    let everything = PickerModel()
    everything.setItems(withVim)
    check("the whole table fits in the list", everything.results.count == everything.matchCount, "\(everything.results.count)/\(everything.matchCount)")

    // 찾을 때만 보는 말은 화면에 나오지 않는다.
    let heading = plain.first { $0.label == "제목으로 바꾸기" }!
    check("search words stay out of the row", !heading.label.contains("헤딩") && !heading.detail.contains("헤딩"))
    check("a picker item without search words reads as before", PickerItem("a", "b").searchText, "a b")
    check("a picker item without detail reads as before", PickerItem("a").searchText, "a")

    let labels = KeyGuide.entries.map(\.action)
    check("no row is listed twice", Dictionary(grouping: labels, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted().joined(separator: ","), "")
    check("every editor row can be pressed or run", KeyGuide.entries.filter { $0.place == .editor }.allSatisfy { $0.command != nil || !$0.vimKeys.isEmpty })
    check("every other row has a key", KeyGuide.entries.filter { $0.place != .editor }.allSatisfy { !$0.alwaysKeys.isEmpty })
}

func keyGuideMatchesVim() {
    let doc = "# 제목\n본|문 \"따옴표\" (괄호)\n\n## 아래\n끝\n"
    for group in ["Space", "Space m", "Space s", "Space f", "Space b", "Space l", "Space t", "Space u", "Space q", "Space o", "Space w", "Space n", "g", "z", "[", "]", "Z", "Ctrl+W"] {
        let prefix = String(KeyGuide.chars(group)!)
        let listed = Set(KeyGuide.next(group).flatMap { $0.keys.split(separator: " ").map(String.init) }.map { KeyGuide.chars($0).map { String($0) } ?? $0 })

        // 글자 키에 더해 Enter도 본다(z Enter).
        var works = Set<String>()
        for scalar in Array(UnicodeScalar(" ").value...UnicodeScalar("~").value) + [13] {
            let c = Character(UnicodeScalar(scalar)!)
            let (_, vim, _) = run(doc, prefix + String(c))
            if !vim.message.hasPrefix("없는 명령입니다") { works.insert(String(c)) }
        }

        // Space m 뒤의 m은 같은 자리에 머물 뿐이므로 안내하지 않는다.
        if group == "Space m" { works.remove("m") }
        check("\(group) lists every key that works", works.subtracting(listed).sorted().joined(separator: " "), "")
        check("\(group) lists only keys that work", listed.subtracting(works).sorted().joined(separator: " "), "")
    }

    // 표에 적은 키는 모두 동작한다.
    for entry in KeyGuide.entries {
        for keys in entry.vimKeys {
            if keys.hasPrefix(":") {
                let (_, command, _) = vimEditor(doc)
                command.executeCommandLine(":", String(keys.dropFirst()).replacingOccurrences(of: "숫자", with: "1"))
                check("the table's \(keys) works", !command.message.hasPrefix("지원하지 않는 명령입니다"), command.message)
                continue
            }

            guard let chars = KeyGuide.chars(keys) else {
                check("the table's \(keys) can be pressed", false)
                continue
            }

            // 그 자리에서 실행하지 않는 키는 쓰는 자리에서 눌러 본다.
            let before = entry.runs ? "" : entry.action.hasPrefix("범위:") ? "d" : "v"
            let (_, vim, _) = run(doc, before + String(chars))
            check("the table's \(keys) works", !vim.message.hasPrefix("없는 명령입니다"), vim.message)
        }
    }

    for (keys, unknown) in [("gq", "g q"), ("zq", "z q"), ("]q", "] q"), ("[q", "[ q"), ("Zq", "Z q"), (String(VimMode.ctrlW) + "x", "Ctrl+W x"), (" wx", "SPC w x"), (" nx", "SPC n x"), (" qx", "SPC q x"), (" sq", "SPC s q"), (" oq", "SPC o q")] {
        check("an unknown \(unknown) is told", run(doc, keys).1.message, "없는 명령입니다: \(unknown)")
    }

    // 단축키 찾기를 여는 키.
    for keys in [" ?", " :", " m?", "v ?"] {
        check("\(show(keys)) opens the key search", run(doc, keys).2.commands.map { "\($0)" }.joined(separator: ","), "keySearch")
    }
    for command in ["h", "help"] {
        let (_, vim, host) = vimEditor(doc)
        vim.executeCommandLine(":", command)
        check(":\(command) opens the key search", host.commands.map { "\($0)" }.joined(separator: ","), "keySearch")
    }

    let sidebarHost = FakeSidebarHost()
    let sidebar = FileSidebar(sidebarHost)
    sidebar.process("?")
    check("? opens the key search in the sidebar", sidebarHost.keySearches == 1)
    sidebar.process(" ")
    sidebar.process("?")
    check("Space ? opens the key search in the sidebar", sidebarHost.keySearches == 2)

    check("keys become what vim takes", KeyGuide.chars("Space s k").map { String($0) } ?? "", " sk")
    check("a run of keys", KeyGuide.chars("gg").map { String($0) } ?? "", "gg")
    check("a named key after a prefix", KeyGuide.chars("] Space").map { String($0) } ?? "", "] ")
    check("a control key after which a key follows", KeyGuide.chars("Ctrl+W h").map { String($0) } ?? "", String(VimMode.ctrlW) + "h")
    check("a key vim cannot take", KeyGuide.chars("⌥⇧H") == nil || KeyGuide.chars("Alt+Shift+H") == nil)
    check(":w goes to the command line whole", KeyGuide.commandLineText(":q!"), "q!")
    check(":e leaves the path to write", KeyGuide.commandLineText(":e 경로"), "e ")
    check(":s leaves the words to write", KeyGuide.commandLineText(":s/옛/새/"), "s/")
    check(":%s leaves the words to write", KeyGuide.commandLineText(":%s/옛/새/g"), "%s/")
    check(":숫자 leaves the number to write", KeyGuide.commandLineText(":숫자"), "")
}

func keyHints() {
    func waiting(_ keys: String, _ expected: String?) {
        let (_, vim, _) = run("# a\n|b \"c\"\n", keys)
        check("after \(show(keys)) it waits for", vim.waitingFor ?? "(nothing)", expected ?? "(nothing)")
        guard let expected else { return }

        // 기다리는 동안 하는 말이 있다.
        check("after \(show(keys)) it says something", KeyGuide.title(expected) != expected, KeyGuide.title(expected))
    }

    waiting("", nil)
    for (keys, group) in [(" ", "Space"), (" m", "Space m"), (" s", "Space s"), (" ms", "Space s"), (" f", "Space f"), (" b", "Space b"), (" l", "Space l"), (" t", "Space t"), (" u", "Space u"), (" q", "Space q"), (" o", "Space o"), (" w", "Space w"), (" n", "Space n"), ("g", "g"), ("z", "z"), ("Z", "Z"), ("[", "["), ("]", "]"), (String(VimMode.ctrlW), "Ctrl+W"), ("d", "d"), ("c", "c"), ("y", "y"), (">", ">"), ("<", "<"), ("ys", "ys"), ("di", "i"), ("da", "a"), ("vi", "i"), ("ysi", "i"), ("f", "f"), ("F", "F"), ("t", "t"), ("T", "T"), ("r", "r"), ("m", "m"), ("'", "'"), ("`", "`"), ("ds", "ds"), ("cs", "cs"), ("cs\"", "cs 새 글자"), ("ysiw", "ys 글자"), ("vS", "ys 글자"), ("v ", "Space")] {
        waiting(keys, group)
    }

    // 끝난 명령과 취소한 명령은 기다리지 않는다.
    for keys in [" ff", " \u{1b}", " s\u{1b}", "dd", "d\u{1b}", "3", "i", " x"] { waiting(keys, nil) }

    func label(_ hints: [KeyHint], _ keys: String) -> String { hints.first { $0.keys == keys }?.label ?? "(없음)" }

    let leader = KeyGuide.next("Space")
    check("Space lists a command", label(leader, "e"), "파일 사이드바")
    check("Space puts keys for the same command together", label(leader, "Space ."), "파일 찾기")
    check("Space lists the heading key", label(leader, "h *"), "제목으로 바꾸기")
    check("Space tells how to find keys", label(leader, "? :"), "단축키 찾기")
    check("Space marks a group", label(leader, "s"), "구역·찾기…")
    let firstGroup = leader.firstIndex { $0.label.hasSuffix("…") } ?? -1
    check("Space lists commands before groups", firstGroup > 0 && leader[firstGroup...].allSatisfy { $0.label.hasSuffix("…") })

    let viaM = KeyGuide.next("Space m")
    check("Space m . is the headings", label(viaM, "."), "제목으로 이동")
    check("Space does not list p", label(leader, "p"), "(없음)")
    check("Space m keeps the other keys", label(viaM, "h *"), "제목으로 바꾸기")
    check("Space m does not list m again", label(viaM, "m"), "(없음)")
    check("Space . is the file search", leader.contains { $0.keys.split(separator: " ").contains(".") && $0.label == "파일 찾기" })

    let section = KeyGuide.next("Space s")
    check("Space s lists moving up", label(section, "k"), "구역 위로 옮기기")
    check("Space s lists the marks", label(section, "r"), "마크 목록")

    let folds = KeyGuide.next("z")
    check("z lists folding", label(folds, "a"), "이 구역 접기·펴기")
    check("z puts zc and zC together", label(folds, "c C"), "구역 접기")

    let delete = KeyGuide.next("d")
    check("d lists the whole line", label(delete, "d"), "줄 지우기")
    check("d lists the surround", label(delete, "s"), "둘레 글자 지우기")
    check("d lists a motion", label(delete, "w"), "다음 단어로")
    check("d lists gg whole", label(delete, "gg"), "문서 맨 위로")
    check("d leads to the text objects", label(delete, "i"), "안쪽 범위…")
    check("y lists the whole line", label(KeyGuide.next("y"), "y"), "줄 복사")
    check("y leads to the surround", label(KeyGuide.next("y"), "s"), "감싸기")
    check("ys lists the whole line", label(KeyGuide.next("ys"), "s"), "줄 전체 감싸기")
    check("ys lists a motion", label(KeyGuide.next("ys"), "w"), "다음 단어로")

    let inner = KeyGuide.next("i")
    check("i lists a word", label(inner, "w"), "단어")
    check("i lists a section", label(inner, "R"), "제목이 감싼 구역")
    check("i puts the parentheses together", label(inner, "( ) b"), "괄호")

    check("a letter to press has no list", KeyGuide.next("f").isEmpty)
    check("a letter to press says so", KeyGuide.title("f"), "찾아갈 글자를 누르세요")
    check("the surround letters are listed", !KeyGuide.next("ys 글자").isEmpty)
    check("a group title names the keys", KeyGuide.title("Space s"), "Space s  구역·찾기")
}

func runKeyGuideChecks() {
    keySearchList()
    keyGuideMatchesVim()
    keyHints()
}

import Foundation
import MdPadCore

// 편집기에서 커서가 없는 줄의 꾸밈 기호 숨기기. 숨긴 뒤 화면에 남는 글로 확인한다(제목의 #은 단계 아이콘이 된다).
// tests/logic/Program.cs의 MarkupMarks를 옮겼다.
func runMarkupChecks() {
    func shown(_ text: String) -> String {
        let ns = text as NSString
        let shown = NSMutableString(string: text)
        for mark in MarkdownHighlight.marks(ns, MarkdownHighlight.spans(ns)).reversed() {
            shown.replaceCharacters(in: NSRange(location: mark.start, length: mark.end - mark.start), with: mark.symbol ?? "")
        }
        return shown as String
    }

    check("a heading shows its level icon instead of hashes", shown("## 제목"), "○ 제목")
    check("every level has its own icon", (1...6).map { shown(String(repeating: "#", count: $0) + " 제목") }.joined(separator: "|"), "◉ 제목|○ 제목|✸ 제목|✿ 제목|✤ 제목|◆ 제목")
    check("the icons are all different", "\(Set(MarkdownHighlight.headingIcons).count)", "6")
    check("a heading keeps leading spaces out of the text", shown("   # 제목"), "◉ 제목")
    check("a bare hash stays", shown("#"), "#")
    check("a hash without text stays", shown("## "), "## ")
    check("not a heading without a space", shown("#태그"), "#태그")
    check("strong", shown("앞 **굵게** 뒤"), "앞 굵게 뒤")
    check("strong with underscores", shown("__굵게__"), "굵게")
    check("emphasis", shown("*기울임*과 _밑줄_"), "기울임과 밑줄")
    check("inline code", shown("`코드`와 ``두 개 ` 안``"), "코드와 두 개 ` 안")
    check("marks inside code stay", shown("`**그대로**`"), "**그대로**")
    check("a link shows only its text", shown("[링크](a.md) 뒤"), "링크 뒤")
    check("strong inside a link", shown("[**굵은 링크**](a.md)"), "굵은 링크")
    check("an image stays", shown("![사진](p.png)"), "![사진](p.png)")
    check("list and quote markers stay, the checkbox becomes a symbol", shown("> - [ ] **할 일**"), "> - ☐ 할 일")
    check("a done checkbox", shown("- [x] 끝"), "- ☑ 끝")
    check("an upper-case done checkbox", shown("1. [X] 끝"), "1. ☑ 끝")
    check("brackets that are not a checkbox stay", shown("[ ] 목록이 아님"), "[ ] 목록이 아님")
    check("a checkbox needs a space after it", shown("- [x]끝"), "- [x]끝")
    check("a code block stays", shown("```\n**굵게**\n```"), "```\n**굵게**\n```")
    // check는 \r\n을 \n으로 바꿔 비교하므로 줄바꿈까지 그대로인지 따로 본다.
    check("each line on its own", shown("# 하나\n**둘**\r\n`셋`") == "◉ 하나\n둘\r\n셋")
    check("marks come sorted and merged", "\(MarkdownHighlight.marks("**`x`**", MarkdownHighlight.spans("**`x`**")).count)", "2")
}

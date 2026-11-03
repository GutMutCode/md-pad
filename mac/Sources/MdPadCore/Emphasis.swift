import Foundation

// 선택한 글자(없으면 커서 위치)의 마크다운 강조를 켜고 끈다.
// 별표 개수로 상태를 판단하므로 굵게(2개)와 기울임(1개)을 겹칠 수 있다. 3개는 둘 다 켜진 상태다.
public enum Emphasis {
    public static let bold = 2
    public static let italic = 1
    static let star: unichar = 42

    public static func apply(_ editor: EditorBuffer, _ stars: Int) {
        let text = editor.text
        var start = editor.selectionStart
        var end = start + editor.selectionLength

        // 별표 안쪽에 공백이 붙으면 마크다운이 강조로 보지 않으므로, 선택 앞뒤의 공백은 빼고 감싼다.
        while start < end && isSpace(text, start) { start += 1 }
        while start < end && isSpace(text, end - 1) { end -= 1 }

        // 별표까지 함께 선택했으면 그 안쪽 글자를 선택한 것으로 본다.
        while end - start >= 2 && text.character(at: start) == star && text.character(at: end - 1) == star {
            start += 1
            end -= 1
        }

        let before = starsBefore(text, start)
        let after = starsAfter(text, end)

        // 선택 없이 닫는 별표 바로 앞에서 누르면 강조를 끝낸 것이므로 그 뒤로 나간다.
        if start == end && before == 0 && after >= stars && isOpen(text, start, stars) {
            editor.select(start + after)
            return
        }

        let isOn = (min(before, after) & stars) != 0

        editor.beginChange()
        if isOn {
            editor.replace(end, stars, "")
            editor.replace(start - stars, stars, "")
            editor.select(start - stars, end - start)
        } else {
            let marker = String(repeating: "*", count: stars)
            editor.replace(end, 0, marker)
            editor.replace(start, 0, marker)
            editor.select(start + stars, end - start)
        }
        editor.endChange()
    }

    static func isSpace(_ text: NSString, _ i: Int) -> Bool {
        Unicode.Scalar(text.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
    }

    static func starsBefore(_ text: NSString, _ index: Int) -> Int {
        var count = 0
        while index - count > 0 && text.character(at: index - count - 1) == star { count += 1 }
        return count
    }

    static func starsAfter(_ text: NSString, _ index: Int) -> Int {
        var count = 0
        while index + count < text.length && text.character(at: index + count) == star { count += 1 }
        return count
    }

    // 줄 처음부터 커서까지 별표 묶음을 세어, 아직 닫히지 않은 강조 안에 있는지 확인한다.
    static func isOpen(_ text: NSString, _ caret: Int, _ stars: Int) -> Bool {
        var lineStart = caret
        while lineStart > 0 && text.character(at: lineStart - 1) != 10 { lineStart -= 1 }
        var open = false
        var i = lineStart
        while i < caret {
            if text.character(at: i) != star {
                i += 1
                continue
            }

            let runStart = i
            while i < caret && text.character(at: i) == star { i += 1 }

            // 목록 기호처럼 양쪽이 공백인 별표는 강조가 아니다.
            let isolated = (runStart == lineStart || isSpace(text, runStart - 1)) && (i == text.length || isSpace(text, i))
            if !isolated && ((i - runStart) & stars) != 0 { open.toggle() }
        }
        return open
    }
}

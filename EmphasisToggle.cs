
namespace MdPad;

// 선택한 글자(없으면 커서 위치)의 마크다운 강조를 켜고 끈다.
// 별표 개수로 상태를 판단하므로 굵게(2개)와 기울임(1개)을 겹칠 수 있다. 3개는 둘 다 켜진 상태다.
static class EmphasisToggle
{
    public const int Bold = 2;
    public const int Italic = 1;

    public static void Apply(EditorBuffer editor, int stars)
    {
        var text = editor.Text;
        var start = editor.SelectionStart;
        var end = start + editor.SelectionLength;

        // 별표 안쪽에 공백이 붙으면 마크다운이 강조로 보지 않으므로, 선택 앞뒤의 공백은 빼고 감싼다.
        while (start < end && char.IsWhiteSpace(text[start])) start++;
        while (start < end && char.IsWhiteSpace(text[end - 1])) end--;

        // 별표까지 함께 선택했으면 그 안쪽 글자를 선택한 것으로 본다.
        while (end - start >= 2 && text[start] == '*' && text[end - 1] == '*')
        {
            start++;
            end--;
        }

        var before = CountStarsBefore(text, start);
        var after = CountStarsAfter(text, end);

        // 선택 없이 닫는 별표 바로 앞에서 누르면 강조를 끝낸 것이므로 그 뒤로 나간다.
        if (start == end && before == 0 && after >= stars && IsEmphasisOpen(text, start, stars))
        {
            editor.Select(start + after, 0);
            return;
        }

        var isOn = (Math.Min(before, after) & stars) != 0;

        editor.BeginChange();
        if (isOn)
        {
            Replace(editor, end, stars, "");
            Replace(editor, start - stars, stars, "");
            editor.Select(start - stars, end - start);
        }
        else
        {
            var marker = new string('*', stars);
            Replace(editor, end, 0, marker);
            Replace(editor, start, 0, marker);
            editor.Select(start + stars, end - start);
        }
        editor.EndChange();
    }

    static void Replace(EditorBuffer editor, int start, int length, string value)
    {
        editor.Select(start, length);
        editor.SelectedText = value;
    }

    static int CountStarsBefore(string text, int index)
    {
        var count = 0;
        while (index - count > 0 && text[index - count - 1] == '*') count++;
        return count;
    }

    static int CountStarsAfter(string text, int index)
    {
        var count = 0;
        while (index + count < text.Length && text[index + count] == '*') count++;
        return count;
    }

    // 줄 처음부터 커서까지 별표 묶음을 세어, 아직 닫히지 않은 강조 안에 있는지 확인한다.
    static bool IsEmphasisOpen(string text, int caret, int stars)
    {
        var lineStart = caret == 0 ? 0 : text.LastIndexOf('\n', caret - 1) + 1;
        var open = false;
        var i = lineStart;
        while (i < caret)
        {
            if (text[i] != '*')
            {
                i++;
                continue;
            }

            var runStart = i;
            while (i < caret && text[i] == '*') i++;

            // 목록 기호처럼 양쪽이 공백인 별표는 강조가 아니다.
            var isolated = (runStart == lineStart || char.IsWhiteSpace(text[runStart - 1]))
                && (i == text.Length || char.IsWhiteSpace(text[i]));
            if (!isolated && ((i - runStart) & stars) != 0) open = !open;
        }
        return open;
    }
}

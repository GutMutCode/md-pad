using System.Text.RegularExpressions;
using System.Windows.Input;

namespace MdPad;

// 메뉴와 단축키가 함께 쓰는 구조 편집 명령.
static class OutlineCommands
{
    public static readonly RoutedCommand AddHeading = new();
    public static readonly RoutedCommand AddSibling = new();
    public static readonly RoutedCommand AddAbove = new();
    public static readonly RoutedCommand AddSubheading = new();
    public static readonly RoutedCommand AddCheckboxItem = new();
    public static readonly RoutedCommand ToggleListItem = new();
    public static readonly RoutedCommand ToggleHeading = new();
    public static readonly RoutedCommand ToggleCheckbox = new();
    public static readonly RoutedCommand Promote = new();
    public static readonly RoutedCommand Demote = new();
    public static readonly RoutedCommand PromoteWithChildren = new();
    public static readonly RoutedCommand DemoteWithChildren = new();
    public static readonly RoutedCommand MoveUp = new();
    public static readonly RoutedCommand MoveDown = new();
    public static readonly RoutedCommand MoveLineUp = new();
    public static readonly RoutedCommand MoveLineDown = new();
    public static readonly RoutedCommand ToggleFold = new();
    public static readonly RoutedCommand CycleFolds = new();
    public static readonly RoutedCommand ToggleNarrow = new();
    public static readonly RoutedCommand ToggleSidebar = new();
    public static readonly RoutedCommand Find = new();
    public static readonly RoutedCommand FindReplace = new();
    public static readonly RoutedCommand FindFile = new();
    public static readonly RoutedCommand RecentFiles = new();
    public static readonly RoutedCommand SearchFolder = new();
    public static readonly RoutedCommand Headings = new();
    public static readonly RoutedCommand InsertLink = new();
    public static readonly RoutedCommand InsertTemplate = new();
    public static readonly RoutedCommand ExtractNote = new();
    public static readonly RoutedCommand Backlinks = new();
    public static readonly RoutedCommand OpenCheckboxes = new();
    public static readonly RoutedCommand AddReadingNote = new();
    public static readonly RoutedCommand PickReadingNote = new();
    public static readonly RoutedCommand FindSetting = new();
    public static readonly RoutedCommand SaveVersion = new();
    public static readonly RoutedCommand CompareVersion = new();
    public static readonly RoutedCommand ToggleRules = new();
    public static readonly RoutedCommand ToggleZen = new();
    public static readonly RoutedCommand Documents = new();
    public static readonly RoutedCommand NextDocument = new();
    public static readonly RoutedCommand PreviousDocument = new();
    public static readonly RoutedCommand CloseDocument = new();
    public static readonly RoutedCommand CloseOtherDocuments = new();
    public static readonly RoutedCommand CloseAllDocuments = new();
    public static readonly RoutedCommand OpenNotesFolder = new();
    public static readonly RoutedCommand OpenTodayNote = new();
    public static readonly RoutedCommand NewNote = new();
    public static readonly RoutedCommand OpenSettings = new();
    public static readonly RoutedCommand SplitPaneRight = new();
    public static readonly RoutedCommand SplitPaneDown = new();
    public static readonly RoutedCommand ClosePane = new();
    public static readonly RoutedCommand OnlyPane = new();
    public static readonly RoutedCommand EqualizePanes = new();
    public static readonly RoutedCommand ToggleVim = new();
    public static readonly RoutedCommand KeySearch = new();
    public static readonly RoutedCommand ToggleLineNumbers = new();
    public static readonly RoutedCommand ToggleRelativeLineNumbers = new();
    public static readonly RoutedCommand ToggleHeadingSize = new();
    public static readonly RoutedCommand ToggleHideMarkup = new();
    public static readonly RoutedCommand ToggleImages = new();
    public static readonly RoutedCommand PickTheme = new();
    public static readonly RoutedCommand ShowDashboard = new();
    public static readonly RoutedCommand RestoreSavedSession = new();
}

enum HeadingJump { Next, Previous, NextSameLevel, PreviousSameLevel, Parent }

// org-mode와 Doom Emacs에서 가져온 구조 편집: 제목·목록 추가, 단계 변경, 구역 이동.
// 문서를 줄 목록으로 계산한 뒤 달라진 줄만 편집기에 반영하므로, 실행 취소 한 번으로 되돌아간다.
static class Outline
{
    static readonly Regex HeadingPattern = new(@"^(#{1,6})(?:[ \t]+|$)");
    static readonly Regex ItemPattern = new(@"^([ \t]*)([-+*]|\d{1,9}[.)])(?:[ \t]+|$)");
    static readonly Regex CheckboxPattern = new(@"^([ \t]*(?:[-+*]|\d{1,9}[.)])[ \t]+)\[( |x|X)\](?:[ \t]+|$)");
    static readonly Regex FencePattern = new(@"^ {0,3}(```|~~~)");
    static readonly Regex TableRulePattern = new(@"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$");

    // org-mode의 C-RET: 어디에 있든 지금 구역(하위 제목 포함)이 끝나는 곳에 같은 단계의 제목을 만든다.
    public static void AddHeading(EditorBuffer editor) => AddHeadingAtSectionEnd(editor, levelChange: 0);

    static void AddHeadingAtSectionEnd(EditorBuffer editor, int levelChange)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var line = Locate(text, editor.SelectionStart).Line;
        var owner = NearestHeading(before, code, line);
        var marker = new string('#', owner < 0 ? 1 : Math.Min(HeadingLevel(before[owner]) + levelChange, 6)) + " ";

        var last = SectionEnd(before, code, owner) - 1;
        while (last >= 0 && IsBlank(before[last])) last--;

        var lines = new List<string>(before);
        if (last < 0)
        {
            lines[0] = marker;
            Commit(editor, before, lines, (0, marker.Length));
            return;
        }

        var at = last + 1;
        lines.Insert(at++, "");
        lines.Insert(at, marker);
        if (at + 1 < lines.Count && !IsBlank(lines[at + 1])) lines.Insert(at + 1, "");
        Commit(editor, before, lines, (at, marker.Length));
    }

    // Doom Emacs의 C-RET: 줄을 나누지 않고, 목록이면 하위 항목 뒤에 새 항목, 표면 새 행, 그 밖이면 구역 끝에 새 제목을 만든다.
    public static void AddSibling(EditorBuffer editor) => AddSameKind(editor, below: true);

    // Doom Emacs의 C-S-RET: 목록이면 위에 새 항목, 표면 위에 새 행, 그 밖이면 지금 구역의 제목 위에 새 제목을 만든다.
    public static void AddAbove(EditorBuffer editor) => AddSameKind(editor, below: false);

    static void AddSameKind(EditorBuffer editor, bool below)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var line = Locate(text, editor.SelectionStart + editor.SelectionLength).Line;

        if (ItemAt(before, code, line) is { } item) AddItem(editor, before, code, item, below);
        else if (!code[line] && IsTableRow(before[line])) AddTableRow(editor, before, line, below);
        else if (below) AddHeadingAtSectionEnd(editor, levelChange: 0);
        else AddHeadingAboveSection(editor, before, code, line);
    }

    // 줄이 속한 목록 항목의 첫 줄. 항목 줄 자신과 항목 안의 들여쓴 글, 항목 사이의 빈 줄이 여기에 든다. 없으면 null.
    static int? ItemAt(List<string> lines, bool[] code, int line)
    {
        if (code[line] || HeadingLevel(lines[line]) > 0) return null;
        if (ItemPattern.IsMatch(lines[line])) return line;

        if (IsBlank(lines[line]))
        {
            // 뒤에 항목이 이어질 때만 목록 안의 빈 줄이다.
            var next = line + 1;
            while (next < lines.Count && IsBlank(lines[next])) next++;
            if (next >= lines.Count || code[next] || !ItemPattern.IsMatch(lines[next])) return null;

            var previous = line - 1;
            while (previous >= 0 && IsBlank(lines[previous])) previous--;
            return previous >= 0 ? ItemAt(lines, code, previous) : null;
        }

        var indent = IndentOf(lines[line]);
        if (indent == 0) return null;

        for (var i = line - 1; i >= 0; i--)
        {
            if (IsBlank(lines[i])) continue;
            if (code[i] || HeadingLevel(lines[i]) > 0) return null;
            if (ItemPattern.IsMatch(lines[i]) && IndentOf(lines[i]) < indent) return i;
            if (IndentOf(lines[i]) == 0) return null;
        }
        return null;
    }

    static void AddItem(EditorBuffer editor, List<string> before, bool[] code, int line, bool below)
    {
        var lines = new List<string>(before);
        var item = ItemPattern.Match(before[line]);
        var indent = item.Groups[1].Value;
        var bullet = item.Groups[2].Value;

        // 체크박스 목록이면 새 항목에도 체크박스를 붙인다.
        var box = CheckboxPattern.IsMatch(before[line]) ? "[ ] " : "";
        var at = InsertItem(lines, code, line, $"{indent}{(below ? NextBullet(bullet) : bullet)} {box}", below);
        Commit(editor, before, lines, (at, lines[at].Length));
    }

    // 항목의 위나 아래(하위 항목 뒤)에 새 항목 줄을 넣고 번호를 다시 매긴다. 넣은 줄의 번호를 돌려준다.
    static int InsertItem(List<string> lines, bool[] code, int item, string newItem, bool below)
    {
        var gap = Enumerable.Repeat("", ItemGap(lines, code, item)).ToList();
        var at = item;
        if (below)
        {
            at = LastDescendant(lines, code, item) + 1;
            lines.InsertRange(at, gap);
            at += gap.Count;
            lines.Insert(at, newItem);
        }
        else
        {
            lines.Insert(at, newItem);
            lines.InsertRange(at + 1, gap);
        }
        Renumber(lines, at);
        return at;
    }

    // org-mode의 org-list-separating-blank-lines-number: 항목 사이를 띄운 목록이면 새 항목도 같은 줄 수만큼 띄운다.
    static int ItemGap(List<string> lines, bool[] code, int item)
    {
        var last = LastDescendant(lines, code, item);
        var next = NextItemAtIndent(lines, code, last, IndentOf(lines[item]));
        if (next >= 0) return BlankLinesAbove(lines, next);
        if (PreviousSibling(lines, code, item) >= 0) return BlankLinesAbove(lines, item);

        // 항목이 하나뿐이면 그 안에 빈 줄이 있을 때만 띄운다.
        for (var i = item + 1; i < last; i++)
        {
            if (IsBlank(lines[i])) return 1;
        }
        return 0;
    }

    static int BlankLinesAbove(List<string> lines, int line)
    {
        var count = 0;
        while (line - count > 0 && IsBlank(lines[line - count - 1])) count++;
        return count;
    }

    static void AddTableRow(EditorBuffer editor, List<string> before, int line, bool below)
    {
        var lines = new List<string>(before);
        var cells = Math.Max(before[line].Count(c => c == '|') - 1, 1);
        var at = below ? line + 1 : line;

        // 머리글 바로 아래에는 구분선이 있어야 하므로 그 뒤에 넣는다.
        if (below && at < before.Count && TableRulePattern.IsMatch(before[at])) at++;
        lines.Insert(at, "|" + string.Concat(Enumerable.Repeat("  |", cells)));
        Commit(editor, before, lines, (at, 2));
    }

    static void AddHeadingAboveSection(EditorBuffer editor, List<string> before, bool[] code, int line)
    {
        var lines = new List<string>(before);
        var owner = NearestHeading(before, code, line);
        var marker = new string('#', owner < 0 ? 1 : HeadingLevel(before[owner])) + " ";
        if (owner < 0 && IsBlank(before[line]))
        {
            lines[line] = marker;
            Commit(editor, before, lines, (line, marker.Length));
            return;
        }

        var at = owner < 0 ? line : owner;
        if (at > 0 && !IsBlank(lines[at - 1])) lines.Insert(at++, "");
        lines.Insert(at, marker);
        lines.Insert(at + 1, "");
        Commit(editor, before, lines, (at, marker.Length));
    }

    // Doom Emacs의 C-M-RET: 목록이면 바로 아래에 하위 항목을, 그 밖이면 지금 구역 끝에 하위 제목을 만든다.
    public static void AddSubheading(EditorBuffer editor)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var line = Locate(text, editor.SelectionStart).Line;
        if (code[line] || !ItemPattern.IsMatch(before[line]))
        {
            AddHeadingAtSectionEnd(editor, levelChange: 1);
            return;
        }

        var lines = new List<string>(before);
        var bullet = ItemPattern.Match(before[line]).Groups[2].Value;
        var childBullet = char.IsAsciiDigit(bullet[0]) ? $"1{bullet[^1]}" : bullet;
        lines.Insert(line + 1, $"{new string(' ', ContentColumn(before[line]))}{childBullet} ");
        Renumber(lines, line + 1);
        Commit(editor, before, lines, (line + 1, lines[line + 1].Length));
    }

    // org-mode의 M-S-RET: 체크박스가 있는 새 항목을 만든다. 일반 글 아래에서는 새 목록을 시작한다.
    public static void AddCheckboxItem(EditorBuffer editor)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var line = Locate(text, editor.SelectionStart).Line;
        var lines = new List<string>(before);

        if (ItemAt(before, code, line) is { } owner)
        {
            var item = ItemPattern.Match(before[owner]);
            var at = InsertItem(lines, code, owner, $"{item.Groups[1].Value}{NextBullet(item.Groups[2].Value)} [ ] ", below: true);
            Commit(editor, before, lines, (at, lines[at].Length));
        }
        else if (IsBlank(before[line]))
        {
            lines[line] = "- [ ] ";
            Commit(editor, before, lines, (line, lines[line].Length));
        }
        else
        {
            lines.Insert(line + 1, "- [ ] ");
            Commit(editor, before, lines, (line + 1, lines[line + 1].Length));
        }
    }

    // org-mode의 org-toggle-checkbox: 체크를 켜고 끈다. 체크박스가 없는 줄에는 새로 붙인다. 빈 항목을 새로 만들었으면 true.
    public static bool ToggleCheckbox(EditorBuffer editor)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var from = Locate(text, editor.SelectionStart);
        var to = Locate(text, editor.SelectionStart + editor.SelectionLength);
        var last = to.Column == 0 && to.Line > from.Line ? to.Line - 1 : to.Line;

        var lead = from.Line;
        while (lead < last && IsBlank(before[lead])) lead++;
        var leadBox = code[lead] ? Match.Empty : CheckboxPattern.Match(before[lead]);
        var mark = leadBox.Success && leadBox.Groups[2].Value == " " ? "x" : " ";

        var lines = new List<string>(before);
        for (var i = from.Line; i <= last; i++)
        {
            if (code[i] || (IsBlank(before[i]) && from.Line != last)) continue;
            lines[i] = WithCheckbox(before[i], mark);
        }

        Commit(editor, before, lines, ShiftStart(from, to, before, lines), ShiftColumn(to, before, lines));
        return from.Line == last && IsBlank(before[from.Line]);
    }

    static string WithCheckbox(string line, string mark)
    {
        var box = CheckboxPattern.Match(line);
        if (box.Success) return $"{box.Groups[1].Value}[{mark}]{line[(box.Groups[1].Length + 3)..]}";

        var item = ItemPattern.Match(line);
        if (item.Success) return $"{item.Groups[1].Value}{item.Groups[2].Value} [ ] {line[item.Length..]}";
        if (HeadingLevel(line) > 0) return line;

        var indent = IndentOf(line);
        return $"{line[..indent]}- [ ] {line[indent..]}";
    }

    // org-mode의 M-↑/↓: 제목이면 구역 전체, 목록이면 하위 항목까지, 일반 글이면 문단을 앞뒤의 같은 단계와 맞바꾼다.
    // 여러 줄을 골랐으면 그 줄들을 옮긴다. 옮길 수 없으면 false.
    public static bool Move(EditorBuffer editor, int direction)
    {
        var text = editor.Text;
        var from = Locate(text, editor.SelectionStart);
        var to = Locate(text, editor.SelectionStart + editor.SelectionLength);
        if ((to.Column == 0 && to.Line > from.Line ? to.Line - 1 : to.Line) > from.Line) return MoveLines(editor, direction);

        var before = SplitLines(text);
        var code = CodeLines(before);
        var line = from.Line;
        if (CurrentBlock(before, code, line) is not { } moved || NeighborBlock(before, code, line, moved, direction) is not { } other) return false;

        var (upper, lower) = direction < 0 ? (other, moved) : (moved, other);
        var lines = Swap(before, upper, lower);
        var newFirst = direction < 0 ? upper.First : upper.First + lower.Last - upper.Last;
        var newLine = newFirst + line - moved.First;

        // 번호 목록은 원래 첫 번호부터 다시 매긴다.
        if (!code[line] && ItemPattern.IsMatch(before[line]))
        {
            var firstBullet = ItemPattern.Match(before[Siblings(before, code, line)[0]]).Groups[2].Value;
            if (char.IsAsciiDigit(firstBullet[0]))
            {
                var first = Siblings(lines, CodeLines(lines), newLine)[0];
                lines[first] = WithNumber(lines[first], int.Parse(firstBullet[..^1]));
            }
            Renumber(lines, newLine);
        }

        Commit(editor, before, lines, (newLine, from.Column));
        return true;
    }

    // org-mode의 M-S-↑/↓: 구조와 상관없이 고른 줄만 옮긴다. 옮길 수 없으면 false.
    public static bool MoveLines(EditorBuffer editor, int direction)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var from = Locate(text, editor.SelectionStart);
        var to = Locate(text, editor.SelectionStart + editor.SelectionLength);
        var last = to.Column == 0 && to.Line > from.Line ? to.Line - 1 : to.Line;

        var neighbor = direction < 0 ? from.Line - 1 : last + 1;
        if (neighbor < 0 || neighbor >= before.Count) return false;

        var lines = direction < 0
            ? Swap(before, (neighbor, neighbor), (from.Line, last))
            : Swap(before, (from.Line, last), (neighbor, neighbor));
        Commit(editor, before, lines, (from.Line + direction, from.Column), (to.Line + direction, to.Column));
        return true;
    }

    static List<string> Swap(List<string> lines, (int First, int Last) upper, (int First, int Last) lower)
    {
        var result = new List<string>(lines.Count);
        result.AddRange(lines.Take(upper.First));
        result.AddRange(lines.Skip(lower.First).Take(lower.Last - lower.First + 1));
        result.AddRange(lines.Skip(upper.Last + 1).Take(lower.First - upper.Last - 1));
        result.AddRange(lines.Skip(upper.First).Take(upper.Last - upper.First + 1));
        result.AddRange(lines.Skip(lower.Last + 1));
        return result;
    }

    static (int First, int Last)? CurrentBlock(List<string> lines, bool[] code, int line)
    {
        if (IsBlank(lines[line])) return null;
        if (code[line]) return FencePattern.IsMatch(lines[line]) ? Group(lines, code, line) : (line, line);
        if (IsTableRow(lines[line])) return (line, line);
        if (HeadingLevel(lines[line]) > 0) return (line, LastContentLine(lines, SectionEnd(lines, code, line) - 1));
        if (ItemPattern.IsMatch(lines[line])) return (line, LastDescendant(lines, code, line));
        return Group(lines, code, line);
    }

    static (int First, int Last)? NeighborBlock(List<string> lines, bool[] code, int line, (int First, int Last) block, int direction)
    {
        var current = lines[line];
        if (code[line] && !FencePattern.IsMatch(current))
        {
            var i = line + direction;
            return i >= 0 && i < lines.Count && code[i] && !FencePattern.IsMatch(lines[i]) ? (i, i) : null;
        }
        if (!code[line] && IsTableRow(current))
        {
            var i = line + direction;
            var movable = i >= 0 && i < lines.Count && IsTableRow(lines[i]) && !TableRulePattern.IsMatch(lines[i]) && !TableRulePattern.IsMatch(current);
            return movable ? (i, i) : null;
        }
        if (!code[line] && HeadingLevel(current) > 0) return NeighborSection(lines, code, line, direction);
        if (!code[line] && ItemPattern.IsMatch(current)) return NeighborItem(lines, code, line, direction);

        // 문단은 빈 줄 건너의 글 묶음과 맞바꾸고, 제목은 넘어가지 않는다.
        var next = direction < 0 ? block.First - 1 : block.Last + 1;
        while (next >= 0 && next < lines.Count && !code[next] && IsBlank(lines[next])) next += direction;
        if (next < 0 || next >= lines.Count || (!code[next] && HeadingLevel(lines[next]) > 0)) return null;
        return Group(lines, code, next);
    }

    static (int First, int Last)? NeighborSection(List<string> lines, bool[] code, int line, int direction)
    {
        var level = HeadingLevel(lines[line]);
        if (direction > 0)
        {
            var next = SectionEnd(lines, code, line);
            if (next >= lines.Count || HeadingLevel(lines[next]) != level) return null;
            return (next, LastContentLine(lines, SectionEnd(lines, code, next) - 1));
        }

        for (var i = line - 1; i >= 0; i--)
        {
            var other = code[i] ? 0 : HeadingLevel(lines[i]);
            if (other == 0 || other > level) continue;
            return other == level ? (i, LastContentLine(lines, line - 1)) : null;
        }
        return null;
    }

    static (int First, int Last)? NeighborItem(List<string> lines, bool[] code, int line, int direction)
    {
        var sibling = direction < 0
            ? PreviousSibling(lines, code, line)
            : NextItemAtIndent(lines, code, LastDescendant(lines, code, line), IndentOf(lines[line]));
        return sibling < 0 ? null : (sibling, LastDescendant(lines, code, sibling));
    }

    // 빈 줄과 제목으로 나뉜 글 묶음. 코드 블록은 통째로 한 묶음이다.
    static (int First, int Last) Group(List<string> lines, bool[] code, int line)
    {
        var first = line;
        var last = line;
        if (code[line])
        {
            while (first > 0 && code[first - 1]) first--;
            while (last + 1 < lines.Count && code[last + 1]) last++;
            return (first, last);
        }

        bool InGroup(int i) => !code[i] && !IsBlank(lines[i]) && HeadingLevel(lines[i]) == 0;
        while (first > 0 && InGroup(first - 1)) first--;
        while (last + 1 < lines.Count && InGroup(last + 1)) last++;
        return (first, last);
    }

    static int LastContentLine(List<string> lines, int line)
    {
        while (line > 0 && IsBlank(lines[line])) line--;
        return line;
    }

    static bool IsTableRow(string line) => line.TrimStart().StartsWith('|');

    // 줄이 속한 구역의 첫 줄과 끝 줄. 제목 앞의 글이면 null.
    public static (int First, int Last)? SectionLines(string text, int line, bool includeTrailingBlanks) =>
        new Map(text).SectionLines(line, includeTrailingBlanks);

    // 제목 줄에서 # 를 뺀 글.
    public static string HeadingText(string line) => line.Trim().TrimStart('#').TrimEnd('#').Trim();

    public static bool IsCheckboxLine(string text, int line)
    {
        var lines = SplitLines(text);
        return !CodeLines(lines)[line] && CheckboxPattern.IsMatch(lines[line]);
    }

    // 줄의 체크박스: 표시했는가, 표시 글자의 자리, 뒤의 글. 체크박스가 아니면 null.
    public static (bool Checked, int Mark, string Text)? Checkbox(string line) =>
        CheckboxPattern.Match(line) is { Success: true } match
            ? (match.Groups[2].Value != " ", match.Groups[2].Index, line[match.Length..].Trim())
            : null;

    // 접으면 숨길 마지막 줄. 제목은 구역 끝(뒤 빈 줄 포함), 목록은 하위 항목 끝, 코드 블록은 닫는 줄까지. 숨길 글이 없으면 null.
    public static int? FoldEnd(string text, int line) => new Map(text).FoldEnd(line);

    // 제목의 본문만 접을 때 숨길 마지막 줄. 다음 제목 앞까지이고, 빈 줄뿐이면 null.
    public static int? BodyEnd(string text, int line) => new Map(text).BodyEnd(line);

    // 접을 대상이 되는 줄: 그 줄 자신이 접을 수 있으면 그 줄, 아니면 줄이 속한 구역의 제목이다.
    // org-mode의 TAB은 하위 항목이 없는 목록 항목에서 아무것도 하지 않으므로 stopAtItem으로 고른다.
    public static int? FoldTarget(string text, int line, bool stopAtItem) => new Map(text).FoldTarget(line, stopAtItem);

    public static List<(int Line, int Level)> Headings(string text) => new Map(text).Headings;

    // 제목으로 이동 창의 후보. 값은 제목 줄의 시작 위치다. 편집기와 같은 단계 아이콘을 붙이고,
    // 같은 이름의 제목(인물마다 있는 "떡밥")을 구분하도록 상위 제목을 오른쪽에 보여 주며 찾을 때도 함께 본다("단테 떡밥").
    public static List<PickerItem> HeadingItems(string text)
    {
        const int ShownParents = 2;
        var map = new Map(text);
        var parents = new List<(int Level, string Text)>();
        var items = new List<PickerItem>();
        foreach (var (line, level) in map.Headings)
        {
            var span = map.Spans[line];
            var heading = HeadingText(text[span.Start..span.End]);
            while (parents.Count > 0 && parents[^1].Level >= level) parents.RemoveAt(parents.Count - 1);

            // 오른쪽 칸은 좁아 끝이 잘리므로, 가까운 상위 제목만 보이고 먼 것은 …로 줄인다.
            var path = parents.Select(parent => parent.Text).ToList();
            var shown = string.Join(" › ", path.TakeLast(ShownParents));
            var detail = path.Count > ShownParents ? "… › " + shown : shown;
            var label = $"{new string(' ', (level - 1) * 2)}{MarkdownHighlight.HeadingIcons[level - 1]} {heading}";
            items.Add(new PickerItem(label, detail, span.Start, string.Join(' ', path)));
            parents.Add((level, heading));
        }
        return items;
    }

    // 바로 아래 단계의 하위 제목. 단계를 건너뛴 제목(# 아래 ###)도 직계로 친다.
    public static List<int> ChildHeadings(string text, int line) => new Map(text).ChildHeadings(line);

    // 글을 한 번만 줄로 나눠 두고 여러 번 묻는다. 접기는 제목마다 구역 끝을 물으므로, 그때마다 글 전체를 다시 나누면
    // 제목 수 × 글 길이만큼 걸려 큰 문서에서 몇 초씩 멈춘다.
    public sealed class Map
    {
        public readonly List<(int Start, int End)> Spans;
        readonly List<string> _lines;
        readonly bool[] _code;
        // 코드 블록 밖 제목의 단계. 제목이 아니면 0.
        readonly int[] _levels;

        public Map(string text)
        {
            Spans = LineSpans(text);
            _lines = Spans.Select(span => text[span.Start..span.End]).ToList();
            _code = CodeLines(_lines);
            _levels = _lines.Select((line, i) => _code[i] ? 0 : HeadingLevel(line)).ToArray();
        }

        // 줄 시작이 index 이하인 마지막 줄.
        public int Locate(int index)
        {
            int low = 0, high = Spans.Count - 1;
            while (low < high)
            {
                var mid = (low + high + 1) / 2;
                if (Spans[mid].Start <= index) low = mid;
                else high = mid - 1;
            }
            return low;
        }

        public List<(int Line, int Level)> Headings
        {
            get
            {
                var headings = new List<(int, int)>();
                for (var i = 0; i < _levels.Length; i++)
                {
                    if (_levels[i] > 0) headings.Add((i, _levels[i]));
                }
                return headings;
            }
        }

        // 코드 블록 안의 줄(울타리 포함)인가.
        public bool IsCode(int line) => _code[line];

        // 줄이 속한 구역의 제목 줄. 없으면 -1.
        public int NearestHeading(int line)
        {
            for (var i = line; i >= 0; i--)
            {
                if (_levels[i] > 0) return i;
            }
            return -1;
        }

        // heading 구역이 끝난 다음 줄.
        int SectionEnd(int heading)
        {
            var level = heading < 0 ? int.MaxValue : _levels[heading];
            for (var i = heading + 1; i < _levels.Length; i++)
            {
                if (_levels[i] > 0 && _levels[i] <= level) return i;
            }
            return _levels.Length;
        }

        public int? FoldEnd(int line)
        {
            if (_code[line])
            {
                var (first, last) = Group(_lines, _code, line);
                return line == first && last > first ? last : null;
            }
            if (_levels[line] > 0)
            {
                var end = SectionEnd(line) - 1;
                return LastContentLine(_lines, end) > line ? end : null;
            }
            if (ItemPattern.IsMatch(_lines[line]))
            {
                var last = LastDescendant(_lines, _code, line);
                return last > line ? last : null;
            }
            return null;
        }

        public int? BodyEnd(int line)
        {
            var end = line;
            while (end + 1 < _levels.Length && _levels[end + 1] == 0) end++;
            return LastContentLine(_lines, end) > line ? end : null;
        }

        public int? FoldTarget(int line, bool stopAtItem)
        {
            if (FoldEnd(line) is not null) return line;
            if (stopAtItem && !_code[line] && ItemPattern.IsMatch(_lines[line])) return null;

            var owner = NearestHeading(line);
            return owner >= 0 && FoldEnd(owner) is not null ? owner : null;
        }

        public List<int> ChildHeadings(int line)
        {
            var children = new List<int>();
            if (_levels[line] == 0) return children;

            var end = SectionEnd(line);
            for (var i = line + 1; i < end; i = SectionEnd(i))
            {
                while (i < end && _levels[i] == 0) i++;
                if (i >= end) break;
                children.Add(i);
            }
            return children;
        }

        public (int First, int Last)? SectionLines(int line, bool includeTrailingBlanks)
        {
            var owner = NearestHeading(line);
            if (owner < 0) return null;

            var last = SectionEnd(owner) - 1;
            return (owner, includeTrailingBlanks ? last : LastContentLine(_lines, last));
        }
    }

    // 제목으로 건너뛸 줄. 없으면 -1.
    public static int FindHeading(string text, int line, HeadingJump jump)
    {
        var lines = SplitLines(text);
        var code = CodeLines(lines);
        var owner = NearestHeading(lines, code, line);
        switch (jump)
        {
            case HeadingJump.Next:
                for (var i = line + 1; i < lines.Count; i++)
                {
                    if (!code[i] && HeadingLevel(lines[i]) > 0) return i;
                }
                return -1;
            case HeadingJump.Previous:
                for (var i = line - 1; i >= 0; i--)
                {
                    if (!code[i] && HeadingLevel(lines[i]) > 0) return i;
                }
                return -1;
            case HeadingJump.NextSameLevel:
                if (owner < 0) return FindHeading(text, line, HeadingJump.Next);
                return NeighborSection(lines, code, owner, 1)?.First ?? -1;
            case HeadingJump.PreviousSameLevel:
                if (owner < 0) return -1;
                return line != owner ? owner : NeighborSection(lines, code, owner, -1)?.First ?? -1;
            default:
                if (owner < 0) return -1;
                if (line != owner) return owner;
                for (var i = owner - 1; i >= 0; i--)
                {
                    if (!code[i] && HeadingLevel(lines[i]) > 0 && HeadingLevel(lines[i]) < HeadingLevel(lines[owner])) return i;
                }
                return -1;
        }
    }

    // 줄에서 글이 시작하는 칸: 제목 기호, 목록 기호, 체크박스, 들여쓰기의 뒤.
    public static int TextStart(string line)
    {
        var heading = HeadingPattern.Match(line);
        if (heading.Success) return heading.Length;

        var box = CheckboxPattern.Match(line);
        if (box.Success) return box.Length;

        var item = ItemPattern.Match(line);
        return item.Success ? item.Length : IndentOf(line);
    }

    // org-mode의 C-c -: 고른 줄을 목록 항목으로 바꾸고, 이미 항목이면 되돌린다. 빈 항목을 새로 만들었으면 true.
    public static bool ToggleListItem(EditorBuffer editor)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var from = Locate(text, editor.SelectionStart);
        var to = Locate(text, editor.SelectionStart + editor.SelectionLength);
        var last = to.Column == 0 && to.Line > from.Line ? to.Line - 1 : to.Line;

        var lead = from.Line;
        while (lead < last && IsBlank(before[lead])) lead++;
        var remove = !code[lead] && ItemPattern.IsMatch(before[lead]);

        var lines = new List<string>(before);
        for (var i = from.Line; i <= last; i++)
        {
            if (code[i] || (IsBlank(before[i]) && from.Line != last)) continue;
            lines[i] = remove ? RemoveBullet(before[i]) : AddBullet(before[i]);
        }

        Commit(editor, before, lines, ShiftStart(from, to, before, lines), ShiftColumn(to, before, lines));
        return !remove && from.Line == last && IsBlank(before[from.Line]);
    }

    // org-mode의 org-toggle-heading: 고른 줄을 제목으로 바꾸고, 이미 제목이면 일반 글로 되돌린다. 빈 제목을 새로 만들었으면 true.
    public static bool ToggleHeading(EditorBuffer editor)
    {
        var text = editor.Text;
        var before = SplitLines(text);
        var code = CodeLines(before);
        var from = Locate(text, editor.SelectionStart);
        var to = Locate(text, editor.SelectionStart + editor.SelectionLength);
        var last = to.Column == 0 && to.Line > from.Line ? to.Line - 1 : to.Line;

        var lead = from.Line;
        while (lead < last && IsBlank(before[lead])) lead++;
        var remove = !code[lead] && HeadingLevel(before[lead]) > 0;
        var leadIsItem = !code[lead] && ItemPattern.IsMatch(before[lead]);

        // 새 제목은 지금 구역의 하위 단계가 된다.
        var owner = NearestHeading(before, code, from.Line);
        var marker = new string('#', owner < 0 ? 1 : Math.Min(HeadingLevel(before[owner]) + 1, 6)) + " ";

        var lines = new List<string>(before);
        for (var i = from.Line; i <= last; i++)
        {
            if (code[i] || (IsBlank(before[i]) && from.Line != last)) continue;

            var heading = HeadingPattern.Match(before[i]);
            var item = ItemPattern.Match(before[i]);
            if (remove)
            {
                if (heading.Success) lines[i] = before[i][heading.Length..];
            }
            else if (leadIsItem)
            {
                // 첫 줄이 목록이면 목록 항목만, 일반 글이면 일반 글만 바꾼다.
                if (item.Success) lines[i] = marker + before[i][item.Length..];
            }
            else if (!heading.Success && !item.Success)
            {
                lines[i] = marker + before[i].TrimStart();
            }
        }

        Commit(editor, before, lines, ShiftStart(from, to, before, lines), ShiftColumn(to, before, lines));
        return !remove && from.Line == last && IsBlank(before[from.Line]);
    }

    static string AddBullet(string line)
    {
        if (ItemPattern.IsMatch(line)) return line;

        var heading = HeadingPattern.Match(line);
        if (heading.Success) return "- " + line[heading.Length..];

        var indent = IndentOf(line);
        return $"{line[..indent]}- {line[indent..]}";
    }

    static string RemoveBullet(string line)
    {
        var item = ItemPattern.Match(line);
        return item.Success ? item.Groups[1].Value + line[item.Length..] : line;
    }

    // org-mode의 M-←/→, M-S-←/→: 제목이나 목록의 단계를 바꾼다. delta는 -1(위로) 또는 +1(아래로). 바꾸지 못하면 false.
    public static bool ChangeLevel(EditorBuffer editor, int delta, bool withChildren)
    {
        var text = editor.Text;
        var from = Locate(text, editor.SelectionStart);
        var to = Locate(text, editor.SelectionStart + editor.SelectionLength);
        var last = to.Column == 0 && to.Line > from.Line ? to.Line - 1 : to.Line;
        return Shift(editor, from, to, from.Line, last, delta, withChildren, shiftPlainLines: false);
    }

    // Vim의 >>, <<: 고른 줄의 단계를 바꾼다. 제목도 목록도 아닌 줄은 두 칸 들여쓴다.
    public static bool ShiftLines(EditorBuffer editor, int firstLine, int lastLine, int delta)
    {
        var caret = Locate(editor.Text, editor.SelectionStart);
        return Shift(editor, caret, caret, firstLine, lastLine, delta, withChildren: false, shiftPlainLines: true);
    }

    static bool Shift(EditorBuffer editor, (int Line, int Column) from, (int Line, int Column) to, int first, int last, int delta, bool withChildren, bool shiftPlainLines)
    {
        var before = SplitLines(editor.Text);
        var code = CodeLines(before);
        var lines = new List<string>(before);

        var lead = first;
        while (lead < last && IsBlank(before[lead])) lead++;

        bool changed;
        if (!code[lead] && HeadingLevel(before[lead]) > 0)
        {
            var end = withChildren && first == last ? SectionEnd(before, code, lead) - 1 : last;
            changed = ShiftHeadings(lines, code, lead, end, delta);
        }
        else if (!code[lead] && ItemPattern.IsMatch(before[lead]))
        {
            var end = withChildren && first == last ? LastDescendant(before, code, lead) : last;
            changed = ShiftItems(lines, code, lead, end, delta);
        }
        else
        {
            changed = shiftPlainLines && ShiftPlainLines(lines, lead, last, delta);
        }

        if (!changed) return false;

        Commit(editor, before, lines, ShiftStart(from, to, before, lines), ShiftColumn(to, before, lines));
        return true;
    }

    static bool ShiftHeadings(List<string> lines, bool[] code, int first, int last, int delta)
    {
        var headings = new List<int>();
        for (var i = first; i <= last; i++)
        {
            if (code[i] || HeadingLevel(lines[i]) == 0) continue;

            // 마크다운 제목은 1~6단계뿐이다. 하나라도 벗어나면 구조가 어긋나므로 아무것도 바꾸지 않는다.
            var level = HeadingLevel(lines[i]) + delta;
            if (level < 1 || level > 6) return false;
            headings.Add(i);
        }

        foreach (var i in headings) lines[i] = delta > 0 ? "#" + lines[i] : lines[i][1..];
        return true;
    }

    static bool ShiftItems(List<string> lines, bool[] code, int first, int last, int delta)
    {
        var indent = IndentOf(lines[first]);
        int target;
        if (delta > 0)
        {
            // 바로 위 같은 단계 항목의 하위로 들어간다. 그런 항목이 없으면 내릴 수 없다.
            var previous = PreviousSibling(lines, code, first);
            if (previous < 0) return false;
            target = ContentColumn(lines[previous]);
        }
        else
        {
            if (indent == 0) return false;
            var parent = Parent(lines, code, first);
            target = parent < 0 ? 0 : IndentOf(lines[parent]);
        }

        var shift = target - indent;
        for (var i = first; i <= last; i++)
        {
            if (IsBlank(lines[i]) || code[i] || HeadingLevel(lines[i]) > 0) continue;
            lines[i] = shift > 0 ? new string(' ', shift) + lines[i] : lines[i][Math.Min(-shift, IndentOf(lines[i]))..];
        }

        // 번호 목록은 옮긴 쪽과 남은 쪽의 번호를 다시 매긴다. 새 목록의 첫 항목은 1부터 시작한다.
        if (Siblings(lines, code, first)[0] == first) lines[first] = WithNumber(lines[first], 1);
        Renumber(lines, first);
        var next = NextItemAtIndent(lines, code, last, indent);
        if (next >= 0)
        {
            if (Siblings(lines, code, next)[0] == next) lines[next] = WithNumber(lines[next], 1);
            Renumber(lines, next);
        }
        return true;
    }

    static bool ShiftPlainLines(List<string> lines, int first, int last, int delta)
    {
        const int width = 2;
        var changed = false;
        for (var i = first; i <= last; i++)
        {
            if (IsBlank(lines[i])) continue;

            var updated = delta > 0 ? new string(' ', width) + lines[i] : lines[i][Math.Min(width, IndentOf(lines[i]))..];
            changed |= updated != lines[i];
            lines[i] = updated;
        }
        return changed;
    }

    static int NextItemAtIndent(List<string> lines, bool[] code, int line, int indent)
    {
        foreach (var i in ListLines(lines, code, line, 1))
        {
            if (IndentOf(lines[i]) == indent) return i;
            if (IndentOf(lines[i]) < indent) return -1;
        }
        return -1;
    }

    static int PreviousSibling(List<string> lines, bool[] code, int line)
    {
        var indent = IndentOf(lines[line]);
        foreach (var i in ListLines(lines, code, line, -1))
        {
            if (IndentOf(lines[i]) == indent) return i;
            if (IndentOf(lines[i]) < indent) return -1;
        }
        return -1;
    }

    static int Parent(List<string> lines, bool[] code, int line)
    {
        var indent = IndentOf(lines[line]);
        foreach (var i in ListLines(lines, code, line, -1))
        {
            if (IndentOf(lines[i]) < indent) return i;
        }
        return -1;
    }

    static List<int> Siblings(List<string> lines, bool[] code, int line)
    {
        var indent = IndentOf(lines[line]);
        var siblings = new List<int> { line };
        foreach (var i in ListLines(lines, code, line, -1))
        {
            if (IndentOf(lines[i]) < indent) break;
            if (IndentOf(lines[i]) == indent) siblings.Insert(0, i);
        }
        foreach (var i in ListLines(lines, code, line, 1))
        {
            if (IndentOf(lines[i]) < indent) break;
            if (IndentOf(lines[i]) == indent) siblings.Add(i);
        }
        return siblings;
    }

    // 목록 항목 줄을 차례로 돌려준다. 제목, 코드, 들여쓰지 않은 일반 줄을 만나면 그 목록은 끝이다.
    static IEnumerable<int> ListLines(List<string> lines, bool[] code, int line, int step)
    {
        for (var i = line + step; i >= 0 && i < lines.Count; i += step)
        {
            if (IsBlank(lines[i])) continue;
            if (code[i] || HeadingLevel(lines[i]) > 0) yield break;
            if (ItemPattern.IsMatch(lines[i])) yield return i;
            else if (IndentOf(lines[i]) == 0) yield break;
        }
    }

    static int LastDescendant(List<string> lines, bool[] code, int line)
    {
        var indent = IndentOf(lines[line]);
        var last = line;
        for (var i = line + 1; i < lines.Count; i++)
        {
            if (IsBlank(lines[i])) continue;
            if (code[i] || HeadingLevel(lines[i]) > 0 || IndentOf(lines[i]) <= indent) break;
            last = i;
        }
        return last;
    }

    static void Renumber(List<string> lines, int line)
    {
        var number = -1;
        foreach (var i in Siblings(lines, CodeLines(lines), line))
        {
            var bullet = ItemPattern.Match(lines[i]).Groups[2].Value;
            if (!char.IsAsciiDigit(bullet[0])) continue;

            if (number < 0) number = int.Parse(bullet[..^1]);
            lines[i] = WithNumber(lines[i], number++);
        }
    }

    static string WithNumber(string line, int number)
    {
        var bullet = ItemPattern.Match(line).Groups[2];
        if (!char.IsAsciiDigit(bullet.Value[0])) return line;
        return $"{line[..bullet.Index]}{number}{bullet.Value[^1]}{line[(bullet.Index + bullet.Length)..]}";
    }

    static string NextBullet(string bullet) =>
        char.IsAsciiDigit(bullet[0]) ? $"{int.Parse(bullet[..^1]) + 1}{bullet[^1]}" : bullet;

    static int ContentColumn(string itemLine)
    {
        var item = ItemPattern.Match(itemLine);
        return Math.Max(item.Length, item.Groups[1].Length + item.Groups[2].Length + 1);
    }

    static int NearestHeading(List<string> lines, bool[] code, int line)
    {
        for (var i = line; i >= 0; i--)
        {
            if (!code[i] && HeadingLevel(lines[i]) > 0) return i;
        }
        return -1;
    }

    // heading 구역이 끝난 다음 줄. 제목 앞부분(heading < 0)은 첫 제목에서 끝난다.
    static int SectionEnd(List<string> lines, bool[] code, int heading)
    {
        var level = heading < 0 ? int.MaxValue : HeadingLevel(lines[heading]);
        for (var i = heading + 1; i < lines.Count; i++)
        {
            var other = code[i] ? 0 : HeadingLevel(lines[i]);
            if (other > 0 && other <= level) return i;
        }
        return lines.Count;
    }

    static int HeadingLevel(string line)
    {
        var heading = HeadingPattern.Match(line);
        return heading.Success ? heading.Groups[1].Length : 0;
    }

    static bool[] CodeLines(List<string> lines)
    {
        var code = new bool[lines.Count];
        var open = false;
        for (var i = 0; i < lines.Count; i++)
        {
            var fence = FencePattern.IsMatch(lines[i]);
            code[i] = open || fence;
            if (fence) open = !open;
        }
        return code;
    }

    static bool IsBlank(string line) => string.IsNullOrWhiteSpace(line);

    static int IndentOf(string line)
    {
        var indent = 0;
        while (indent < line.Length && line[indent] is ' ' or '\t') indent++;
        return indent;
    }

    static (int Line, int Column) ShiftColumn((int Line, int Column) position, List<string> before, List<string> after) =>
        (position.Line, Math.Max(0, position.Column + after[position.Line].Length - before[position.Line].Length));

    // 줄 맨 앞에서 시작한 선택은 줄 전체를 고른 것이므로 그대로 줄 맨 앞에 둔다.
    static (int Line, int Column) ShiftStart((int Line, int Column) from, (int Line, int Column) to, List<string> before, List<string> after) =>
        from.Column == 0 && from != to ? from : ShiftColumn(from, before, after);

    public static List<(int Start, int End)> LineSpans(string text)
    {
        var spans = new List<(int, int)>();
        var start = 0;
        for (var i = 0; i < text.Length; i++)
        {
            if (text[i] != '\n') continue;
            spans.Add((start, i > start && text[i - 1] == '\r' ? i - 1 : i));
            start = i + 1;
        }
        spans.Add((start, text.Length));
        return spans;
    }

    public static (int Line, int Column) Locate(string text, int index)
    {
        var spans = LineSpans(text);
        for (var i = spans.Count - 1; i > 0; i--)
        {
            if (spans[i].Start <= index) return (i, Math.Min(index, spans[i].End) - spans[i].Start);
        }
        return (0, Math.Min(index, spans[0].End));
    }

    static List<string> SplitLines(string text)
    {
        var lines = new List<string>();
        foreach (var (start, end) in LineSpans(text)) lines.Add(text[start..end]);
        return lines;
    }

    // 달라진 줄 범위만 한 번에 바꾼다.
    static void Commit(EditorBuffer editor, List<string> before, List<string> after, (int Line, int Column) from, (int Line, int Column)? to = null)
    {
        var first = 0;
        while (first < before.Count && first < after.Count && before[first] == after[first]) first++;

        var lastBefore = before.Count - 1;
        var lastAfter = after.Count - 1;
        while (lastBefore >= first && lastAfter >= first && before[lastBefore] == after[lastAfter])
        {
            lastBefore--;
            lastAfter--;
        }

        var text = editor.Text;
        var spans = LineSpans(text);
        var newline = editor.Newline;
        var added = string.Join(newline, after.Skip(first).Take(lastAfter - first + 1));
        var (changeStart, changeEnd, value) = (0, 0, "");
        if (lastBefore >= first && lastAfter >= first)
        {
            (changeStart, changeEnd, value) = (spans[first].Start, spans[lastBefore].End, added);
        }
        else if (lastBefore >= first)
        {
            (changeStart, changeEnd) = lastBefore + 1 < spans.Count
                ? (spans[first].Start, spans[lastBefore + 1].Start)
                : (spans[first - 1].End, spans[lastBefore].End);
        }
        else if (lastAfter >= first)
        {
            (changeStart, changeEnd, value) = first < spans.Count
                ? (spans[first].Start, spans[first].Start, added + newline)
                : (spans[^1].End, spans[^1].End, newline + added);
        }

        var newSpans = LineSpans(text[..changeStart] + value + text[changeEnd..]);
        int IndexOf((int Line, int Column) position)
        {
            var span = newSpans[Math.Min(position.Line, newSpans.Count - 1)];
            return span.Start + Math.Min(position.Column, span.End - span.Start);
        }

        var start = IndexOf(from);
        var end = to is { } t ? IndexOf(t) : start;

        // 선택을 옮기기 전에 변경 묶음을 열어야 실행 취소가 원래 커서 위치로 돌아간다.
        editor.BeginChange();
        if (changeEnd > changeStart || value.Length > 0)
        {
            editor.Select(changeStart, changeEnd - changeStart);
            editor.SelectedText = value;
        }
        editor.Select(start, end - start);
        editor.EndChange();
    }
}

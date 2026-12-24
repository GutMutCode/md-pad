using System.Windows;
using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 편집기의 마크다운 색 칠하기(MarkdownHighlight)를 AvalonEdit에 그린다. 글이 바뀌면 Update로 다시 찾고, 줄을 그릴 때 그 줄의 것만 칠한다.
// 글에 넣지 않고 화면에만 칠하므로 저장과 실행 취소에 들어가지 않는다.
sealed class MarkdownColorizer : DocumentColorizingTransformer
{
    // 칠할 것은 모두 한 줄 안에 있으므로 줄의 시작 위치로 묶어 둔다.
    Dictionary<int, List<MarkdownHighlight.Span>> _byLine = [];
    Dictionary<MarkdownHighlight.Kind, Brush> _brushes = [];

    // AI가 꺼낸 말(AiMarks). 줄의 시작 위치로 묶는다.
    ILookup<int, (int Start, int End)> _aiByLine = Array.Empty<(int, int)>().ToLookup(_ => 0);
    Brush? _aiBrush;

    public void SetTheme(Theme theme)
    {
        // 모든 테마에서 본문 색과 뚜렷이 다르고 읽을 만큼 진한 색이다.
        _aiBrush = theme.Brush("marker");
        _brushes = Enum.GetValues<MarkdownHighlight.Kind>().ToDictionary(kind => kind, kind => (Brush)theme.Brush(ThemeKey(kind)));
    }

    static string ThemeKey(MarkdownHighlight.Kind kind) => kind switch
    {
        MarkdownHighlight.Kind.CodeBlock or MarkdownHighlight.Kind.Code => "code",
        _ => char.ToLowerInvariant(kind.ToString()[0]) + kind.ToString()[1..],
    };

    // 제목 줄을 크게 그린다(Doom의 markdown-header-scaling). 크기가 여러 가지면 오히려 구분하기 어려우므로
    // 1단계, 2단계, 나머지(본문 크기)의 세 가지만 두고, 단계는 아이콘(MarkupHider)과 색으로 구분한다.
    public bool ScaleHeadings { get; set; }

    // 입력 중인 줄(1부터, 없으면 0). 글을 고치는 동안에는 이 줄을 키우지 않고 본문 크기 그대로 둔다.
    public int RawLine { get; set; }

    static double HeadingScale(MarkdownHighlight.Kind kind) => kind switch
    {
        MarkdownHighlight.Kind.Heading1 => 1.4,
        MarkdownHighlight.Kind.Heading2 => 1.2,
        _ => 1,
    };

    // 찾은 것을 돌려주어 꾸밈 기호 숨기기(MarkupHider)도 같은 결과를 쓴다.
    public List<MarkdownHighlight.Span> Update(string text)
    {
        var all = MarkdownHighlight.Spans(text);
        var byLine = new Dictionary<int, List<MarkdownHighlight.Span>>();
        foreach (var span in all)
        {
            var lineStart = span.Start == 0 ? 0 : text.LastIndexOf('\n', span.Start - 1) + 1;
            if (!byLine.TryGetValue(lineStart, out var spans)) byLine[lineStart] = spans = [];
            spans.Add(span);
        }
        _byLine = byLine;
        _aiByLine = AiMarks.Spans(text).ToLookup(span => span.Start == 0 ? 0 : text.LastIndexOf('\n', span.Start - 1) + 1);
        return all;
    }

    // 합자(->, => 등)가 되는 기호 묶음. 두 글자 이상 이어진 ASCII 기호다.
    static readonly System.Text.RegularExpressions.Regex Symbols = new(@"[!#-&*+\-./:-@\\^|~]{2,}");
    static readonly System.Globalization.CultureInfo Latin = System.Globalization.CultureInfo.GetCultureInfo("en-US");

    // 칠하는 차례대로 칠하므로 겹치면 뒤의 것이 이긴다.
    protected override void ColorizeLine(DocumentLine line)
    {
        // WPF는 기호를 옆 글자의 문자 체계로 보고 모양을 잡아서, 한글 옆의 ->는 한글로 다뤄져 합자가 되지 않는다.
        // 앱에 넣은 Maple Mono NF KR은 한글 체계에 합자를 걸어 두지 않았다. 기호 묶음을 따로 떼어 영문으로 잡게 한다.
        var text = CurrentContext.Document.GetText(line);
        foreach (System.Text.RegularExpressions.Match match in Symbols.Matches(text))
            ChangeLinePart(line.Offset + match.Index, line.Offset + match.Index + match.Length, element => element.TextRunProperties.SetCultureInfo(Latin));

        // AI의 말을 먼저 칠해, 그 안의 링크와 코드는 제 색을 지킨다.
        if (_aiBrush is { } aiBrush)
        {
            foreach (var (from, to) in _aiByLine[line.Offset])
            {
                if (Math.Min(to, line.EndOffset) is var end && end > from) ChangeLinePart(from, end, element => element.TextRunProperties.SetForegroundBrush(aiBrush));
            }
        }

        if (!_byLine.TryGetValue(line.Offset, out var spans)) return;

        foreach (var span in spans)
        {
            if (!_brushes.TryGetValue(span.Kind, out var brush)) continue;
            var start = Math.Max(span.Start, line.Offset);
            var end = Math.Min(span.End, line.EndOffset);
            if (end <= start) continue;

            var scale = ScaleHeadings && line.LineNumber != RawLine ? HeadingScale(span.Kind) : 1;
            ChangeLinePart(start, end, element =>
            {
                var properties = element.TextRunProperties;
                properties.SetForegroundBrush(brush);
                if (scale != 1) properties.SetFontRenderingEmSize(properties.FontRenderingEmSize * scale);

                // Doom의 markdown-bold-face, markdown-italic-face처럼 굵게는 굵게, 기울임은 기울여 그린다.
                // 지금 글꼴 모양에 더하므로 굵게 안의 기울임은 굵은 기울임이 된다. 앱에 넣은 글꼴에 네 모양이 다 있다.
                var typeface = properties.Typeface;
                if (span.Kind == MarkdownHighlight.Kind.Strong)
                    properties.SetTypeface(new Typeface(typeface.FontFamily, typeface.Style, FontWeights.Bold, typeface.Stretch));
                else if (span.Kind == MarkdownHighlight.Kind.Emphasis)
                    properties.SetTypeface(new Typeface(typeface.FontFamily, FontStyles.Italic, typeface.Weight, typeface.Stretch));
            });
        }
    }
}

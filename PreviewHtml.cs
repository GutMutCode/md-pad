using Markdig;
using Markdig.Extensions.EmphasisExtras;
using Markdig.Extensions.Footnotes;
using Markdig.Extensions.Tables;
using Markdig.Renderers.Html;
using Markdig.Syntax;

namespace MdPad;

// 마크다운을 미리보기 HTML로 바꾼다. 미리보기가 커서를 따라갈 수 있도록 요소마다 원본 줄 번호(0부터)를 data-line으로 남긴다.
// macOS 앱(markdown-it)과 같은 HTML을 내야 하므로, 바꿀 때는 spec/preview.json의 사례도 함께 고친다.
static class PreviewHtml
{
    // GitHub에서도 보이는 확장 문법(알림 블록, 취소선, 각주, 표, 체크박스, 주소 자동 링크)에
    // 사용자가 고른 형광펜(==), 삽입(++), 정의 목록, 약어를 더한다.
    // CJK 옵션이 없으면 문장부호로 끝난 강조 뒤에 조사가 붙을 때(**"인용"**을) 별표가 그대로 보인다.
    static readonly MarkdownPipeline Pipeline = new MarkdownPipelineBuilder()
        .UseAlertBlocks()
        .UseAbbreviations()
        .UseDefinitionLists()
        .UseEmphasisExtras(EmphasisExtraOptions.Strikethrough | EmphasisExtraOptions.Marked | EmphasisExtraOptions.Inserted)
        .UseFootnotes()
        .UsePipeTables()
        .UseTaskLists()
        .UseAutoLinks()
        .UseCjkFriendlyEmphasis()
        .Build();

    public static string Render(string markdown)
    {
        var document = Markdown.Parse(markdown, Pipeline);

        // 아무도 가리키지 않는 각주만 있으면 빈 각주 칸이 가로줄로 남는다. GitHub과 macOS 앱처럼 그리지 않는다.
        foreach (var group in document.Descendants<FootnoteGroup>().Where(group => group.Count == 0).ToList()) group.Parent?.Remove(group);

        // 표는 칸마다 달지 않고 표와 줄(tr)에만 단다. macOS 앱도 그렇다.
        foreach (var block in document.Descendants<Block>().Where(block => block is not TableCell)) block.GetAttributes().AddProperty("data-line", block.Line.ToString());
        return document.ToHtml(Pipeline);
    }
}

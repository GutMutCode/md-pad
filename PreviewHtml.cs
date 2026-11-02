using Markdig;
using Markdig.Renderers.Html;
using Markdig.Syntax;

namespace MdPad;

// 마크다운을 미리보기 HTML로 바꾼다. 미리보기가 커서를 따라갈 수 있도록 요소마다 원본 줄 번호(0부터)를 data-line으로 남긴다.
static class PreviewHtml
{
    // CJK 옵션이 없으면 문장부호로 끝난 강조 뒤에 조사가 붙을 때(**"인용"**을) 별표가 그대로 보인다.
    static readonly MarkdownPipeline Pipeline = new MarkdownPipelineBuilder().UseAdvancedExtensions().UseCjkFriendlyEmphasis().Build();

    public static string Render(string markdown)
    {
        var document = Markdown.Parse(markdown, Pipeline);
        foreach (var block in document.Descendants<Block>()) block.GetAttributes().AddProperty("data-line", block.Line.ToString());
        return document.ToHtml(Pipeline);
    }
}

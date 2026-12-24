using System.Globalization;
using System.IO;

namespace MdPad;

// 템플릿 파일 하나. Name은 _templates/ 기준 확장자 없는 이름이고, Preview는 본문의 첫 의미 있는 줄이다.
sealed record TemplateEntry(string Name, string RelativePath, string FullPath, string Preview);

// 노트 루트의 _templates/ 폴더에서 마크다운 템플릿을 읽고, 최소 변수를 치환해 편집기에 넣는다.
static class Templates
{
    public const string FolderName = "_templates";
    public const string SampleName = "게임_메모";
    public const string AnalysisName = "작품_분석";
    public const string SampleFileName = SampleName + ".md";

    // 앱이 처음부터 갖고 있는 템플릿.
    public static readonly string[] BuiltIn = [SampleName, AnalysisName];

    const int MaxPreviewLength = 80;

    public const string SampleContent = """
        ## 게임 메모 ({{date}} {{time}})

        - 상황: 
        - 메모: 
        - 다음 할 일: 
        """;

    // 마음에 남은 장면에서 출발해, 내 글에 쓸 규칙까지 뽑는 순서다.
    public const string AnalysisContent = """
        ### {{date}} {{time}} | 작품 분석 — 장면 이름
        - **기억에 남는 장면**: 
        - **내 느낌**: 
        - **인물들의 이유 (각자 무엇을 위해 움직였나)**:
          - 
        - **앞에서 깔아 둔 것 (이 장면을 위해 미리 보여 준 것)**:
          - 
        - **왜 먹혔나 (느낌을 원리로)**:
          - 
        - **이 장면이 하고 싶은 말**: 
        - **뽑아낸 규칙 ("무엇을 위해 무엇을 한다")**:
          - 
        - **규칙을 넣은 곳**: 
        """;

    public static string Folder(string notesRoot) => Path.Combine(notesRoot, FolderName);

    // _templates/ 아래의 UTF-8 .md 파일을 이름순으로 모은다. 폴더가 없거나 읽지 못하면 빈 목록.
    public static List<TemplateEntry> List(string notesRoot)
    {
        var root = Folder(notesRoot);
        if (!Directory.Exists(root)) return [];

        var entries = new List<TemplateEntry>();
        var pending = new Stack<string>();
        pending.Push(root);
        while (pending.Count > 0)
        {
            var folder = pending.Pop();
            try
            {
                foreach (var item in new DirectoryInfo(folder).EnumerateFileSystemInfos())
                {
                    if (FileTree.IsHiddenEntry(item)) continue;

                    if (item is DirectoryInfo)
                    {
                        pending.Push(item.FullName);
                    }
                    else if (item.Extension.Equals(".md", StringComparison.OrdinalIgnoreCase))
                    {
                        var text = Read(item.FullName);
                        if (text is null) continue;

                        var relative = Path.GetRelativePath(root, item.FullName).Replace(Path.DirectorySeparatorChar, '/');
                        var name = relative[..^3];
                        entries.Add(new TemplateEntry(name, relative, item.FullName, FirstPreviewLine(text)));
                    }
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // 읽을 수 없는 폴더는 건너뛴다.
            }
        }

        entries.Sort((a, b) => StringComparer.CurrentCultureIgnoreCase.Compare(a.Name, b.Name));
        return entries;
    }

    public static string? Read(string path)
    {
        try
        {
            return TextFile.Read(path);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    // _templates/ 폴더와 기본 템플릿을 만든다. 이미 파일이 있으면 덮어쓰지 않는다.
    public static string CreateSample(string notesRoot, string name = SampleName)
    {
        var folder = Folder(notesRoot);
        Directory.CreateDirectory(folder);
        var path = Path.Combine(folder, name + ".md");
        if (!File.Exists(path)) File.WriteAllText(path, (name == AnalysisName ? AnalysisContent : SampleContent).Replace("\r\n", "\n"));
        return path;
    }

    // 템플릿의 날짜·시간 변수를 치환하고, 문서의 줄바꿈 방식(LF/CRLF)으로 맞춘다.
    public static string Render(string content, DateTime now, string newline = "\n")
    {
        var normalized = content.Replace("\r\n", "\n").Replace("\r", "\n");
        var rendered = normalized
            .Replace("{{date}}", now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture))
            .Replace("{{time}}", now.ToString("HH:mm", CultureInfo.InvariantCulture))
            .Replace("{{datetime}}", now.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture));
        return newline == "\n" ? rendered : rendered.Replace("\n", newline);
    }

    // 렌더링된 템플릿을 편집기에 넣는다. 한 번의 실행 취소(Ctrl+Z)로 되돌아가도록 한 묶음으로 바꾼다.
    // appendAtBottom이 true면 문서 맨 아래에 구분선(---)과 함께 붙인다(빈 문서는 구분선 없이 넣는다).
    public static bool Insert(EditorBuffer buffer, string rendered, bool appendAtBottom = false)
    {
        if (buffer.ReadOnly) return false;

        int start;
        int length;
        string insertion;
        if (appendAtBottom)
        {
            var text = buffer.Text;
            var trimmedEnd = text.Length;
            while (trimmedEnd > 0 && text[trimmedEnd - 1] is '\r' or '\n') trimmedEnd--;

            if (text[..trimmedEnd].Trim().Length == 0)
            {
                start = 0;
                length = text.Length;
                insertion = rendered;
            }
            else
            {
                var nl = buffer.Newline;
                start = trimmedEnd;
                length = text.Length - trimmedEnd;
                insertion = $"{nl}{nl}---{nl}{nl}{rendered}";
            }
        }
        else
        {
            start = buffer.SelectionStart;
            length = buffer.SelectionLength;
            insertion = rendered;
        }

        buffer.Folds.Reveal(start);
        buffer.BeginChange();
        buffer.Replace(start, length, insertion);
        var caret = start + insertion.Length;
        buffer.Select(caret, 0);
        buffer.EndChange();
        buffer.SealUndo();
        buffer.ScrollIntoView(caret);
        return true;
    }

    static string FirstPreviewLine(string text)
    {
        var line = text.Replace("\r\n", "\n").Split('\n').FirstOrDefault(l => l.Trim().Length > 0)?.Trim() ?? "";
        return line.Length > MaxPreviewLength ? line[..MaxPreviewLength] + "…" : line;
    }
}

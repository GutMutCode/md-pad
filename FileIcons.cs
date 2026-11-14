using System.IO;

namespace MdPad;

// 사이드바 줄 앞의 아이콘. Doom Emacs의 nerd-icons처럼 Nerd Font 글자로 그리므로 앱에 넣은
// Maple Mono NF KR만 있으면 된다. 색은 고정색이 아니라 Theme.Hues의 이름(blue 등)이나 테마 색 이름(muted 등)이라,
// 테마를 바꾸면 그 테마에서 가장 가까운 색으로 함께 바뀐다.
readonly record struct FileIcon(string Glyph, string Color);

static class FileIcons
{
    public static readonly FileIcon Folder = new("\uF07B", "blue");
    public static readonly FileIcon OpenFolder = new("\uF07C", "blue");
    public static readonly FileIcon File = new("\uF4A5", "muted");

    static readonly FileIcon Markdown = new("\uF48A", "teal");
    static readonly FileIcon Text = new("\uF15C", "foreground");
    static readonly FileIcon Image = new("\uF1C5", "purple");
    static readonly FileIcon Pdf = new("\uF1C1", "red");
    static readonly FileIcon Json = new("\uE60B", "yellow");
    static readonly FileIcon Config = new("\uE615", "muted");
    static readonly FileIcon Yaml = new("\uE6A8", "pink");
    static readonly FileIcon Xml = new("\uE619", "orange");
    static readonly FileIcon Table = new("\U000F021B", "green");
    static readonly FileIcon Archive = new("\uF410", "orange");
    static readonly FileIcon Git = new("\uE702", "orange");
    static readonly FileIcon License = new("\uE60A", "yellow");
    static readonly FileIcon Font = new("\U000F0BC2", "pink");
    static readonly FileIcon CSharp = new("\U000F031B", "purple");
    static readonly FileIcon Swift = new("\uE699", "orange");
    static readonly FileIcon JavaScript = new("\uE60C", "yellow");
    static readonly FileIcon TypeScript = new("\uE628", "blue");
    static readonly FileIcon Html = new("\uE60E", "orange");
    static readonly FileIcon Css = new("\uE614", "blue");
    static readonly FileIcon Python = new("\uE606", "blue");
    static readonly FileIcon Shell = new("\uE691", "green");
    static readonly FileIcon PowerShell = new("\U000F0A0A", "blue");

    static readonly Dictionary<string, FileIcon> ByExtension = new(StringComparer.OrdinalIgnoreCase)
    {
        [".md"] = Markdown, [".markdown"] = Markdown, [".mdx"] = Markdown,
        [".txt"] = Text, [".log"] = Text, [".rtf"] = Text,
        [".png"] = Image, [".jpg"] = Image, [".jpeg"] = Image, [".gif"] = Image, [".webp"] = Image,
        [".svg"] = Image, [".bmp"] = Image, [".ico"] = Image, [".icns"] = Image,
        [".pdf"] = Pdf,
        [".json"] = Json, [".jsonc"] = Json,
        [".yml"] = Yaml, [".yaml"] = Yaml,
        [".toml"] = Config, [".ini"] = Config, [".cfg"] = Config, [".conf"] = Config, [".editorconfig"] = Config,
        [".xml"] = Xml, [".xaml"] = Xml, [".csproj"] = Xml, [".plist"] = Xml,
        [".csv"] = Table, [".tsv"] = Table, [".xlsx"] = Table, [".xls"] = Table,
        [".zip"] = Archive, [".7z"] = Archive, [".rar"] = Archive, [".tar"] = Archive, [".gz"] = Archive,
        [".ttf"] = Font, [".otf"] = Font, [".woff"] = Font, [".woff2"] = Font,
        [".cs"] = CSharp,
        [".swift"] = Swift,
        [".js"] = JavaScript, [".mjs"] = JavaScript, [".cjs"] = JavaScript, [".jsx"] = JavaScript,
        [".ts"] = TypeScript, [".tsx"] = TypeScript,
        [".html"] = Html, [".htm"] = Html,
        [".css"] = Css, [".scss"] = Css,
        [".py"] = Python,
        [".sh"] = Shell, [".bash"] = Shell, [".zsh"] = Shell,
        [".ps1"] = PowerShell, [".psm1"] = PowerShell,
    };

    // 확장자로 고르기 전에 이름 전체로 고르는 파일들.
    static readonly Dictionary<string, FileIcon> ByName = new(StringComparer.OrdinalIgnoreCase)
    {
        [".gitignore"] = Git, [".gitattributes"] = Git, [".gitmodules"] = Git,
        ["LICENSE"] = License, ["LICENSE.txt"] = License, ["LICENSE.md"] = License, ["OFL.txt"] = License,
    };

    // 테스트가 모든 아이콘의 색이 모든 테마에 있는지 본다.
    public static IEnumerable<FileIcon> All => ByExtension.Values.Concat(ByName.Values).Append(Folder).Append(OpenFolder).Append(File);

    public static FileIcon For(string name, bool isDirectory, bool isExpanded)
    {
        if (isDirectory) return isExpanded ? OpenFolder : Folder;
        if (ByName.TryGetValue(name, out var named)) return named;
        return ByExtension.TryGetValue(Path.GetExtension(name), out var icon) ? icon : File;
    }
}

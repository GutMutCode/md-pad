using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using Microsoft.Win32;

namespace MdPad;

// 색 테마와 편집기의 마크다운 색 칠하기. 화면의 색은 XAML의 브러시 자원(BackgroundBrush 등)을 바꿔 끼운다.
// 고른 테마는 다음 실행에도 기억한다.
public partial class MainWindow
{
    static readonly string ThemeFile = Path.Combine(DataFolder, "theme.txt");

    List<Theme> _themes = [];
    string _themeId = Theme.DefaultId;
    Theme? _theme;
    readonly MarkdownColorizer _colorizer = new();

    // 테마 고르기 창이 고른 줄이 바뀔 때와 닫힐 때.
    Action<PickerItem?>? _pickerSelect;
    Action? _pickerClosed;

    void InitTheme()
    {
        _themes = Theme.LoadEmbedded();
        try
        {
            _themeId = File.ReadAllText(ThemeFile).Trim() is { Length: > 0 } saved ? saved : Theme.DefaultId;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
        }

        Editor.TextArea.TextView.LineTransformers.Add(_colorizer);
        Editor.DocumentChanged += (_, _) => RecolorSyntax();
        SourceInitialized += (_, _) => SetTitleBar(this, _theme);

        // 시스템 따라가기 중에 Windows의 밝음·어두움이 바뀌면 따라 바꾼다.
        SystemEvents.UserPreferenceChanged += SystemColorsChanged;
        Closed += (_, _) => SystemEvents.UserPreferenceChanged -= SystemColorsChanged;
        BuildThemeMenu();
        ApplyTheme();
    }

    void SystemColorsChanged(object? sender, UserPreferenceChangedEventArgs e)
    {
        if (_themeId == Theme.SystemId) Dispatcher.InvokeAsync(() => { if (ResolveTheme()?.Id != _theme?.Id) ApplyTheme(); });
    }

    static bool SystemUsesDarkMode()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        return key?.GetValue("AppsUseLightTheme") is int light && light == 0;
    }

    Theme? ResolveTheme()
    {
        var id = _themeId == Theme.SystemId ? (SystemUsesDarkMode() ? Theme.SystemDark : Theme.SystemLight) : _themeId;
        return _themes.FirstOrDefault(theme => theme.Id == id) ?? _themes.FirstOrDefault(theme => theme.Id == Theme.DefaultId);
    }

    void ApplyTheme()
    {
        _theme = ResolveTheme();
        if (_theme is not { } theme) return;

        Resources["BackgroundBrush"] = theme.Brush("background");
        Resources["ForegroundBrush"] = theme.Brush("foreground");
        Resources["MutedBrush"] = theme.Brush("muted");
        Resources["LineBrush"] = theme.Brush("border");
        Resources["HoverBrush"] = theme.Brush("border");
        Resources["PanelBrush"] = theme.Brush("panel");
        Resources["SelectionBrush"] = theme.Brush("selection");
        Resources["AccentBrush"] = theme.Brush("link");
        Resources["CursorBrush"] = theme.Brush("cursor", 0x73);
        foreach (var name in theme.Palette.Keys) Resources["Theme." + name] = theme.Brush(name);
        foreach (var (name, hue) in Theme.Hues) Resources["Theme." + name] = theme.AccentBrush(hue);
        _lineNumbers.LineBrush = theme.Brush("muted");
        _lineNumbers.CaretLineBrush = theme.Brush("foreground");
        _lineNumbers.InvalidateVisual();

        Editor.Background = theme.Brush("background");
        Editor.Foreground = theme.Brush("foreground");
        Editor.TextArea.SelectionBrush = theme.Brush("selection");
        Editor.TextArea.SelectionForeground = null;
        Editor.TextArea.SelectionBorder = null;
        _buffer.SetSearchColors(theme.Brush("search"), theme.Brush("searchCurrent"));
        _colorizer.SetTheme(theme);
        RecolorSyntax();

        SetTitleBar(this, theme);
        if (_previewWindow is not null) SetTitleBar(_previewWindow, theme);
        foreach (var pane in Panes) pane.AppliedTheme = null;
        RenderPreview();
        foreach (var item in ThemeMenu.Items.OfType<MenuItem>()) item.IsChecked = item.Tag as string == _themeId;
    }

    // 미리보기는 글자와 배경, 테두리, 코드 배경, 링크만 테마를 따른다. 제목은 글자색이다. macOS 앱과 같다.
    static object PreviewColors(Theme theme) => new Dictionary<string, string>
    {
        ["bg"] = theme.Palette["background"],
        ["fg"] = theme.Palette["foreground"],
        ["muted"] = theme.Palette["quote"],
        ["border"] = theme.Palette["border"],
        ["code-bg"] = theme.Palette["codeBackground"],
        ["link"] = theme.Palette["link"],
        ["scheme"] = theme.IsDark ? "dark" : "light",
    };

    // 미리보기마다 한 번만 보낸다. 테마를 바꾸면 ApplyTheme이 다시 보내게 한다.
    void PostPreviewTheme(PreviewPane pane)
    {
        if (_theme is not { } theme || pane.AppliedTheme == theme.Id) return;
        pane.Core!.PostWebMessageAsJson(JsonSerializer.Serialize(new { theme = PreviewColors(theme) }));
        pane.AppliedTheme = theme.Id;
    }

    void RecolorSyntax()
    {
        var text = Editor.Document.Text;
        var spans = _colorizer.Update(text);
        _markupHider?.Update(text, spans);
        Editor.TextArea.TextView.Redraw();
    }

    void SetTheme(string id)
    {
        _themeId = id;
        SaveSetting(ThemeFile, id);
        ApplyTheme();
    }

    // 보기 메뉴의 테마. 고른 테마에 체크 표시가 붙는다.
    void BuildThemeMenu()
    {
        ThemeMenu.Items.Clear();
        foreach (var (title, id) in _themes.Select(theme => (theme.Name, theme.Id)).Prepend(("시스템 따라가기", Theme.SystemId)))
        {
            var item = new MenuItem { Header = title, Tag = id, IsCheckable = true };
            item.Click += (_, _) => SetTheme(id);
            ThemeMenu.Items.Add(item);
            if (id == Theme.SystemId) ThemeMenu.Items.Add(new Separator());
        }
    }

    void PickTheme_Executed(object sender, ExecutedRoutedEventArgs e) => PickTheme();

    // 목록에서 옮겨 다니면 바로 바꿔 보여 준다. 고르지 않고 닫으면 처음 테마로 돌아간다.
    void PickTheme()
    {
        var before = _themeId;
        var chosen = false;
        var items = _themes
            .Select(theme => new PickerItem(theme.Name, theme.IsDark ? "어두운 테마" : "밝은 테마", theme.Id))
            .Prepend(new PickerItem("시스템 따라가기", "밝으면 Catppuccin Latte, 어두우면 Catppuccin Mocha", Theme.SystemId))
            .ToList();
        OpenPicker("테마", (item, _) =>
        {
            chosen = true;
            SetTheme(item?.Value as string ?? before);
        }, items);
        _picker.Select(Math.Max(0, items.FindIndex(item => item.Value as string == before)));
        SyncPickerSelection();
        _pickerSelect = item =>
        {
            if (item?.Value is not string id || id == _themeId) return;
            _themeId = id;
            ApplyTheme();
        };

        // 고르면 닫힌 뒤에 바로 accept가 불린다. 그다음에도 고르지 않았으면 되돌린다.
        _pickerClosed = () => Dispatcher.InvokeAsync(() =>
        {
            if (!chosen) SetTheme(before);
        });
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    // 창의 제목 표시줄과 테두리도 테마 색으로 칠한다. 제목 표시줄은 바로 아래 메뉴줄과 같은 panel 색이라 둘이 이어져 보인다.
    // 어두움 설정은 Windows 10 20H1부터, 색 지정은 Windows 11부터 된다. 색을 못 받는 Windows는 어둡게·밝게만 바뀐다.
    static void SetTitleBar(Window window, Theme? theme)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        if (hwnd == IntPtr.Zero || theme is null) return;

        const int UseImmersiveDarkMode = 20, BorderColor = 34, CaptionColor = 35, TextColor = 36;
        var dark = theme.IsDark ? 1 : 0;
        DwmSetWindowAttribute(hwnd, UseImmersiveDarkMode, ref dark, sizeof(int));
        SetColor(BorderColor, "border");
        SetColor(CaptionColor, "panel");
        SetColor(TextColor, "foreground");

        // DWM은 색을 0x00BBGGRR로 받는다.
        void SetColor(int attribute, string key)
        {
            var color = theme.Color(key);
            var value = color.R | color.G << 8 | color.B << 16;
            DwmSetWindowAttribute(hwnd, attribute, ref value, sizeof(int));
        }
    }
}

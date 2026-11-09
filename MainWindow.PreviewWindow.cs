using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Input;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace MdPad;

// 미리보기 하나(WebView2)의 상태. 글 옆 칸의 미리보기와 따로 띄운 창의 미리보기가 하나씩 갖는다.
sealed class PreviewPane(WebView2 view)
{
    public WebView2 View { get; } = view;

    public CoreWebView2? Core => View.CoreWebView2;

    // 셸 페이지를 다 불러와 글을 받을 수 있다.
    public bool Ready { get; set; }

    // 셸 페이지를 부르는 중이다. 그 밖의 이동은 막는다.
    public bool ShellLoading { get; set; }

    public string? MappedFolder { get; set; }

    // 이 미리보기에 보낸 테마. 테마가 바뀌면 다시 보낸다.
    public string? AppliedTheme { get; set; }
}

// 미리보기를 따로 띄운 창. WebView2는 창 사이로 옮겨 붙일 수 없으므로 그 창에 미리보기를 하나 더 만들고,
// 그리기와 커서 따라가기는 지금 보이는 쪽(ShownPane)으로 보낸다. 두 번 눌러 옮기기와 링크는 어느 쪽에서나 같은 길로 받는다.
public partial class MainWindow
{
    static readonly string PreviewWindowFile = Path.Combine(DataFolder, "preview-window.txt");

    static readonly string PreviewWindowBoundsFile = Path.Combine(DataFolder, "preview-window-bounds.txt");

    PreviewPane? _dockedPane;
    PreviewPane? _windowPane;
    Task<CoreWebView2Environment>? _webEnvironment;
    bool _previewDetached;
    Window? _previewWindow;
    bool _closingPreviewWindow;

    PreviewPane DockedPane => _dockedPane ??= new PreviewPane(Preview);

    PreviewPane ShownPane => _previewDetached && _windowPane is not null ? _windowPane : DockedPane;

    IEnumerable<PreviewPane> Panes => new[] { _dockedPane, _windowPane }.OfType<PreviewPane>();

    void TogglePreviewWindow_Executed(object sender, ExecutedRoutedEventArgs e) => TogglePreviewWindow();

    // 모니터가 둘이면 글과 미리보기를 각각 한 화면에 둔다. 다음 실행에도 기억한다.
    void TogglePreviewWindow()
    {
        _previewDetached = !_previewDetached;
        PreviewWindowMenuItem.IsChecked = _previewDetached;
        SaveSetting(PreviewWindowFile, _previewDetached ? "on" : "off");
        if (!_previewDetached)
        {
            SavePreviewWindowBounds();
            // 다시 붙이면 떼기 전의 비율이 아니라 글과 반씩 나눈다.
            var half = new GridLength(1, GridUnitType.Star);
            _previewWidthBeforeHiding = half;
            if (_isZen) _editorWidthBeforeZen = half;
            else EditorColumn.Width = half;
        }
        PlacePreview();
        Activate();
        _vim?.ShowMessage(_previewDetached ? "미리보기를 따로 띄웠습니다." : "미리보기를 글 옆에 붙였습니다.");
        Editor.Focus();
    }

    // 미리보기는 켜져 있고 집중 모드가 아닐 때 보인다. 따로 띄웠으면 글 옆 칸은 닫고 그 창을 보이고 숨긴다.
    void PlacePreview()
    {
        var visible = _previewShown && !_isZen;
        if (_previewDetached)
        {
            if (!_isZen && Preview.Visibility == Visibility.Visible) ShowPreviewColumn(false);
            var window = _previewWindow ?? MakePreviewWindow();
            if (visible) window.Show();
            else window.Hide();
        }
        else
        {
            _previewWindow?.Hide();
            if (!_isZen && (Preview.Visibility == Visibility.Visible) != _previewShown) ShowPreviewColumn(_previewShown);
        }

        RenderPreview();

        // 새로 보이는 미리보기도 따라가기를 꺼 두었으면 커서를 기억하지 않게 한다.
        if (!_previewFollows && ShownPane.Ready) ShownPane.Core!.PostWebMessageAsJson("null");
    }

    Window MakePreviewWindow()
    {
        var view = new WebView2();
        _windowPane = new PreviewPane(view);
        var window = new Window
        {
            Content = view,
            ShowActivated = false,
            Width = 640,
            Height = ActualHeight > 0 ? ActualHeight : 800,
            Left = Left + ActualWidth + 8,
            Top = Top,
        };
        RestorePreviewWindowBounds(window);
        window.SourceInitialized += (_, _) => SetTitleBar(window, _theme);
        window.Closing += (_, e) =>
        {
            // 미리보기 창을 닫으면 글 옆에 다시 붙인다. 앱을 끝낼 때만 정말 닫는다.
            // 닫는 도중에는 창을 숨길 수 없으므로 닫기가 끝난 뒤에 붙인다.
            if (_closingPreviewWindow) return;
            e.Cancel = true;
            Dispatcher.InvokeAsync(TogglePreviewWindow);
        };
        _previewWindow = window;
        UpdateTitle();
        _ = InitPreviewAsync(_windowPane);
        return window;
    }

    // 처음에는 글 작성 창 오른쪽에 두고, 그다음부터는 옮겨 둔 자리와 크기를 쓴다. 그 모니터를 뗐으면 기억한 자리를 버린다.
    static void RestorePreviewWindowBounds(Window window)
    {
        try
        {
            var parts = File.ReadAllText(PreviewWindowBoundsFile).Split(',').Select(part => double.Parse(part, CultureInfo.InvariantCulture)).ToArray();
            if (parts.Length != 4) return;

            var bounds = new Rect(parts[0], parts[1], parts[2], parts[3]);
            var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
            if (!screens.IntersectsWith(bounds)) return;
            (window.Left, window.Top, window.Width, window.Height) = (bounds.Left, bounds.Top, bounds.Width, bounds.Height);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or FormatException)
        {
        }
    }

    void SavePreviewWindowBounds()
    {
        if (_previewWindow is not { } window) return;

        var bounds = window.RestoreBounds.IsEmpty ? new Rect(window.Left, window.Top, window.Width, window.Height) : window.RestoreBounds;
        SaveSetting(PreviewWindowBoundsFile, string.Join(",", new[] { bounds.Left, bounds.Top, bounds.Width, bounds.Height }.Select(value => value.ToString(CultureInfo.InvariantCulture))));
    }

    // 글 작성 창을 닫을 때 부른다. 미리보기 창이 남아 있으면 앱이 끝나지 않는다.
    void ClosePreviewWindow()
    {
        if (_previewWindow is null) return;
        if (_previewDetached) SavePreviewWindowBounds();
        _closingPreviewWindow = true;
        _previewWindow.Close();
    }
}

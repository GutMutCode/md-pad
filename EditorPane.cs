using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using ICSharpCode.AvalonEdit;

namespace MdPad;

// 편집 칸 하나(Vim의 창). 편집기와, 편집기마다 따로 두는 것들을 함께 가진다: 구역만 보기와 접기(EditorBuffer),
// 색 칠하기, 꾸밈 기호 숨기기, 줄 번호, 한글 조합, Vim의 네모 커서. 문서 목록, 사이드바, 설정은 창 하나가 함께 쓴다.
// 여러 칸이 한 문서를 함께 띄울 수 있다. AvalonEdit은 TextDocument 하나를 여러 편집기에 보여 준다.
sealed class EditorPane
{
    readonly TextBlock _label;
    readonly Border _labelBar;
    readonly DockPanel _imageView;
    readonly Image _image;
    readonly TextBlock _imageNote;
    OpenDocument _document = null!;

    // caret은 줄 번호가 기준으로 삼는 커서의 위치다(문서 전체 기준). 지금 칸이면 Vim의 커서를 쓴다.
    public EditorPane(Func<EditorPane, int> caret)
    {
        Editor = new TextEditor
        {
            WordWrap = true,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            BorderThickness = new Thickness(0),
            Padding = new Thickness(12),
            FontFamily = MainWindow.WritingFont,
            ContextMenu = new ContextMenu
            {
                Items =
                {
                    new MenuItem { Header = "잘라내기(_T)", Command = ApplicationCommands.Cut },
                    new MenuItem { Header = "복사(_C)", Command = ApplicationCommands.Copy },
                    new MenuItem { Header = "붙여넣기(_P)", Command = ApplicationCommands.Paste },
                    new Separator(),
                    new MenuItem { Header = "모두 선택(_A)", Command = ApplicationCommands.SelectAll },
                    new Separator(),
                    new MenuItem { Header = "템플릿 넣기(_I)...", Command = OutlineCommands.InsertTemplate, InputGestureText = "Ctrl+Shift+T" },
                    new MenuItem { Header = "구역을 새 노트로 빼기(_N)...", Command = OutlineCommands.ExtractNote, InputGestureText = "Ctrl+Alt+E" },
                    new Separator(),
                    new MenuItem { Header = "읽기 메모 남기기(_R)...", Command = OutlineCommands.AddReadingNote, InputGestureText = "Ctrl+Alt+R" },
                    new MenuItem { Header = "설정에서 찾기(_S)...", Command = OutlineCommands.FindSetting, InputGestureText = "Ctrl+Alt+S" },
                    new Separator(),
                    new MenuItem { Header = "버전 남기기(_V)", Command = OutlineCommands.SaveVersion, InputGestureText = "Ctrl+Alt+V" },
                    new MenuItem { Header = "버전과 견주기(_W)...", Command = OutlineCommands.CompareVersion, InputGestureText = "Ctrl+Alt+Shift+V" },
                },
            },
        };
        var area = Editor.TextArea;

        // UI 테스트가 이 이름으로 편집기를 찾는다. 칸이 여럿이면 첫 칸이 먼저 찾힌다.
        AutomationProperties.SetAutomationId(Editor, "Editor");
        AutomationProperties.SetAutomationId(area, "EditorText");

        Buffer = new EditorBuffer(Editor);
        Composition = new ImeComposition(area);

        // 줄 번호는 접기 칸이 있던 자리, 글의 왼쪽에 둔다. 구역만 보기 중에는 구역의 첫 줄이 1이다.
        LineNumbers = new LineNumberMargin(() => caret(this), () => Buffer.Base);
        area.LeftMargins.Insert(0, LineNumbers);

        // Doom처럼 편집기에서도 글 모양을 본다: 제목은 크게, 커서가 없는 줄의 꾸밈 기호는 숨긴다.
        MarkupHider = new MarkupHider(area);
        Images = new InlineImages(area, MarkupHider);
        area.TextView.LineTransformers.Add(Colorizer);
        Marks = new ReadingMarks(area.TextView);
        Changes = new ChangeMarks(area.TextView);
        Editor.DocumentChanged += (_, _) => Recolor();
        Editor.TextChanged += (_, _) => Recolor();

        VimCursor = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Top,
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
        };
        VimCursor.SetResourceReference(Border.BackgroundProperty, "CursorBrush");

        // 칸을 나누면 칸마다 아래에 문서 이름을 보여 준다(Vim의 창마다 있는 상태 줄). 지금 칸은 강조 색이다.
        _label = new TextBlock { Margin = new Thickness(10, 2, 10, 3), FontFamily = new FontFamily("Segoe UI, Malgun Gothic"), FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
        _labelBar = new Border { Child = _label, BorderThickness = new Thickness(0, 1, 0, 0), Visibility = Visibility.Collapsed };
        _labelBar.SetResourceReference(Border.BackgroundProperty, "PanelBrush");
        _labelBar.SetResourceReference(Border.BorderBrushProperty, "LineBrush");

        // 이미지 파일을 연 문서는 편집기 위에 그림을 덮어 보여 준다. 그림은 칸에 맞춰 줄이고, 원래 크기보다 키우지는 않는다.
        _image = new Image { Stretch = Stretch.Uniform, Margin = new Thickness(16) };
        RenderOptions.SetBitmapScalingMode(_image, BitmapScalingMode.HighQuality);
        AutomationProperties.SetAutomationId(_image, "ImageView");
        _imageNote = new TextBlock { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(12, 0, 12, 10), FontFamily = new FontFamily("Segoe UI, Malgun Gothic"), FontSize = 12 };
        AutomationProperties.SetAutomationId(_imageNote, "ImageNote");
        _imageView = new DockPanel { Visibility = Visibility.Collapsed };
        DockPanel.SetDock(_imageNote, Dock.Bottom);
        _imageView.Children.Add(_imageNote);
        _imageView.Children.Add(_image);

        // 그림을 눌러도 이 칸이 지금 칸이 된다. 키는 그 아래의 편집기가 받는다.
        _imageView.MouseDown += (_, e) =>
        {
            Editor.Focus();
            e.Handled = true;
        };
        ImageCache.Changed += ShowImageWhenRead;

        var body = new Grid();
        body.Children.Add(Editor);
        body.Children.Add(VimCursor);
        body.Children.Add(_imageView);
        var view = new DockPanel();
        DockPanel.SetDock(_labelBar, Dock.Bottom);
        view.Children.Add(_labelBar);
        view.Children.Add(body);
        View = view;
    }

    public TextEditor Editor { get; }

    public EditorBuffer Buffer { get; }

    public LineNumberMargin LineNumbers { get; }

    public MarkdownColorizer Colorizer { get; } = new();

    public MarkupHider MarkupHider { get; }

    // 읽기 메모가 붙은 자리의 밑줄.
    public ReadingMarks Marks { get; }

    // 버전을 견줄 때 다른 곳의 바탕색.
    public ChangeMarks Changes { get; }

    // 글 속의 이미지를 그린다.
    public InlineImages Images { get; }

    public ImeComposition Composition { get; }

    // Vim의 Normal·Visual에서 글자를 덮는 네모 커서. 편집기와 같은 자리에 겹쳐 그린다.
    public Border VimCursor { get; }

    // 칸을 나눌 때 이 칸 자리에 놓이는 것.
    public FrameworkElement View { get; }

    // 이 칸에 띄운 문서.
    public OpenDocument Document
    {
        get => _document;
        set
        {
            _document = value;
            ShowImage();
            Marks.Load(value.Path);
        }
    }

    // 문서가 이미지 파일이면 그림을 덮어 보여 주고, 아니면 걷는다. 그림을 띄운 동안에는 그 아래의 빈 글을 고치지 못하게 한다.
    public void ShowImage()
    {
        var path = _document is { IsImage: true, Path: { } file } ? file : null;
        _imageView.Visibility = path is null ? Visibility.Collapsed : Visibility.Visible;
        Editor.IsReadOnly = path is not null;
        Buffer.ReadOnly = path is not null;
        if (path is null)
        {
            _image.Source = null;
            return;
        }

        // 그림은 뒤에서 읽는다. 다 읽으면 ShowImageWhenRead가 다시 부른다.
        var picture = ImageCache.Get(path);
        _image.Source = picture?.Bitmap;
        (_image.MaxWidth, _image.MaxHeight) = picture is null ? (0, 0) : (picture.Width, picture.Height);
        _imageNote.Text = picture is not null ? $"{picture.Width} × {picture.Height}"
            : ImageCache.IsLoading(path) ? "" : "이 그림은 보여 줄 수 없습니다.";
    }

    // 그림 파일이 바뀌었을 수 있을 때(다른 프로그램에서 돌아오거나 파일을 옮겼을 때). 다시 그리면서 파일을 한 번 더 본다.
    public void RefreshImages()
    {
        ShowImage();
        if (Images.Enabled) Editor.TextArea.TextView.Redraw();
    }

    void ShowImageWhenRead()
    {
        if (_imageView.Visibility == Visibility.Visible) ShowImage();
    }

    public void Recolor()
    {
        var text = Editor.Document.Text;
        var spans = Colorizer.Update(text);
        MarkupHider.Update(text, spans);
        Images.Update(text, spans);
        Editor.TextArea.TextView.Redraw();
    }

    public void ApplyTheme(Theme theme)
    {
        LineNumbers.LineBrush = theme.Brush("muted");
        LineNumbers.CaretLineBrush = theme.Brush("foreground");
        LineNumbers.InvalidateVisual();
        Editor.Background = theme.Brush("background");
        Editor.Foreground = theme.Brush("foreground");
        _imageView.Background = theme.Brush("background");
        _imageNote.Foreground = theme.Brush("muted");
        Editor.TextArea.SelectionBrush = theme.Brush("selection");
        Editor.TextArea.SelectionForeground = null;
        Editor.TextArea.SelectionBorder = null;
        Buffer.SetSearchColors(theme.Brush("search"), theme.Brush("searchCurrent"));
        Marks.Brush = theme.Brush("searchCurrent");
        Changes.Brush = theme.Brush("search");
        Colorizer.SetTheme(theme);
        Recolor();
    }

    public void SetFontSize(int size)
    {
        Editor.FontSize = size;

        // AvalonEdit은 글자 크기를 UI Automation으로 알려 주지 않아서 UI 테스트가 여기서 읽는다.
        AutomationProperties.SetItemStatus(Editor, size.ToString());
    }

    // 제목 크기와 꾸밈 기호 숨기기. 화면에만 그리므로 파일은 그대로다.
    public void SetLook(bool scaleHeadings, bool hideMarkup)
    {
        Colorizer.ScaleHeadings = scaleHeadings;
        MarkupHider.Enabled = hideMarkup;
        Recolor();
    }

    // Vim 입력 모드에서는 커서 줄을 완전히 원래 글자로 보여 준다. 꾸밈 기호는 커서 줄이면 이미 보이고(MarkupHider),
    // 여기서는 제목 크기까지 본문 크기로 되돌린다. line이 0이면 모든 줄을 꾸며 보여 준다.
    public void ShowRawLine(int line)
    {
        if (line == Colorizer.RawLine) return;

        var previous = Colorizer.RawLine;
        Colorizer.RawLine = line;
        var document = Editor.Document;
        foreach (var number in new[] { previous, line })
        {
            if (number >= 1 && number <= document.LineCount) Editor.TextArea.TextView.Redraw(document.GetLineByNumber(number));
        }
        // 줄 높이가 바뀌므로 Vim 커서 자리를 재기 전에 다시 놓는다.
        Editor.TextArea.TextView.UpdateLayout();
    }

    // shown이 false면 이름 줄을 감춘다(칸이 하나일 때).
    public void ShowLabel(bool shown, bool focused)
    {
        _labelBar.Visibility = shown ? Visibility.Visible : Visibility.Collapsed;
        if (!shown) return;

        _label.Text = (Document.IsDirty ? "*" : "") + Document.Name;
        _label.FontWeight = focused ? FontWeights.SemiBold : FontWeights.Normal;
        _label.SetResourceReference(TextBlock.ForegroundProperty, focused ? "AccentBrush" : "MutedBrush");
    }

    // 칸을 닫을 때. 편집기가 문서와 창에 건 것을 뗀다. 문서는 문서 목록에 그대로 남는다.
    public void Close()
    {
        Images.Detach();
        ImageCache.Changed -= ShowImageWhenRead;
        Composition.Detach();
        Buffer.Detach();
    }
}

// 나란히 놓인 칸들. 좌우(SideBySide)나 위아래로 늘어서고, 사이의 막대를 끌어 크기를 바꾼다.
// 칸 자리에는 다시 나눈 칸(SplitGrid)이 올 수 있다. 크기는 별(*) 비율로 두어 창 크기를 바꾸어도 비율이 그대로다.
sealed class SplitGrid(bool sideBySide) : Grid
{
    const double SplitterSize = 4;
    const double MinPaneSize = 80;

    readonly List<FrameworkElement> _items = [];
    readonly List<GridSplitter> _splitters = [];

    public bool SideBySide { get; } = sideBySide;

    public IReadOnlyList<FrameworkElement> Items => _items;

    public void Insert(int index, FrameworkElement item, double weight)
    {
        var weights = Weights();
        _items.Insert(index, item);
        weights.Insert(index, weight);
        Children.Add(item);
        Layout(weights);
    }

    // 뺀 칸의 자리는 앞 칸이(맨 앞이면 뒤 칸이) 받는다.
    public void Remove(FrameworkElement item)
    {
        var weights = Weights();
        var index = _items.IndexOf(item);
        var weight = weights[index];
        weights.RemoveAt(index);
        _items.RemoveAt(index);
        Children.Remove(item);
        if (weights.Count > 0) weights[Math.Max(0, index - 1)] += weight;
        Layout(weights);
    }

    public void Replace(FrameworkElement old, FrameworkElement replacement)
    {
        var weights = Weights();
        var index = _items.IndexOf(old);
        Children.Remove(old);
        _items[index] = replacement;
        Children.Add(replacement);
        Layout(weights);
    }

    public double WeightOf(FrameworkElement item) => Weights()[_items.IndexOf(item)];

    public void SetWeight(FrameworkElement item, double weight)
    {
        var weights = Weights();
        weights[_items.IndexOf(item)] = weight;
        Layout(weights);
    }

    // 안에 든 칸까지 모두 같은 크기로 맞춘다.
    public void Equalize()
    {
        Layout(_items.Select(_ => 1.0).ToList());
        foreach (var inner in _items.OfType<SplitGrid>()) inner.Equalize();
    }

    // 막대를 끌면 GridSplitter가 별 비율을 바꾸므로 지금 비율은 정의에서 읽는다.
    List<double> Weights()
    {
        var definitions = SideBySide ? ColumnDefinitions.Select(column => column.Width) : RowDefinitions.Select(row => row.Height);
        var stars = definitions.Where(length => length.IsStar).Select(length => length.Value).ToList();
        return _items.Select((_, i) => i < stars.Count ? stars[i] : 1.0).ToList();
    }

    void Layout(List<double> weights)
    {
        ColumnDefinitions.Clear();
        RowDefinitions.Clear();
        while (_splitters.Count > Math.Max(0, _items.Count - 1))
        {
            Children.Remove(_splitters[^1]);
            _splitters.RemoveAt(_splitters.Count - 1);
        }
        while (_splitters.Count < _items.Count - 1)
        {
            var splitter = new GridSplitter
            {
                Focusable = false,
                ResizeBehavior = GridResizeBehavior.PreviousAndNext,
                ResizeDirection = SideBySide ? GridResizeDirection.Columns : GridResizeDirection.Rows,
                HorizontalAlignment = HorizontalAlignment.Stretch,
                VerticalAlignment = VerticalAlignment.Stretch,
            };
            splitter.SetResourceReference(BackgroundProperty, "LineBrush");
            _splitters.Add(splitter);
            Children.Add(splitter);
        }

        for (var i = 0; i < _items.Count; i++)
        {
            if (i > 0)
            {
                AddTrack(new GridLength(SplitterSize), 0);
                Place(_splitters[i - 1], 2 * i - 1);
            }
            AddTrack(new GridLength(weights[i], GridUnitType.Star), MinPaneSize);
            Place(_items[i], 2 * i);
        }
    }

    void AddTrack(GridLength length, double min)
    {
        if (SideBySide) ColumnDefinitions.Add(new ColumnDefinition { Width = length, MinWidth = min });
        else RowDefinitions.Add(new RowDefinition { Height = length, MinHeight = min });
    }

    void Place(UIElement element, int track)
    {
        SetColumn(element, SideBySide ? track : 0);
        SetRow(element, SideBySide ? 0 : track);
    }
}

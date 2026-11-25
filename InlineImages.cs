using System.IO;
using System.Windows;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Media.TextFormatting;
using System.Windows.Threading;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Editing;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 글 속의 이미지(![대체 글](주소))를 편집기에 그린다(Obsidian의 라이브 미리보기처럼).
// 커서가 없는 줄에서는 꾸밈 기호 숨기기(MarkupHider)가 켜져 있으면 그 글 자리에 그림만 그리고,
// 커서가 들어온 줄이나 기호를 숨기지 않을 때는 그림을 줄 맨 앞에 두고 원래 글을 그대로 보여 준다.
// 그림만 있는 줄은 커서가 드나들어도 그림이 제자리에 있고, 그 아래에 글이 나타났다 사라진다.
// 화면에만 그리므로 파일과 실행 취소, Vim의 글자 세기는 그대로다. 읽지 못한 그림과 웹 주소는 글 그대로 둔다.
sealed class InlineImages : VisualLineElementGenerator
{
    // 그림 위아래의 틈.
    const double Pad = 4;

    // 그림은 편집기 높이의 이만큼까지만 차지한다. 긴 그림 하나가 화면을 다 덮지 않게 한다.
    const double HeightShare = 0.8;
    const double LeastMaxHeight = 120;

    readonly TextArea _area;
    readonly MarkupHider _hider;
    readonly SizeProbe _probe = new();
    List<MarkdownImages.Image> _images = [];
    bool _enabled;

    public InlineImages(TextArea area, MarkupHider hider)
    {
        _area = area;
        _hider = hider;
        area.TextView.ElementGenerators.Add(this);
        area.TextView.InsertLayer(_probe, KnownLayer.Background, LayerInsertionPosition.Above);
        RenderOptions.SetBitmapScalingMode(area.TextView, BitmapScalingMode.HighQuality);
        ImageCache.Changed += OnPicturesChanged;
    }

    // 이미지 주소가 가리키는 파일의 경로. 그릴 수 없는 주소면 null을 돌려준다.
    public Func<string, string?>? Resolve { get; set; }

    public bool Enabled
    {
        get => _enabled;
        set
        {
            if (_enabled == value) return;
            _enabled = value;
            _area.TextView.Redraw();
        }
    }

    // 글이 바뀔 때마다 색 칠하기와 같은 결과로 다시 받는다.
    public void Update(string text, IReadOnlyList<MarkdownHighlight.Span> spans) => _images = MarkdownImages.Find(text, spans);

    // 칸을 닫을 때.
    public void Detach() => ImageCache.Changed -= OnPicturesChanged;

    // 그림을 다 읽었거나 파일이 바뀌었다.
    void OnPicturesChanged()
    {
        if (_enabled && _images.Count > 0) _area.TextView.Redraw();
    }

    // 글을 숨기는 줄에서는 이미지마다 그 글의 자리에서, 글을 보여 주는 줄에서는 줄의 맨 앞에서 한 번 끼어든다.
    public override int GetFirstInterestedOffset(int startOffset)
    {
        if (!_enabled || _images.Count == 0) return -1;

        var document = _area.Document;
        var end = CurrentContext.VisualLine.LastDocumentLine.EndOffset;
        var lineStart = document.GetLineByOffset(Math.Min(startOffset, document.TextLength)).Offset;
        for (var index = FirstStartingAt(lineStart); index < _images.Count && _images[index].Start < end; index++)
        {
            var image = _images[index];
            if (Shown(image) is null) continue;

            var line = document.GetLineByOffset(image.Start);
            var at = _hider.Hides(line.LineNumber) ? image.Start : line.Offset;
            if (at >= startOffset) return at;
        }
        return -1;
    }

    public override VisualLineElement? ConstructElement(int offset)
    {
        var line = _area.Document.GetLineByOffset(offset);
        if (_hider.Hides(line.LineNumber))
        {
            // 이미지의 글 자리를 그림이 차지한다.
            var index = FirstStartingAt(offset);
            if (index >= _images.Count || _images[index].Start != offset || Shown(_images[index]) is not { } shown) return null;

            var end = Math.Min(_images[index].End, line.EndOffset);
            return end > offset ? new Pictures([shown], end - offset) : null;
        }

        // 글을 그대로 보여 주는 줄. 그 줄의 그림을 모두 줄 맨 앞에 길이 없이 둔다.
        // 글 사이에 끼우면 그림 바로 앞뒤의 글자가 화면의 같은 자리를 놓고 다투어, 커서가 제 글자 위에 서지 못한다.
        if (offset != line.Offset) return null;

        var pictures = new List<(BitmapSource, Size)>();
        for (var index = FirstStartingAt(offset); index < _images.Count && _images[index].Start < line.EndOffset; index++)
        {
            if (Shown(_images[index]) is { } shown) pictures.Add(shown);
        }
        return pictures.Count > 0 ? new Pictures(pictures, 0) : null;
    }

    // 읽어 둔 그림과 화면에 그릴 크기. 아직 읽지 못했거나 그릴 수 없으면 null이다.
    (BitmapSource Bitmap, Size Size)? Shown(MarkdownImages.Image image)
    {
        if (Resolve?.Invoke(image.Target) is not { } path || ImageCache.Get(path) is not { } picture) return null;

        // 글의 폭과 편집기 높이 안에 들어가게 줄인다. 그림의 점 하나를 화면의 한 단위로 본다(웹 브라우저와 같다).
        var available = _probe.Available;
        var maxWidth = available.Width is > 0 and < 32000 ? Math.Floor(available.Width) - 1 : 600;
        var maxHeight = available.Height is > 0 and < 32000 ? Math.Max(LeastMaxHeight, Math.Floor(available.Height * HeightShare)) : double.PositiveInfinity;
        var (width, height) = MarkdownImages.Fit(picture.Width, picture.Height, maxWidth, maxHeight);
        return width > 0 ? (picture.Bitmap, new Size(width, height)) : null;
    }

    // Start가 offset 이상인 첫 이미지. 이미지는 차례대로 들어 있다.
    int FirstStartingAt(int offset)
    {
        int low = 0, high = _images.Count;
        while (low < high)
        {
            var middle = (low + high) / 2;
            if (_images[middle].Start < offset) low = middle + 1;
            else high = middle;
        }
        return low;
    }

    // 편집기가 글에 내주는 크기를 받아 적는다. 편집기는 줄을 만들기 전에 이것부터 재므로, 창 크기가 바뀌어 줄을 다시 만들 때 새 폭을 안다.
    sealed class SizeProbe : FrameworkElement
    {
        public Size Available { get; private set; }

        protected override Size MeasureOverride(Size availableSize)
        {
            Available = availableSize;
            return default;
        }
    }

    // 나란히 놓인 그림들. 커서는 이 안에 서지 않는다.
    sealed class Pictures(List<(BitmapSource Bitmap, Size Size)> pictures, int length) : VisualLineElement(pictures.Count, length)
    {
        public override TextRun CreateTextRun(int startVisualColumn, ITextRunConstructionContext context)
        {
            var (bitmap, size) = pictures[Math.Clamp(startVisualColumn - VisualColumn, 0, pictures.Count - 1)];
            return new PictureRun(bitmap, size, TextRunProperties);
        }

        public override int GetNextCaretPosition(int visualColumn, LogicalDirection direction, CaretPositioningMode mode) => -1;
    }

    // 그림을 글줄 위에 올려 그린다. 그 줄은 그림만큼 높아진다.
    sealed class PictureRun(BitmapSource bitmap, Size size, TextRunProperties properties) : TextEmbeddedObject
    {
        double Height => size.Height + 2 * Pad;

        public override TextRunProperties Properties { get; } = properties;

        public override CharacterBufferReference CharacterBufferReference => default;

        public override int Length => 1;

        public override LineBreakCondition BreakBefore => LineBreakCondition.BreakPossible;

        public override LineBreakCondition BreakAfter => LineBreakCondition.BreakPossible;

        public override bool HasFixedSize => true;

        public override TextEmbeddedObjectMetrics Format(double remainingParagraphWidth) => new(size.Width, Height, Height);

        public override Rect ComputeBoundingBox(bool rightToLeft, bool sideways) => new(0, 0, size.Width, Height);

        public override void Draw(DrawingContext drawingContext, Point origin, bool rightToLeft, bool sideways)
        {
            // 화면의 점에 맞춰 그려야 흐려지지 않는다.
            var box = new Rect(Math.Round(origin.X), Math.Round(origin.Y - Height + Pad), size.Width, size.Height);
            drawingContext.PushGuidelineSet(new GuidelineSet([box.Left, box.Right], [box.Top, box.Bottom]));
            drawingContext.DrawImage(bitmap, box);
            drawingContext.Pop();
        }
    }
}

// 읽어 둔 그림. 파일은 뒤에서 읽고, 다 읽으면 Changed로 알린다. 파일이 바뀌면 다시 읽는다.
// 화면을 그리는 스레드에서만 쓴다. 디스크는 뒤에서만 건드리므로 느린 드라이브의 그림도 글쓰기를 멈추지 않는다.
static class ImageCache
{
    // 읽은 그림과 원래 크기(점). 큰 그림은 줄여 읽으므로 Bitmap의 크기와 다를 수 있다.
    public sealed record Picture(BitmapSource Bitmap, int Width, int Height);

    sealed class Entry
    {
        public Picture? Picture;
        public bool Known;
        public bool Busy;
        public DateTime Stamp;
        public long Length = -1;
        public long Checked;
        public long Used;
    }

    // 이보다 긴 변은 줄여 읽는다. 화면보다 큰 그림을 통째로 들고 있지 않는다.
    const int LongestSide = 2400;
    const long LargestFile = 64L * 1024 * 1024;

    // 파일이 바뀌었는지 다시 보는 간격(밀리초)과, 읽어 둔 그림이 차지해도 되는 메모리.
    const long RecheckAfter = 2000;
    const long Budget = 256L * 1024 * 1024;

    static readonly Dictionary<string, Entry> Entries = new(StringComparer.OrdinalIgnoreCase);

    // 그림을 새로 읽었거나, 읽지 못한다는 것을 알았다.
    public static event Action? Changed;

    // 읽어 둔 그림. 아직 읽는 중이거나 읽지 못하는 파일이면 null이다.
    public static Picture? Get(string path) => Look(path).Picture;

    // 아직 한 번도 다 읽지 못했는가. false인데 Get이 null이면 그릴 수 없는 파일이다.
    public static bool IsLoading(string path) => !Look(path).Known;

    static Entry Look(string path)
    {
        if (!Entries.TryGetValue(path, out var entry)) Entries[path] = entry = new Entry();
        var now = Environment.TickCount64;
        entry.Used = now;
        if (!entry.Busy && (!entry.Known || now - entry.Checked > RecheckAfter)) Refresh(path, entry);
        return entry;
    }

    static void Refresh(string path, Entry entry)
    {
        entry.Busy = true;
        var dispatcher = Dispatcher.CurrentDispatcher;
        var (known, stamp, length) = (entry.Known, entry.Stamp, entry.Length);
        Task.Run(() =>
        {
            Picture? picture = null;
            var same = false;
            var newStamp = default(DateTime);
            var newLength = -1L;
            try
            {
                var info = new FileInfo(path);
                if (info.Exists)
                {
                    (newStamp, newLength) = (info.LastWriteTimeUtc, info.Length);
                    same = known && newStamp == stamp && newLength == length;
                    if (!same && newLength <= LargestFile) picture = Decode(path);
                }
                else
                {
                    same = known && length < 0;
                }
            }
            catch (Exception)
            {
                // 그림 코덱은 깨진 파일에 갖가지 예외를 던진다. 무엇이든 "그릴 수 없는 그림"으로 다룬다.
                picture = null;
            }

            dispatcher.BeginInvoke(() =>
            {
                entry.Busy = false;
                entry.Checked = Environment.TickCount64;
                if (same) return;

                var changed = !entry.Known || entry.Picture is not null || picture is not null;
                (entry.Known, entry.Stamp, entry.Length, entry.Picture) = (true, newStamp, newLength, picture);
                Trim();
                if (changed) Changed?.Invoke();
            });
        });
    }

    static Picture Decode(string path)
    {
        byte[] bytes;
        using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        {
            bytes = new byte[file.Length];
            file.ReadExactly(bytes);
        }

        // 먼저 크기와 방향만 읽고, 큰 그림은 줄여서 읽는다.
        var frame = BitmapDecoder.Create(new MemoryStream(bytes), BitmapCreateOptions.IgnoreColorProfile, BitmapCacheOption.None).Frames[0];
        var (width, height) = (frame.PixelWidth, frame.PixelHeight);
        var turn = Turn(frame);

        var image = new BitmapImage();
        image.BeginInit();
        image.CacheOption = BitmapCacheOption.OnLoad;
        image.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
        image.StreamSource = new MemoryStream(bytes);
        if (Math.Max(width, height) > LongestSide)
        {
            if (width >= height) image.DecodePixelWidth = LongestSide;
            else image.DecodePixelHeight = LongestSide;
        }
        image.EndInit();

        BitmapSource bitmap = image;
        if (turn != 0) bitmap = new CachedBitmap(new TransformedBitmap(bitmap, new RotateTransform(turn)), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        bitmap.Freeze();
        return turn is 90 or 270 ? new Picture(bitmap, height, width) : new Picture(bitmap, width, height);
    }

    // 휴대폰 사진은 눕혀 저장하고 방향을 따로 적어 둔다. 바로 세우려면 시계 방향으로 돌릴 각도.
    static int Turn(BitmapFrame frame)
    {
        try
        {
            return (frame.Metadata as BitmapMetadata)?.GetQuery("System.Photo.Orientation") switch
            {
                ushort and 3 => 180,
                ushort and 6 => 90,
                ushort and 8 => 270,
                _ => 0,
            };
        }
        catch (Exception ex) when (ex is NotSupportedException or InvalidOperationException or ArgumentException or IOException)
        {
            return 0;
        }
    }

    // 오래 쓰지 않은 그림부터 버린다. 다시 보이면 다시 읽는다.
    static void Trim()
    {
        long Size(Entry entry) => entry.Picture is { } picture ? (long)picture.Bitmap.PixelWidth * picture.Bitmap.PixelHeight * 4 : 0;

        var total = Entries.Values.Sum(Size);
        foreach (var (path, entry) in Entries.OrderBy(pair => pair.Value.Used).ToList())
        {
            if (total <= Budget && Entries.Count <= 500) return;
            if (entry.Busy) continue;

            total -= Size(entry);
            Entries.Remove(path);
        }
    }
}

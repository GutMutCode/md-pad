using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 읽기 메모가 붙은 글자에 밑줄을 긋고, 마우스를 올리면 메모를 보여 준다. 화면에만 그리므로 글은 그대로다.
sealed class ReadingMarks : IBackgroundRenderer
{
    readonly TextView _view;
    readonly ToolTip _tip = new() { Placement = PlacementMode.Mouse };
    List<ReadingNote> _notes = [];

    public ReadingMarks(TextView view)
    {
        _view = view;
        view.BackgroundRenderers.Add(this);
        view.MouseHover += ShowTip;
        view.MouseHoverStopped += (_, _) => _tip.IsOpen = false;
        view.Unloaded += (_, _) => _tip.IsOpen = false;
    }

    // 색 테마가 바꾼다.
    public Brush Brush { get; set; } = Brushes.Orange;

    public KnownLayer Layer => KnownLayer.Selection;

    // source의 메모 파일을 다시 읽는다. 저장하지 않은 문서이거나 메모가 없으면 아무것도 긋지 않는다.
    public void Load(string? source)
    {
        var notes = Read(source).Where(note => !note.Done && note.Quote.Length > 0).ToList();
        if (notes.SequenceEqual(_notes)) return;
        _notes = notes;
        _view.InvalidateLayer(Layer);
    }

    public static List<ReadingNote> Read(string? source)
    {
        if (source is null || ReadingNotes.IsNotesFile(source)) return [];
        try
        {
            var path = ReadingNotes.PathFor(source);
            return File.Exists(path) && TextFile.Read(path) is { } text ? ReadingNotes.Parse(text) : [];
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return [];
        }
    }

    public void Draw(TextView textView, DrawingContext drawingContext)
    {
        if (_notes.Count == 0 || !textView.VisualLinesValid || textView.Document is null || textView.VisualLines.Count == 0) return;

        var pen = new Pen(Brush, 2);
        pen.Freeze();
        var from = textView.VisualLines[0].FirstDocumentLine.Offset;
        var to = textView.VisualLines[^1].LastDocumentLine.EndOffset;
        foreach (var (note, start) in ReadingNotes.Locate(_notes, textView.Document.Text))
        {
            if (start < 0) continue;
            var length = note.Quote.Length;
            if (start > to || start + length < from) continue;
            foreach (var rect in BackgroundGeometryBuilder.GetRectsForSegment(textView, new TextSegment { StartOffset = start, Length = length }))
                drawingContext.DrawLine(pen, new Point(rect.Left, rect.Bottom - 1), new Point(rect.Right, rect.Bottom - 1));
        }
    }

    void ShowTip(object sender, MouseEventArgs e)
    {
        if (_notes.Count == 0 || _view.Document is null) return;
        if (_view.GetPositionFloor(e.GetPosition(_view) + _view.ScrollOffset) is not { } position) return;

        var offset = _view.Document.GetOffset(position.Location);
        var here = ReadingNotes.Locate(_notes, _view.Document.Text)
            .Where(found => found.Start >= 0 && offset >= found.Start && offset <= found.Start + found.Note.Quote.Length)
            .Select(found => found.Note.Comment)
            .ToList();
        if (here.Count == 0) return;
        _tip.Content = new TextBlock { Text = string.Join("\n", here), TextWrapping = TextWrapping.Wrap, MaxWidth = 420 };
        _tip.PlacementTarget = _view;
        _tip.IsOpen = true;
    }
}

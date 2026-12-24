using System.IO;
using System.Windows;
using ICSharpCode.AvalonEdit.Document;

namespace MdPad;

// 로컬 MCP 서버(MdPad.Mcp)와 실행 중인 편집기 창을 잇는 Named Pipe 브리지 처리.
public partial class MainWindow
{
    AppBridgeServer? _bridge;

    // AI가 오른쪽 칸에 띄운 초안과 띄울 때의 글. 적용한 뒤 닫아 달라는 부탁(close_draft)이 이 문서들을 닫는다.
    readonly List<(OpenDocument Document, string Text)> _bridgeDrafts = [];

    void InitBridge()
    {
        _bridge = new AppBridgeServer(request => Dispatcher.InvokeAsync(() => HandleBridgeRequest(request)).Task);
    }

    void StopBridge()
    {
        _bridge?.Dispose();
        _bridge = null;
    }

    BridgeResponse HandleBridgeRequest(BridgeRequest request) => request.Action switch
    {
        "ping" => new BridgeResponse
        {
            Ok = true,
            Path = CurrentDocument.Path,
            Name = CurrentDocument.Name,
        },
        "get_active" => BridgeGetActive(),
        "insert" => BridgeInsert(request.Text ?? "", request.Mode ?? "cursor"),
        "open" => BridgeOpen(request.Path, request.SplitPane, request.Heading),
        "compare" => BridgeCompare(request.Path),
        "check_dirty" => BridgeCheckDirty(request.Path),
        "reload_if_clean" => BridgeReloadIfClean(request.Path),
        "close_draft" => BridgeCloseDraft(request.Force),
        _ => new BridgeResponse { Ok = false, Error = $"알 수 없는 브리지 명령입니다: {request.Action}" },
    };

    BridgeResponse BridgeGetActive()
    {
        var openDocs = _documents.Items
            .Select(doc => new BridgeDocumentSummary(doc.Path, doc.Name, doc.IsDirty, doc == CurrentDocument))
            .ToList();

        return new BridgeResponse
        {
            Ok = true,
            Path = CurrentDocument.Path,
            Name = CurrentDocument.Name,
            IsDirty = CurrentDocument.IsDirty,
            IsImage = CurrentDocument.IsImage,
            IsNarrowed = Buffer.IsNarrowed,
            Newline = Buffer.Newline,
            CaretOffset = Buffer.CaretIndex + Buffer.Base,
            SelectionStart = Buffer.SelectionStart + Buffer.Base,
            SelectionLength = Buffer.SelectionLength,
            SelectedText = Buffer.SelectedText,
            Content = CurrentDocument.State.Document.Text,
            VisibleFirstLine = VisibleLines().First,
            VisibleLastLine = VisibleLines().Last,
            TextLength = CurrentDocument.State.Document.TextLength,
            OpenDocuments = openDocs,
        };
    }

    // 화면에 보이는 첫 줄과 마지막 줄(문서 전체 기준, 1부터). 스크롤만 하며 읽을 때 사용자가 보는 곳이다.
    (int First, int Last) VisibleLines()
    {
        var view = Editor.TextArea.TextView;
        if (CurrentDocument.IsImage || !view.VisualLinesValid || view.VisualLines.Count == 0) return (0, 0);
        return (view.VisualLines[0].FirstDocumentLine.LineNumber, view.VisualLines[^1].LastDocumentLine.LineNumber);
    }

    BridgeResponse BridgeInsert(string text, string mode)
    {
        var normalizedMode = mode.Trim().ToLowerInvariant();
        if (IsPickerOpen) ClosePicker();
        if (IsDashboardOpen) HideDashboard(focusEditor: true);
        _focused.Composition.Commit();

        if (normalizedMode == "split_draft")
        {
            var draft = AddDocument(new DocumentState(new TextDocument()));
            SplitPane(sideBySide: true, null);
            ShowDocument(draft);
            var normalized = text.Replace("\r\n", "\n").Replace("\r", "\n");
            Templates.Insert(Buffer, normalized, appendAtBottom: false);
            _vim?.AfterExternalEdit(enterInsert: false);
            _bridgeDrafts.Add((draft, draft.State.Document.Text));
            _vim?.ShowMessage("AI 초안을 오른쪽 분할 칸에 열었습니다.");
            return new BridgeResponse
            {
                Ok = true,
                Path = CurrentDocument.Path,
                Name = CurrentDocument.Name,
                CaretOffset = Buffer.CaretIndex + Buffer.Base,
                TextLength = CurrentDocument.State.Document.TextLength,
                Mode = "split_draft",
                Message = "오른쪽 분할 칸에 새 초안 문서를 열었습니다.",
            };
        }

        if (Buffer.ReadOnly)
        {
            return new BridgeResponse { Ok = false, Error = "현재 열려 있는 문서가 읽기 전용(이미지)이라 삽입할 수 없습니다." };
        }

        var append = normalizedMode == "append";
        var lineNormalized = text.Replace("\r\n", "\n").Replace("\r", "\n");
        if (Buffer.Newline != "\n") lineNormalized = lineNormalized.Replace("\n", Buffer.Newline);

        if (!Templates.Insert(Buffer, lineNormalized, appendAtBottom: append))
        {
            return new BridgeResponse { Ok = false, Error = "편집기에 텍스트를 삽입하지 못했습니다." };
        }

        _vim?.AfterExternalEdit(enterInsert: true);
        _vim?.ShowMessage(append ? "문서 맨 아래에 내용을 추가했습니다." : "커서 위치에 내용을 삽입했습니다.");
        return new BridgeResponse
        {
            Ok = true,
            Path = CurrentDocument.Path,
            Name = CurrentDocument.Name,
            CaretOffset = Buffer.CaretIndex + Buffer.Base,
            TextLength = CurrentDocument.State.Document.TextLength,
            Mode = append ? "append" : "cursor",
            Message = append ? "문서 맨 아래에 추가했습니다(Ctrl+Z로 복구 가능)." : "커서 위치에 삽입했습니다(Ctrl+Z로 복구 가능).",
        };
    }

    BridgeResponse BridgeOpen(string? path, bool splitPane, string? heading)
    {
        if (string.IsNullOrWhiteSpace(path))
        {
            return new BridgeResponse { Ok = false, Error = "열 파일 경로가 비어 있습니다." };
        }

        string full;
        try
        {
            full = Path.GetFullPath(path);
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            return new BridgeResponse { Ok = false, Error = $"잘못된 경로입니다: {ex.Message}" };
        }

        if (IsPickerOpen) ClosePicker();
        if (IsDashboardOpen) HideDashboard(focusEditor: true);

        var problem = splitPane ? SplitPane(sideBySide: true, full) : OpenOrCreate(full);
        if (problem is not null)
        {
            return new BridgeResponse { Ok = false, Error = problem };
        }

        // 제목을 찾지 못해도 노트는 열렸으므로 그렇게 알린다.
        var place = "";
        if (!string.IsNullOrWhiteSpace(heading) && !CurrentDocument.IsImage)
        {
            Buffer.Widen();
            if (NoteLinks.HeadingStart(Buffer.Text, heading) is { } start) GoTo(start, record: false);
            else place = $" '{heading}' 제목은 찾지 못했습니다.";
        }

        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        return new BridgeResponse
        {
            Ok = true,
            Path = CurrentDocument.Path,
            Name = CurrentDocument.Name,
            Message = (splitPane ? $"오른쪽 분할 칸에 '{CurrentDocument.Name}'을 열었습니다." : $"'{CurrentDocument.Name}'을 열었습니다.") + place,
        };
    }

    BridgeResponse BridgeCheckDirty(string? path)
    {
        if (string.IsNullOrWhiteSpace(path))
        {
            return new BridgeResponse { Ok = true, IsDirty = false };
        }

        string full;
        try
        {
            full = Path.GetFullPath(path);
        }
        catch (Exception)
        {
            return new BridgeResponse { Ok = true, IsDirty = false };
        }

        var open = FindDocument(full);
        return new BridgeResponse
        {
            Ok = true,
            Path = open?.Path,
            Name = open?.Name,
            IsDirty = open?.IsDirty ?? false,
        };
    }

    BridgeResponse BridgeReloadIfClean(string? path)
    {
        RefreshSidebarFiles();
        if (string.IsNullOrWhiteSpace(path))
        {
            var (allReloaded, _) = ReloadChanged(_ => true);
            return new BridgeResponse { Ok = true, Reloaded = allReloaded.Count > 0 };
        }

        string full;
        try
        {
            full = Path.GetFullPath(path);
        }
        catch (Exception)
        {
            return new BridgeResponse { Ok = true, Reloaded = false };
        }

        // 글 폴더의 파일이 바뀌었으니 앱에서 저장한 것처럼 조금 뒤에 Git으로 올린다.
        PushLater(full);
        RefreshReadingMarks();
        var open = FindDocument(full);
        if (open is null)
        {
            return new BridgeResponse { Ok = true, Reloaded = false };
        }

        var (reloaded, _) = ReloadChanged(doc => doc == open);
        return new BridgeResponse
        {
            Ok = true,
            Path = full,
            Name = open.Name,
            IsDirty = open.IsDirty,
            Reloaded = reloaded.Count > 0,
        };
    }

    // AI가 띄운 초안을 닫는다: 초안을 띄운 칸을 닫고 초안 문서는 묻지 않고 버린다. 초안을 적용했거나 쓰지 않기로 했을 때 부른다.
    // 사용자가 초안을 고쳤으면 그 글을 잃지 않도록 force 없이는 닫지 않는다.
    BridgeResponse BridgeCloseDraft(bool force)
    {
        _bridgeDrafts.RemoveAll(draft => !_documents.Items.Contains(draft.Document));
        if (_bridgeDrafts.Count == 0)
        {
            return new BridgeResponse { Ok = true, Message = "닫을 초안이 없습니다." };
        }
        if (!force && _bridgeDrafts.Any(draft => draft.Document.State.Document.Text != draft.Text))
        {
            return new BridgeResponse
            {
                Ok = false,
                Error = "사용자가 초안을 고쳤습니다. 닫지 않았습니다. 고친 글을 get_active_editor로 읽어 반영했거나 버려도 되면 discard_changes를 true로 다시 부르세요.",
            };
        }

        if (IsPickerOpen) ClosePicker();
        _focused.Composition.Commit();
        var count = _bridgeDrafts.Count;
        foreach (var draft in _bridgeDrafts.ToList())
        {
            // 초안을 보여 주는 칸으로 가서 닫으면 그 전에 있던 칸으로 돌아간다.
            while (_editorPanes.Count > 1 && _editorPanes.FirstOrDefault(pane => pane.Document == draft.Document) is { } pane)
            {
                UsePane(pane);
                ClosePane();
            }
            RemoveDocument(draft.Document);
        }
        _bridgeDrafts.Clear();
        _vim?.ShowMessage("AI 초안을 닫았습니다.");
        return new BridgeResponse
        {
            Ok = true,
            Path = CurrentDocument.Path,
            Name = CurrentDocument.Name,
            Message = $"초안 {count}개와 그 칸을 닫았습니다.",
        };
    }
}

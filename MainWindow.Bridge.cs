using System.IO;
using System.Windows;
using ICSharpCode.AvalonEdit.Document;

namespace MdPad;

// 로컬 MCP 서버(MdPad.Mcp)와 실행 중인 편집기 창을 잇는 Named Pipe 브리지 처리.
public partial class MainWindow
{
    AppBridgeServer? _bridge;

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
        "open" => BridgeOpen(request.Path, request.SplitPane),
        "check_dirty" => BridgeCheckDirty(request.Path),
        "reload_if_clean" => BridgeReloadIfClean(request.Path),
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
            TextLength = CurrentDocument.State.Document.TextLength,
            OpenDocuments = openDocs,
        };
    }

    BridgeResponse BridgeInsert(string text, string mode)
    {
        var normalizedMode = mode.Trim().ToLowerInvariant();
        if (normalizedMode == "split_draft")
        {
            var draft = AddDocument(new DocumentState(new TextDocument()));
            SplitPane(sideBySide: true, null);
            ShowDocument(draft);
            var normalized = text.Replace("\r\n", "\n").Replace("\r", "\n");
            Templates.Insert(Buffer, normalized, appendAtBottom: false);
            _vim?.AfterExternalEdit(enterInsert: false);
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

    BridgeResponse BridgeOpen(string? path, bool splitPane)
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

        var problem = splitPane ? SplitPane(sideBySide: true, full) : OpenOrCreate(full);
        if (problem is not null)
        {
            return new BridgeResponse { Ok = false, Error = problem };
        }

        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        return new BridgeResponse
        {
            Ok = true,
            Path = CurrentDocument.Path,
            Name = CurrentDocument.Name,
            Message = splitPane ? $"오른쪽 분할 칸에 '{CurrentDocument.Name}'을 열었습니다." : $"'{CurrentDocument.Name}'을 열었습니다.",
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
        if (IsSidebarOpen)
        {
            _sidebar.Tree.Refresh();
            SyncSidebar();
        }

        if (string.IsNullOrWhiteSpace(path))
        {
            return new BridgeResponse { Ok = true, Reloaded = false };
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

        var open = FindDocument(full);
        if (open is null || open.IsImage || !File.Exists(full))
        {
            return new BridgeResponse { Ok = true, Reloaded = false };
        }
        if (open.IsDirty)
        {
            return new BridgeResponse { Ok = true, IsDirty = true, Reloaded = false };
        }

        string? text;
        try
        {
            text = TextFile.Read(full);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return new BridgeResponse { Ok = false, Error = ex.Message };
        }
        if (text is null || open.IsSavedAs(text))
        {
            return new BridgeResponse { Ok = true, Reloaded = false };
        }

        if (open == CurrentDocument)
        {
            var caret = Editor.CaretOffset;
            Buffer.Load(text);
            Editor.CaretOffset = Math.Min(caret, Editor.Document.TextLength);
            _vim?.Reset();
        }
        else
        {
            open.State.Document.Text = text;
        }
        open.State.Document.UndoStack.ClearAll();
        open.Newline = text.Contains("\r\n") ? "\r\n" : "\n";
        open.SavedText = open.State.Document.Text;
        open.BaseHash = RecoveryStore.Hash(text);
        UpdateTitle();
        return new BridgeResponse { Ok = true, Path = full, Name = open.Name, Reloaded = true };
    }
}

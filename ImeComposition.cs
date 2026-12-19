using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.TextFormatting;
using ICSharpCode.AvalonEdit.Editing;
using ICSharpCode.AvalonEdit.Rendering;

namespace MdPad;

// 한글 조합을 본문 안에서 처리한다. AvalonEdit은 조합 중인 글자를 작은 창에 띄워 뒤 글자를 가리고,
// 포커스가 옮겨 가면 그 글자를 버린다. 입력기 메시지를 직접 받아 제자리에 그리고, 어떤 경우에도 버리지 않는다.
sealed class ImeComposition : VisualLineElementGenerator
{
    const int WM_ACTIVATE = 0x0006;
    const int WM_KILLFOCUS = 0x0008;
    const int WM_IME_STARTCOMPOSITION = 0x010D;
    const int WM_IME_ENDCOMPOSITION = 0x010E;
    const int WM_IME_COMPOSITION = 0x010F;
    const int GCS_COMPSTR = 0x0008;
    const int GCS_RESULTSTR = 0x0800;
    const int NI_COMPOSITIONSTR = 0x15;
    const int CPS_CANCEL = 0x4;

    readonly TextArea _area;
    IntPtr _hwnd;
    string _text = "";
    int _offset;

    public bool IsComposing => _text.Length > 0;

    public ImeComposition(TextArea area)
    {
        _area = area;
        area.TextView.ElementGenerators.Add(this);
        area.PreviewLostKeyboardFocus += (_, _) => Commit();
        area.PreviewMouseDown += (_, _) => Commit();
    }

    public void Attach(IntPtr hwnd)
    {
        _hwnd = hwnd;
        HwndSource.FromHwnd(hwnd).AddHook(WndProc);
    }

    // 편집 칸을 닫을 때. 조합 중인 글자는 먼저 넣는다.
    public void Detach()
    {
        if (_hwnd == IntPtr.Zero) return;

        Commit();
        HwndSource.FromHwnd(_hwnd)?.RemoveHook(WndProc);
        _hwnd = IntPtr.Zero;
    }

    // 입력기가 먼저 처리한 키는 WPF가 진짜 키를 알려 주지 않으므로 입력기에 묻는다.
    public Key PhysicalKey() => KeyInterop.KeyFromVirtualKey((int)ImmGetVirtualKey(_hwnd));

    IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        switch (msg)
        {
            case WM_ACTIVATE when (wParam.ToInt64() & 0xFFFF) == 0:
            case WM_KILLFOCUS:
                Commit();
                break;
            case WM_IME_STARTCOMPOSITION when _area.IsKeyboardFocused:
                handled = true;
                break;
            case WM_IME_COMPOSITION when _area.IsKeyboardFocused || _text.Length > 0:
                OnComposition(lParam.ToInt64());
                handled = true;
                break;
            case WM_IME_ENDCOMPOSITION when _area.IsKeyboardFocused || _text.Length > 0:
                InsertPending();
                handled = true;
                break;
        }
        return IntPtr.Zero;
    }

    void OnComposition(long flags)
    {
        var context = ImmGetContext(_hwnd);
        var result = (flags & GCS_RESULTSTR) != 0 ? ReadString(context, GCS_RESULTSTR) : "";
        var composing = (flags & GCS_COMPSTR) != 0 ? ReadString(context, GCS_COMPSTR) : null;
        ImmReleaseContext(_hwnd, context);

        if (result.Length > 0)
        {
            Show("");
            _area.PerformTextInput(result);
        }
        if (composing is not null) Show(composing);
    }

    static string ReadString(IntPtr context, int kind)
    {
        var size = ImmGetCompositionStringW(context, kind, null, 0);
        if (size <= 0) return "";

        var buffer = new byte[size];
        ImmGetCompositionStringW(context, kind, buffer, size);
        return Encoding.Unicode.GetString(buffer);
    }

    // 조합을 끝내지 못한 채 포커스가 옮겨 가거나 문서가 바뀌려고 하면, 조합 중인 글자를 쓴 글로 넣는다.
    public void Commit()
    {
        if (_text.Length == 0) return;

        var context = ImmGetContext(_hwnd);
        var text = _text;
        Show("");
        ImmNotifyIME(context, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
        ImmReleaseContext(_hwnd, context);
        _area.PerformTextInput(text);
    }

    void InsertPending()
    {
        var text = _text;
        Show("");
        if (text.Length > 0) _area.PerformTextInput(text);
    }

    void Show(string text)
    {
        if (text == _text) return;

        var previous = _offset;
        _text = text;
        _offset = _area.Caret.Offset;

        // 조합 중에는 밑줄이 위치를 알려 준다. 커서는 조합 글자 앞에 그려져 어긋나 보이므로 숨긴다.
        _area.Caret.CaretBrush = text.Length > 0 ? Brushes.Transparent : null;
        _area.TextView.Redraw(Math.Min(previous, _area.Document.TextLength), 0);
        _area.TextView.Redraw(_offset, 0);
    }

    public override int GetFirstInterestedOffset(int startOffset) => _text.Length > 0 && startOffset <= _offset ? _offset : -1;

    public override VisualLineElement? ConstructElement(int offset) => offset == _offset && _text.Length > 0 ? new ComposingText(_text) : null;

    sealed class ComposingText(string text) : VisualLineElement(text.Length, 0)
    {
        public override TextRun CreateTextRun(int startVisualColumn, ITextRunConstructionContext context)
        {
            TextRunProperties.SetTextDecorations(TextDecorations.Underline);
            var skipped = startVisualColumn - VisualColumn;
            return new TextCharacters(text, skipped, text.Length - skipped, TextRunProperties);
        }
    }

    [DllImport("imm32.dll")] static extern uint ImmGetVirtualKey(IntPtr hwnd);
    [DllImport("imm32.dll")] static extern IntPtr ImmGetContext(IntPtr hwnd);
    [DllImport("imm32.dll")] static extern bool ImmReleaseContext(IntPtr hwnd, IntPtr context);
    [DllImport("imm32.dll")] static extern int ImmGetCompositionStringW(IntPtr context, int index, byte[]? buffer, int length);
    [DllImport("imm32.dll")] static extern bool ImmNotifyIME(IntPtr context, int action, int index, int value);
}

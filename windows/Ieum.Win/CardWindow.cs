using System.Runtime.InteropServices;
using Ieum.Core;
using Ieum.Core.Ui;
using static Ieum.Win.Win32;

namespace Ieum.Win;

/// <summary>복사 알림 창. 그림은 CardView가 그리고, 여기서는 시계 옆에 올린다. 눌러도 하던 창의 차례를 빼앗지 않는다.</summary>
sealed class CardWindow
{
    readonly Func<double> clock;
    readonly Action cancel;
    readonly WndProc proc;                       // 가비지 수집되지 않게 잡아 둔다
    readonly nint hwnd;
    CardView view = null!;
    Canvas canvas = null!;
    nint dc, bitmap, before, bits;
    POINT at;
    CopyState state;
    bool shown, stale;

    public CardWindow(Func<double> clock, Action cancel)
    {
        this.clock = clock; this.cancel = cancel;
        proc = OnMessage;
        var inst = GetModuleHandleW(null);
        var c = new WNDCLASSEX
        {
            cbSize = Marshal.SizeOf<WNDCLASSEX>(), lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
            hInstance = inst, lpszClassName = "IeumCard", hCursor = LoadCursorW(0, 32512),
        };
        RegisterClassExW(ref c);
        SystemParametersInfoW(0x30, 0, out var work, 0);
        hwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE, "IeumCard", "이음", WS_POPUP, work.R - 1, work.B - 1, 1, 1, 0, 0, inst, 0);
        if (hwnd == 0) throw new InvalidOperationException($"알림 창을 만들 수 없음({Marshal.GetLastWin32Error()})");
        Reset();
    }

    /// <summary>모니터 크기나 배율이 바뀌면 처음부터 다시 만든다.</summary>
    public void Reset()
    {
        SystemParametersInfoW(0x30, 0, out var work, 0);
        var scale = GetDpiForWindow(hwnd) / 96f;
        var (w, h) = CardView.PixelSize(scale);
        SystemParametersInfoW(0x1042, 0, out var motion, 0);
        view = new CardView(scale, motion.L == 0) { Cancel = cancel };
        view.Set(state, clock());
        canvas = new Canvas(w, h);
        at = new POINT { X = work.R - w, Y = work.B - h };
        if (dc != 0) { SelectObject(dc, before); DeleteObject(bitmap); DeleteDC(dc); }
        dc = CreateCompatibleDC(0);
        var info = BITMAPINFO.For(w, h);
        bitmap = CreateDIBSection(dc, ref info, 0, out bits, 0, 0);
        if (bitmap == 0) throw new InvalidOperationException("알림 창 그림을 만들 수 없음");
        before = SelectObject(dc, bitmap);
        Active = view.Visible;
    }

    public bool Active { get; private set; }
    public void Rest() => Active = false;
    public double? Due => view.Due;
    public void Set(CopyState s) { state = s; view.Set(s, clock()); Active = true; }
    public void Tick() { view.Tick(clock()); Active = true; }

    public void Frame()
    {
        if (stale) { stale = false; Reset(); }
        Active = view.Frame(canvas, clock());
        if (!view.Visible) { if (shown) { shown = false; ShowWindow(hwnd, 0); } return; }
        Marshal.Copy((int[])(object)canvas.Px, 0, bits, canvas.Px.Length);
        var size = new SIZE { W = canvas.W, H = canvas.H };
        var from = new POINT();
        uint blend = 0x01FF0000;
        UpdateLayeredWindow(hwnd, 0, ref at, ref size, dc, ref from, 0, ref blend, 2);
        if (!shown) { shown = true; ShowWindow(hwnd, 8); }
    }

    nint OnMessage(nint h, uint msg, nint w, nint l)
    {
        try
        {
            switch (msg)
            {
                case WM_MOUSEACTIVATE: return 3;             // 눌러도 앞으로 나오지 않는다
                case WM_LBUTTONUP: view.Click((short)(l & 0xFFFF), (short)(l >> 16 & 0xFFFF)); Active = true; return 0;
                case WM_CLOSE: return 0;
                case WM_DPICHANGED: stale = true; Active = true; return 0;
            }
        }
        catch (Exception e) { Log.Write("오류", $"알림 창 {e.GetType().Name} {e.Message}"); return 0; }
        return DefWindowProcW(h, msg, w, l);
    }
}

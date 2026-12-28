using System.Runtime.InteropServices;
using Ieum.Core;
using Ieum.Core.Ui;
using static Ieum.Win.Win32;

namespace Ieum.Win;

/// <summary>안내 창. 그림은 PanelView가 그리고, 여기서는 투명한 창에 올리고 마우스·키보드를 전한다.</summary>
sealed class PanelWindow
{
    readonly Guide guide;
    readonly Func<double> clock;
    readonly Action<Act> click;
    readonly WndProc proc;                       // 가비지 수집되지 않게 잡아 둔다
    readonly nint hwnd;
    PanelView view = null!;
    Canvas canvas = null!;
    nint dc, bitmap, before, bits;
    POINT at;
    Board? board;
    byte edge = 2;
    bool shown, tracking, stale;
    /// <summary>창 밖을 눌러 닫힌 시각. 같은 누름이 아이콘에도 전해져 바로 다시 열리는 것을 막는다.</summary>
    public double AwayAt { get; private set; } = -1;

    public PanelWindow(Guide guide, Func<double> clock, Action<Act> click)
    {
        this.guide = guide; this.clock = clock; this.click = click;
        proc = OnMessage;
        var inst = GetModuleHandleW(null);
        var c = new WNDCLASSEX
        {
            cbSize = Marshal.SizeOf<WNDCLASSEX>(), lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
            hInstance = inst, lpszClassName = "IeumPanel", hCursor = LoadCursorW(0, 32512),
        };
        RegisterClassExW(ref c);
        SystemParametersInfoW(0x30, 0, out var work, 0);     // 작업 표시줄을 뺀 화면. 창을 그 모니터에 만들어야 배율이 맞다
        hwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED, "IeumPanel", "이음", WS_POPUP, work.R - 1, work.B - 1, 1, 1, 0, 0, inst, 0);
        if (hwnd == 0) throw new InvalidOperationException($"안내 창을 만들 수 없음({Marshal.GetLastWin32Error()})");
        Reset();
    }

    /// <summary>모니터 크기나 배율이 바뀌면 처음부터 다시 만든다.</summary>
    public void Reset()
    {
        SystemParametersInfoW(0x30, 0, out var work, 0);
        var scale = GetDpiForWindow(hwnd) / 96f;
        var (w, h) = PanelView.PixelSize(scale);
        SystemParametersInfoW(0x1042, 0, out var motion, 0);              // 윈도우 설정의 "애니메이션 효과"
        view = new PanelView(guide, scale, (float)GetSystemMetrics(0) / Math.Max(1, GetSystemMetrics(1)), motion.L == 0) { Board = board, Edge = edge };
        canvas = new Canvas(w, h);
        at = new POINT { X = work.R - w, Y = work.B - h };
        if (dc != 0) { SelectObject(dc, before); DeleteObject(bitmap); DeleteDC(dc); }
        dc = CreateCompatibleDC(0);
        var info = BITMAPINFO.For(w, h);
        bitmap = CreateDIBSection(dc, ref info, 0, out bits, 0, 0);
        if (bitmap == 0) throw new InvalidOperationException("안내 창 그림을 만들 수 없음");
        before = SelectObject(dc, bitmap);
        Wake();
    }

    /// <summary>상태판의 모니터 배치. 달라졌을 때만 다시 그린다.</summary>
    public void SetBoard(Board b, byte side)
    {
        if (board is not null && side == edge && b.Boxes.SequenceEqual(board.Boxes)) return;
        view.Board = board = b; view.Edge = edge = side;
        Wake();
    }

    /// <summary>그릴 것이 남아 있음. 멈춰 있을 때는 false라 앱이 쉰다.</summary>
    public bool Active { get; private set; }
    public void Rest() => Active = false;
    public void Wake() => Active = view.Visible || shown;

    /// <summary>한 장 그려 올린다. 앞으로 가져오는 것은 사용자가 아이콘을 눌렀을 때만 한다.</summary>
    public void Frame()
    {
        if (stale) { stale = false; Reset(); }
        Active = view.Frame(canvas, clock());
        if (!view.Visible) { if (shown) { shown = false; ShowWindow(hwnd, 0); } return; }
        Marshal.Copy((int[])(object)canvas.Px, 0, bits, canvas.Px.Length);
        var size = new SIZE { W = canvas.W, H = canvas.H };
        var from = new POINT();
        uint blend = 0x01FF0000;                 // 픽셀마다의 투명도를 그대로 쓴다
        UpdateLayeredWindow(hwnd, 0, ref at, ref size, dc, ref from, 0, ref blend, 2);
        if (!shown) { shown = true; ShowWindow(hwnd, 8); }
    }

    /// <summary>키보드를 받고, 다른 곳을 누르면 닫히게 앞으로 가져온다.</summary>
    public void Focus() { if (!shown) Frame(); SetForegroundWindow(hwnd); }

    nint OnMessage(nint h, uint msg, nint w, nint l)
    {
        try { return Handle(h, msg, w, l); }
        catch (Exception e) { Log.Write("오류", $"안내 창 {e.GetType().Name} {e.Message}"); return 0; }      // 단추 하나가 잘못돼도 앱은 계속 돈다
    }

    nint Handle(nint h, uint msg, nint w, nint l)
    {
        int x = (short)(l & 0xFFFF), y = (short)(l >> 16 & 0xFFFF);
        switch (msg)
        {
            case WM_MOUSEMOVE:
                if (!tracking) { var t = new TRACK { cbSize = Marshal.SizeOf<TRACK>(), dwFlags = 2, hwnd = h }; tracking = TrackMouseEvent(ref t); }
                view.MouseMove(x, y); Wake(); return 0;
            case WM_MOUSELEAVE: tracking = false; view.MouseLeave(); Wake(); return 0;
            case WM_LBUTTONDOWN: SetCapture(h); view.MouseDown(x, y); Wake(); return 0;
            case WM_LBUTTONUP: Do(view.MouseUp(x, y)); ReleaseCapture(); return 0;
            case WM_CAPTURECHANGED: view.MouseLeave(); Wake(); return 0;
            case WM_KEYDOWN when w == 0x1B && guide.Page is Page.Status or Page.Pair or Page.NotFound or Page.Address: Do(Act.Close); return 0;
            case WM_KEYDOWN when guide.Page == Page.Address:       // 주소 칸: 숫자(숫자판 포함)·점·지우기·Enter
                if (w == 0x0D) { Do(Act.Connect); return 0; }
                var ch = w is >= 0x30 and <= 0x39 ? (char)w : w is >= 0x60 and <= 0x69 ? (char)('0' + (w - 0x60)) : w is 0xBE or 0x6E ? '.' : w == 0x08 ? '\b' : '\0';
                if (ch != '\0') { guide.Type(ch, clock()); Wake(); }
                return 0;
            case WM_ACTIVATE when (w & 0xFFFF) == 0 && guide.Page == Page.Status: AwayAt = clock(); guide.Away(AwayAt); Wake(); return 0;
            case WM_CLOSE: return 0;
            case WM_DPICHANGED: stale = true; Active = true; return 0;
        }
        return DefWindowProcW(h, msg, w, l);
    }

    void Do(Act a) { if (a != Act.None) click(a); Wake(); }

    /// <summary>알림 영역 아이콘을 만든다. 작업 표시줄이 어두우면 흰색, 밝으면 검정.</summary>
    public static nint MakeIcon(bool dark)
    {
        var n = GetSystemMetrics(49);            // 작은 아이콘 크기(배율 반영)
        var c = TrayIcon.Draw(n, dark ? 0xFFFFFFu : 0x1D1D1Fu);
        var info = BITMAPINFO.For(n, n);
        var color = CreateDIBSection(0, ref info, 0, out var bits, 0, 0);
        // 아이콘은 투명도를 곱하지 않은 색을 받으므로 색은 그대로 두고 투명도만 넣는다
        var px = c.Px.Select(p => (int)((p & 0xFF000000) | (dark ? 0xFFFFFFu : 0x1D1D1Fu))).ToArray();
        Marshal.Copy(px, 0, bits, px.Length);
        var mask = CreateBitmap(n, n, 1, 1, new byte[(n + 15) / 16 * 2 * n]);
        var i = new ICONINFO { fIcon = 1, hbmMask = mask, hbmColor = color };
        var icon = CreateIconIndirect(ref i);
        DeleteObject(mask); DeleteObject(color);
        return icon;
    }
}

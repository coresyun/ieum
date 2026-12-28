using System.Runtime.InteropServices;
using static Ieum.Win.Win32;

namespace Ieum.Win;

/// <summary>맥을 쓰는 동안 윈도우 포인터를 숨긴다. 포인터 바로 아래에 보이지 않는 작은 창을 깔고, 그 창 위에서는 포인터 그림을 없앤다.
/// 포인터는 제자리에 있으므로, 윈도우의 진짜 마우스를 움직이면 창을 벗어나 곧바로 다시 보인다. 만든 스레드(메시지를 도는 스레드)에서 만들어야 한다.</summary>
sealed class CursorVeil
{
    const uint OnMsg = 0x8000 + 1, OffMsg = 0x8000 + 2, WM_SETCURSOR = 0x20, WM_MOUSEMOVE = 0x200, WM_LBUTTONDOWN = 0x201, WM_MBUTTONDBLCLK = 0x209;
    const int Half = 2;
    readonly WndProc proc;                       // 가비지 수집되지 않게 잡아 둔다
    readonly nint hwnd;
    POINT at;
    bool shown;

    public CursorVeil()
    {
        proc = Proc;
        var inst = GetModuleHandleW(null);
        var c = new WNDCLASSEX { cbSize = Marshal.SizeOf<WNDCLASSEX>(), lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc), hInstance = inst, lpszClassName = "IeumVeil" };
        RegisterClassExW(ref c);
        hwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE, "IeumVeil", "이음", WS_POPUP, 0, 0, 1, 1, 0, 0, inst, 0);
        SetLayeredWindowAttributes(hwnd, 0, 1, 2);          // 거의 투명하지만 마우스는 받는다
    }

    /// <summary>아무 스레드에서나 부른다.</summary>
    public void Set(bool on) { if (hwnd != 0) PostMessageW(hwnd, on ? OnMsg : OffMsg, 0, 0); }

    void Hide() { if (shown) { shown = false; ShowWindow(hwnd, 0); } }

    nint Proc(nint h, uint msg, nint w, nint l)
    {
        switch (msg)
        {
            case OnMsg:
                if (!GetCursorPos(out at)) return 0;
                shown = true;
                SetWindowPos(hwnd, -1, at.X - Half, at.Y - Half, Half * 2 + 1, Half * 2 + 1, 0x10 | 0x40);      // 맨 위에, 차례를 빼앗지 않고 보이기
                SetCursorPos(at.X, at.Y);            // 제자리로 한 번 옮겨, 이 창이 포인터 그림을 정하게 한다
                return 0;
            case OffMsg: Hide(); return 0;
            case WM_SETCURSOR: SetCursor(0); return 1;
            // 진짜 마우스를 움직이거나 누르면 비킨다(이 창이 클릭을 삼키지 않게)
            case WM_MOUSEMOVE: if (GetCursorPos(out var p) && (p.X != at.X || p.Y != at.Y)) Hide(); return 0;
            case >= WM_LBUTTONDOWN and <= WM_MBUTTONDBLCLK: Hide(); return 0;
        }
        return DefWindowProcW(h, msg, w, l);
    }
}

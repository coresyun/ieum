using System.Runtime.InteropServices;

namespace Ieum.Win;

static class Win32
{
    public const uint WM_DESTROY = 0x02, WM_CLOSE = 0x10, WM_QUIT = 0x12, WM_SETTINGCHANGE = 0x1A, WM_KEYDOWN = 0x100, WM_TIMER = 0x113,
        WM_ACTIVATE = 0x06, WM_MOUSEMOVE = 0x200, WM_LBUTTONDOWN = 0x201, WM_CAPTURECHANGED = 0x215, WM_MOUSELEAVE = 0x2A3, WM_DPICHANGED = 0x2E0,
        WM_POWERBROADCAST = 0x218, WM_DISPLAYCHANGE = 0x7E, WM_CLIPBOARDUPDATE = 0x31D, WM_APP = 0x8000,
        WM_LBUTTONUP = 0x202, WM_RBUTTONUP = 0x205;
    public const int PBT_APMRESUMEAUTOMATIC = 0x12;
    public const uint NIM_ADD = 0, NIM_MODIFY = 1, NIM_DELETE = 2, NIF_MESSAGE = 1, NIF_ICON = 2, NIF_TIP = 4;
    public const uint MB_ICONERROR = 0x10, MB_SETFOREGROUND = 0x10000;
    public const uint WS_POPUP = 0x80000000, WS_EX_TOPMOST = 8, WS_EX_TOOLWINDOW = 0x80, WS_EX_LAYERED = 0x80000, WS_EX_TRANSPARENT = 0x20, WS_EX_NOACTIVATE = 0x08000000;
    public const uint WM_MOUSEACTIVATE = 0x21;

    public delegate nint WndProc(nint hwnd, uint msg, nint w, nint l);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct WNDCLASSEX
    {
        public int cbSize; public uint style; public nint lpfnWndProc; public int cbClsExtra, cbWndExtra;
        public nint hInstance, hIcon, hCursor, hbrBackground;
        public string? lpszMenuName; public string lpszClassName; public nint hIconSm;
    }

    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct SIZE { public int W, H; }
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT Monitor, Work; public uint dwFlags; }
    public delegate int MonitorProc(nint monitor, nint dc, nint rect, nint data);
    [StructLayout(LayoutKind.Sequential)] public struct TRACK { public int cbSize; public uint dwFlags; public nint hwnd; public uint dwHoverTime; }
    /// <summary>위에서 아래로, 한 픽셀 4바이트(BGRA)인 그림의 머리말.</summary>
    [StructLayout(LayoutKind.Sequential)]
    public struct BITMAPINFO
    {
        public int biSize, biWidth, biHeight; public short biPlanes, biBitCount;
        public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant, color;
        public static BITMAPINFO For(int w, int h) => new() { biSize = 40, biWidth = w, biHeight = -h, biPlanes = 1, biBitCount = 32 };
    }
    [StructLayout(LayoutKind.Sequential)] public struct ICONINFO { public int fIcon, xHotspot, yHotspot; public nint hbmMask, hbmColor; }
    [StructLayout(LayoutKind.Sequential)] public struct MSG { public nint hwnd; public uint message; public nint wParam, lParam; public uint time; public POINT pt; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct NOTIFYICONDATA
    {
        public int cbSize; public nint hWnd; public uint uID, uFlags, uCallbackMessage; public nint hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szTip;
        public uint dwState, dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string szInfo;
        public uint uVersion;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string szInfoTitle;
        public uint dwInfoFlags; public Guid guidItem; public nint hBalloonIcon;
    }

    [DllImport("user32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern ushort RegisterClassExW(ref WNDCLASSEX c);
    [DllImport("user32", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern nint CreateWindowExW(uint ex, string cls, string name, uint style, int x, int y, int w, int h, nint parent, nint menu, nint inst, nint param);
    [DllImport("user32")] public static extern nint DefWindowProcW(nint h, uint m, nint w, nint l);
    [DllImport("user32")] public static extern int GetMessageW(out MSG m, nint h, uint min, uint max);
    [DllImport("user32")] public static extern nint DispatchMessageW(ref MSG m);
    [DllImport("user32")] public static extern bool PostMessageW(nint h, uint m, nint w, nint l);
    [DllImport("user32")] public static extern void PostQuitMessage(int code);
    [DllImport("user32", CharSet = CharSet.Unicode)] public static extern uint RegisterWindowMessageW(string s);
    [DllImport("user32", CharSet = CharSet.Unicode)] public static extern int MessageBoxW(nint h, string text, string title, uint type);
    [DllImport("user32")] public static extern bool SetForegroundWindow(nint h);
    [DllImport("user32")] public static extern int GetSystemMetrics(int i);
    [DllImport("user32")] public static extern bool SetProcessDpiAwarenessContext(nint ctx);
    [DllImport("user32", CharSet = CharSet.Unicode)] public static extern nint FindWindowW(string? cls, string? name);
    [DllImport("user32")] public static extern nint SendMessageTimeoutW(nint h, uint m, nint w, nint l, uint flags, uint ms, out nint result);
    [DllImport("user32")] public static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32")] public static extern bool PeekMessageW(out MSG m, nint h, uint min, uint max, uint remove);
    [DllImport("user32")] public static extern nint SetTimer(nint h, nint id, uint ms, nint proc);
    [DllImport("user32")] public static extern bool KillTimer(nint h, nint id);
    [DllImport("user32")] public static extern bool ShowWindow(nint h, int cmd);
    [DllImport("user32")] public static extern uint GetDpiForWindow(nint h);
    [DllImport("user32")] public static extern bool SystemParametersInfoW(uint what, uint p, out RECT r, uint f);
    [DllImport("user32")] public static extern nint LoadCursorW(nint inst, nint name);
    [DllImport("user32")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32")] public static extern bool EnumDisplayMonitors(nint dc, nint clip, MonitorProc proc, nint data);
    [DllImport("user32")] public static extern bool GetMonitorInfoW(nint monitor, ref MONITORINFO i);
    [DllImport("shcore")] public static extern int GetDpiForMonitor(nint monitor, int type, out uint x, out uint y);
    [DllImport("user32")] public static extern nint SetCapture(nint h);
    [DllImport("user32")] public static extern bool ReleaseCapture();
    [DllImport("user32")] public static extern bool TrackMouseEvent(ref TRACK t);
    [DllImport("user32")] public static extern bool UpdateLayeredWindow(nint h, nint screen, ref POINT at, ref SIZE size, nint dc, ref POINT from, int key, ref uint blend, uint flags);
    [DllImport("user32")] public static extern nint CreateIconIndirect(ref ICONINFO i);
    [DllImport("user32")] public static extern bool DestroyIcon(nint icon);
    [DllImport("gdi32")] public static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32")] public static extern bool DeleteDC(nint dc);
    [DllImport("gdi32")] public static extern nint CreateDIBSection(nint dc, ref BITMAPINFO info, uint use, out nint bits, nint section, uint offset);
    [DllImport("gdi32")] public static extern nint CreateBitmap(int w, int h, uint planes, uint bits, byte[] data);
    [DllImport("gdi32")] public static extern nint SelectObject(nint dc, nint o);
    [DllImport("gdi32")] public static extern bool DeleteObject(nint o);
    [DllImport("dwmapi")] public static extern int DwmFlush();
    [DllImport("shell32", CharSet = CharSet.Unicode)] public static extern bool Shell_NotifyIconW(uint msg, ref NOTIFYICONDATA d);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] public static extern nint GetModuleHandleW(string? name);
    [DllImport("user32")] public static extern bool SetLayeredWindowAttributes(nint h, uint key, byte alpha, uint flags);
    [DllImport("user32")] public static extern bool SetWindowPos(nint h, nint after, int x, int y, int w, int ht, uint flags);
    [DllImport("user32")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32")] public static extern nint SetCursor(nint cursor);
    [DllImport("user32", CharSet = CharSet.Unicode)] public static extern uint RegisterClipboardFormatW(string name);
    [DllImport("kernel32")] public static extern nint GlobalAlloc(uint flags, nuint bytes);
    [DllImport("kernel32")] public static extern nint GlobalLock(nint h);
    [DllImport("kernel32")] public static extern bool GlobalUnlock(nint h);
}

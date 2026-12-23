using System.Runtime.InteropServices;
using Ieum.Core;
using static Ieum.Win.Win32;

namespace Ieum.Win;

/// <summary>이 컴퓨터에 연결된 모니터를 읽는다.</summary>
static class Monitors
{
    public static Displays Read()
    {
        var found = new List<(RECT R, bool Main)>();
        uint dpi = 96;
        MonitorProc each = (m, _, _, _) =>
        {
            var i = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
            if (!GetMonitorInfoW(m, ref i)) return 1;
            var main = (i.dwFlags & 1) != 0;
            if (main && GetDpiForMonitor(m, 0, out var d, out _) == 0) dpi = d;
            found.Add((i.Monitor, main));
            return 1;
        };
        EnumDisplayMonitors(0, 0, each, 0);
        GC.KeepAlive(each);
        // 화면이 꺼지는 순간에는 하나도 안 잡힐 수 있다
        if (found.Count == 0) found.Add((new RECT { R = Math.Max(1, GetSystemMetrics(0)), B = Math.Max(1, GetSystemMetrics(1)) }, true));
        var list = found.OrderByDescending(f => f.Main).ThenBy(f => f.R.L).ThenBy(f => f.R.T).Take(Displays.MaxCount).ToArray();
        var active = GetCursorPos(out var p) ? Array.FindIndex(list, f => p.X >= f.R.L && p.X < f.R.R && p.Y >= f.R.T && p.Y < f.R.B) : 0;
        return new(0, (byte)Math.Max(0, active), (ushort)(dpi * 100 / 96),
            [.. list.Select((f, i) => new Core.Monitor(f.R.L, f.R.T, f.R.R - f.R.L, f.R.B - f.R.T, list.Length == 1 ? "윈도우" : $"윈도우 {i + 1}"))]);
    }
}

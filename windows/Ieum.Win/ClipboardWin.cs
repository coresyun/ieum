using System.Runtime.InteropServices;
using Ieum.Core;

namespace Ieum.Win;

/// <summary>윈도우 클립보드. 트레이 창의 스레드에서만 부른다.</summary>
sealed unsafe class ClipboardWin(nint hwnd, Session session)
{
    const uint UnicodeText = 13, Moveable = 2;

    [DllImport("user32", SetLastError = true)] static extern bool AddClipboardFormatListener(nint h);
    [DllImport("user32", SetLastError = true)] static extern bool OpenClipboard(nint h);
    [DllImport("user32")] static extern bool CloseClipboard();
    [DllImport("user32")] static extern bool EmptyClipboard();
    [DllImport("user32")] static extern bool IsClipboardFormatAvailable(uint f);
    [DllImport("user32")] static extern nint GetClipboardData(uint f);
    [DllImport("user32", SetLastError = true)] static extern nint SetClipboardData(uint f, nint mem);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern uint RegisterClipboardFormatW(string name);
    [DllImport("kernel32")] static extern nint GlobalAlloc(uint flags, nuint size);
    [DllImport("kernel32")] static extern void* GlobalLock(nint mem);
    [DllImport("kernel32")] static extern bool GlobalUnlock(nint mem);
    [DllImport("kernel32")] static extern nuint GlobalSize(nint mem);
    [DllImport("kernel32")] static extern nint GlobalFree(nint mem);

    // 비밀번호 관리 앱이 "남기지 말라"고 붙이는 표시
    static readonly uint Exclude = RegisterClipboardFormatW("ExcludeClipboardContentFromMonitorProcessing");
    static readonly uint Ignore = RegisterClipboardFormatW("Clipboard Viewer Ignore");
    static readonly uint History = RegisterClipboardFormatW("CanIncludeInClipboardHistory");

    readonly ClipPolicy policy = new();
    bool connected;

    public void Listen() { if (!AddClipboardFormatListener(hwnd)) Log.Write("복사", $"클립보드를 지켜볼 수 없음({Marshal.GetLastWin32Error()})"); }

    public void SetConnected(bool on) => connected = on;

    /// <summary>다른 프로그램이 잠깐 쓰고 있을 수 있어 몇 번 다시 해 본다.</summary>
    bool Open()
    {
        for (int i = 0; i < 10; i++, Thread.Sleep(15)) if (OpenClipboard(hwnd)) return true;
        Log.Write("복사", "다른 프로그램이 클립보드를 쓰고 있어 건너뜀");
        return false;
    }

    /// <summary>윈도우에서 무언가 복사했을 때.</summary>
    public void Changed()
    {
        if (!connected || !IsClipboardFormatAvailable(UnicodeText)) return;
        if (IsClipboardFormatAvailable(Exclude) || IsClipboardFormatAvailable(Ignore)) return;
        if (!Open()) return;
        string? text;
        try { text = HistoryForbidden() ? null : ReadText(); }
        finally { CloseClipboard(); }
        if (text is null) return;
        text = ClipPolicy.FromWindows(text);
        if (policy.ShouldSend(text, concealed: false)) session.Send(new ClipText(text));
    }

    static bool HistoryForbidden()
    {
        if (!IsClipboardFormatAvailable(History)) return false;
        var mem = GetClipboardData(History);
        var p = mem == 0 ? null : (int*)GlobalLock(mem);
        if (p == null) return true;
        try { return GlobalSize(mem) >= 4 && *p == 0; } finally { GlobalUnlock(mem); }
    }

    static string? ReadText()
    {
        var mem = GetClipboardData(UnicodeText);
        var p = mem == 0 ? null : (char*)GlobalLock(mem);
        if (p == null) return null;
        try
        {
            var all = new ReadOnlySpan<char>(p, (int)Math.Min(GlobalSize(mem) / 2, int.MaxValue / 2));
            var end = all.IndexOf('\0');
            if (end >= 0) all = all[..end];
            if (all.Length > Wire.MaxClip) { Log.Write("복사", "1MB가 넘어 보내지 않음"); return null; }
            return all.ToString();
        }
        finally { GlobalUnlock(mem); }
    }

    /// <summary>맥에서 온 글자를 넣는다.</summary>
    public void Set(string text)
    {
        policy.DidReceive(ClipPolicy.FromWindows(text));
        text = ClipPolicy.ToWindows(text);
        var mem = GlobalAlloc(Moveable, (nuint)(text.Length + 1) * 2);
        if (mem == 0) return;
        var p = (char*)GlobalLock(mem);
        text.AsSpan().CopyTo(new Span<char>(p, text.Length));
        p[text.Length] = '\0';
        GlobalUnlock(mem);
        if (!Open()) { GlobalFree(mem); return; }
        try
        {
            EmptyClipboard();
            if (SetClipboardData(UnicodeText, mem) == 0) { GlobalFree(mem); Log.Write("복사", $"클립보드에 넣지 못함({Marshal.GetLastWin32Error()})"); }
        }
        finally { CloseClipboard(); }
    }
}

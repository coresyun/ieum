using System.Runtime.InteropServices;
using Ieum.Core;

namespace Ieum.Win;

/// <summary>윈도우 클립보드. 트레이 창의 스레드에서만 부른다.</summary>
sealed unsafe class ClipboardWin(nint hwnd, Session session)
{
    const uint UnicodeText = 13, Dib = 8, Moveable = 2;

    [DllImport("user32", SetLastError = true)] static extern bool AddClipboardFormatListener(nint h);
    [DllImport("user32", SetLastError = true)] static extern bool OpenClipboard(nint h);
    [DllImport("user32")] static extern bool CloseClipboard();
    [DllImport("user32")] static extern bool EmptyClipboard();
    [DllImport("user32")] static extern bool IsClipboardFormatAvailable(uint f);
    [DllImport("user32")] static extern nint GetClipboardData(uint f);
    [DllImport("user32", SetLastError = true)] static extern nint SetClipboardData(uint f, nint mem);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern uint RegisterClipboardFormatW(string name);
    [DllImport("user32")] static extern uint GetClipboardSequenceNumber();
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
    uint mine;                          // 이음이 넣은 사진의 클립보드 번호(그것을 되보내지 않게)
    /// <summary>맥이 사진을 주고받을 수 있는지.</summary>
    public volatile bool ImagesOk;

    public void Listen() { if (!AddClipboardFormatListener(hwnd)) Log.Write("복사", $"클립보드를 지켜볼 수 없음({Marshal.GetLastWin32Error()})"); }

    public void SetConnected(bool on) { connected = on; if (!on) ImagesOk = false; }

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
        if (!connected) return;
        if (IsClipboardFormatAvailable(Exclude) || IsClipboardFormatAvailable(Ignore)) return;
        if (!IsClipboardFormatAvailable(UnicodeText)) { if (ImagesOk && IsClipboardFormatAvailable(Dib) && GetClipboardSequenceNumber() != mine) SendPicture(); return; }
        if (!Open()) return;
        string? text;
        try { text = HistoryForbidden() ? null : ReadText(); }
        finally { CloseClipboard(); }
        if (text is null) return;
        text = ClipPolicy.FromWindows(text);
        if (policy.ShouldSend(text, concealed: false)) session.Send(new ClipText(text));
    }

    /// <summary>캡처한 사진처럼 글자 없이 그림만 복사한 것을 보낸다. 크기를 줄이는 일은 뒤에서 한다.</summary>
    void SendPicture()
    {
        if (!Open()) return;
        Picture.Image? pic = null;
        try
        {
            if (HistoryForbidden()) return;
            var mem = GetClipboardData(Dib);
            var p = mem == 0 ? null : (byte*)GlobalLock(mem);
            if (p == null) return;
            try { pic = Picture.FromDib(new ReadOnlySpan<byte>(p, (int)Math.Min(GlobalSize(mem), int.MaxValue))); }
            finally { GlobalUnlock(mem); }
        }
        finally { CloseClipboard(); }
        if (pic is null) { Log.Write("복사", "보낼 수 없는 꼴의 사진"); return; }
        policy.Forget();
        Task.Run(() =>
        {
            if (Picture.Pack(pic) is not { } parts) { Log.Write("복사", $"사진이 너무 커서 보내지 않음({pic.W}×{pic.H})"); return; }
            foreach (var part in parts) session.Send(part);
            Log.Write("복사", $"사진 보냄({pic.W}×{pic.H}, 조각 {parts.Count})");
        });
    }

    /// <summary>맥에서 온 사진을 넣는다.</summary>
    public void Set(Picture.Image pic)
    {
        policy.Forget();
        var dib = Picture.ToDib(pic);
        var mem = GlobalAlloc(Moveable, (nuint)dib.Length);
        if (mem == 0) return;
        dib.CopyTo(new Span<byte>(GlobalLock(mem), dib.Length));
        GlobalUnlock(mem);
        if (!Open()) { GlobalFree(mem); return; }
        try
        {
            EmptyClipboard();
            if (SetClipboardData(Dib, mem) == 0) { GlobalFree(mem); Log.Write("복사", $"클립보드에 넣지 못함({Marshal.GetLastWin32Error()})"); }
            else Log.Write("복사", $"사진 받음({pic.W}×{pic.H})");
        }
        finally { CloseClipboard(); }
        mine = GetClipboardSequenceNumber();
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

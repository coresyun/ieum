using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Ieum.Core;
using Ieum.Core.Ui;
using static Ieum.Win.Win32;

namespace Ieum.Win;

/// <summary>알림 영역 아이콘과 안내 창. 만든 스레드에서 Run()까지 돈다.</summary>
sealed class Tray
{
    public const string ClassName = "IeumTray";
    public static readonly uint ShowMsg = RegisterWindowMessageW("IeumShow");
    const uint TrayMsg = WM_APP + 1, UiMsg = WM_APP + 2, ClipMsg = WM_APP + 4;
    const nint GuideTimer = 1, BoardTimer = 2, IconTimer = 3, CardTimer = 4;

    readonly Identity id;
    readonly Session session;
    readonly PeerStore peers;
    readonly string dataDir;
    readonly WndProc proc;                       // 가비지 수집되지 않게 잡아 둔다
    readonly uint taskbarCreated = RegisterWindowMessageW("TaskbarCreated");
    readonly Stopwatch watch = Stopwatch.StartNew();
    readonly ConcurrentQueue<Action> todo = new();
    readonly Guide guide;
    readonly PanelWindow panel;
    readonly CardWindow card;
    readonly ClipboardWin clipboard;
    readonly int version;
    nint icon;
    string status = "맥을 찾고 있어요";
    double openedAt = -1;               // 아이콘을 눌러 창을 연 시각
    Action<bool>? reply;                // 숫자 확인의 답
    Replacement? replacement;
    Displays? mac;                      // 맥이 알려 준 모니터 현황(끊겨도 마지막 모습을 남긴다)
    int shift;                          // 맥에서 이 화면을 가운데에서 옆으로 밀어 놓은 거리
    Place? place;                       // 맥에서 이 화면을 놓은 자리와 크기(0.7부터 온다. 오면 shift 대신 쓴다)
    string? incoming;                   // 맥에서 온, 아직 넣지 않은 글자
    Picture.Image? incomingPicture;     // 맥에서 온, 아직 넣지 않은 사진
    readonly Picture.Joiner pictures = new();

    public nint Hwnd { get; }
    /// <summary>복사 알림의 ✕를 누름.</summary>
    public Action? CancelCopy;
    /// <summary>파일을 받는 모습이 바뀜(다른 스레드에서 부른다).</summary>
    public void ShowCopy(CopyState s) => Ui(() => { card.Set(s); Changed(); });
    double Now => watch.Elapsed.TotalSeconds;
    string SeenFile => Path.Combine(dataDir, "guide.txt");
    /// <summary>직접 넣은 맥 주소를 적어 두는 곳.</summary>
    string HostFile => Path.Combine(dataDir, "host.txt");

    public Tray(Identity id, Session session, PeerStore peers, string dataDir, int version, bool quiet)
    {
        this.id = id; this.session = session; this.peers = peers; this.dataDir = dataDir; this.version = version;
        proc = OnMessage;
        var inst = GetModuleHandleW(null);
        var c = new WNDCLASSEX
        {
            cbSize = Marshal.SizeOf<WNDCLASSEX>(), lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
            hInstance = inst, lpszClassName = ClassName,
        };
        RegisterClassExW(ref c);
        // 화면에 보이지 않는 보통 창(잠자기·탐색기 재시작 알림을 받으려면 메시지 전용 창이면 안 됨)
        Hwnd = CreateWindowExW(0, ClassName, "이음", 0, 0, 0, 0, 0, 0, 0, inst, 0);
        if (Hwnd == 0) throw new InvalidOperationException($"창을 만들 수 없음({Marshal.GetLastWin32Error()})");
        icon = PanelWindow.MakeIcon(Startup.DarkTaskbar);
        if (!Notify(NIM_ADD)) { Log.Write("트레이", "아이콘을 올리지 못함, 다시 시도"); SetTimer(Hwnd, IconTimer, 2000, 0); }

        guide = new Guide(session.NeedsPairing, File.Exists(SeenFile), quiet, Startup.On, Startup.Possible, Do);
        panel = new PanelWindow(guide, () => Now, a => { guide.Click(a, Now); Changed(); });
        card = new CardWindow(() => Now, () => CancelCopy?.Invoke());
        try
        {
            if (File.Exists(HostFile) && System.Net.IPAddress.TryParse(File.ReadAllText(HostFile).Trim(), out var host)) { session.Manual = host; guide.Address = host.ToString(); }
        }
        catch (IOException) { }
        guide.Start(Now);
        Changed();

        clipboard = new ClipboardWin(Hwnd, session);
        clipboard.Listen();
        session.MsgReceived += m =>
        {
            if (m is ClipText c) { incoming = c.Text; PostMessageW(Hwnd, ClipMsg, 0, 0); }
            else if (m is CanImage) clipboard.ImagesOk = true;
            else if (m is ClipPart p && pictures.Add(p) is { } pic) { incomingPicture = pic; PostMessageW(Hwnd, ClipMsg, 0, 0); }
        };
        session.MsgReceived += m => { if (m is Displays d) Ui(() => { mac = d; ShowBoard(); }); if (m is Shift s) Ui(() => { shift = s.Value; ShowBoard(); }); if (m is Place p) Ui(() => { place = p; ShowBoard(); }); };
        session.StateChanged += SetState;
        session.PairCode += (code, answer) => Ui(() => AskCode(code, answer));
        session.PairEnded += () => Ui(EndCode);
    }

    /// <summary>다른 스레드에서 온 일을 화면 스레드로 넘긴다.</summary>
    void Ui(Action a) { todo.Enqueue(a); PostMessageW(Hwnd, UiMsg, 0, 0); }

    /// <summary>모니터 전체 크기를 맥에 알린다(포인터 속도와 끝 위치 계산용).</summary>
    void SendScreen()
    {
        session.Send(new CanPlace());
        session.Send(new ScreenInfo(GetSystemMetrics(78), GetSystemMetrics(79)));
        session.Send(Monitors.Read());
    }

    void ShowBoard() => panel.SetBoard(Board.Make(mac, Monitors.Read(), "맥", "윈도우", guide.Connected, true, shift, place is { } p ? (p.X, p.Y, p.W, p.H) : null), mac?.Edge ?? 2);

    void SetState(LinkState s)
    {
        if (s is Connected) SendScreen();
        Ui(() =>
        {
            status = s is Connected ? "맥과 연결됐어요" : "맥을 찾고 있어요";
            clipboard.SetConnected(s is Connected);
            Notify(NIM_MODIFY);
            if (s is Connected) { mac = null; shift = 0; place = null; }      // 다른 맥일 수 있으니 새로 받는다
            guide.Link(s, Now);
            Changed();
        });
    }

    void AskCode(string code, Action<bool> answer) { reply = answer; guide.ShowCode(code, Now); Changed(); }
    void EndCode() { reply = null; guide.CodeEnded(Now); Changed(); }

    /// <summary>안내가 바뀌었으면 다시 그리고, 다음에 살펴볼 시각을 맞춘다.</summary>
    void Changed()
    {
        ShowBoard();
        if (guide.Page == Page.Status) SetTimer(Hwnd, BoardTimer, 250, 0); else KillTimer(Hwnd, BoardTimer);   // 마우스가 다른 모니터로 가면 표시도 옮긴다
        panel.Wake();
        if (guide.Due is { } due) SetTimer(Hwnd, GuideTimer, (uint)Math.Max(10, (due - Now) * 1000), 0);
        else KillTimer(Hwnd, GuideTimer);
        if (card.Due is { } at) SetTimer(Hwnd, CardTimer, (uint)Math.Max(10, (at - Now) * 1000), 0);
        else KillTimer(Hwnd, CardTimer);
    }

    /// <summary>안내 창에서 누른 일.</summary>
    void Do(Ask a)
    {
        switch (a)
        {
            case Ask.Yes: reply?.Invoke(true); break;
            case Ask.No: reply?.Invoke(false); break;
            case Ask.Retry: session.RetryNow(); break;
            case Ask.Logs: Process.Start(new ProcessStartInfo("explorer.exe", $"\"{dataDir}\""))?.Dispose(); break;
            case Ask.Quit: PostQuitMessage(0); break;
            case Ask.Seen: File.WriteAllText(SeenFile, "안내를 봄"); break;
            case Ask.AutoOn: Startup.Set(true); break;
            case Ask.AutoOff: Startup.Set(false); break;
            case Ask.Host:
                var typed = System.Net.IPAddress.Parse(guide.Address);
                File.WriteAllText(HostFile, guide.Address);
                Log.Write("주소", "직접 넣은 맥 주소로도 찾음");
                session.Manual = typed;
                if (replacement is { } now) now.Manual = typed;
                session.RetryNow();
                break;
            case Ask.StopReplace: replacement?.Cancel(); replacement = null; break;
            case Ask.StartReplace:
                replacement?.Cancel();
                var r = replacement = new Replacement(id, new SessionOptions { Skip = guide.Connected ? peers.Peer?.DeviceId : null }, session);
                // 그만둔 뒤 늦게 도착한 소식은 버린다
                void Mine(Action x) => Ui(() => { if (replacement == r) x(); });
                r.PairCode += (code, answer) => Mine(() => AskCode(code, answer));
                r.PairEnded += () => Mine(EndCode);
                r.StateChanged += s => Mine(() => { guide.ReplaceLink(s, Now); if (s is Connected) replacement = null; Changed(); });
                r.Manual = session.Manual;
                r.Start();
                break;
        }
    }

    public void Run()
    {
        while (true)
        {
            if (!panel.Active && !card.Active)
            {
                if (GetMessageW(out var m, 0, 0, 0) <= 0) break;
                DispatchMessageW(ref m);
                continue;
            }
            // 움직이는 동안에만 모니터가 화면을 바꾸는 박자에 맞춰 그린다
            while (PeekMessageW(out var m, 0, 0, 0, 1))
            {
                if (m.message == WM_QUIT) goto end;
                DispatchMessageW(ref m);
            }
            try { if (card.Active) card.Frame(); }
            catch (Exception e) { Log.Write("오류", $"알림 창 {e.GetType().Name} {e.Message}"); card.Rest(); }
            if (!panel.Active) { if (DwmFlush() != 0) Thread.Sleep(15); continue; }
            try { panel.Frame(); }
            catch (Exception e) { Log.Write("오류", $"안내 창 {e.GetType().Name} {e.Message}"); panel.Rest(); }   // 그림이 잘못돼도 넘기기는 계속 된다
            if (DwmFlush() != 0) Thread.Sleep(15);
        }
        end:
        Notify(NIM_DELETE);
        replacement?.Cancel();
    }

    bool Notify(uint what)
    {
        var d = new NOTIFYICONDATA
        {
            cbSize = Marshal.SizeOf<NOTIFYICONDATA>(), hWnd = Hwnd, uID = 1, uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP,
            uCallbackMessage = TrayMsg, hIcon = icon, szTip = "이음 - " + status, szInfo = "", szInfoTitle = "",
        };
        return Shell_NotifyIconW(what, ref d);
    }

    void IconClicked(bool menu)
    {
        if (Now - openedAt < .5)                 // 더블클릭: 첫 번째에 연 창을 두 번째에 닫지 않는다
        {
            if (guide.Page == Page.None) { guide.IconClicked(Now); Changed(); }
            if (guide.Page != Page.None) panel.Focus();
            return;
        }
        if (Now - panel.AwayAt < .4) return;     // 방금 이 누름 때문에 닫혔으면 다시 열지 않는다
        if (menu) guide.MenuClicked(Now); else guide.IconClicked(Now);
        Changed();
        if (guide.Page == Page.None) return;
        openedAt = Now;
        panel.Focus();
    }

    nint OnMessage(nint h, uint msg, nint w, nint l)
    {
        try
        {
            if (msg == TrayMsg) { if ((uint)(l & 0xFFFF) is var e and (WM_RBUTTONUP or WM_LBUTTONUP)) IconClicked(e == WM_RBUTTONUP); return 0; }
            if (msg == UiMsg) { while (todo.TryDequeue(out var a)) a(); return 0; }
            if (msg == WM_TIMER && w == IconTimer) { if (Notify(NIM_MODIFY) || Notify(NIM_ADD)) KillTimer(h, IconTimer); return 0; }
            if (msg == WM_TIMER && w == BoardTimer) { ShowBoard(); return 0; }
            if (msg == WM_TIMER && w == CardTimer) { card.Tick(); Changed(); return 0; }
            if (msg == WM_TIMER) { guide.Tick(Now); Changed(); return 0; }
            if (msg == ClipMsg)
            {
                if (Interlocked.Exchange(ref incoming, null) is { } t) clipboard.Set(t);
                if (Interlocked.Exchange(ref incomingPicture, null) is { } pic) clipboard.Set(pic);
                return 0;
            }
            if (msg == WM_CLIPBOARDUPDATE) { clipboard.Changed(); return 0; }
            if (msg == ShowMsg)                  // 같은 버전을 또 실행함 → 새로 켜지 않고 지금 창을 보여 준다
            {
                if (w != version || (l == 1 && !Startup.Possible)) return 0;      // 압축째 켠 것은 제대로 푼 것에 자리를 내준다
                if (guide is null) return 1;
                if (guide.Page == Page.None) { guide.IconClicked(Now); Changed(); panel.Focus(); }
                return 1;
            }
            if (msg == taskbarCreated) { Notify(NIM_ADD); return 0; }
            if (msg == WM_POWERBROADCAST && w == PBT_APMRESUMEAUTOMATIC) { session.RetryNow(); return 1; }
            if (msg == WM_DISPLAYCHANGE) { SendScreen(); panel.Reset(); card.Reset(); ShowBoard(); return 0; }
            if (msg == WM_SETTINGCHANGE)
            {
                var old = icon;
                icon = PanelWindow.MakeIcon(Startup.DarkTaskbar);
                Notify(NIM_MODIFY); DestroyIcon(old);
                if (w == 0x2F) { panel.Reset(); card.Reset(); }    // 작업 표시줄 자리가 바뀜
                return 0;
            }
            if (msg is WM_CLOSE or WM_DESTROY) { PostQuitMessage(0); return 0; }
        }
        catch (Exception e) { Log.Write("오류", $"{e.GetType().Name} {e.Message}"); return 0; }
        return DefWindowProcW(h, msg, w, l);
    }
}

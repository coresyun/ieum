using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using Ieum.Core;
using Ieum.Core.Ui;
using static Ieum.Win.Win32;

namespace Ieum.Win;

[ComImport, Guid("00000121-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDropSource
{
    [PreserveSig] int QueryContinueDrag(int escape, int keys);
    [PreserveSig] int GiveFeedback(int effect);
}

[ComImport, Guid("00000122-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDropTarget
{
    // pt는 POINTL(4바이트 둘)을 값으로 받는다. 64비트에서는 8바이트 정수 하나와 같다
    [PreserveSig] int DragEnter(IDataObject data, int keys, long pt, ref int effect);
    [PreserveSig] int DragOver(int keys, long pt, ref int effect);
    [PreserveSig] int DragLeave();
    [PreserveSig] int Drop(IDataObject data, int keys, long pt, ref int effect);
}

/// <summary>놓은 프로그램(탐색기)이 자기 창을 멈추지 않고 뒤에서 가져가게 한다.</summary>
[ComImport, Guid("3D8B0590-F691-11d2-8EA9-006097DF5BD4"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDataObjectAsyncCapability
{
    [PreserveSig] int SetAsyncMode(int on);
    [PreserveSig] int GetAsyncMode(out int on);
    [PreserveSig] int StartOperation(nint reserved);
    [PreserveSig] int InOperation(out int on);
    [PreserveSig] int EndOperation(int result, nint reserved, int effects);
}

/// <summary>파일 끌기를 윈도우와 잇는다. 맥에서 끌고 온 파일은 여기서 끌기를 이어 가고, 윈도우에서 끌고 있는 파일은 맥에 알린다.
/// 끌기는 윈도우 규칙상 창을 만든 스레드에서만 할 수 있어 전용 스레드를 둔다.</summary>
sealed class FileDrag : IDropSource, IDropTarget
{
    const uint BeginMsg = WM_APP + 1, ProbeMsg = WM_APP + 2, TakenMsg = WM_APP + 3, FreeMsg = WM_APP + 4, GuardMsg = WM_APP + 5;
    const nint ClickTimer = 1, ProbeTimer = 2, NudgeTimer = 3;
    const int S_OK = 0, Drop_ = 0x40100, Cancel_ = 0x40101, DefaultCursors = 0x40102, E_FAIL = unchecked((int)0x80004005), BadFormat = unchecked((int)0x80040064);
    const short Hdrop = 15;
    enum Mode { Idle, Carry, Dragging, Probe }

    [DllImport("ole32")] static extern int OleInitialize(nint reserved);
    [DllImport("ole32")] static extern int RegisterDragDrop(nint hwnd, IDropTarget target);
    [DllImport("ole32")] static extern int DoDragDrop(IDataObject data, IDropSource source, int allowed, out int effect);
    [DllImport("ole32")] static extern void ReleaseStgMedium(ref STGMEDIUM m);
    [DllImport("shell32")] static extern int SHCreateStdEnumFmtEtc(uint count, FORMATETC[] formats, out IEnumFORMATETC list);
    [DllImport("shell32", CharSet = CharSet.Unicode)] static extern uint DragQueryFileW(nint drop, uint index, char[]? name, uint size);

    readonly Action<Msg> send;
    readonly FileSender sender;
    readonly FileReceiver receiver;
    readonly ManualResetEventSlim ready = new();
    readonly short preferred = (short)RegisterClipboardFormatW("Preferred DropEffect");
    WndProc? proc;
    nint hwnd, image;
    int imageSize;
    Mode mode;
    FileReceiver.Job? job;                      // 맥에서 끌고 온 것
    Files? dragging;
    DragOffer? coming;
    (ushort X, ushort Y) comingAt;
    volatile uint carried, offered;             // 맥에서 끌고 온 것 / 윈도우에서 끌고 있다고 맥에 알린 것
    volatile bool cancel, taken;
    long endedAt;                               // 맥에 알렸던 끌기를 없던 일로 한 때

    public FileDrag(Action<Msg> send, FileSender sender, FileReceiver receiver)
    {
        this.send = send; this.sender = sender; this.receiver = receiver;
        var t = new Thread(Run) { IsBackground = true, Name = "ieum.drag" };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        ready.Wait(3000);
    }

    // ── 연결을 읽는 스레드에서 ─────────────────────────────

    /// <summary>맥이 파일을 끌고 들어온다. 마우스 아래에 받을 창을 띄웠으면 true(그 뒤 왼쪽 버튼이 눌린다).</summary>
    public bool Begin(DragOffer o, ushort x, ushort y)
    {
        coming = o; comingAt = (x, y);
        var ok = hwnd != 0 && SendMessageTimeoutW(hwnd, BeginMsg, 0, 0, 2, 500, out var r) != 0 && r == 1;
        if (!ok) { Log.Write("파일", "끌기를 잇지 못함(받을 준비가 안 됨)"); send(new DragCancel(o.Id)); }
        return ok;
    }

    public void Handle(Msg m)
    {
        switch (m)
        {
            case DragProbe: if (hwnd != 0) PostMessageW(hwnd, ProbeMsg, Environment.TickCount, 0); break;
            case DragCancel c when c.Id == carried: cancel = true; break;      // 놓기 전에 맥으로 돌아감. 곧 버튼이 떼어져도 놓지 않는다
            case DragCancel c when c.Id == offered: PostMessageW(hwnd, FreeMsg, (nint)c.Id, 0); break;      // 맥 쪽 끝에서 물러남. 그 자리에 놓을 수 있게 비킨다
            case Leave when offered != 0: taken = true; PostMessageW(hwnd, TakenMsg, 0, 0); break;
            // 방금 없던 일로 했는데 맥은 이미 가져가기로 한 경우: 곧 떼어질 버튼이 윈도우의 엉뚱한 곳에 놓이지 않게 다시 받친다
            case Leave when hwnd != 0 && Environment.TickCount64 - Interlocked.Read(ref endedAt) < 700: SendMessageTimeoutW(hwnd, GuardMsg, 0, 0, 2, 300, out _); break;
        }
    }

    /// <summary>연결이 끊김. 곧 버튼이 떼어져도 놓지 않는다.</summary>
    public void Lost() => cancel = true;

    // ── 끌기 스레드에서 ─────────────────────────────

    void Run()
    {
        try
        {
            var hr = OleInitialize(0);
            if (hr < 0) throw new InvalidOperationException($"OLE {hr:x}");
            proc = OnMessage;
            var inst = GetModuleHandleW(null);
            var c = new WNDCLASSEX { cbSize = Marshal.SizeOf<WNDCLASSEX>(), lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc), hInstance = inst, lpszClassName = "IeumDrag", hCursor = LoadCursorW(0, 32512) };
            RegisterClassExW(ref c);
            // 마우스 아래에 잠깐 까는, 보이지 않지만 누를 수 있는 창
            hwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE, "IeumDrag", "이음", WS_POPUP, 0, 0, 1, 1, 0, 0, inst, 0);
            if (hwnd == 0) throw new InvalidOperationException($"창 {Marshal.GetLastWin32Error()}");
            SetLayeredWindowAttributes(hwnd, 0, 1, 2);
            hr = RegisterDragDrop(hwnd, this);
            if (hr < 0) Log.Write("파일", $"윈도우에서 끄는 파일을 알 수 없음({hr:x})");
            // 끄는 동안 마우스 옆에 따라다니는 그림. 마우스는 그대로 통과한다
            image = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE, "IeumDrag", "", WS_POPUP, 0, 0, 1, 1, 0, 0, inst, 0);
        }
        catch (Exception e) { Log.Write("오류", $"파일 끌기를 쓸 수 없음: {e.Message}"); hwnd = 0; ready.Set(); return; }
        ready.Set();
        while (GetMessageW(out var m, 0, 0, 0) > 0) DispatchMessageW(ref m);
    }

    nint OnMessage(nint h, uint msg, nint w, nint l)
    {
        try
        {
            if (h != hwnd) return DefWindowProcW(h, msg, w, l);
            switch (msg)
            {
                case WM_MOUSEACTIVATE: return 3;         // 눌려도 쓰던 창의 차례를 빼앗지 않는다
                case BeginMsg:
                    if (mode != Mode.Idle || receiver.Busy || coming is not { } o) return 0;
                    job = receiver.Plan(o); carried = o.Id; cancel = false;
                    Cover(GetSystemMetrics(76) + (int)((long)comingAt.X * GetSystemMetrics(78) / 65535), GetSystemMetrics(77) + (int)((long)comingAt.Y * GetSystemMetrics(79) / 65535), 120);
                    mode = Mode.Carry;
                    SetTimer(hwnd, ClickTimer, 1000, 0);
                    Log.Write("파일", $"맥에서 {o.Items.Length}개 끌고 옴");
                    return 1;
                case WM_LBUTTONDOWN when mode == Mode.Carry:
                    KillTimer(hwnd, ClickTimer);
                    ShowWindow(hwnd, 0);                 // 아래에 있는 진짜 창에 놓이게 비킨다
                    Drag();
                    return 0;
                case WM_TIMER when w == ClickTimer:
                    KillTimer(hwnd, ClickTimer);
                    if (mode == Mode.Carry) { Log.Write("파일", "끌기를 잇지 못함(누름이 전해지지 않음)"); GiveUp(); }
                    return 0;
                case ProbeMsg:
                    if (unchecked(Environment.TickCount - (int)w) > 300) return 0;      // 바쁜 동안 밀린 옛 물음
                    if (mode != Mode.Idle || !GetCursorPos(out var p)) return 0;
                    mode = Mode.Probe; offered = 0; taken = false;
                    Cover(p.X, p.Y, 160);
                    SetTimer(hwnd, NudgeTimer, 80, 0);
                    SetTimer(hwnd, ProbeTimer, 500, 0);
                    return 0;
                case WM_TIMER when w == NudgeTimer:
                    KillTimer(hwnd, NudgeTimer);
                    // 끌고 있는 프로그램은 마우스가 움직여야 새 창을 알아챈다. 손이 멈춰 있었으면 살짝 움직여 준다
                    if (mode == Mode.Probe && offered == 0 && GetCursorPos(out var at))
                    {
                        SetCursorPos(at.X + 2, at.Y + 2);
                        if (GetCursorPos(out var q) && q.X == at.X && q.Y == at.Y) SetCursorPos(at.X - 2, at.Y - 2);
                    }
                    return 0;
                case FreeMsg: if (mode == Mode.Probe && offered == (uint)w) { offered = 0; EndProbe(); } return 0;
                case GuardMsg:
                    if (mode != Mode.Idle || !GetCursorPos(out var g)) return 0;
                    mode = Mode.Probe; offered = 0; taken = true;
                    Cover(g.X, g.Y, 160);
                    SetTimer(hwnd, ProbeTimer, 400, 0);
                    return 1;
                case TakenMsg: if (mode == Mode.Probe) SetTimer(hwnd, ProbeTimer, 400, 0); return 0;       // 곧 버튼이 떼어진다. 그때까지 이 창이 받아 아무 데도 놓이지 않게 한다
                case WM_TIMER when w == ProbeTimer: EndProbe(); return 0;
                case WM_CLOSE: return 0;
            }
        }
        catch (Exception e) { Log.Write("오류", $"파일 끌기 {e.GetType().Name} {e.Message}"); GiveUp(); return 0; }
        return DefWindowProcW(h, msg, w, l);
    }

    /// <summary>(x, y) 둘레를 보이지 않는 창으로 덮는다.</summary>
    void Cover(int x, int y, int half)
    {
        half = half * (int)GetDpiForWindow(hwnd) / 96;
        SetWindowPos(hwnd, -1, x - half, y - half, half * 2, half * 2, 0x10 | 0x40);       // 맨 위에, 차례를 빼앗지 않고 보이기
    }

    void GiveUp()
    {
        ShowWindow(hwnd, 0); ShowWindow(image, 0);
        if (mode is Mode.Carry or Mode.Dragging && job is { } j) receiver.Drop(j);
        job = null; carried = 0; mode = Mode.Idle;
    }

    /// <summary>맥에서 끌고 온 파일로 윈도우의 끌기를 시작한다. 놓거나 그만둘 때까지 여기 머문다.</summary>
    void Drag()
    {
        var j = job!;
        var data = dragging = new Files(this, j);
        mode = Mode.Dragging;
        ShowImage();
        var hr = DoDragDrop(data, this, 1, out var effect);       // 복사만
        ShowWindow(image, 0);
        Log.Write("파일", $"끌기 끝({hr:x}, {effect}, {(data.Asked ? "받음" : data.Running ? "뒤에서 받을 예정" : "안 받음")})");
        // 놓지 않았거나 받지 않는 곳에 놓았으면 없던 일로. 탐색기처럼 뒤에서 가져가는 곳은 아직 달라고 하지 않았을 수 있으니 끝났다는 소식(EndOperation)을 기다린다
        if (!data.Asked && !data.Running) receiver.Drop(j);
        job = null; dragging = null; carried = 0; mode = Mode.Idle;
    }

    void ShowImage()
    {
        var c = CardView.DragImage(GetDpiForWindow(hwnd) / 96f);
        imageSize = c.W;
        var info = BITMAPINFO.For(c.W, c.H);
        nint dc = CreateCompatibleDC(0), bmp = CreateDIBSection(dc, ref info, 0, out var bits, 0, 0), old = SelectObject(dc, bmp);
        Marshal.Copy((int[])(object)c.Px, 0, bits, c.Px.Length);
        GetCursorPos(out var p);
        var at = ImageAt(p); var size = new SIZE { W = c.W, H = c.H }; var from = new POINT();
        uint blend = 0x01FF0000;
        UpdateLayeredWindow(image, 0, ref at, ref size, dc, ref from, 0, ref blend, 2);
        SelectObject(dc, old); DeleteObject(bmp); DeleteDC(dc);
        ShowWindow(image, 8);
    }

    /// <summary>그림은 마우스의 왼쪽 위에 둔다.</summary>
    POINT ImageAt(POINT p) => new() { X = p.X - imageSize * 32 / 40, Y = p.Y - imageSize * 29 / 40 };

    int IDropSource.QueryContinueDrag(int escape, int keys)
    {
        if (cancel || escape != 0) return Cancel_;
        if ((keys & 1) != 0) return S_OK;
        if (dragging is { } d) d.Dropped = true;
        return Drop_;
    }

    int IDropSource.GiveFeedback(int effect)
    {
        if (GetCursorPos(out var p)) { var at = ImageAt(p); SetWindowPos(image, -1, at.X, at.Y, 0, 0, 0x1 | 0x10); }
        return DefaultCursors;
    }

    // ── 윈도우에서 끌고 있는 파일 ─────────────────────────────

    int IDropTarget.DragEnter(IDataObject data, int keys, long pt, ref int effect)
    {
        effect = 0;
        if (mode != Mode.Probe || offered != 0) return S_OK;
        try
        {
            var f = new FORMATETC { cfFormat = Hdrop, dwAspect = DVASPECT.DVASPECT_CONTENT, lindex = -1, tymed = TYMED.TYMED_HGLOBAL };
            if (data.QueryGetData(ref f) != S_OK) { EndProbe(); return S_OK; }      // 파일이 아닌 것을 끌고 있음
            data.GetData(ref f, out var m);
            var paths = new string[DragQueryFileW(m.unionmember, uint.MaxValue, null, 0)];
            for (uint i = 0; i < paths.Length; i++)
            {
                var name = new char[DragQueryFileW(m.unionmember, i, null, 0) + 1];
                paths[i] = new string(name, 0, (int)DragQueryFileW(m.unionmember, i, name, (uint)name.Length));
            }
            ReleaseStgMedium(ref m);
            if (sender.Make(paths) is not { } o) { EndProbe(); return S_OK; }
            offered = o.Id;
            send(o);
            Log.Write("파일", $"윈도우에서 {paths.Length}개 끌고 있음");
            SetTimer(hwnd, ProbeTimer, 2000, 0);         // 넘어가지 않고 머물면 비켜 준다
        }
        catch (Exception e) when (e is COMException or InvalidCastException or NotImplementedException) { EndProbe(); }
        return S_OK;
    }

    int IDropTarget.DragOver(int keys, long pt, ref int effect) { effect = 0; return S_OK; }
    int IDropTarget.DragLeave() { EndProbe(); return S_OK; }
    int IDropTarget.Drop(IDataObject data, int keys, long pt, ref int effect) { effect = 0; EndProbe(); return S_OK; }

    void EndProbe()
    {
        KillTimer(hwnd, ProbeTimer); KillTimer(hwnd, NudgeTimer);
        if (mode != Mode.Probe) return;
        ShowWindow(hwnd, 0);
        if (offered != 0 && !taken) { Interlocked.Exchange(ref endedAt, Environment.TickCount64); send(new DragCancel(offered)); }      // 맥으로 넘어가지 않았으면 없던 일로
        offered = 0; taken = false; mode = Mode.Idle;
    }

    /// <summary>놓을 곳에 건네는 파일 목록. 놓기 전에는 자리만 알려 주고, 놓으면 그때 맥에서 받아 온다.</summary>
    sealed class Files(FileDrag owner, FileReceiver.Job job) : IDataObject, IDataObjectAsyncCapability
    {
        int async = 1, running;
        /// <summary>놓은 곳이 파일을 달라고 함.</summary>
        public bool Asked { get; private set; }
        /// <summary>버튼을 떼어 놓음. 이 뒤에 달라고 하면 진짜로 받아 온다.</summary>
        public bool Dropped;
        /// <summary>놓은 곳이 뒤에서 가져가는 중.</summary>
        public bool Running => running != 0;

        bool Mine(ref FORMATETC f) => (f.cfFormat == Hdrop || f.cfFormat == owner.preferred) && (f.tymed & TYMED.TYMED_HGLOBAL) != 0 && f.dwAspect == DVASPECT.DVASPECT_CONTENT;

        public void GetData(ref FORMATETC f, out STGMEDIUM m)
        {
            m = default;
            if (!Mine(ref f)) Marshal.ThrowExceptionForHR(BadFormat);
            byte[] bytes;
            if (f.cfFormat == owner.preferred) bytes = [1, 0, 0, 0];       // 복사
            else
            {
                // 다 받을 때까지 기다린다
                if (Dropped)
                {
                    if (!Asked) { Asked = true; Log.Write("파일", $"놓은 곳이 받기 시작({(Running ? "뒤에서" : "바로")})"); owner.receiver.Start(job); }
                    job.Ended.WaitOne();
                    if (!job.Ok) Marshal.ThrowExceptionForHR(E_FAIL);
                }
                var list = System.Text.Encoding.Unicode.GetBytes(string.Join('\0', job.Paths) + "\0\0");
                bytes = [20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, .. list];      // 머리말 20바이트(목록 시작, 좌표, 유니코드 표시) + 이름들
            }
            var h = GlobalAlloc(2, (nuint)bytes.Length);
            if (h == 0) Marshal.ThrowExceptionForHR(unchecked((int)0x8007000E));
            Marshal.Copy(bytes, 0, GlobalLock(h), bytes.Length);
            GlobalUnlock(h);
            m = new STGMEDIUM { tymed = TYMED.TYMED_HGLOBAL, unionmember = h };
        }

        public void GetDataHere(ref FORMATETC f, ref STGMEDIUM m) => throw new NotImplementedException();
        public int QueryGetData(ref FORMATETC f) => Mine(ref f) ? S_OK : BadFormat;
        public int GetCanonicalFormatEtc(ref FORMATETC i, out FORMATETC o) { o = i; o.ptd = 0; return 0x40130; }      // 같은 것으로 봐도 됨
        public void SetData(ref FORMATETC f, ref STGMEDIUM m, bool release) => throw new NotImplementedException();
        public IEnumFORMATETC EnumFormatEtc(DATADIR d)
        {
            if (d != DATADIR.DATADIR_GET) throw new NotImplementedException();
            FORMATETC[] all = [.. new[] { Hdrop, owner.preferred }.Select(c => new FORMATETC { cfFormat = c, dwAspect = DVASPECT.DVASPECT_CONTENT, lindex = -1, tymed = TYMED.TYMED_HGLOBAL })];
            Marshal.ThrowExceptionForHR(SHCreateStdEnumFmtEtc((uint)all.Length, all, out var list));
            return list;
        }
        public int DAdvise(ref FORMATETC f, ADVF a, IAdviseSink s, out int c) { c = 0; return unchecked((int)0x80040003); }
        public void DUnadvise(int c) => Marshal.ThrowExceptionForHR(unchecked((int)0x80040003));
        public int EnumDAdvise(out IEnumSTATDATA? e) { e = null; return unchecked((int)0x80040003); }

        public int SetAsyncMode(int on) { async = on; return S_OK; }
        public int GetAsyncMode(out int on) { on = async; return S_OK; }
        public int StartOperation(nint reserved) { running = 1; return S_OK; }
        public int InOperation(out int on) { on = running; return S_OK; }
        public int EndOperation(int result, nint reserved, int effects)
        {
            running = 0;
            if (Asked) owner.receiver.Finished(job);     // 놓은 곳이 다 가져갔다
            else owner.receiver.Drop(job);               // 달라고 하지 않고 끝냄
            return S_OK;
        }
    }
}

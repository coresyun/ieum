using Ieum.Core;
using Ieum.Win;
using static Ieum.Win.Win32;

var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Ieum");
SetProcessDpiAwarenessContext(-4);               // 모니터마다 배율을 따로 인식
if (args is ["--inject-test"]) { InjectTest.Run(); return; }
var v = typeof(Tray).Assembly.GetName().Version!;
var version = v.Major << 16 | v.Minor << 8 | v.Build;
Mutex once;
try { once = new Mutex(false, @"Local\Ieum"); }
catch (UnauthorizedAccessException) { Stuck(); return; }      // 관리자 권한으로 켠 이음이 있음
if (!TakeOver()) return;
try
{
    Log.Start(dir);
    Log.Write("시작", $"이음 {(v.Build > 0 ? v.ToString(3) : v.ToString(2))} 윈도우 {Environment.OSVersion.Version}");
    // 다른 프로그램이 바쁠 때(창을 끌거나 무거운 작업) 마우스 재현이 밀리지 않게 차례를 앞에 둔다
    try { System.Diagnostics.Process.GetCurrentProcess().PriorityClass = System.Diagnostics.ProcessPriorityClass.High; } catch (Exception e) { Log.Write("시작", "우선순위를 높이지 못함: " + e.GetType().Name); }
    AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Write("오류", e.ExceptionObject.ToString() ?? "");
    Startup.Refresh();
    var id = Identity.LoadOrCreate(Path.Combine(dir, "identity.bin"), new DpapiProtector());
    var peers = new PeerStore(Path.Combine(dir, "peer.json"));
    var session = new Session(id, peers, new SessionOptions());
    var tray = new Tray(id, session, peers, dir, version, args.Contains(Startup.Flag));
    // 파일 끌어다 놓기: 받는 것은 임시 폴더에 받았다가 놓은 곳이 가져간다
    var sender = new FileSender(session.Send);
    var receiver = new FileReceiver(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Ieum", "drop"), session.Send);
    var drag = new FileDrag(session.Send, sender, receiver);
    receiver.Changed += tray.ShowCopy;
    tray.CancelCopy = receiver.Cancel;
    var veil = new CursorVeil();
    var router = new InputRouter(new InputSink(), drag.Begin, veil.Set);
    // 네트워크가 고르지 않아 몰려 닿은 마우스 이동을 펴서 넘긴다. 끌기부터 정리한 다음 입력을 재현한다(버튼을 떼기 전에)
    var pacer = new Pacer(m => { drag.Handle(m); router.Handle(m); });
    session.MsgReceived += m =>
    {
        if (m is FileMsg) { sender.Handle(m); receiver.Handle(m); }
        pacer.Push(m);
    };
    session.StateChanged += s =>
    {
        if (s is Connected) { session.Send(new CanFiles()); session.Send(new CanImage()); return; }
        veil.Set(false); pacer.Clear(); drag.Lost(); router.ReleaseAll(); sender.Stop(); receiver.Lost();
    };
    session.Start();
    tray.Run();
    session.Stop();
    router.ReleaseAll();
    Log.Write("종료");
}
catch (Exception e)
{
    Log.Write("시작 실패", e.ToString());
    MessageBoxW(0, "이음을 시작할 수 없어요.\n" + e.Message + "\n\n기록: " + Path.Combine(dir, "log.txt"), "이음", MB_ICONERROR | MB_SETFOREGROUND);
}
finally { once.ReleaseMutex(); }

// 이미 켜져 있을 때: 같은 버전이면 그 창을 보여 주고 끝낸다. 다른 버전이면 끄고 자리를 넘겨받는다.
bool TakeOver()
{
    bool Wait(int ms) { try { return once.WaitOne(ms); } catch (AbandonedMutexException) { return true; } }
    if (Wait(0)) return true;
    AllowSetForegroundWindow(-1);                // 켜져 있는 쪽이 창을 앞으로 가져올 수 있게
    var closing = false;
    for (var end = Environment.TickCount64 + 6000; Environment.TickCount64 < end;)
    {
        // 거의 동시에 두 번 켜면 먼저 켠 쪽의 창이 아직 없을 수 있어 되풀이해 찾는다
        if (!closing && FindWindowW(Tray.ClassName, null) is not 0 and var old)
        {
            if (SendMessageTimeoutW(old, Tray.ShowMsg, version, Startup.Possible ? 1 : 0, 2, 2000, out var same) != 0 && same == 1) return false;
            PostMessageW(old, WM_CLOSE, 0, 0);
            closing = true;
        }
        if (Wait(200)) return true;
    }
    Stuck();
    return false;
}

void Stuck() => MessageBoxW(0, "예전 이음이 꺼지지 않았어요.\n작업 관리자에서 Ieum을 끝낸 뒤 다시 실행해 주세요.", "이음", MB_ICONERROR | MB_SETFOREGROUND);

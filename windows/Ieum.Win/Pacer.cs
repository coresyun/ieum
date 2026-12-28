using System.Diagnostics;
using System.Runtime.InteropServices;
using Ieum.Core;
using Microsoft.Win32.SafeHandles;

namespace Ieum.Win;

/// <summary>마우스 이동 펴기(Smoother)를 제때 깨워 준다. 윈도우의 보통 대기는 15ms 단위로 거칠어서 정밀 타이머를 쓴다.</summary>
sealed class Pacer
{
    [DllImport("kernel32", SetLastError = true)] static extern nint CreateWaitableTimerExW(nint attr, nint name, uint flags, uint access);
    [DllImport("kernel32", SetLastError = true)] static extern bool SetWaitableTimer(nint h, ref long due, int period, nint done, nint arg, bool resume);
    [DllImport("winmm")] static extern uint timeBeginPeriod(uint ms);

    sealed class TimerHandle : WaitHandle { public TimerHandle(nint h) => SafeWaitHandle = new SafeWaitHandle(h, true); }

    readonly Smoother smoother;
    readonly AutoResetEvent wake = new(false);
    static double Now => Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;

    public Pacer(Action<Msg> deliver)
    {
        smoother = new Smoother(deliver, () => wake.Set());
        new Thread(Run) { IsBackground = true, Name = "ieum.pacer", Priority = ThreadPriority.AboveNormal }.Start();
    }

    public void Push(Msg m) => smoother.Push(m, Now);
    public void Clear() => smoother.Clear();

    void Run()
    {
        // 정밀 타이머(윈도우 10 1803부터). 없으면 시스템 타이머를 1ms로 맞춰 쓴다
        var h = CreateWaitableTimerExW(0, 0, 0x2, 0x1F0003);
        var timer = h != 0 ? new TimerHandle(h) : null;
        if (timer is null) { timeBeginPeriod(1); Log.Write("보정", "정밀 타이머를 쓸 수 없어 1ms 타이머로 대신함"); }
        WaitHandle[] both = timer is null ? [wake] : [wake, timer];
        while (true)
        {
            try
            {
                if (smoother.Pump(Now) is not { } next) { wake.WaitOne(); continue; }
                var ms = (next - Now) * 1000;
                if (ms <= 0.05) continue;
                if (timer is null) { wake.WaitOne((int)Math.Ceiling(ms)); continue; }
                var due = -(long)(ms * 10000);              // 100ns 단위, 음수는 지금부터
                if (!SetWaitableTimer(h, ref due, 0, 0, 0, false)) { wake.WaitOne((int)Math.Ceiling(ms)); continue; }
                WaitHandle.WaitAny(both);
            }
            catch (Exception e) { Log.Write("오류", $"보정 {e.GetType().Name} {e.Message}"); Thread.Sleep(5); }
        }
    }
}

using System.Runtime.InteropServices;
using Ieum.Core;

namespace Ieum.Win;

/// <summary>받은 입력을 윈도우에 그대로 재현한다(SendInput).</summary>
sealed class InputSink : IInputSink
{
    [StructLayout(LayoutKind.Sequential)] struct MouseInput { public int X, Y; public uint Data, Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Sequential)] struct KeyInput { public ushort Vk, Scan; public uint Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Explicit)] struct Union { [FieldOffset(0)] public MouseInput Mouse; [FieldOffset(0)] public KeyInput Key; }
    [StructLayout(LayoutKind.Sequential)] struct Input { public uint Type; public Union U; }

    [DllImport("user32", SetLastError = true)] static extern uint SendInput(uint n, Input[] inputs, int size);

    const uint Move = 0x1, Absolute = 0x8000, VirtualDesk = 0x4000, VWheel = 0x800, HWheel = 0x1000;
    const uint Extended = 0x1, Up = 0x2, ScanCode = 0x8;
    static readonly (uint Down, uint Up, uint Data)[] Buttons = [(0x2, 0x4, 0), (0x8, 0x10, 0), (0x20, 0x40, 0), (0x80, 0x100, 1), (0x80, 0x100, 2)];
    bool blocked;

    void Send(params Input[] i)
    {
        var ok = SendInput((uint)i.Length, i, Marshal.SizeOf<Input>()) == i.Length;
        if (!ok && !blocked) Log.Write("입력 막힘", $"윈도우가 입력을 받지 않음({Marshal.GetLastWin32Error()}) - 잠금 화면이나 관리자 창일 수 있음");
        blocked = !ok;
    }

    static Input Mouse(uint flags, int x = 0, int y = 0, uint data = 0) => new() { Type = 0, U = new() { Mouse = new() { X = x, Y = y, Data = data, Flags = flags } } };
    static Input Keyboard(ushort vk, ushort scan, uint flags) => new() { Type = 1, U = new() { Key = new() { Vk = vk, Scan = scan, Flags = flags } } };

    public void MoveAbs(ushort x, ushort y) => Send(Mouse(Move | Absolute | VirtualDesk, x, y));

    public void Button(byte b, bool down) { var (d, u, data) = Buttons[b - 1]; Send(Mouse(down ? d : u, data: data)); }

    public void Wheel(short dy, short dx)
    {
        if (dy != 0) Send(Mouse(VWheel, data: (uint)dy));
        if (dx != 0) Send(Mouse(HWheel, data: (uint)dx));
    }

    public void Key(ushort usage, bool down)
    {
        if (!KeyMapWin.TryMap(usage, out var scan, out var ext, out var vk)) return;
        Send(Keyboard(vk, scan, (vk == 0 ? ScanCode : 0) | (ext ? Extended : 0) | (down ? 0 : Up)));
    }

    public void MaskKey() => Send(Keyboard(0xE8, 0, 0), Keyboard(0xE8, 0, Up));
}

/// <summary>Ieum.exe --inject-test: 맥 없이 입력 재현만 확인한다.</summary>
static class InjectTest
{
    public static void Run()
    {
        var s = new InputSink();
        Thread.Sleep(3000);
        (int X, int Y)[] corners = [(20000, 20000), (45000, 20000), (45000, 45000), (20000, 45000), (20000, 20000)];
        for (int c = 0; c < 4; c++)
            for (int i = 0; i <= 40; i++, Thread.Sleep(10))
                s.MoveAbs((ushort)(corners[c].X + (corners[c + 1].X - corners[c].X) * i / 40), (ushort)(corners[c].Y + (corners[c + 1].Y - corners[c].Y) * i / 40));
        Type(s, "ieum"); Tap(s, 0x90); Type(s, "dlfma"); Tap(s, 0x90);
        for (int i = 0; i < 3; i++, Thread.Sleep(200)) s.Wheel(-120, 0);
    }

    static void Type(InputSink s, string text) { foreach (var ch in text) Tap(s, (ushort)(0x04 + ch - 'a')); }
    static void Tap(InputSink s, ushort usage) { s.Key(usage, true); Thread.Sleep(20); s.Key(usage, false); Thread.Sleep(60); }
}

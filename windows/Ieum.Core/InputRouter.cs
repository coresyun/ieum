namespace Ieum.Core;

public interface IInputSink
{
    void MoveAbs(ushort x, ushort y);
    void Button(byte button, bool down);
    void Wheel(short dy, short dx);
    void Key(ushort usage, bool down);
    /// <summary>아무 일도 하지 않는 키를 눌렀다 뗀다(Win·Alt만 눌렀다 뗀 것으로 보여 메뉴가 열리는 일을 막음).</summary>
    void MaskKey();
}

/// <summary>맥이 보낸 입력을 재현하고, 눌린 것을 기억했다가 나갈 때 모두 뗀다.
/// carry는 맥이 파일을 끌고 들어올 때 불린다. 받을 준비가 됐으면 true를 돌려주고, 그러면 왼쪽 버튼을 눌러 윈도우에서 끌기를 잇는다.
/// veil은 맥으로 돌아갈 때 true(포인터를 숨김), 넘어올 때 false로 불린다. 버튼을 누른 채(끌던 중) 돌아가면 부르지 않는다.</summary>
public sealed class InputRouter(IInputSink sink, Func<DragOffer, ushort, ushort, bool>? carry = null, Action<bool>? veil = null)
{
    const ushort Hangul = 0x90;
    readonly object gate = new();
    readonly List<ushort> keys = [];
    readonly List<byte> buttons = [];
    bool active, bareModifier;
    DragOffer? offer;                           // 곧 끌고 들어올 파일

    public bool AnyDown { get { lock (gate) return keys.Count + buttons.Count > 0; } }

    static bool IsModifier(ushort u) => u is >= 0xE0 and <= 0xE7;
    static bool OpensMenu(ushort u) => u is 0xE2 or 0xE3 or 0xE6 or 0xE7;

    public void Handle(Msg m)
    {
        lock (gate)
        {
            if (m is DragOffer o) { if (!active) offer = o; return; }
            if (m is Enter e)
            {
                active = true; veil?.Invoke(false); sink.MoveAbs(e.X, e.Y);
                if (offer is { } f && carry?.Invoke(f, e.X, e.Y) == true && !buttons.Contains(1)) { buttons.Add(1); sink.Button(1, true); }
                offer = null;
                return;
            }
            if (!active) return;
            switch (m)
            {
                case Leave: { var held = buttons.Count > 0; Release(); active = false; if (!held) veil?.Invoke(true); break; }
                case Core.ReleaseAll: Release(); break;
                case MouseMove v: sink.MoveAbs(v.X, v.Y); break;
                case Wheel w: sink.Wheel(w.Dy, w.Dx); break;
                case Button b when b.Id is >= 1 and <= 5:
                    if (b.Down)
                    {
                        if (buttons.Contains(b.Id)) break;
                        buttons.Add(b.Id); bareModifier = false; sink.Button(b.Id, true);
                    }
                    else if (buttons.Remove(b.Id)) sink.Button(b.Id, false);
                    break;
                case Key k: OnKey(k.Usage, k.Down); break;
            }
        }
    }

    void OnKey(ushort usage, bool down)
    {
        if (!down)
        {
            if (keys.Remove(usage)) sink.Key(usage, false);
            return;
        }
        var again = keys.Contains(usage);
        if (again && (usage == Hangul || IsModifier(usage))) return;   // 누르고 있어도 한/영이 계속 바뀌지 않게
        if (!again) keys.Add(usage);
        if (OpensMenu(usage)) bareModifier = true;
        else if (!IsModifier(usage)) bareModifier = false;
        sink.Key(usage, true);
    }

    /// <summary>연결이 끊겼을 때도 부른다. 다시 Enter가 올 때까지 입력을 받지 않는다.</summary>
    public void ReleaseAll() { lock (gate) { Release(); active = false; offer = null; } }

    void Release()
    {
        for (int i = buttons.Count - 1; i >= 0; i--) sink.Button(buttons[i], false);
        buttons.Clear();
        if (bareModifier && keys.Exists(OpensMenu)) sink.MaskKey();
        for (int i = keys.Count - 1; i >= 0; i--) sink.Key(keys[i], false);
        keys.Clear();
        bareModifier = false;
    }
}

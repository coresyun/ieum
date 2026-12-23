using System.Text.Json;

namespace Ieum.Core;

/// <summary>확인을 마친 맥. 한 대만 저장한다. LastHost는 마지막으로 붙었던 주소.</summary>
public sealed record Peer(byte[] DeviceId, byte[] PublicKey, string Name, string? LastHost);

public sealed class PeerStore
{
    readonly string? file;
    public Peer? Peer { get; private set; }

    /// <summary>file이 없으면 메모리에만 둔다.</summary>
    public PeerStore(string? file)
    {
        this.file = file;
        try { if (File.Exists(file)) Peer = JsonSerializer.Deserialize(File.ReadAllText(file), PeerJson.Default.Peer); }
        catch (JsonException) { Log.Write("기기 정보", "파일이 망가져 새로 확인이 필요함"); }
    }

    public void Save(Peer p)
    {
        Peer = p;
        if (file is null) return;
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        var tmp = file + ".tmp";
        File.WriteAllText(tmp, JsonSerializer.Serialize(p, PeerJson.Default.Peer));
        File.Move(tmp, file, overwrite: true);
    }
}

[System.Text.Json.Serialization.JsonSerializable(typeof(Peer))]
partial class PeerJson : System.Text.Json.Serialization.JsonSerializerContext;

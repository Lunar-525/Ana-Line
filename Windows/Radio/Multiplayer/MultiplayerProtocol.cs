using System.Buffers.Binary;
using System.Text.Json.Nodes;

namespace AnaLine.Radio;

internal static class Mp
{
    public const string Subprotocol = "analine-radio-mp.v1";
    public const int Port = 19840;
    public const int MaxAsset = 32 * 1024 * 1024;
    public static readonly string[] EnvironmentKeys = ["noiseDB", "echoGain", "echoDelayMicroseconds", "seed", "propagation"];
    public static long Now => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
    public static string Str(JsonNode? node, string key) =>
        node?[key] is JsonValue v && v.TryGetValue<string>(out var result) ? result : "";
    public static double Num(JsonNode? node, string key) =>
        node?[key] is JsonValue v && v.TryGetValue<double>(out var result) && double.IsFinite(result) ? result : 0;
    public static long Int(JsonNode? node, string key) =>
        node?[key] is JsonValue v && v.TryGetValue<long>(out var result) ? result : 0;
    public static bool On(JsonNode? node, string key) =>
        node?[key] is JsonValue v && v.TryGetValue<bool>(out var result) && result;

    public static JsonObject Wrap(string type, JsonObject payload, string? id = null)
    {
        var result = new JsonObject { ["type"] = type, ["ts"] = Now, ["payload"] = payload.DeepClone() };
        if (id != null) result["reqId"] = id;
        return result;
    }

    public static void Merge(JsonObject target, JsonObject patch)
    {
        foreach (var item in patch)
            if (item.Value is JsonObject nested && target[item.Key] is JsonObject current) Merge(current, nested);
            else target[item.Key] = item.Value?.DeepClone();
    }

    public static JsonObject Difference(JsonObject previous, JsonObject current)
    {
        var patch = new JsonObject();
        foreach (var field in current)
            if (!JsonNode.DeepEquals(previous[field.Key], field.Value)) patch[field.Key] = field.Value?.DeepClone();
        return patch;
    }
}

internal sealed record LiveAudioFrame(Guid Tx, byte Codec, byte Flags, uint Sequence, long Sample, byte[] Payload)
{
    public int Channels => (Flags & 1) == 1 ? 2 : 1;
    public bool Reset => (Flags & 2) != 0;
    public bool End => (Flags & 4) != 0;

    public byte[] Encode()
    {
        if (Payload.Length > 65_536 || Codec is < 1 or > 3) throw new InvalidDataException("Invalid live audio frame.");
        var wire = new byte[40 + Payload.Length];
        "ALMP"u8.CopyTo(wire);
        (wire[4], wire[5], wire[6], wire[7]) = (1, 1, Codec, Flags);
        Tx.TryWriteBytes(wire.AsSpan(8, 16), bigEndian: true, out _);
        BinaryPrimitives.WriteUInt32LittleEndian(wire.AsSpan(24), Sequence);
        BinaryPrimitives.WriteInt64LittleEndian(wire.AsSpan(28), Sample);
        BinaryPrimitives.WriteInt32LittleEndian(wire.AsSpan(36), Payload.Length);
        Payload.CopyTo(wire, 40);
        return wire;
    }

    public static LiveAudioFrame? Decode(ReadOnlySpan<byte> wire)
    {
        if (wire.Length < 40 || !wire[..4].SequenceEqual("ALMP"u8) || wire[4] != 1 || wire[5] != 1 ||
            wire[6] is < 1 or > 3 || wire.Length - 40 > 65_536 ||
            BinaryPrimitives.ReadUInt32LittleEndian(wire[36..]) != wire.Length - 40) return null;
        return new(new Guid(wire.Slice(8, 16), bigEndian: true), wire[6], wire[7],
            BinaryPrimitives.ReadUInt32LittleEndian(wire[24..]), BinaryPrimitives.ReadInt64LittleEndian(wire[28..]),
            wire[40..].ToArray());
    }
}

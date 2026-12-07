using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Windows.Graphics.Imaging;
using Windows.Storage;

namespace AnaLine.Radio;

internal sealed record MediaReference(string Id, string Kind, string Path, string RelativePath, string Name)
{
    public string? Resolve(string session)
    {
        if (!string.IsNullOrWhiteSpace(RelativePath))
        {
            try
            {
                var near = System.IO.Path.GetFullPath(RelativePath, System.IO.Path.GetDirectoryName(session)!);
                if (File.Exists(near)) return near;
            }
            catch (ArgumentException) { }
            catch (NotSupportedException) { }
        }
        return File.Exists(Path) ? Path : null;
    }
}

internal sealed class RadioSession
{
    private const string Format = "AnaLine Radio Session";
    private readonly JsonObject document;
    public RadioSession(JsonObject settings) : this(new JsonObject
    {
        ["format"] = Format, ["version"] = 1, ["settings"] = settings,
        ["monitor"] = Single(null), ["volume"] = 0.5, ["muted"] = false,
        ["soloedTX"] = new JsonArray(), ["sources"] = new JsonArray()
    }, null) { }
    private RadioSession(JsonObject document, string? path)
    {
        this.document = document;
        FilePath = path;
    }

    public string? FilePath { get; set; }
    public JsonObject Settings { get => document["settings"]!.AsObject(); set => document["settings"] = value; }
    public JsonArray Transmitters => Settings["transmitters"]!.AsArray();
    public JsonArray Receivers => Settings["receivers"]!.AsArray();
    public JsonNode Monitor { get => document["monitor"] ?? Single(null); set => document["monitor"] = value; }
    public string? Environment { get => document["environmentRX"]?.GetValue<string>(); set => document["environmentRX"] = value; }
    public float Volume { get => (float)(document["volume"]?.GetValue<double>() ?? 0.5); set => document["volume"] = (double)value; }
    public bool Muted { get => document["muted"]?.GetValue<bool>() ?? false; set => document["muted"] = value; }
    public HashSet<string> Soloed => (document["soloedTX"] as JsonArray ?? []).Select(x => x!.GetValue<string>()).ToHashSet(StringComparer.OrdinalIgnoreCase);
    public void SetSoloed(IEnumerable<string> ids) =>
        document["soloedTX"] = new JsonArray(ids.Select(x => (JsonNode?)JsonValue.Create(x)).ToArray());
    public static JsonObject Single(string? id) => new() { ["single"] = id == null ? new JsonObject() : new JsonObject { ["_0"] = id } };
    public static JsonObject All() => new() { ["all"] = new JsonObject() };

    public static async Task<RadioSession> OpenAsync(string path)
    {
        await using var stream = File.OpenRead(path);
        if (stream.Length > 8 * 1024 * 1024) throw new InvalidDataException("Radio session exceeds 8 MiB.");
        var root = (await JsonNode.ParseAsync(stream))?.AsObject() ?? throw new InvalidDataException("Empty Radio session.");
        if (root["format"]?.GetValue<string>() != Format || root["version"]?.GetValue<int>() != 1 ||
            root["settings"] is not JsonObject)
            throw new InvalidDataException("Unsupported Radio session format or version.");
        var result = new RadioSession(root, path);
        if (!float.IsFinite(result.Volume) || result.Volume is < 0 or > 1)
            throw new InvalidDataException("Invalid session volume.");
        return result;
    }

    public IEnumerable<MediaReference> Sources()
    {
        foreach (var value in document["sources"] as JsonArray ?? [])
        {
            if (value is not JsonObject item || item["txID"] == null || item["kind"] == null) continue;
            yield return new MediaReference(item["txID"]!.GetValue<string>(), item["kind"]!.GetValue<string>(),
                item["path"]?.GetValue<string>() ?? "", item["relativePath"]?.GetValue<string>() ?? "",
                item["name"]?.GetValue<string>() ?? "");
        }
    }

    public async Task SaveAsync(string path, IEnumerable<MediaReference> sources)
    {
        var output = document.DeepClone().AsObject();
        var items = new JsonArray();
        foreach (var source in sources)
        {
            string relative = source.RelativePath;
            if (File.Exists(source.Path))
                relative = Path.GetRelativePath(Path.GetDirectoryName(path)!, source.Path).Replace('\\', '/');
            items.Add(new JsonObject
            {
                ["txID"] = source.Id, ["kind"] = source.Kind, ["path"] = source.Path,
                ["relativePath"] = relative, ["name"] = source.Name
            });
        }
        output["sources"] = items;
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            await File.WriteAllTextAsync(temporary, output.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
            File.Move(temporary, path, true);
            FilePath = path;
        }
        finally { File.Delete(temporary); }
    }
}

internal sealed class MediaCache : IDisposable
{
    private readonly List<string> temporaryFiles = [];

    public async Task<PreparedSource> PrepareAsync(MediaReference source, string path)
    {
        string temp = Path.Combine(Path.GetTempPath(), "analine-radio-" + Guid.NewGuid().ToString("N") + ".pcm");
        try
        {
            if (source.Kind == "sstvImage") await DecodeImageAsync(path, temp);
            else if (source.Kind == "audio") await Task.Run(() => DecodeAudio(path, temp));
            else throw new InvalidDataException("Unsupported Radio source type.");
            temporaryFiles.Add(temp);
            return new PreparedSource(source.Id, temp, source.Kind);
        }
        catch
        {
            File.Delete(temp);
            throw;
        }
    }

    public void Release(PreparedSource source)
    {
        if (temporaryFiles.Remove(source.Path)) File.Delete(source.Path);
    }

    private static void DecodeAudio(string path, string output)
    {
        var reader = OpenAudio(path);
        using var input = reader.Owner;
        ISampleProvider audio = reader.Samples;
        if (audio.WaveFormat.Channels == 1) audio = new MonoToStereoSampleProvider(audio);
        if (audio.WaveFormat.Channels > 2)
        {
            var stereo = new MultiplexingSampleProvider(new[] { audio }, 2);
            stereo.ConnectInputToOutput(0, 0);
            stereo.ConnectInputToOutput(1, 1);
            audio = stereo;
        }
        if (audio.WaveFormat.SampleRate != 48_000) audio = new WdlResamplingSampleProvider(audio, 48_000);
        using var stream = File.Create(output);
        var samples = new float[8192];
        const int limit = 5 * 60 * 48_000 * 2;
        int total = 0;
        while (total < limit)
        {
            int count = audio.Read(samples, 0, Math.Min(samples.Length, limit - total));
            if (count == 0) break;
            if ((count & 1) != 0) throw new InvalidDataException("Source has an incomplete stereo frame.");
            stream.Write(MemoryMarshal.AsBytes(samples.AsSpan(0, count)));
            total += count;
        }
        if (total == 0) throw new InvalidDataException("The selected audio file contains no samples.");
        if (total == limit && audio.Read(samples, 0, 2) != 0)
            throw new InvalidDataException("The prototype supports audio clips up to five minutes.");
    }

    private static (ISampleProvider Samples, IDisposable Owner) OpenAudio(string path)
    {
#if RADIO_OGG
        if (Path.GetExtension(path).Equals(".ogg", StringComparison.OrdinalIgnoreCase))
        {
            var reader = new NVorbis.VorbisReader(path);
            return (new VorbisSamples(reader), reader);
        }
#endif
        var audio = new AudioFileReader(path);
        return (audio, audio);
    }

#if RADIO_OGG
    private sealed class VorbisSamples(NVorbis.VorbisReader reader) : ISampleProvider
    {
        public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(reader.SampleRate, reader.Channels);
        public int Read(float[] buffer, int offset, int count) =>
            reader.ReadSamples(buffer, offset, count - count % reader.Channels);
    }
#endif

    private static async Task DecodeImageAsync(string path, string output)
    {
        var file = await StorageFile.GetFileFromPathAsync(path);
        using var stream = await file.OpenReadAsync();
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var transform = new BitmapTransform { ScaledWidth = 640, ScaledHeight = 496 };
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, transform,
            ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.ColorManageToSRgb);
        await File.WriteAllBytesAsync(output, pixels.DetachPixelData());
    }

    public void Dispose()
    {
        foreach (var path in temporaryFiles)
        {
            try { File.Delete(path); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}

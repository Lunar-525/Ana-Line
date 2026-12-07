using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace AnaLine.Radio;

internal sealed class RadioMultiplayerClient : IAsyncDisposable
{
    private readonly ClientWebSocket socket = new();
    private readonly CancellationTokenSource stop = new();
    private readonly SemaphoreSlim send = new(1);
    private readonly ConcurrentDictionary<string, TaskCompletionSource<JsonObject>> pending = new();
    private readonly HttpClient http = new(new HttpClientHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(20) };
    private Task? receiver, heartbeat;
    private readonly ConcurrentQueue<LiveAudioFrame> audio = new();
    private readonly ConcurrentQueue<JsonObject> updates = new();
    private sealed record ClockAnchor(long LocalTicks, long ServerSample);
    private volatile ClockAnchor? clock;
    private double rtt;
    private volatile Exception? failure;

    public JsonObject Welcome { get; private set; } = new();
    public long Sample => clock is { } anchor
        ? anchor.ServerSample + (long)(Stopwatch.GetElapsedTime(anchor.LocalTicks).TotalSeconds * 48_000)
        : Mp.Now * 48;
    public double Rtt => Volatile.Read(ref rtt);
    public Exception? Failure => failure;
    public bool TryUpdate(out JsonObject? update) => updates.TryDequeue(out update);
    public bool TryAudio(out LiveAudioFrame? frame) => audio.TryDequeue(out frame);

    public async Task ConnectAsync(string address, string name, string password)
    {
        if (!address.Contains("://"))
        {
            bool hasPort = address.StartsWith('[') ? address.Contains("]:", StringComparison.Ordinal) : address.Contains(':');
            address = "ws://" + address + (hasPort ? "" : ":" + Mp.Port);
        }
        if (!Uri.TryCreate(address, UriKind.Absolute, out var endpoint) || endpoint.Scheme is not ("ws" or "wss") ||
            endpoint.Host.Length == 0 || endpoint.UserInfo.Length != 0)
            throw new InvalidDataException("Enter a room address such as 192.168.1.10:19840.");
        var uri = new UriBuilder(endpoint) { Path = "/ws", Query = "", Fragment = "" };
        socket.Options.AddSubProtocol(Mp.Subprotocol);
        await socket.ConnectAsync(uri.Uri, stop.Token).WaitAsync(TimeSpan.FromSeconds(8));
        if (socket.SubProtocol != Mp.Subprotocol) throw new InvalidDataException("The room uses a different multiplayer protocol.");
        http.BaseAddress = new UriBuilder(uri.Uri) { Scheme = uri.Scheme == "wss" ? "https" : "http", Path = "/" }.Uri;
        receiver = ReceiveAsync();
        var response = await RequestAsync("hello", new()
        {
            ["protocolVersion"] = 1, ["clientName"] = name, ["platform"] = "windows", ["roomPassword"] = password
        });
        Welcome = response["payload"]?.AsObject() ?? throw new InvalidDataException("Missing room snapshot.");
        var token = Mp.Str(Welcome, "sessionToken");
        if (token.Length == 0 || !Guid.TryParse(Mp.Str(Welcome, "clientId"), out _))
            throw new InvalidDataException("Invalid room snapshot.");
        http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        await SyncAsync(3);
        heartbeat = HeartbeatAsync();
    }

    public async Task<JsonObject> RequestAsync(string type, JsonObject payload)
    {
        string id = Guid.NewGuid().ToString("N");
        var tcs = new TaskCompletionSource<JsonObject>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!pending.TryAdd(id, tcs)) throw new InvalidOperationException("Duplicate request ID.");
        try
        {
            await NotifyAsync(type, payload, id);
            return await tcs.Task.WaitAsync(TimeSpan.FromSeconds(6), stop.Token);
        }
        finally { pending.TryRemove(id, out _); }
    }

    public Task NotifyAsync(string type, JsonObject payload, string? id = null) =>
        SendAsync(Encoding.UTF8.GetBytes(Mp.Wrap(type, payload, id).ToJsonString()), WebSocketMessageType.Text);

    public Task SendAudioAsync(LiveAudioFrame frame) => SendAsync(frame.Encode(), WebSocketMessageType.Binary);

    public async Task<string> UploadAsync(string path, string mime)
    {
        await using var file = File.OpenRead(path);
        long limit = mime.StartsWith("image/", StringComparison.Ordinal) ? 8 * 1024 * 1024 : Mp.MaxAsset;
        long advertised = Mp.Int(Welcome["limits"], "maxAssetBytes");
        if (advertised > 0) limit = Math.Min(limit, advertised);
        if (file.Length < 1 || file.Length > limit) throw new InvalidDataException("This media file exceeds the room size limit.");
        string hash = Convert.ToHexString(await SHA256.HashDataAsync(file, stop.Token)).ToLowerInvariant();
        file.Position = 0;
        using var content = new StreamContent(file);
        content.Headers.ContentType = new MediaTypeHeaderValue(mime);
        using var response = await http.PostAsync("api/v1/assets", content, stop.Token);
        response.EnsureSuccessStatusCode();
        var json = JsonNode.Parse(await response.Content.ReadAsStringAsync(stop.Token));
        if (Mp.Str(json, "assetId") != hash) throw new InvalidDataException("Server returned a different media hash.");
        return hash;
    }

    public async Task<string> DownloadAsync(string hash, string mime)
    {
        if (hash.Length != 64 || !hash.All(Uri.IsHexDigit)) throw new InvalidDataException("Invalid media hash.");
        hash = hash.ToLowerInvariant();
        string extension = mime switch
        {
            "audio/mpeg" => ".mp3", "audio/ogg" => ".ogg", "audio/flac" => ".flac",
            "audio/mp4" => ".m4a", "audio/aac" => ".aac", "audio/x-ms-wma" => ".wma",
            "audio/aiff" => ".aiff", "image/jpeg" => ".jpg", "image/png" => ".png",
            "image/bmp" => ".bmp", "image/webp" => ".webp", _ => ".wav"
        };
        string cache = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AnaLine", "RadioAssets");
        Directory.CreateDirectory(cache);
        string target = Path.Combine(cache, hash + extension);
        if (File.Exists(target))
        {
            await using var cached = File.OpenRead(target);
            if (Convert.ToHexString(await SHA256.HashDataAsync(cached, stop.Token)).Equals(hash, StringComparison.OrdinalIgnoreCase))
                return target;
        }
        using var response = await http.GetAsync("api/v1/assets/" + hash, HttpCompletionOption.ResponseHeadersRead, stop.Token);
        response.EnsureSuccessStatusCode();
        int limit = mime.StartsWith("image/", StringComparison.Ordinal) ? 8 * 1024 * 1024 : Mp.MaxAsset;
        if (response.Content.Headers.ContentLength > limit) throw new InvalidDataException("Media asset exceeds the local size limit.");
        string temporary = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            {
                await using var input = await response.Content.ReadAsStreamAsync(stop.Token);
                await using var output = File.Create(temporary);
                using var digest = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                var block = new byte[64 * 1024];
                int total = 0, count;
                while ((count = await input.ReadAsync(block, stop.Token)) != 0)
                {
                    total += count;
                    if (total > limit) throw new InvalidDataException("Media asset exceeds the local size limit.");
                    digest.AppendData(block, 0, count);
                    await output.WriteAsync(block.AsMemory(0, count), stop.Token);
                }
                if (!Convert.ToHexString(digest.GetHashAndReset()).Equals(hash, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Media asset failed SHA-256 verification.");
            }
            File.Move(temporary, target, true);
            return target;
        }
        finally { File.Delete(temporary); }
    }

    private async Task SendAsync(byte[] bytes, WebSocketMessageType kind)
    {
        await send.WaitAsync(stop.Token);
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop.Token);
            timeout.CancelAfter(TimeSpan.FromSeconds(5));
            await socket.SendAsync(bytes.AsMemory(), kind, true, timeout.Token);
        }
        finally { send.Release(); }
    }

    private async Task ReceiveAsync()
    {
        try
        {
            var chunk = new byte[16_384];
            while (!stop.IsCancellationRequested)
            {
                using var message = new MemoryStream();
                ValueWebSocketReceiveResult result;
                do
                {
                    result = await socket.ReceiveAsync(chunk.AsMemory(), stop.Token).ConfigureAwait(false);
                    if (result.MessageType == WebSocketMessageType.Close) throw new IOException("The room closed the connection.");
                    message.Write(chunk, 0, result.Count);
                    if (message.Length > (result.MessageType == WebSocketMessageType.Binary ? 65_576 : 2_097_152))
                        throw new InvalidDataException("Multiplayer message exceeds the wire limit.");
                }
                while (!result.EndOfMessage);
                if (result.MessageType == WebSocketMessageType.Binary)
                {
                    if (LiveAudioFrame.Decode(message.GetBuffer().AsSpan(0, (int)message.Length)) is { } frame)
                    {
                        while (audio.Count >= 256) audio.TryDequeue(out _);
                        audio.Enqueue(frame);
                    }
                    continue;
                }
                var envelope = JsonNode.Parse(message.GetBuffer().AsSpan(0, (int)message.Length))?.AsObject()
                    ?? throw new InvalidDataException("Invalid multiplayer message.");
                var id = Mp.Str(envelope, "reqId");
                string type = Mp.Str(envelope, "type");
                if (id.Length != 0 && pending.TryGetValue(id, out var completion))
                {
                    if (type == "error")
                        completion.TrySetException(new InvalidOperationException(Mp.Str(envelope["payload"], "message")));
                    else completion.TrySetResult(envelope);
                }
                if (type is "welcome" or "clock_pong" || (type == "error" && id.Length != 0)) continue;
                if (updates.Count >= 512) throw new IOException("Room updates exceeded the client queue limit.");
                updates.Enqueue(envelope);
            }
        }
        catch (Exception error) { if (!stop.IsCancellationRequested) Disconnect(error); }
    }

    private async Task SyncAsync(int count)
    {
        double best = double.PositiveInfinity;
        ClockAnchor? candidate = null;
        for (int i = 0; i < count; i++)
        {
            long t0 = Mp.Now;
            long ticks = Stopwatch.GetTimestamp();
            var reply = await RequestAsync("clock_ping", new() { ["t0"] = t0 }).ConfigureAwait(false);
            var pong = reply["payload"];
            long t1 = Mp.Int(pong, "t1"), t2 = Mp.Int(pong, "t2"), serverSample = Mp.Int(pong, "serverSample");
            long receivedAt = Stopwatch.GetTimestamp();
            double elapsed = Stopwatch.GetElapsedTime(ticks, receivedAt).TotalMilliseconds;
            if (Mp.Int(pong, "t0") != t0 || t2 < t1 || serverSample is < 0 or > 100_000_000_000_000) continue;
            double roundTrip = Math.Max(0, elapsed - (t2 - t1));
            if (roundTrip >= best) continue;
            best = roundTrip;
            candidate = new(receivedAt, serverSample + (long)Math.Round(roundTrip * 24));
        }
        clock = candidate ?? throw new InvalidDataException("The room did not return a valid sample clock.");
        Volatile.Write(ref rtt, best);
    }

    private async Task HeartbeatAsync()
    {
        try
        {
            using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));
            int tick = 0;
            while (await timer.WaitForNextTickAsync(stop.Token).ConfigureAwait(false))
                if (++tick % 3 == 0) await SyncAsync(3).ConfigureAwait(false);
                else await RequestAsync("clock_ping", new() { ["t0"] = Mp.Now }).ConfigureAwait(false);
        }
        catch (Exception error) { if (!stop.IsCancellationRequested) Disconnect(error); }
    }

    private void Disconnect(Exception error)
    {
        failure = error;
        stop.Cancel();
    }

    public async ValueTask DisposeAsync()
    {
        stop.Cancel();
        socket.Abort();
        if (heartbeat != null) await heartbeat;
        if (receiver != null) await receiver;
        http.Dispose();
        socket.Dispose();
    }
}

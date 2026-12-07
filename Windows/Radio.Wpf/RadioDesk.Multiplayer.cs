using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private RadioMultiplayerClient? room;
    private Process? roomServer;
    private readonly DispatcherTimer roomTimer = new() { Interval = TimeSpan.FromMilliseconds(40) };
    private readonly Dictionary<string, JsonObject> roomTransmitters = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, JsonObject> roomMembers = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, JsonObject> roomInterferers = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, JsonObject> published = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, (MediaReference Reference, string Hash, string Mime)> uploaded = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, (string Hash, PreparedSource File)> downloaded = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string> downloading = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, JsonObject> roomLive = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, double> networkSeeks = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<JsonObject> ownedTransmitters = [];
    private JsonObject? sentEnvironment, interest;
    private JsonArray? sentJammers;
    private long nextInterest, nextClock;
    private bool roomBusy, roomSceneChanged;
    private RadioSession? offlineSession;
    private PreparedSource[] offlinePrepared = [];
    private MediaReference[] offlineReferences = [];
    private bool offlineDirty, offlinePanorama;
    private string? roomAddress;
    private string RoomClientId => Mp.Str(room?.Welcome, "clientId");
    private bool CanEditEnvironment => room == null ||
        (roomMembers.TryGetValue(RoomClientId, out var member) && Mp.Str(member, "role") == "host");
    private bool CanEditTx(string id) => room == null || ownedTransmitters.Any(tx => Same(Id(tx), id));
    private bool CanMoveStation(JsonObject station) =>
        station["tuningHz"] != null || station["id"] == null ||
        (station["kind"] != null ? CanEditEnvironment : CanEditTx(Id(station)));

    private void MultiplayerPanel()
    {
        if (room != null)
        {
            var panel = new StackPanel { Margin = new Thickness(8) };
            panel.Children.Add(Text(RoomStatus(), 13, Teal));
            if (roomAddress != null) panel.Children.Add(Text(roomAddress, 11));
            foreach (var member in roomMembers.Values)
                panel.Children.Add(Text($"{Mp.Str(member, "clientName")} · {Mp.Str(member, "role")}", 11));
            panel.Children.Add(Text("Room transmitters", 12, Teal));
            var stations = new StackPanel();
            foreach (var tx in roomTransmitters.Values.OrderBy(row => Mp.Num(row["tx"], "carrierHz")))
            {
                string id = Mp.Str(tx, "id");
                string owner = OwnerLabel(id);
                string label = Mp.Str(tx, "label");
                var row = new DockPanel();
                if (CanEditTx(id)) row.Children.Add(Docked(Button("Remove", () => RemoveRoomTxAsync(id)), Dock.Right));
                row.Children.Add(Text($"{owner}  {label}  {Mp.Num(tx["tx"], "carrierHz") / 1e6:F4} MHz  {Mp.Str(tx["tx"], "mode")}", 11));
                stations.Children.Add(row);
            }
            panel.Children.Add(new ScrollViewer { Content = stations, MaxHeight = 300 });
            var addTx = Button("Add local TX", AddRoomTxAsync);
            addTx.IsEnabled = HasRoomTxCapacity(room);
            panel.Children.Add(addTx);
            panel.Children.Add(Button("Disconnect", () => LeaveRoomAsync("Disconnected from room")));
            ShowPanel("Multiplayer · Room", panel, 475);
            return;
        }
        var tabs = new TabControl { Margin = new Thickness(8) };
        var host = new StackPanel { Margin = new Thickness(7) };
        var hostName = RoomField(host, "Room name", "AnaLine Radio");
        var nickname = RoomField(host, "Nickname", Environment.UserName);
        var port = RoomField(host, "TCP port", Mp.Port.ToString(Invariant));
        var limit = RoomField(host, "TX slots per operator", "4");
        var secret = RoomPassword(host);
        host.Children.Add(Button("Start room", async () =>
        {
            if (!int.TryParse(port.Text, out int number) || number is < 0 or > 65535 ||
                !int.TryParse(limit.Text, out int slots) || slots is < 1 or > 16)
                throw new InvalidDataException("Choose a TCP port from 0–65535 and 1–16 TX slots per operator.");
            await EnterRoomAsync(nickname.Text, secret.Password, null, hostName.Text, number, slots);
        }));
        var join = new StackPanel { Margin = new Thickness(7) };
        var address = RoomField(join, "Server address", $"127.0.0.1:{Mp.Port}");
        var alias = RoomField(join, "Nickname", Environment.UserName);
        var password = RoomPassword(join);
        join.Children.Add(Button("Join room", () => EnterRoomAsync(alias.Text, password.Password, address.Text.Trim(), null, 0, 0)));
        tabs.Items.Add(new TabItem { Header = "Host Room", Content = host });
        tabs.Items.Add(new TabItem { Header = "Join Room", Content = join });
        ShowPanel("Multiplayer", tabs, 390);

        static TextBox RoomField(Panel parent, string label, string value)
        {
            parent.Children.Add(Text(label, 11, Muted));
            var input = new TextBox { Text = value, MaxLength = 160, Margin = new Thickness(0, 2, 0, 5) };
            System.Windows.Automation.AutomationProperties.SetName(input, label);
            parent.Children.Add(input);
            return input;
        }
        static PasswordBox RoomPassword(Panel parent)
        {
            parent.Children.Add(Text("Password", 11, Muted));
            var input = new PasswordBox { MaxLength = 128, Margin = new Thickness(0, 2, 0, 5) };
            System.Windows.Automation.AutomationProperties.SetName(input, "Password");
            parent.Children.Add(input);
            return input;
        }
    }

    private async Task EnterRoomAsync(string name, string password, string? address, string? hostName, int port, int limit)
    {
        if (session == null || room != null || audio == null) return;
        var connected = new RadioMultiplayerClient();
        try
        {
            if (address == null)
            {
                var start = new ProcessStartInfo(Path.Combine(AppContext.BaseDirectory, "AnaLineRadioServer.exe"))
                {
                    UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true
                };
                foreach (string value in new[] { "--port", port.ToString(Invariant), "--name",
                    string.IsNullOrWhiteSpace(hostName) ? "AnaLine Radio" : hostName.Trim(),
                    "--max-tx-per-client", limit.ToString(Invariant) }) start.ArgumentList.Add(value);
                start.Environment["ANALINE_RADIO_ROOM_PASSWORD"] = password;
                roomServer = Process.Start(start) ?? throw new IOException("Radio room could not start.");
                string? ready = await roomServer.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(6));
                if (ready == null || !ready.StartsWith("LISTENING ", StringComparison.Ordinal))
                    throw new IOException("Radio room could not listen. " + await roomServer.StandardError.ReadToEndAsync());
                address = "127.0.0.1:" + ready[(ready.LastIndexOf(':') + 1)..];
            }
            await connected.ConnectAsync(address, name.Trim(), password);
            bool playing = audio.IsPlaying;
            if (playing) await audio.StopAsync();
            offlineSession = session;
            offlineDirty = dirty;
            offlinePanorama = freePanorama;
            offlinePrepared = prepared.Values.ToArray();
            offlineReferences = references.Values.ToArray();
            prepared.Clear();
            references.Clear();
            room = connected;
            roomAddress = roomServer == null ? address : "LAN port " + address[(address.LastIndexOf(':') + 1)..];
            session = new RadioSession(offlineSession.Settings.DeepClone().AsObject())
            {
                Volume = offlineSession.Volume, Muted = offlineSession.Muted,
                Monitor = offlineSession.Monitor.DeepClone(), Environment = offlineSession.Environment
            };
            dirty = false;
            foreach (JsonObject member in Items(connected.Welcome["clients"])) roomMembers[Mp.Str(member, "clientId")] = member;
            foreach (JsonObject row in Items(connected.Welcome["transmitters"])) roomTransmitters[Mp.Str(row, "id")] = row;
            foreach (JsonObject row in Items(connected.Welcome["interferers"])) roomInterferers[Mp.Str(row, "id")] = row;
            int available = Math.Max(0, (int)Math.Clamp(Mp.Int(connected.Welcome["limits"], "maxTransmittersTotal"), 0, 128) - roomTransmitters.Count);
            int owned = (int)Math.Clamp(Mp.Int(connected.Welcome["limits"], "maxTransmittersPerClient"), 0, Math.Min(16, available));
            foreach (var tx in session.Transmitters.Take(owned).Select(x => x!.DeepClone().AsObject()))
            {
                string savedId = Id(tx);
                string roomId = Guid.NewGuid().ToString();
                tx["id"] = roomId;
                if (!CanEditEnvironment) tx["enabled"] = false;
                ownedTransmitters.Add(tx);
                if (roomServer != null && offlineReferences.FirstOrDefault(x => Same(x.Id, savedId)) is { } reference &&
                    File.Exists(reference.Path))
                {
                    var copy = reference with { Id = roomId };
                    prepared[roomId] = await mediaCache.PrepareAsync(copy, copy.Path);
                    references[roomId] = copy;
                }
            }
            if (!CanEditEnvironment || roomServer == null)
                ApplyRoomEnvironment(connected.Welcome["environment"] as JsonObject);
            if (roomServer == null) ReplaceRoomJammers();
            await worker!.SendAsync(new { operation = "syncClock", serverSample = connected.Sample });
            UpdateRoomMapping();
            selectedTX = 0;
            await ConfigureAsync(session, prepared.Values, false);
            BuildScene();
            await PublishRoomAsync(connected);
            await PreviewAsync();
            if (playing) audio.Start();
            roomTimer.Tick -= RoomTick;
            roomTimer.Tick += RoomTick;
            roomTimer.Start();
        }
        catch
        {
            if (room != null) await LeaveRoomAsync(null);
            else { await connected.DisposeAsync(); StopRoomServer(); }
            throw;
        }
    }

    private async Task LeaveRoomAsync(string? notice)
    {
        var current = room;
        if (current == null) return;
        roomTimer.Stop();
        bool playing = audio!.IsPlaying;
        await StopLiveAsync();
        foreach (var decoder in liveDecoders.Values) decoder.Dispose();
        liveDecoders.Clear();
        localFrames.Clear();
        room = null;
        roomAddress = null;
        await current.DisposeAsync();
        StopRoomServer();
        if (playing) await audio.StopAsync();
        foreach (var item in prepared.Values.Concat(downloaded.Values.Select(x => x.File))) mediaCache.Release(item);
        prepared.Clear();
        references.Clear();
        foreach (var item in offlinePrepared) prepared[item.Id] = item;
        foreach (var item in offlineReferences) references[item.Id] = item;
        offlinePrepared = [];
        offlineReferences = [];
        roomTransmitters.Clear(); roomMembers.Clear(); roomInterferers.Clear(); roomLive.Clear();
        published.Clear(); uploaded.Clear(); downloaded.Clear(); downloading.Clear(); networkSeeks.Clear();
        ownedTransmitters.Clear(); sentJammers = null; sentEnvironment = null; interest = null;
        roomSceneChanged = false;
        session = offlineSession;
        offlineSession = null;
        audio.SetGain(session!.Volume, session.Muted);
        dirty = offlineDirty;
        freePanorama = offlinePanorama;
        selectedTX = 0;
        await worker!.SendAsync(new { operation = "syncClock", clockOffsetSamples = 0 });
        await ConfigureAsync(session!, prepared.Values, true);
        Interlocked.Exchange(ref audio.Latest, null);
        BuildScene();
        await PreviewAsync();
        if (playing) audio.Start();
        message = notice;
    }

    private void StopRoomServer()
    {
        if (roomServer == null) return;
        if (!roomServer.HasExited) roomServer.Kill();
        roomServer.Dispose();
        roomServer = null;
    }

    private bool HasRoomTxCapacity(RadioMultiplayerClient active) =>
        ownedTransmitters.Count < Math.Min(16, Mp.Int(active.Welcome["limits"], "maxTransmittersPerClient")) &&
        roomTransmitters.Count < Mp.Int(active.Welcome["limits"], "maxTransmittersTotal");

    private async Task AddRoomTxAsync()
    {
        var active = room;
        if (active == null || !HasRoomTxCapacity(active) || offlineSession?.Transmitters.FirstOrDefault() is not JsonObject template) return;
        var tx = template.DeepClone().AsObject();
        var id = Guid.NewGuid().ToString();
        tx["id"] = id;
        tx["enabled"] = false;
        ownedTransmitters.Add(tx);
        try { await PublishRoomAsync(active); }
        catch { ownedTransmitters.Remove(tx); throw; }
        UpdateRoomMapping();
        UpdateMixer();
        roomSceneChanged = true;
        MultiplayerPanel();
    }

    private async Task RemoveRoomTxAsync(string id)
    {
        var active = room;
        var tx = ownedTransmitters.FirstOrDefault(item => Same(Id(item), id));
        if (active == null || tx == null) return;
        if (Same(id, liveTx)) await StopLiveAsync();
        await active.RequestAsync("tx_remove", new() { ["id"] = id });
        ownedTransmitters.Remove(tx);
        roomTransmitters.Remove(id);
        references.Remove(id);
        uploaded.Remove(id);
        published.Remove(id);
        networkSeeks.Remove(id);
        if (prepared.Remove(id, out var file)) mediaCache.Release(file);
        UpdateRoomMapping();
        UpdateMixer();
        roomSceneChanged = true;
        MultiplayerPanel();
    }

    private async void RoomTick(object? sender, EventArgs args)
    {
        var current = room;
        if (current == null || roomBusy || busy || applying || closing) return;
        roomBusy = true;
        try
        {
            if (current.Failure != null) { await LeaveRoomAsync(current.Failure.Message); return; }
            DrainRoomUpdates(current);
            bool remapped = UpdateRoomMapping();
            if (remapped) UpdateMixer();
            if (roomSceneChanged || remapped)
            {
                roomSceneChanged = false;
                await ConfigureAsync(session!, prepared.Values, false);
                if (room != current || closing) return;
                if (!audio!.IsPlaying) await PreviewAsync();
                UpdateMixerIndicators();
                UpdatePlotMarkers();
                map.InvalidateVisual();
            }
            await ReceiveLiveAsync(current);
            await PublishRoomAsync(current);
        }
        catch (Exception error) when (room == current) { message = error.Message; }
        catch (Exception error) { Debug.WriteLine(error); }
        finally { roomBusy = false; }
    }

    private void DrainRoomUpdates(RadioMultiplayerClient current)
    {
        while (current.TryUpdate(out var envelope))
        {
            if (envelope?["payload"] is not JsonObject body) continue;
            var id = Mp.Str(body, "id");
            bool ownEcho = Mp.Str(envelope, "reqId").Length != 0;
            switch (Mp.Str(envelope, "type"))
            {
                case "tx_upsert" when body["tx"] is JsonObject && Guid.TryParse(id, out _):
                    roomTransmitters[id] = body;
                    if (!ownEcho) roomSceneChanged = true;
                    break;
                case "tx_patch" when roomTransmitters.TryGetValue(id, out var found) && body["patch"] is JsonObject patch:
                    if (Mp.Int(body, "revision") > Mp.Int(found, "revision"))
                    {
                        Mp.Merge(found, patch);
                        found["revision"] = Mp.Int(body, "revision");
                        if (!ownEcho) roomSceneChanged = true;
                    }
                    break;
                case "tx_remove":
                    roomTransmitters.Remove(id);
                    published.Remove(id);
                    roomSceneChanged = true;
                    break;
                case "env_update" when !ownEcho:
                    var oldDimension = Mp.Str(session!.Settings["propagation"], "dimension");
                    ApplyRoomEnvironment(body);
                    if (oldDimension != Mp.Str(session.Settings["propagation"], "dimension"))
                        environment.Content = BuildMap(session);
                    roomSceneChanged = true;
                    break;
                case "interferer_upsert":
                    roomInterferers[id] = body;
                    if (!ownEcho) { ReplaceRoomJammers(); UpdateMixer(); roomSceneChanged = true; }
                    break;
                case "interferer_remove":
                    roomInterferers.Remove(id);
                    if (!ownEcho) { ReplaceRoomJammers(); UpdateMixer(); roomSceneChanged = true; }
                    break;
                case "client_joined":
                    var member = body["client"] as JsonObject ?? body;
                    roomMembers[Mp.Str(member, "clientId")] = member;
                    break;
                case "client_left":
                    string clientId = Mp.Str(body, "clientId");
                    bool hostLeft = roomMembers.Remove(clientId, out var departed) && Mp.Str(departed, "role") == "host";
                    foreach (var tx in roomTransmitters.Where(p => Same(Mp.Str(p.Value, "ownerClientId"), clientId)).ToArray())
                        roomTransmitters.Remove(tx.Key);
                    foreach (var jammer in roomInterferers.Where(p => Same(Mp.Str(p.Value, "ownerClientId"), clientId)).ToArray())
                        roomInterferers.Remove(jammer.Key);
                    string promoted = Mp.Str(body, "hostClientId");
                    if (hostLeft && (roomMembers.GetValueOrDefault(promoted) ?? roomMembers.Values.FirstOrDefault()) is { } successor)
                        successor["role"] = "host";
                    if (hostLeft) environment.Content = BuildMap(session!);
                    ReplaceRoomJammers();
                    UpdateMixer();
                    roomSceneChanged = true;
                    break;
                case "error":
                    message = Mp.Str(body, "message");
                    break;
            }
        }
        foreach (var id in downloaded.Keys.Where(id => !roomTransmitters.ContainsKey(id)).ToArray())
        {
            mediaCache.Release(downloaded[id].File);
            downloaded.Remove(id);
            downloading.Remove(id);
        }
    }

    private bool UpdateRoomMapping()
    {
        if (room == null || session == null) return false;
        var localRx = Items(session.Receivers).Where(x => Mp.On(x, "enabled")).ToArray();
        var candidates = roomTransmitters.Values
            .Where(row => !Same(Mp.Str(row, "ownerClientId"), RoomClientId) && row["tx"] is JsonObject)
            .Select(row => (Descriptor: row, Tx: row["tx"]!.AsObject()))
            .OrderByDescending(x => Mp.On(x.Tx, "enabled") && localRx.Any(rx => Math.Abs(Mp.Num(rx, "tuningHz") - Mp.Num(x.Tx, "carrierHz")) <= 384_000))
            .ThenByDescending(x => Mp.On(x.Tx, "enabled"))
            .ThenByDescending(x => localRx.Select(rx =>
            {
                var dx = Mp.Num(rx, "positionKm") - Mp.Num(x.Tx, "positionKm");
                var dy = Mp.Num(rx, "positionYKm") - Mp.Num(x.Tx, "positionYKm");
                return Mp.Num(x.Tx, "powerDB") - 20 * Math.Log10(Math.Max(.25, Math.Sqrt(dx * dx + dy * dy)));
            }).DefaultIfEmpty(Mp.Num(x.Tx, "powerDB")).Max())
            .ThenBy(x => Mp.Str(x.Descriptor, "id"), StringComparer.Ordinal)
            .Take(16 - ownedTransmitters.Count).ToArray();
        var existing = Items(session.Transmitters).ToDictionary(Id, StringComparer.OrdinalIgnoreCase);
        var selected = ownedTransmitters.Concat(candidates.Select(x => x.Tx)).ToArray();
        bool changed = !Items(session.Transmitters).Select(Id).SequenceEqual(selected.Select(Id), StringComparer.OrdinalIgnoreCase)
            || candidates.Any(x => !existing.TryGetValue(Id(x.Tx), out var old) || !JsonNode.DeepEquals(old, x.Tx));
        if (changed)
        {
            session.Transmitters.Clear();
            foreach (var tx in selected) session.Transmitters.Add(tx.Parent == null ? tx : tx.DeepClone());
            selectedTX = Math.Clamp(selectedTX, 0, Math.Max(0, selected.Length - 1));
        }
        return changed;
    }

    private async Task PublishRoomAsync(RadioMultiplayerClient active)
    {
        if (Mp.Now >= nextClock)
        {
            nextClock = Mp.Now + 15_000;
            await worker!.SendAsync(new { operation = "syncClock", serverSample = active.Sample });
        }
        if (Mp.Now >= nextInterest)
        {
            nextInterest = Mp.Now + 100;
            var windows = new JsonArray(Items(session!.Receivers).Where(rx => Mp.On(rx, "enabled")).Select(rx =>
                (JsonNode)new JsonObject { ["centerHz"] = Mp.Num(rx, "tuningHz"), ["halfSpanHz"] = 384_000 }).ToArray());
            var wanted = new JsonObject { ["windows"] = windows };
            if (!JsonNode.DeepEquals(interest, wanted))
            {
                await active.NotifyAsync("rx_interest", wanted);
                interest = wanted;
            }
        }
        foreach (var tx in ownedTransmitters.ToArray())
        {
            if (room != active) return;
            string id = Id(tx);
            published.TryGetValue(id, out var previous);
            var descriptor = new JsonObject { ["id"] = id, ["label"] = "CH " + (ownedTransmitters.IndexOf(tx) + 1), ["tx"] = tx.DeepClone() };
            descriptor["source"] = await RoomSourceAsync(active, id, tx, previous);
            if (room != active) return;
            bool replace = previous == null || !JsonNode.DeepEquals(previous["tx"]?["parameters"], tx["parameters"]) ||
                !JsonNode.DeepEquals(previous["tx"]?["antenna"], tx["antenna"]) ||
                Mp.Str(previous["source"], "kind") != Mp.Str(descriptor["source"], "kind");
            if (replace) await active.RequestAsync("tx_upsert", descriptor);
            else
            {
                var priorDescriptor = previous!;
                var patch = new JsonObject();
                foreach (var key in new[] { "tx", "source" })
                {
                    var fields = Mp.Difference(priorDescriptor[key]!.AsObject(), descriptor[key]!.AsObject());
                    foreach (var prior in priorDescriptor[key]!.AsObject())
                        if (!descriptor[key]!.AsObject().ContainsKey(prior.Key)) fields[prior.Key] = null;
                    if (fields.Count > 0) patch[key] = fields;
                }
                if (!JsonNode.DeepEquals(priorDescriptor["label"], descriptor["label"]))
                    patch["label"] = descriptor["label"]?.DeepClone();
                if (patch.Count > 0) await active.RequestAsync("tx_patch", new() { ["id"] = id, ["patch"] = patch });
            }
            if (room != active) return;
            if (!JsonNode.DeepEquals(previous?["source"], descriptor["source"])) roomSceneChanged = true;
            published[id] = descriptor;
        }
        if (!CanEditEnvironment || room != active) return;
        var env = new JsonObject();
        foreach (var key in Mp.EnvironmentKeys) env[key] = session!.Settings[key]?.DeepClone();
        if (!JsonNode.DeepEquals(sentEnvironment, env))
        {
            await active.RequestAsync("env_update", env);
            if (room != active) return;
            sentEnvironment = env;
        }
        var jams = Interferers(session!).DeepClone().AsArray();
        if (JsonNode.DeepEquals(sentJammers, jams)) return;
        var old = Items(sentJammers).ToDictionary(Id, StringComparer.OrdinalIgnoreCase);
        var latest = Items(jams).ToDictionary(Id, StringComparer.OrdinalIgnoreCase);
        foreach (var row in latest)
            if (!old.TryGetValue(row.Key, out var existing) || !JsonNode.DeepEquals(existing, row.Value))
                await active.RequestAsync("interferer_upsert", new() { ["id"] = row.Key, ["interferer"] = row.Value.DeepClone() });
        foreach (var id in old.Keys.Except(latest.Keys, StringComparer.OrdinalIgnoreCase))
            await active.RequestAsync("interferer_remove", new() { ["id"] = id });
        if (room == active) sentJammers = jams;
    }

    private async Task<JsonObject> RoomSourceAsync(RadioMultiplayerClient active, string id, JsonObject tx, JsonObject? previous)
    {
        if (roomLive.TryGetValue(id, out var live)) return live.DeepClone().AsObject();
        string mode = Mp.Str(tx, "mode");
        var prior = previous?["source"] as JsonObject;
        var source = new JsonObject { ["kind"] = TextModes.Contains(mode) || mode == "SSTV" ? "text" : "tone" };
        if (references.TryGetValue(id, out var file) && (file.Kind == "sstvImage" ? mode == "SSTV" : AudioMode(mode)))
        {
            if (!uploaded.TryGetValue(id, out var asset) || asset.Reference != file)
            {
                string mime = MediaMime(file.Path);
                string hash = await active.UploadAsync(file.Path, mime);
                if (room != active) return source;
                uploaded[id] = asset = (file, hash, mime);
            }
            source["kind"] = file.Kind == "sstvImage" ? "asset_image" : "asset_audio";
            source["assetId"] = asset.Hash;
            source["mime"] = asset.Mime;
            source["loop"] = true;
            if (file.Kind == "audio") source["seekOffsetSeconds"] = networkSeeks.TryGetValue(id, out double position)
                ? position : Mp.Str(prior, "assetId") == asset.Hash ? Mp.Num(prior, "seekOffsetSeconds") : 0;
        }
        var description = prior?.DeepClone().AsObject();
        description?.Remove("startSample");
        description?.Remove("revision");
        var oldTx = previous?["tx"];
        bool newMessage = Mp.Str(source, "kind") == "text" &&
            (!JsonNode.DeepEquals(oldTx?["mode"], tx["mode"]) || !JsonNode.DeepEquals(oldTx?["parameters"], tx["parameters"])
             || !JsonNode.DeepEquals(oldTx?["morseText"], tx["morseText"])
             || !JsonNode.DeepEquals(oldTx?["wordsPerMinute"], tx["wordsPerMinute"])
             || !JsonNode.DeepEquals(oldTx?["rttyText"], tx["rttyText"]));
        bool changed = newMessage || networkSeeks.Remove(id) || !JsonNode.DeepEquals(description, source);
        source["revision"] = Mp.Int(prior, "revision") + (changed ? 1 : 0);
        source["startSample"] = changed ? active.Sample : Mp.Int(prior, "startSample");
        return source;
    }

    private IEnumerable<PreparedSource> RoomSources(IEnumerable<PreparedSource> files)
    {
        if (room == null) return files;
        var local = files.ToDictionary(x => x.Id, StringComparer.OrdinalIgnoreCase);
        var result = new List<PreparedSource>();
        foreach (var tx in Items(session!.Transmitters))
        {
            string id = Id(tx);
            bool own = CanEditTx(id);
            var source = own
                ? roomLive.GetValueOrDefault(id) ?? published.GetValueOrDefault(id)?["source"] as JsonObject
                : roomTransmitters.GetValueOrDefault(id)?["source"] as JsonObject;
            string mode = Mp.Str(tx, "mode");
            string kind = Mp.Str(source, "kind");
            long start = Mp.Int(source, "startSample");
            if (own && local.TryGetValue(id, out var file) && kind != "live_audio" &&
                (file.Kind == "sstvImage" ? mode == "SSTV" : AudioMode(mode)))
            {
                result.Add(kind is "asset_audio" or "asset_image"
                    ? file with { StartSample = start, SeekOffsetSeconds = Mp.Num(source, "seekOffsetSeconds") } : file);
            }
            else if (kind == "live_audio")
            {
                if (AudioMode(mode)) result.Add(new(id, "", "liveStream", start));
            }
            else if (kind == "text") result.Add(new(id, "", "text", start));
            else if (kind is "asset_audio" or "asset_image" && !own)
            {
                var hash = Mp.Str(source, "assetId");
                if (downloaded.TryGetValue(id, out var asset) && asset.Hash == hash)
                    result.Add(asset.File with { StartSample = start, SeekOffsetSeconds = Mp.Num(source, "seekOffsetSeconds"), Loop = Mp.On(source, "loop") });
                else
                {
                    result.Add(new(id, "", "silent"));
                    if (hash.Length == 64 && (!downloading.TryGetValue(id, out var requested) || requested != hash))
                    {
                        downloading[id] = hash;
                        _ = LoadRoomAssetAsync(room, id, hash, Mp.Str(source, "mime"), kind == "asset_image");
                    }
                }
            }
        }
        return result;
    }

    private async Task LoadRoomAssetAsync(RadioMultiplayerClient active, string id, string hash, string mime, bool image)
    {
        try
        {
            string path = await active.DownloadAsync(hash, mime);
            if (room != active) return;
            var file = await mediaCache.PrepareAsync(new(id, image ? "sstvImage" : "audio", path, "", "Room media"), path);
            if (room != active || !downloading.TryGetValue(id, out var wanted) || wanted != hash) { mediaCache.Release(file); return; }
            if (downloaded.Remove(id, out var previous)) mediaCache.Release(previous.File);
            downloaded[id] = (hash, file);
            roomSceneChanged = true;
        }
        catch (Exception error) when (room == active) { message = "Room media · " + error.Message; }
        catch (Exception error) { Debug.WriteLine(error); }
    }

    private void ApplyRoomEnvironment(JsonObject? update)
    {
        if (update == null || session == null) return;
        var allowed = new JsonObject();
        foreach (string key in Mp.EnvironmentKeys)
            if (update[key] != null) allowed[key] = update[key]!.DeepClone();
        Mp.Merge(session.Settings, allowed);
    }

    private void ReplaceRoomJammers()
    {
        var list = Interferers(session!);
        list.Clear();
        foreach (var row in roomInterferers.Values.Take(8))
            if (row["interferer"] is JsonObject item) list.Add(item.DeepClone());
        if (CanEditEnvironment) sentJammers = list.DeepClone().AsArray();
    }

    private string OwnerLabel(string id)
    {
        if (room == null) return "";
        if (CanEditTx(id)) return "[ME]";
        string owner = Mp.Str(roomTransmitters.GetValueOrDefault(id), "ownerClientId");
        return "[" + (roomMembers.TryGetValue(owner, out var player) ? Mp.Str(player, "clientName") : "Remote") + "]";
    }

    private string RoomStatus() => room == null ? "" :
        $"Online · {Mp.Str(room.Welcome, "roomName")} · {roomMembers.Count} users · RTT {room.Rtt:F0} ms";

    private static IEnumerable<JsonObject> Items(JsonNode? array) => array is JsonArray values ? values.OfType<JsonObject>() : [];
    private static bool AudioMode(string mode) => mode is "AM" or "FM" or "NBFM" or "WFM" or "USB" or "LSB" or "DSB-SC" or "VSB" or "PM" or "PWM" or "PPM";
    private static string MediaMime(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".mp3" => "audio/mpeg", ".ogg" => "audio/ogg", ".flac" => "audio/flac", ".m4a" => "audio/mp4",
        ".aac" => "audio/aac", ".wma" => "audio/x-ms-wma", ".aiff" => "audio/aiff",
        ".png" => "image/png", ".jpg" or ".jpeg" => "image/jpeg", ".bmp" => "image/bmp",
        ".webp" => "image/webp", _ => "audio/wav"
    };
}

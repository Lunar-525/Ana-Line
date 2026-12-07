using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private readonly HashSet<string> rxZoom = new(StringComparer.OrdinalIgnoreCase);
    private readonly AudioWaveform?[] waveforms = new AudioWaveform?[4];
    private readonly TextBlock?[] messageViews = new TextBlock?[4];
    private readonly TextBlock?[] rxTelemetry = new TextBlock?[4];
    private readonly ProgressBar?[] rxMeters = new ProgressBar?[4];
    private readonly Image?[] sstvViews = new Image?[4];
    private readonly Button?[] rxMonitorButtons = new Button?[4];
    private Button? transportMonitor;
    private bool freePanorama;
    private double wideZoom = 1, widePan;
    private static readonly (string Name, double Hz)[] Bands =
    [
        ("160m", 1.84e6), ("80m", 3.573e6), ("40m", 7.074e6), ("20m", 14.074e6),
        ("10m", 28.074e6), ("6m", 50.1e6), ("FM", 98.5e6), ("Default", 100e6),
        ("Airband", 121.5e6), ("2m", 145e6), ("70cm", 433.92e6), ("ISM", 915e6), ("2.4G", 2412e6)
    ];
    private static readonly HashSet<string> TextModes = ["CW", "RTTY", "PSK31", "PSK63", "PSK125", "FT8", "FT4",
        "WSPR", "JT65", "JT9", "JS8", "OLIVIA", "CONTESTIA", "MFSK16", "MT63", "HELL", "THOR", "DOMINOEX", "APRS", "POCSAG", "C4FM", "LoRa"];

    private void BuildLower(RadioSession current)
    {
        double side = current.Receivers.Count == 4 ? 0.24 : 1.0 / 3;
        work.ColumnDefinitions[0].Width = new GridLength(side, GridUnitType.Star);
        work.ColumnDefinitions[1].Width = new GridLength(1 - 2 * side, GridUnitType.Star);
        work.ColumnDefinitions[2].Width = new GridLength(side, GridUnitType.Star);
        environment.Margin = new Thickness(0, 0, 2, 0);
        panorama.Margin = new Thickness(2, 0, 0, 0);
        environment.Content = BuildMap(current);
        BuildReceiverArea(current);
        panorama.Content = null;
        wideband?.Dispose();
        panorama.Content = BuildPanorama(current);
        monitorBar.Content = BuildMonitor(current);
        SyncMonitor();
        UpdatePlotMarkers();
    }

    private void BuildReceiverArea(RadioSession current)
    {
        receivers.Content = null;
        foreach (var plot in rxPlots) plot?.Dispose();
        Array.Clear(rxPlots);
        Array.Clear(rxFrequencies);
        Array.Clear(waveforms);
        Array.Clear(messageViews);
        Array.Clear(rxTelemetry);
        Array.Clear(rxMeters);
        Array.Clear(sstvViews);
        Array.Clear(rxMonitorButtons);

        var holder = new DockPanel();
        var heading = new DockPanel { Margin = new Thickness(0, 0, 0, 4) };
        var controls = Horizontal();
        if (current.Receivers.Count > 1) controls.Children.Add(Button($"− RX{current.Receivers.Count}", () => ChangeReceiverCountAsync(false)));
        var add = Button("+ Add RX", () => ChangeReceiverCountAsync(true));
        add.IsEnabled = current.Receivers.Count < 4;
        controls.Children.Add(add);
        heading.Children.Add(Docked(controls, Dock.Right));
        heading.Children.Add(Text($"RX {current.Receivers.Count} / 4", 11));
        holder.Children.Add(Docked(heading, Dock.Top));
        var columns = current.Receivers.Count == 4 ? 2 : 1;
        var cards = new UniformGrid { Columns = columns };
        for (int index = 0; index < current.Receivers.Count; index++)
        {
            var card = BuildReceiver(current, index, current.Receivers[index]!.AsObject());
            card.Margin = new Thickness(1, 1, 1, 3);
            cards.Children.Add(card);
        }
        if (cards.Children.Count == 0)
            holder.Children.Add(Frame(Text("Click + Add RX to create a receiver", 11, Muted), new Thickness(6)));
        else holder.Children.Add(cards);
        receivers.Content = holder;
    }

    private Border BuildReceiver(RadioSession current, int index, JsonObject rx)
    {
        var panel = new DockPanel();
        var header = Horizontal();
        header.Margin = new Thickness(0, 0, 0, 4);
        var name = Text($"RX{index + 1}", 10, Amber);
        name.Margin = new Thickness(0, 0, 4, 0);
        header.Children.Add(name);
        var mode = Mode(rx, () => { BuildReceiverArea(current); SyncMonitor(); Changed(); });
        mode.MinWidth = 38;
        header.Children.Add(mode);
        var frequency = rxFrequencies[index] = Number(rx, "tuningHz", 1.8, 3000, 1e6, 4, $"RX {index + 1} VFO MHz");
        frequency.Width = 72;
        frequency.PreviewMouseWheel += (_, args) =>
        {
            SetFrequency(rx, "tuningHz", frequency, rx["tuningHz"]!.GetValue<double>() + Math.Sign(args.Delta) * 100);
            args.Handled = true;
        };
        header.Children.Add(frequency);
        header.Children.Add(ActionMenu("⌄", ReceiverPresets(current, rx, frequency)));
        var mon = rxMonitorButtons[index] = new Button { FontSize = 9, Padding = new Thickness(3, 1, 3, 1) };
        AutomationProperties.SetName(mon, $"Monitor RX {index + 1}");
        mon.Click += (_, _) =>
        {
            string? selected = current.Monitor["single"]?["_0"]?.GetValue<string>();
            if (selected == null && current.Monitor["single"] != null && current.Receivers.Count > 0)
                selected = Id(current.Receivers[0]!);
            current.Monitor = current.Receivers.Count > 1 && Same(Id(rx), selected)
                ? RadioSession.All() : RadioSession.Single(Id(rx));
            SyncMonitor(); Changed();
        };
        header.Children.Add(mon);
        var ant = new Button { Content = "ANT", FontSize = 8, Padding = new Thickness(3, 0, 3, 0) };
        ant.Click += (_, _) => EditAntenna(rx, $"RX {index + 1}");
        header.Children.Add(ant);
        var details = new Button { Content = "⚙", Padding = new Thickness(3, 0, 3, 0) };
        AutomationProperties.SetName(details, $"RX {index + 1} Parameters");
        details.Click += (_, _) => ShowReceiverSettings(index, rx);
        header.Children.Add(details);
        var power = Power(rx, $"Power RX {index + 1}");
        power.FontSize = 9;
        power.Padding = new Thickness(3, 0, 3, 0);
        header.Children.Add(power);
        panel.Children.Add(Docked(header, Dock.Top));

        var footer = new DockPanel { Margin = new Thickness(0, 4, 0, 0) };
        var rf = rxTelemetry[index] = Text("RF —", 10, Muted);
        rf.Width = 71;
        footer.Children.Add(Docked(rf, Dock.Left));
        var meter = rxMeters[index] = new ProgressBar { Minimum = -90, Maximum = 0, Value = -90, Height = 6, Foreground = Teal };
        footer.Children.Add(meter);
        panel.Children.Add(Docked(footer, Dock.Bottom));

        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { MinWidth = 65, Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(5) });
        body.ColumnDefinitions.Add(new ColumnDefinition { MinWidth = 65, Width = new GridLength(1, GridUnitType.Star) });
        var left = new DockPanel();
        var modeName = rx["mode"]!.GetValue<string>();
        bool imageMode = modeName == "SSTV";
        bool isText = TextModes.Contains(modeName.ToUpperInvariant());
        var modeHeader = Text(imageMode ? "SSTV IMAGE" : isText ? "MESSAGE HISTORY" : "AUDIO WAVEFORM", 9, Teal);
        modeHeader.Margin = new Thickness(3, 2, 3, 2);
        left.Children.Add(Docked(modeHeader, Dock.Top));
        if (imageMode || isText || modeName == "WFM")
        {
            var live = messageViews[index] = Text(isText ? "Waiting for messages…" : String.Empty, 10, Muted);
            live.TextWrapping = TextWrapping.Wrap;
            live.Margin = new Thickness(3);
            if (isText) left.Children.Add(new ScrollViewer { Content = live, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            else left.Children.Add(Docked(live, Dock.Bottom));
        }
        if (imageMode) left.Children.Add(sstvViews[index] = new Image { Stretch = System.Windows.Media.Stretch.Uniform });
        else if (!isText) left.Children.Add(waveforms[index] = new AudioWaveform());
        body.Children.Add(Frame(left, new Thickness(0)));
        var divider = new GridSplitter { Width = 5, Background = Edge, HorizontalAlignment = HorizontalAlignment.Stretch };
        Grid.SetColumn(divider, 1);
        body.Children.Add(divider);
        var right = new DockPanel();
        var display = rxPlots[index] = new WaterfallHost(index);
        display.FrequencyPicked += hz => { if (!busy) SetFrequency(rx, "tuningHz", frequency, hz); };
        var tools = Horizontal();
        tools.Children.Add(Text("SPECTRUM", 9, Muted));
        var zoom = new ToggleButton { Content = "BW Zoom", IsChecked = rxZoom.Contains(Id(rx)), FontSize = 9 };
        zoom.Click += (_, _) =>
        {
            if (zoom.IsChecked == true) rxZoom.Add(Id(rx)); else rxZoom.Remove(Id(rx));
            QueueEdit();
        };
        tools.Children.Add(zoom);
        right.Children.Add(Docked(tools, Dock.Top));
        right.Children.Add(display);
        Grid.SetColumn(right, 2);
        body.Children.Add(right);
        panel.Children.Add(body);
        return Frame(panel, new Thickness(4));
    }

    private IEnumerable<(string label, Action run)> ReceiverPresets(RadioSession current, JsonObject rx, TextBox frequency)
    {
        foreach (var (label, hz) in Bands)
            yield return ($"{label} · {hz / 1e6:F3} MHz", () => SetFrequency(rx, "tuningHz", frequency, hz));
        var soloed = current.Soloed;
        for (int i = 0; i < current.Transmitters.Count; i++)
        {
            var tx = current.Transmitters[i]!;
            if (!OnAir(tx, soloed)) continue;
            var channel = i + 1;
            yield return ($"Sync CH {channel:00} · {tx["mode"]!.GetValue<string>()}", () =>
            {
                rx["mode"] = tx["mode"]!.GetValue<string>();
                SetFrequency(rx, "tuningHz", frequency, tx["carrierHz"]!.GetValue<double>());
                BuildReceiverArea(current);
                SyncMonitor();
            });
        }
    }

    private UIElement BuildPanorama(RadioSession current)
    {
        var panel = new DockPanel();
        var head = new DockPanel { Margin = new Thickness(0, 0, 0, 4) };
        var controls = Horizontal();
        string[] choices = current.Receivers.Select((_, index) => $"RX {index + 1}").Append("Free").ToArray();
        observedRX = Math.Max(0, current.Receivers.ToList().FindIndex(rx => Same(Id(rx!), current.Environment)));
        freePanorama = current.Receivers.Count == 0 || freePanorama;
        string selected = freePanorama ? "Free" : choices[observedRX];
        controls.Children.Add(Choice(choices, selected, choice =>
        {
            freePanorama = choice == "Free";
            if (freePanorama) Probe(current)["enabled"] = true;
            else
            {
                observedRX = Array.IndexOf(choices, choice);
                current.Environment = Id(current.Receivers[observedRX]!);
            }
            wideband?.Clear();
            Changed();
        }));
        controls.Children.Add(Choice(["×1", "×2", "×4", "×8"], $"×{wideZoom:0}", value =>
        {
            wideZoom = double.Parse(value[1..], Invariant);
            wideband?.Viewport(wideZoom, widePan);
        }));
        controls.Children.Add(ActionMenu("Probe", [("Free RF probe", () => EditProbe(current))]));
        head.Children.Add(Docked(controls, Dock.Right));
        head.Children.Add(Text("RF ENVIRONMENT", 10, Ink));
        panel.Children.Add(Docked(head, Dock.Top));

        var viewport = new DockPanel { Margin = new Thickness(0, 4, 0, 0) };
        var hint = Text("Pan", 9, Muted);
        hint.Margin = new Thickness(4, 0, 5, 0);
        viewport.Children.Add(Docked(hint, Dock.Left));
        var recenter = new Button { Content = "Center", Padding = new Thickness(4, 0, 4, 0) };
        viewport.Children.Add(Docked(recenter, Dock.Right));
        var pan = new Slider { Minimum = -1, Maximum = 1, Value = widePan, SmallChange = .05, Height = 18 };
        AutomationProperties.SetName(pan, "RF panorama viewport pan");
        pan.ValueChanged += (_, args) => { widePan = args.NewValue; wideband?.Viewport(wideZoom, widePan); };
        recenter.Click += (_, _) => pan.Value = 0;
        viewport.Children.Add(pan);
        panel.Children.Add(Docked(viewport, Dock.Bottom));

        var plot = wideband = new WaterfallHost(4);
        plot.Loaded += (_, _) => { plot.Viewport(wideZoom, widePan); UpdatePlotMarkers(); };
        plot.FrequencyPicked += hz =>
        {
            if (busy) return;
            if (freePanorama)
            {
                Probe(current)["centerHz"] = Math.Clamp(hz, 1.8e6, 3e9);
                Changed();
            }
            else if (observedRX < current.Receivers.Count && rxFrequencies[observedRX] is { } frequency)
                SetFrequency(current.Receivers[observedRX]!.AsObject(), "tuningHz", frequency, hz);
        };
        panel.Children.Add(plot);
        return Frame(panel, new Thickness(4));
    }

    private void UpdatePlotMarkers()
    {
        if (session == null || wideband == null) return;
        var markers = new List<WaterfallHost.Marker>(24);
        var soloed = session.Soloed;
        for (int i = 0; i < session.Transmitters.Count; i++)
        {
            var tx = session.Transmitters[i]!;
            if (OnAir(tx, soloed)) markers.Add(new(tx["carrierHz"]!.GetValue<double>(), StationColors[i], i + 1));
        }
        var jams = Interferers(session);
        for (int i = 0; i < jams.Count; i++)
        {
            var jam = jams[i]!;
            if (jam["enabled"]!.GetValue<bool>()) markers.Add(new(jam["carrierHz"]!.GetValue<double>(), JamColors[i], -i - 1));
        }
        wideband.Markers(markers.ToArray());
    }

    private static JsonObject Probe(RadioSession current) => current.Settings["panoramaProbe"]!.AsObject();

    private UIElement BuildMonitor(RadioSession current)
    {
        var row = Horizontal();
        row.Margin = new Thickness(4, 0, 0, 0);
        var commands = current.Receivers.Select((node, index) =>
            ($"RX {index + 1}", (Action)(() =>
            {
                current.Monitor = RadioSession.Single(Id(node!)); SyncMonitor(); Changed();
            }))).ToList();
        commands.Add(("Listen to All", () => { current.Monitor = RadioSession.All(); SyncMonitor(); Changed(); }));
        row.Children.Add(transportMonitor = ActionMenu("Listen", commands));
        transportMonitor.MinWidth = 76;
        var mute = new ToggleButton { Content = "Mute", IsChecked = current.Muted };
        mute.Click += (_, _) => { current.Muted = mute.IsChecked == true; ChangeGain(); };
        row.Children.Add(mute);
        var volume = new Slider { Minimum = 0, Maximum = 1, Width = 95, Value = current.Volume, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(volume, "Monitor volume");
        volume.ValueChanged += (_, args) => { current.Volume = (float)args.NewValue; ChangeGain(); };
        row.Children.Add(volume);
        return row;
    }

    private void SyncMonitor()
    {
        if (session == null) return;
        var current = session;
        bool all = current.Monitor["all"] != null;
        string? selected = current.Monitor["single"]?["_0"]?.GetValue<string>();
        int index = Math.Max(0, current.Receivers.ToList().FindIndex(rx => Same(Id(rx!), selected)));
        if (transportMonitor != null)
            transportMonitor.Content = current.Receivers.Count == 0 ? "Listen —" : all ? "Listen · All" : $"Listen · RX {index + 1}";
        for (int i = 0; i < rxMonitorButtons.Length; i++)
        {
            if (rxMonitorButtons[i] is not { } button) continue;
            button.Content = all ? "ALL" : i == index ? "● MON" : "MON";
            button.BorderBrush = all || i == index ? Teal : Edge;
        }
    }
}

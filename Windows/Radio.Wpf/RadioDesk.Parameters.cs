using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private bool autoFit = true;

    private Border BuildMap(RadioSession current)
    {
        var panel = new DockPanel();
        var header = new DockPanel { Margin = new Thickness(0, 0, 0, 4) };
        var options = Horizontal();
        var fit = Choice(["Auto", "±10 km"], autoFit ? "Auto" : "±10 km", choice =>
        { autoFit = choice == "Auto"; map.AutoFit = autoFit; map.InvalidateVisual(); });
        options.Children.Add(fit);
        var propagation = current.Settings["propagation"]!.AsObject();
        var dimension = Choice(["1D", "2D"], propagation["dimension"]!.GetValue<string>(),
            choice => { propagation["dimension"] = choice; Changed(); });
        dimension.IsEnabled = CanEditEnvironment;
        options.Children.Add(dimension);
        options.Children.Add(Button("Weather", () => { ShowWeather(); return Task.CompletedTask; }));
        header.Children.Add(Docked(options, Dock.Right));
        header.Children.Add(Text("PROPAGATION", 10));
        panel.Children.Add(Docked(header, Dock.Top));
        var note = Text("Drag stations to change their positions", 9, Muted);
        note.Margin = new Thickness(2, 4, 2, 0);
        panel.Children.Add(Docked(note, Dock.Bottom));
        map = new PropagationMap
        {
            Scene = current, AutoFit = autoFit, TxColor = i => ChannelBrush(StationColors[i]), JamColor = i => ChannelBrush(JamColors[i]),
            CanDrag = CanMoveStation
        };
        map.StationMoved += Changed;
        panel.Children.Add(map);
        return Frame(panel, new Thickness(4));
    }

    private void ShowWeather()
    {
        if (session == null) return;
        var settings = session.Settings;
        var prop = settings["propagation"]!.AsObject();
        var weather = prop["weather"]!.AsObject();
        var tabs = new TabControl { Margin = new Thickness(6), Background = Panel, Foreground = Ink };
        var channel = new StackPanel { Margin = new Thickness(8) };
        Field(channel, settings, "noiseDB", "Noise floor · dB", -120, -20);
        Field(channel, settings, "echoGain", "Extra echo gain", 0, .8);
        Field(channel, settings, "echoDelayMicroseconds", "Extra echo delay · µs", 0, 1000);
        Field(channel, prop, "groundReflection", "Ground reflection", 0, .85);
        Field(channel, prop, "surfaceRoughnessM", "Ground roughness · m", 0, 2);
        tabs.Items.Add(new TabItem { Header = "Channel", Content = channel });
        var terrain = new StackPanel { Margin = new Thickness(8) };
        terrain.Children.Add(Check(prop, "ridgeEnabled", "Terrain ridge"));
        Field(terrain, prop, "ridgePositionXKm", "Ridge X · km", -10, 10);
        Field(terrain, prop, "ridgePositionYKm", "Ridge Y · km", -10, 10);
        Field(terrain, prop, "ridgeHeightM", "Ridge height · m", 0, 600);
        Field(terrain, prop, "ridgeRadiusKm", "Ridge radius · km", .2, 8);
        Field(terrain, prop, "refractionK", "Effective earth radius k", .65, 4);
        tabs.Items.Add(new TabItem { Header = "Terrain", Content = terrain });
        var atmosphere = new StackPanel { Margin = new Thickness(8) };
        atmosphere.Children.Add(Check(weather, "enabled", "Weather enabled"));
        Field(atmosphere, weather, "rainMMHour", "Rain · mm/h", 0, 120);
        Field(atmosphere, weather, "snowMMHour", "Snow · mm/h", 0, 20);
        Field(atmosphere, weather, "fogGramsM3", "Fog · g/m³", 0, .5);
        Field(atmosphere, weather, "humidityPercent", "Humidity · %", 0, 100);
        Field(atmosphere, weather, "temperatureC", "Temperature · °C", -30, 50);
        Field(atmosphere, weather, "lightning", "Lightning intensity", 0, 1);
        Field(atmosphere, weather, "lightningRatePerMinute", "Lightning · strikes/min", 0, 120);
        Field(atmosphere, weather, "ionization", "Ionospheric activity", 0, 1);
        Field(atmosphere, weather, "clutter", "Clutter", 0, 1);
        Field(atmosphere, weather, "sunlight", "Sunlight", 0, 1);
        tabs.Items.Add(new TabItem { Header = "Weather", Content = atmosphere });
        channel.IsEnabled = terrain.IsEnabled = atmosphere.IsEnabled = CanEditEnvironment;
        ShowPanel("Channel & Weather", tabs, 365);
    }

    private void EditProbe(RadioSession current)
    {
        var fields = new StackPanel { Margin = new Thickness(8) };
        var probe = Probe(current);
        Field(fields, probe, "centerHz", "Center · MHz", 1.8, 3000, 1e6, 4);
        Field(fields, probe, "positionKm", "Position X · km", -10, 10);
        Field(fields, probe, "positionYKm", "Position Y · km", -10, 10);
        Field(fields, probe, "heightM", "Height · m", 2, 300);
        Field(fields, probe, "gainDB", "Probe gain · dB", -24, 24);
        fields.Children.Add(Button("Observe this probe", () =>
        {
            probe["enabled"] = true;
            freePanorama = true;
            panorama.Content = null;
            wideband?.Dispose();
            panorama.Content = BuildPanorama(current);
            Changed();
            return Task.CompletedTask;
        }));
        ShowPanel("Free RF probe", fields, 330);
    }

    private void ShowReceiverSettings(int index, JsonObject rx)
    {
        var fields = new StackPanel { Margin = new Thickness(8) };
        Field(fields, rx, "gainDB", "RF gain · dB", -24, 24);
        Field(fields, rx, "positionKm", "Position X · km", -10, 10);
        Field(fields, rx, "positionYKm", "Position Y · km", -10, 10);
        Field(fields, rx, "heightM", "Height · m", 2, 150);
        fields.Children.Add(Check(rx, "overloadEnabled", "Front-end overload"));
        fields.Children.Add(Button("Demodulator parameters…", () => { EditModeParameters(rx, $"RX {index + 1}"); return Task.CompletedTask; }));
        fields.Children.Add(Button("Decoder telemetry…", () => { ShowTelemetry(index); return Task.CompletedTask; }));
        ShowPanel($"RX {index + 1} · Front end & position", fields, 330);
    }

    private void EditAntenna(JsonObject station, string name)
    {
        if (antennaTemplates.Length == 0) return;
        var fields = new StackPanel { Margin = new Thickness(8) };
        var antenna = station["antenna"] as JsonObject ?? antennaTemplates[0].DeepClone().AsObject();
        if (station["antenna"] == null) station["antenna"] = antenna;
        string current = antenna["type"]!.GetValue<string>();
        fields.Children.Add(Choice(antennaTemplates.Select(preset => preset["type"]!.GetValue<string>()), current, selected =>
        {
            var preset = antennaTemplates.First(item => item["type"]!.GetValue<string>() == selected);
            station["antenna"] = preset.DeepClone();
            Changed();
            EditAntenna(station, name);
        }));
        Field(fields, antenna, "azimuthDegrees", "Azimuth · °", 0, 360);
        Field(fields, antenna, "elevationDegrees", "Elevation · °", -90, 90);
        Field(fields, antenna, "peakGainDBi", "Peak gain · dBi", -30, 50);
        Field(fields, antenna, "feedLossDB", "Feed loss · dB", 0, 80);
        Field(fields, antenna, "horizontalBeamwidthDegrees", "Horizontal beamwidth · °", 1, 180);
        Field(fields, antenna, "verticalBeamwidthDegrees", "Vertical beamwidth · °", 1, 180);
        ShowPanel($"{name} · Antenna", fields, 350);
    }

    private void Field(StackPanel panel, JsonObject node, string key, string label,
        double min, double max, double scale = 1, int precision = 2)
    {
        var row = new DockPanel { Margin = new Thickness(0, 1, 0, 4) };
        var input = Number(node, key, min, max, scale, precision, label);
        input.Width = 86;
        row.Children.Add(Docked(input, Dock.Right));
        row.Children.Add(Text(label, 11, Muted));
        panel.Children.Add(row);
    }

    private ToggleButton Check(JsonObject node, string key, string label)
    {
        var control = new ToggleButton { Content = label, IsChecked = node[key]?.GetValue<bool>() == true };
        control.Click += (_, _) => { node[key] = control.IsChecked == true; Changed(); };
        return control;
    }
}

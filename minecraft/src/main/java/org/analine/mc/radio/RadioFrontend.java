package org.analine.mc.radio;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.io.IOException;
import java.util.List;
import java.util.Map;
import org.analine.bridge.DeviceTelemetry;
import org.analine.mc.BridgeRuntime;
import org.analine.mc.radio.pack.RadioPackEntry;
import org.analine.mc.radio.pack.RadioPackRegistry;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;
import java.util.function.Function;
import net.minecraft.client.Minecraft;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.resources.ResourceLocation;

/** Client entry point. Factories receive a detached edit buffer and a position-bound submit callback. */
public final class RadioFrontend {
    public record Panel(String title, int background, int accent, int frequency,
                        boolean showWaterfall, boolean showSMeter, boolean showAdvancedLua) {
        public Panel(String title, int background, int accent, int frequency) {
            this(title, background, accent, frequency, true, true, true);
        }
    }
    public record Session(BlockPos pos, RadioDeviceData initial, Panel panel,
                          Consumer<RadioDeviceData> submit, boolean preview) {
        public DeviceTelemetry telemetry() {
            return preview ? null : BridgeRuntime.latestTelemetry(initial.deviceId());
        }

        public List<int[]> waterfall() {
            return preview ? List.of() : BridgeRuntime.waterfallHistory(initial.deviceId());
        }

        public void monitor(boolean enabled) {
            if (!preview && !initial.isTransmitter()) {
                BridgeRuntime.setMonitoringRx(enabled ? initial.deviceId() : null);
            }
        }

        public void microphone(boolean enabled) {
            if (preview || !initial.isTransmitter()) return;
            if (enabled) BridgeRuntime.startVoiceCapture(initial.deviceId());
            else BridgeRuntime.stopVoiceCapture();
        }

        public org.analine.bridge.BridgeState hostState() {
            return preview ? org.analine.bridge.BridgeState.DISCONNECTED : BridgeRuntime.bridgeState();
        }

        public String hostError() {
            return preview ? "Bridge disabled" : BridgeRuntime.bridgeError();
        }

        public boolean deviceOnline() {
            return !preview && BridgeRuntime.isDeviceOnline(initial.deviceId());
        }

        public RadioDeviceData liveBlockState() {
            var level = Minecraft.getInstance().level;
            if (level != null && level.getBlockEntity(pos) instanceof RadioBlockEntity be
                    && be.data().deviceId().equals(initial.deviceId())) {
                return be.data().copy();
            }
            return null;
        }
    }

    private static final Map<String, Function<Session, Screen>> FACTORIES = new ConcurrentHashMap<>();

    private RadioFrontend() {}

    public static void register(String id, Function<Session, Screen> factory) {
        if (!id.matches("[a-z0-9_.-]+:[a-z0-9_./-]+") || id.equals("analine:default")
                || FACTORIES.putIfAbsent(id, factory) != null) {
            throw new IllegalArgumentException("Invalid or duplicate radio frontend: " + id);
        }
    }

    static Screen create(BlockPos pos, RadioDeviceData initial, boolean preview, Consumer<RadioDeviceData> submit) {
        boolean tx = initial.isTransmitter();
        boolean trx = initial.isTrx();
        String defaultTitle = trx ? "REPEATER" : (tx ? "CREATIVE TX" : "CREATIVE RX");
        int defaultAccent = trx ? 0xFFA78BFA : (tx ? 0xFFFF9A2E : 0xFF39D3FF);
        Panel panel = new Panel(defaultTitle, 0xF014171C, defaultAccent, 0xFF8BE9FD, true, true, trx);
        String factory = "analine:default";
        RadioPackEntry packEntry = RadioPackRegistry.get(initial.kind());
        if (packEntry == null && !initial.kind().contains(":")) {
            packEntry = RadioPackRegistry.get("analine:" + initial.kind());
        }
        if (packEntry != null) {
            panel = new Panel(packEntry.panelTitle(), packEntry.panelBackground(),
                    packEntry.panelAccent(), packEntry.panelFrequencyColor(),
                    packEntry.showWaterfall(), packEntry.showSMeter(), packEntry.showAdvancedLua());
            if (packEntry.panelScreen() != null && !packEntry.panelScreen().isBlank()) {
                factory = packEntry.panelScreen();
            }
        }
        var block = trx ? RadioBlocks.REPEATER_BLOCK : (tx ? RadioBlocks.CREATIVE_TX_BLOCK : RadioBlocks.CREATIVE_RX_BLOCK);
        // Pack kinds are namespace:path, whereas built-in kinds have no namespace.
        var base = BuiltInRegistries.BLOCK.getKey(block);
        var id = initial.kind().contains(":") ? ResourceLocation.tryParse(initial.kind()) : base.withPath(initial.kind());
        if (id == null) id = base;
        var path = id.withPath("radio/" + id.getPath() + ".json");
        var resource = Minecraft.getInstance().getResourceManager().getResource(path);
        if (resource.isPresent()) {
            try (var reader = resource.get().openAsReader()) {
                JsonObject json = JsonParser.parseReader(reader).getAsJsonObject();
                String title = json.has("title") ? json.get("title").getAsString() : panel.title();
                if (title.length() > 32) throw new IllegalArgumentException("Title too long");
                panel = new Panel(title, color(json, "background", panel.background()),
                        color(json, "accent", panel.accent()), color(json, "frequency", panel.frequency()),
                        json.has("show_waterfall") ? json.get("show_waterfall").getAsBoolean() : panel.showWaterfall(),
                        json.has("show_s_meter") ? json.get("show_s_meter").getAsBoolean() : panel.showSMeter(),
                        json.has("show_advanced_lua") ? json.get("show_advanced_lua").getAsBoolean() : panel.showAdvancedLua());
                if (json.has("screen")) factory = json.get("screen").getAsString();
            } catch (IOException | RuntimeException e) {
                System.getLogger("analine").log(System.Logger.Level.WARNING, "Invalid " + path, e);
            }
        }
        return FACTORIES.getOrDefault(factory, RadioDeviceScreen::new)
                .apply(new Session(pos, initial, panel, submit, preview));
    }

    private static int color(JsonObject json, String key, int fallback) {
        if (!json.has(key)) return fallback;
        String hex = json.get(key).getAsString();
        if (!hex.matches("#[a-fA-F0-9]{8}")) throw new IllegalArgumentException(key);
        return Integer.parseUnsignedInt(hex.substring(1), 16);
    }
}

package org.analine.mc;

import java.io.IOException;
import java.net.URI;
import java.time.Duration;
import java.util.List;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.components.EditBox;
import net.minecraft.client.gui.components.Renderable;
import net.minecraft.client.gui.components.events.GuiEventListener;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;
import org.analine.bridge.AnaLineBridgeClient;
import org.analine.bridge.BridgeVoiceAudio;

public final class HostConfigScreen extends Screen {
    private final Screen parent;
    private EditBox address;
    private List<String> inputDevices;
    private List<String> outputDevices;
    private String selectedInput;
    private String selectedOutput;
    private int selectedBufferMs;
    private volatile String status = "";
    private volatile int statusColor = 0xFF8BE9FD;

    public HostConfigScreen(Screen parent) {
        super(Component.literal("ANA-LINE • Host & Audio"));
        this.parent = parent;
        String[] savedAudio = HostSettings.readAudioDevices();
        this.selectedInput = savedAudio[0];
        this.selectedOutput = savedAudio[1];
        this.selectedBufferMs = HostSettings.readAudioBufferMs();
    }

    @Override
    protected void init() {
        clearWidgets();
        int w = Math.min(width - 20, 340);
        int x = (width - w) / 2;
        int y = height / 2;
        String value = address == null ? HostSettings.read() : address.getValue();

        address = addRenderableWidget(new EditBox(font, x, y - 54, w - 66, 20, Component.literal("Host URL")));
        address.setMaxLength(512);
        address.setValue(value);
        setInitialFocus(address);

        addRenderableWidget(Button.builder(Component.literal("Test"), b -> testConnection())
                .bounds(x + w - 62, y - 54, 62, 20).build());

        if (inputDevices == null) inputDevices = BridgeVoiceAudio.listInputDevices();
        if (outputDevices == null) outputDevices = BridgeVoiceAudio.listOutputDevices();

        addRenderableWidget(Button.builder(Component.literal("Mic: " + trimName(selectedInput)), b -> {
            selectedInput = cycle(inputDevices, selectedInput);
            init();
        }).bounds(x, y - 10, w, 20).build());

        addRenderableWidget(Button.builder(Component.literal("Out: " + trimName(selectedOutput)), b -> {
            selectedOutput = cycle(outputDevices, selectedOutput);
            init();
        }).bounds(x, y + 14, w, 20).build());

        addRenderableWidget(Button.builder(Component.literal("Audio Buffer: " + selectedBufferMs + " ms (" + (selectedBufferMs * 48) + " smp)"), b -> {
            selectedBufferMs = nextBufferPreset(selectedBufferMs);
            init();
        }).bounds(x, y + 38, w, 20).build());

        int size = (w - 8) / 3;
        addRenderableWidget(Button.builder(Component.translatable("gui.done"), b -> save())
                .bounds(x, y + 66, size, 20).build());
        addRenderableWidget(Button.builder(Component.translatable("controls.reset"), b -> {
            address.setValue(HostSettings.DEFAULT);
            selectedInput = BridgeVoiceAudio.DEFAULT_DEVICE;
            selectedOutput = BridgeVoiceAudio.DEFAULT_DEVICE;
            selectedBufferMs = HostSettings.DEFAULT_BUFFER_MS;
            status = "Reset to defaults (click Done to save)";
            statusColor = 0xFF8BE9FD;
            init();
        }).bounds(x + size + 4, y + 66, size, 20).build());
        addRenderableWidget(Button.builder(Component.translatable("gui.cancel"), b -> onClose())
                .bounds(x + 2 * size + 8, y + 66, size, 20).build());
    }

    private void testConnection() {
        String url;
        try {
            url = HostSettings.validate(address.getValue());
        } catch (IllegalArgumentException e) {
            status = "Invalid URL: use ws:// or wss://";
            statusColor = 0xFFFF6B6B;
            return;
        }
        status = "Testing " + url + "...";
        statusColor = 0xFFFFD166;
        long startMs = System.currentTimeMillis();
        AnaLineBridgeClient.probe(URI.create(url), "", Duration.ofSeconds(3)).whenComplete((welcome, err) -> {
            if (err != null) {
                Throwable root = err;
                while (root.getCause() != null) root = root.getCause();
                String msg = root.getMessage();
                status = "Failed: " + (msg == null || msg.isBlank() ? root.getClass().getSimpleName() : msg);
                statusColor = 0xFFFF6B6B;
            } else {
                long rtt = Math.max(0L, System.currentTimeMillis() - startMs);
                status = "Connected • Bridge v" + welcome.serverVersion() + " (" + rtt + " ms)";
                statusColor = 0xFF50FA7B;
            }
        });
    }

    private void save() {
        try {
            HostSettings.save(address.getValue());
            HostSettings.saveAudioSettings(selectedInput, selectedOutput, selectedBufferMs);
            BridgeRuntime.applyAudioSettings(selectedInput, selectedOutput, selectedBufferMs);
            onClose();
        } catch (IllegalArgumentException e) {
            status = "Use ws:// or wss:// without credentials, query or #";
            statusColor = 0xFFFF6B6B;
        } catch (IOException e) {
            status = "Cannot write config/analine-host.txt";
            statusColor = 0xFFFF6B6B;
        }
    }

    @Override
    public void onClose() {
        minecraft.setScreen(parent);
    }

    @Override
    public void render(GuiGraphics g, int mx, int my, float dt) {
        g.fill(0, 0, width, height, 0xE010161F);
        int y = height / 2;
        g.drawCenteredString(font, title, width / 2, y - 76, 0xFFFFFFFF);
        String hint = BridgeRuntime.urlOverride() == null
                ? "Singleplayer / LAN Host URL • Saved on Done"
                : "Host overridden by JVM or environment";
        String msg = status.isEmpty() ? hint : status;
        if (msg.length() > 64) msg = msg.substring(0, 61) + "...";
        g.drawCenteredString(font, msg, width / 2, y - 28, status.isEmpty() ? 0xFF8BE9FD : statusColor);

        for (GuiEventListener child : this.children()) {
            if (child instanceof Renderable renderable) {
                renderable.render(g, mx, my, dt);
            }
        }
    }

    private static String cycle(List<String> list, String current) {
        if (list == null || list.isEmpty()) return BridgeVoiceAudio.DEFAULT_DEVICE;
        int idx = list.indexOf(current);
        return list.get((idx + 1) % list.size());
    }

    private static int nextBufferPreset(int current) {
        int[] presets = HostSettings.BUFFER_PRESETS_MS;
        for (int i = 0; i < presets.length; i++) {
            if (presets[i] == current) {
                return presets[(i + 1) % presets.length];
            }
        }
        return HostSettings.DEFAULT_BUFFER_MS;
    }

    private static String trimName(String name) {
        if (name == null || name.isBlank()) return BridgeVoiceAudio.DEFAULT_DEVICE;
        return name.length() > 32 ? name.substring(0, 29) + "..." : name;
    }
}

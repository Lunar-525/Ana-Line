package org.analine.mc.radio;

import java.util.List;
import java.util.Locale;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.components.Renderable;
import net.minecraft.client.gui.components.events.GuiEventListener;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;
import org.analine.bridge.BridgeState;
import org.analine.bridge.DeviceTelemetry;

/**
 * Interactive Creative TX / Creative RX radio control screen with frequency tuning,
 * arbitrary power/gain, arbitrary modulation/demodulation mode, antenna configuration,
 * PTT (button + 'V' hotkey), S-meter, and live 64x48 waterfall display.
 */
public final class RadioDeviceScreen extends Screen {
    private static final int KEY_V = 86;
    private static final int PANEL_W = 400;
    private static final int PANEL_H = 236;

    private final RadioFrontend.Session session;
    private final RadioDeviceData data;
    private boolean monitorAudio;
    private boolean pttKeyHeld;

    public RadioDeviceScreen(RadioFrontend.Session session) {
        super(Component.literal(session.panel().title()));
        this.session = session;
        this.data = session.initial().copy();
        this.monitorAudio = !data.isTransmitter();
    }

    @Override
    protected void init() {
        clearWidgets();
        int left = (this.width - PANEL_W) / 2;
        int top = (this.height - PANEL_H) / 2;
        int x = left + 10;

        // Frequency tuning row
        int fy = top + 34;
        addBtn(x, fy, 34, 18, "-1M", () -> adjustFreq(-1_000_000));
        addBtn(x + 36, fy, 38, 18, "-100k", () -> adjustFreq(-100_000));
        addBtn(x + 76, fy, 34, 18, "-10k", () -> adjustFreq(-10_000));
        addBtn(x + 112, fy, 34, 18, "+10k", () -> adjustFreq(10_000));
        addBtn(x + 148, fy, 38, 18, "+100k", () -> adjustFreq(100_000));
        addBtn(x + 188, fy, 34, 18, "+1M", () -> adjustFreq(1_000_000));

        // Power (TX) or Gain (RX) row
        int py = top + 68;
        if (data.isTransmitter()) {
            addBtn(x, py, 34, 18, "-10", () -> { data.setPowerDbm(data.powerDbm() - 10); sync(); });
            addBtn(x + 36, py, 30, 18, "-1", () -> { data.setPowerDbm(data.powerDbm() - 1); sync(); });
            addBtn(x + 68, py, 30, 18, "+1", () -> { data.setPowerDbm(data.powerDbm() + 1); sync(); });
            addBtn(x + 100, py, 34, 18, "+10", () -> { data.setPowerDbm(data.powerDbm() + 10); sync(); });
        } else {
            addBtn(x, py, 34, 18, "-10", () -> { data.setGainDb(data.gainDb() - 10); sync(); });
            addBtn(x + 36, py, 30, 18, "-1", () -> { data.setGainDb(data.gainDb() - 1); sync(); });
            addBtn(x + 68, py, 30, 18, "+1", () -> { data.setGainDb(data.gainDb() + 1); sync(); });
            addBtn(x + 100, py, 34, 18, "+10", () -> { data.setGainDb(data.gainDb() + 10); sync(); });
        }

        // Mode selector
        int my = top + 102;
        addBtn(x, my, 22, 18, "<", () -> { data.cycleMode(-1); sync(); });
        addBtn(x + 122, my, 22, 18, ">", () -> { data.cycleMode(1); sync(); });

        // Antenna type selector
        int ay = top + 134;
        addBtn(x, ay, 22, 18, "<", () -> { data.cycleAntennaType(-1); sync(); });
        addBtn(x + 206, ay, 22, 18, ">", () -> { data.cycleAntennaType(1); sync(); });

        // Antenna angles & gain
        int agy = top + 170;
        addBtn(x, agy, 26, 18, "Az-", () -> { data.setAzimuthDeg(data.azimuthDeg() - 15); sync(); });
        addBtn(x + 28, agy, 26, 18, "Az+", () -> { data.setAzimuthDeg(data.azimuthDeg() + 15); sync(); });
        addBtn(x + 60, agy, 26, 18, "El-", () -> { data.setElevationDeg(data.elevationDeg() - 10); sync(); });
        addBtn(x + 88, agy, 26, 18, "El+", () -> { data.setElevationDeg(data.elevationDeg() + 10); sync(); });
        addBtn(x + 120, agy, 26, 18, "G-", () -> { data.setAntennaGainDbi(data.antennaGainDbi() - 3); sync(); });
        addBtn(x + 148, agy, 26, 18, "G+", () -> { data.setAntennaGainDbi(data.antennaGainDbi() + 3); sync(); });

        // Bottom controls: Power + PTT (TX) / Audio Monitor (RX)
        int by = top + 204;
        addBtn(x, by, 72, 20, data.powered() ? "PWR: ON" : "PWR: OFF", () -> {
            data.setPowered(!data.powered());
            if (!data.powered() && data.ptt()) {
                setPtt(false);
            }
            sync();
            init();
        });

        if (data.isTransmitter()) {
            addBtn(x + 78, by, 118, 20, data.ptt() ? "PTT: TX (V)" : "PTT: RX (V)", () -> {
                setPtt(!data.ptt());
                init();
            });
        } else {
            addBtn(x + 78, by, 118, 20, monitorAudio ? "AUDIO: ON" : "AUDIO: MUTE", () -> {
                monitorAudio = !monitorAudio;
                session.monitor(monitorAudio);
                init();
            });
            session.monitor(monitorAudio);
        }

        addBtn(left + PANEL_W - 60, by, 50, 20, "Close", this::onClose);
    }

    @Override
    public boolean keyPressed(int keyCode, int scanCode, int modifiers) {
        if (data.isTransmitter() && keyCode == KEY_V && !pttKeyHeld) {
            pttKeyHeld = true;
            setPtt(true);
            init();
            return true;
        }
        return super.keyPressed(keyCode, scanCode, modifiers);
    }

    @Override
    public boolean keyReleased(int keyCode, int scanCode, int modifiers) {
        if (data.isTransmitter() && keyCode == KEY_V && pttKeyHeld) {
            pttKeyHeld = false;
            setPtt(false);
            init();
            return true;
        }
        return super.keyReleased(keyCode, scanCode, modifiers);
    }

    @Override
    public void removed() {
        if (data.isTransmitter() && data.ptt()) {
            setPtt(false);
        }
        session.monitor(false);
        super.removed();
    }

    @Override
    public void tick() {
        super.tick();
        if (!pttKeyHeld) {
            RadioDeviceData live = session.liveBlockState();
            if (live != null && hasRemoteChange(live)) {
                boolean wasPowered = data.powered();
                boolean wasPtt = data.ptt();
                data.copyFrom(live);
                if (wasPowered != data.powered() || wasPtt != data.ptt()) {
                    init();
                }
            }
        }
    }

    private boolean hasRemoteChange(RadioDeviceData live) {
        return Math.abs(live.frequencyHz() - data.frequencyHz()) > 0.5
                || Math.abs(live.powerDbm() - data.powerDbm()) > 0.05
                || Math.abs(live.gainDb() - data.gainDb()) > 0.05
                || !live.mode().equals(data.mode())
                || !live.antennaType().equals(data.antennaType())
                || Math.abs(live.azimuthDeg() - data.azimuthDeg()) > 0.5
                || Math.abs(live.elevationDeg() - data.elevationDeg()) > 0.5
                || Math.abs(live.antennaGainDbi() - data.antennaGainDbi()) > 0.05
                || live.powered() != data.powered()
                || live.ptt() != data.ptt();
    }

    @Override
    public boolean isPauseScreen() {
        return false;
    }

    @Override
    public void render(GuiGraphics g, int mouseX, int mouseY, float partialTick) {
        int left = (this.width - PANEL_W) / 2;
        int top = (this.height - PANEL_H) / 2;

        // Crisp translucent backdrop (avoids MC 1.21.1 super.render() blurring our panel/text)
        g.fill(0, 0, this.width, this.height, 0x88000000);

        // Main dark console background + subtle border
        g.fill(left - 1, top - 1, left + PANEL_W + 1, top + PANEL_H + 1, 0xFF2B313B);
        g.fill(left, top, left + PANEL_W, top + PANEL_H, session.panel().background());
        g.fill(left, top, left + PANEL_W, top + 2, session.panel().accent());

        // Header + live Host / Device status badge
        String title = (session.preview() ? "[PREVIEW] " : "") + session.panel().title()
                + "  [" + data.deviceId().toString().substring(0, 8) + "]";
        g.drawString(this.font, title, left + 10, top + 8, 0xFFF2F5F8, false);
        renderHostBadge(g, left + PANEL_W - 10, top + 8);

        // Frequency label
        g.drawString(this.font, "FREQ: " + RadioDeviceData.formatFrequencyMHz(data.frequencyHz()),
                left + 10, top + 23, session.panel().frequency(), false);

        // Power / Gain label
        String pwrLabel = data.isTransmitter()
                ? "PWR: " + RadioDeviceData.formatPower(data.powerDbm())
                : String.format(Locale.ROOT, "LNA GAIN: %+.1f dB", data.gainDb());
        g.drawString(this.font, pwrLabel, left + 10, top + 57, 0xFFFFD166, false);

        // Mode label
        g.drawString(this.font, "MODE: " + data.mode(), left + 38, top + 107, 0xFFE6EDF3, false);

        // Antenna label
        g.drawString(this.font, "ANT: " + data.antennaType(), left + 38, top + 139, 0xFFE6EDF3, false);

        // Antenna angles readout
        String ang = String.format(Locale.ROOT, "Az %.0f°  El %+.0f°  Gain %+.1f dBi",
                data.azimuthDeg(), data.elevationDeg(), data.antennaGainDbi());
        g.drawString(this.font, ang, left + 10, top + 158, 0xFFAAB4C0, false);

        // Right column: S-Meter + Live Waterfall
        int rx = left + 250;
        int rw = 138;
        renderSMeter(g, rx, top + 22, rw);
        renderWaterfall(g, rx, top + 82, rw, 110);

        // Render widgets on top without triggering 1.21.1's post-blur pass
        for (GuiEventListener child : this.children()) {
            if (child instanceof Renderable renderable) {
                renderable.render(g, mouseX, mouseY, partialTick);
            }
        }
    }

    private void renderHostBadge(GuiGraphics g, int rightX, int y) {
        BridgeState st = session.hostState();
        boolean online = session.deviceOnline();
        String label;
        int color;
        if (st == BridgeState.CONNECTED) {
            label = online ? "HOST: OK • ONLINE" : "HOST: OK • SYNCING";
            color = online ? 0xFF50FA7B : 0xFFFFD166;
        } else if (st == BridgeState.CONNECTING || st == BridgeState.HANDSHAKING || st == BridgeState.RECONNECTING) {
            label = "HOST: " + st.name();
            color = 0xFFFFB86C;
        } else {
            label = "HOST: OFFLINE";
            color = 0xFFFF6B6B;
        }
        int w = this.font.width(label);
        g.drawString(this.font, label, rightX - w, y, color, false);
    }

    private void renderSMeter(GuiGraphics g, int x, int y, int w) {
        DeviceTelemetry tel = session.telemetry();
        g.drawString(this.font, "S-METER", x, y, 0xFF9AA5B1, false);
        g.fill(x, y + 11, x + w, y + 23, 0xFF0A0D12);

        double sUnits = tel != null ? tel.sUnits() : 0.0;
        int fillW = (int) Math.round(Math.max(0.0, Math.min(1.0, sUnits / 15.0)) * (w - 2));
        int barColor = sUnits >= 9.0 ? 0xFFFF5555 : (sUnits >= 6.0 ? 0xFFFFB86C : 0xFF50FA7B);
        if (fillW > 0) {
            g.fill(x + 1, y + 12, x + 1 + fillW, y + 22, barColor);
        }

        String text;
        int textColor = 0xFFDCE3EA;
        if (tel != null) {
            text = String.format(Locale.ROOT, "%s  %.0f dBm  SNR %.0f", tel.sText(), tel.rssiDbm(), tel.snrDb());
            if (tel.overloaded()) textColor = 0xFFFF5555;
        } else if (session.hostState() != BridgeState.CONNECTED) {
            String err = session.hostError();
            text = (err != null && !err.isBlank()) ? err : "HOST OFFLINE";
            if (text.length() > 22) text = text.substring(0, 19) + "...";
            textColor = 0xFFFF6B6B;
        } else {
            text = data.isTransmitter() ? (data.ptt() ? "TRANSMITTING" : "STANDBY") : "NO TELEMETRY";
        }
        g.drawString(this.font, text, x, y + 27, textColor, false);
    }

    private void renderWaterfall(GuiGraphics g, int x, int y, int w, int h) {
        g.drawString(this.font, "WATERFALL", x, y - 10, 0xFF9AA5B1, false);
        g.fill(x, y, x + w, y + h, 0xFF080B10);

        List<int[]> rows = session.waterfall();
        int rowCount = Math.min(rows.size(), 48);
        int cellH = Math.max(1, h / 48);
        for (int r = 0; r < rowCount; r++) {
            int[] bins = rows.get(r);
            int cols = Math.min(bins.length, 64);
            if (cols == 0) continue;
            int ry = y + r * cellH;
            for (int c = 0; c < cols; c++) {
                int cx0 = x + (c * w) / cols;
                int cx1 = x + ((c + 1) * w) / cols;
                g.fill(cx0, ry, Math.max(cx0 + 1, cx1), Math.min(y + h, ry + cellH), waterfallColor(bins[c]));
            }
        }
    }

    private static int waterfallColor(int v) {
        int val = Math.max(0, Math.min(255, v));
        int r, gr, b;
        if (val < 64) {
            r = 8;
            gr = 14 + val;
            b = 32 + val * 3;
        } else if (val < 128) {
            int t = val - 64;
            r = t;
            gr = 78 + t * 2;
            b = 224 - t;
        } else if (val < 192) {
            int t = val - 128;
            r = 64 + t * 3;
            gr = 206 + (t / 2);
            b = 160 - t * 2;
        } else {
            int t = val - 192;
            r = 255;
            gr = Math.max(40, 238 - t * 3);
            b = 32;
        }
        return 0xFF000000 | (r << 16) | (gr << 8) | b;
    }

    private void adjustFreq(double deltaHz) {
        data.setFrequencyHz(data.frequencyHz() + deltaHz);
        sync();
    }

    private void setPtt(boolean active) {
        data.setPtt(active && data.powered());
        session.microphone(data.ptt());
        sync();
    }

    private void sync() {
        session.submit().accept(data.copy());
    }

    private void addBtn(int x, int y, int w, int h, String label, Runnable action) {
        addRenderableWidget(Button.builder(Component.literal(label), b -> action.run()).bounds(x, y, w, h).build());
    }
}

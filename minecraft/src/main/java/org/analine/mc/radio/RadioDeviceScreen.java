package org.analine.mc.radio;

import java.util.List;
import java.util.Locale;
import net.minecraft.client.gui.GuiGraphics;
import net.minecraft.client.gui.components.Button;
import net.minecraft.client.gui.components.EditBox;
import net.minecraft.client.gui.components.Renderable;
import net.minecraft.client.gui.components.events.GuiEventListener;
import net.minecraft.client.gui.screens.Screen;
import net.minecraft.network.chat.Component;
import org.analine.bridge.BridgeState;
import org.analine.bridge.DeviceTelemetry;

/**
 * Interactive Creative TX / Creative RX / Lua Repeater (TRX) control screen.
 * Hardware role (RX/TX/TRX) is developer-defined via RadioDeviceSpec and not user-editable here.
 */
public final class RadioDeviceScreen extends Screen {
    private static final int KEY_V = 86;
    private static final int PANEL_W = 408;
    private static final int PANEL_H = 246;

    private final RadioFrontend.Session session;
    private final RadioDeviceData data;
    private EditBox luaBox;
    private boolean advancedView;
    private boolean pttKeyHeld;

    public RadioDeviceScreen(RadioFrontend.Session session) {
        super(Component.literal(session.panel().title()));
        this.session = session;
        this.data = session.initial().copy();
    }

    @Override
    protected void init() {
        clearWidgets();
        luaBox = null;
        int left = (this.width - PANEL_W) / 2;
        int top = (this.height - PANEL_H) / 2;
        int x = left + 10;

        if (data.isTrx()) {
            initTrxControls(left, top, x);
        } else {
            initSimplexControls(left, top, x);
        }
    }

    private void initSimplexControls(int left, int top, int x) {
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

        // Bottom controls
        int by = top + 214;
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
        }

        addBtn(left + PANEL_W - 60, by, 50, 20, "Close", this::onClose);
    }

    private void initTrxControls(int left, int top, int x) {
        if (advancedView) {
            // Advanced View (KDE spirit): Lua behavior preset & custom script editor
            int py = top + 46;
            addBtn(x, py, 22, 18, "<", () -> { data.cycleScriptPreset(-1); sync(); init(); });
            addBtn(x + 150, py, 22, 18, ">", () -> { data.cycleScriptPreset(1); sync(); init(); });
            addBtn(x + 178, py, 52, 18, "Reset", () -> {
                data.setScriptPreset("repeater");
                data.setLuaScript("");
                sync();
                init();
            });

            int ly = top + 84;
            luaBox = addRenderableWidget(new EditBox(this.font, x, ly, 230, 18, Component.literal("Lua Script")));
            luaBox.setMaxLength(4096);
            luaBox.setValue(data.luaScript());

            int ay = top + 108;
            addBtn(x, ay, 84, 18, "Apply Script", () -> {
                String code = luaBox.getValue().trim();
                data.setLuaScript(code);
                if (!code.isEmpty()) {
                    data.setScriptPreset("custom");
                }
                sync();
                init();
            });
            addBtn(x + 88, ay, 72, 18, "Use Preset", () -> {
                if ("custom".equalsIgnoreCase(data.scriptPreset())) {
                    data.setScriptPreset("repeater");
                }
                sync();
                init();
            });
        } else {
            // Basic View (out-of-the-box): RX/TX frequency, offset, power/squelch/hang, mode, antenna
            int rxy = top + 34;
            addBtn(x, rxy, 34, 18, "-1M", () -> adjustFreq(-1_000_000));
            addBtn(x + 36, rxy, 38, 18, "-100k", () -> adjustFreq(-100_000));
            addBtn(x + 76, rxy, 34, 18, "-10k", () -> adjustFreq(-10_000));
            addBtn(x + 112, rxy, 34, 18, "+10k", () -> adjustFreq(10_000));
            addBtn(x + 148, rxy, 38, 18, "+100k", () -> adjustFreq(100_000));
            addBtn(x + 188, rxy, 34, 18, "+1M", () -> adjustFreq(1_000_000));

            int txy = top + 68;
            addBtn(x, txy, 34, 18, "-5M", () -> { data.setTxFrequencyHz(data.frequencyHz() - 5_000_000); sync(); });
            addBtn(x + 36, txy, 38, 18, "-600k", () -> { data.setTxFrequencyHz(data.frequencyHz() - 600_000); sync(); });
            addBtn(x + 76, txy, 38, 18, "+600k", () -> { data.setTxFrequencyHz(data.frequencyHz() + 600_000); sync(); });
            addBtn(x + 116, txy, 34, 18, "+5M", () -> { data.setTxFrequencyHz(data.frequencyHz() + 5_000_000); sync(); });
            addBtn(x + 152, txy, 34, 18, "-100k", () -> { data.setTxFrequencyHz(data.txFrequencyHz() - 100_000); sync(); });
            addBtn(x + 188, txy, 34, 18, "+100k", () -> { data.setTxFrequencyHz(data.txFrequencyHz() + 100_000); sync(); });

            int psy = top + 102;
            addBtn(x, psy, 28, 18, "P-", () -> { data.setPowerDbm(data.powerDbm() - 3); sync(); });
            addBtn(x + 30, psy, 28, 18, "P+", () -> { data.setPowerDbm(data.powerDbm() + 3); sync(); });
            addBtn(x + 64, psy, 34, 18, "SQL-", () -> { data.setSquelchDbm(data.squelchDbm() - 5); sync(); });
            addBtn(x + 100, psy, 34, 18, "SQL+", () -> { data.setSquelchDbm(data.squelchDbm() + 5); sync(); });
            addBtn(x + 140, psy, 30, 18, "H-", () -> { data.setHangMs(data.hangMs() - 200); sync(); });
            addBtn(x + 172, psy, 30, 18, "H+", () -> { data.setHangMs(data.hangMs() + 200); sync(); });

            int my = top + 136;
            addBtn(x, my, 22, 18, "<", () -> { data.cycleMode(-1); sync(); });
            addBtn(x + 122, my, 22, 18, ">", () -> { data.cycleMode(1); sync(); });

            int ly = top + 170;
            addBtn(x, ly, 22, 18, "<", () -> { data.cycleAntennaType(-1); sync(); });
            addBtn(x + 146, ly, 22, 18, ">", () -> { data.cycleAntennaType(1); sync(); });
            addBtn(x + 172, ly, 28, 18, "Az-", () -> { data.setAzimuthDeg(data.azimuthDeg() - 15); sync(); });
            addBtn(x + 202, ly, 28, 18, "Az+", () -> { data.setAzimuthDeg(data.azimuthDeg() + 15); sync(); });
        }

        // Bottom controls: Power + Forced Chunk Load + Advanced/Basic toggle + Close
        int by = top + 214;
        addBtn(x, by, 68, 20, data.powered() ? "PWR: ON" : "PWR: OFF", () -> {
            data.setPowered(!data.powered());
            sync();
            init();
        });
        addBtn(x + 72, by, 110, 20, data.forceLoad() ? "CHUNK: FORCED" : "CHUNK: NORMAL", () -> {
            data.setForceLoad(!data.forceLoad());
            sync();
            init();
        });
        if (session.panel().showAdvancedLua()) {
            addBtn(x + 186, by, 54, 20, advancedView ? "Basic" : "Adv...", () -> {
                advancedView = !advancedView;
                init();
            });
        }
        addBtn(left + PANEL_W - 60, by, 50, 20, "Close", this::onClose);
    }

    @Override
    public boolean keyPressed(int keyCode, int scanCode, int modifiers) {
        if (luaBox != null && luaBox.isFocused()) {
            return super.keyPressed(keyCode, scanCode, modifiers);
        }
        if (data.isTransmitter() && !data.isTrx() && keyCode == KEY_V && !pttKeyHeld) {
            pttKeyHeld = true;
            setPtt(true);
            init();
            return true;
        }
        return super.keyPressed(keyCode, scanCode, modifiers);
    }

    @Override
    public boolean keyReleased(int keyCode, int scanCode, int modifiers) {
        if (data.isTransmitter() && !data.isTrx() && keyCode == KEY_V && pttKeyHeld) {
            pttKeyHeld = false;
            setPtt(false);
            init();
            return true;
        }
        return super.keyReleased(keyCode, scanCode, modifiers);
    }

    @Override
    public void removed() {
        pttKeyHeld = false;
        if (data.isTransmitter()) {
            if (data.ptt()) {
                setPtt(false);
            } else {
                session.microphone(false);
            }
        }
        super.removed();
    }

    @Override
    public void tick() {
        super.tick();
        var mc = this.minecraft;
        if (mc == null || mc.player == null || mc.level == null || !mc.player.isAlive()
                || mc.player.distanceToSqr(session.pos().getX() + 0.5, session.pos().getY() + 0.5, session.pos().getZ() + 0.5) > 64.0) {
            onClose();
            return;
        }
        if (!pttKeyHeld && (luaBox == null || !luaBox.isFocused())) {
            RadioDeviceData live = session.liveBlockState();
            if (live == null) {
                onClose();
                return;
            }
            if (hasRemoteChange(live)) {
                boolean wasPowered = data.powered();
                boolean wasPtt = data.ptt();
                boolean wasForce = data.forceLoad();
                String wasPreset = data.scriptPreset();
                data.copyFrom(live);
                if (wasPowered != data.powered() || wasPtt != data.ptt()
                        || wasForce != data.forceLoad() || !wasPreset.equals(data.scriptPreset())) {
                    init();
                }
            }
        }
    }

    private boolean hasRemoteChange(RadioDeviceData live) {
        return Math.abs(live.frequencyHz() - data.frequencyHz()) > 0.5
                || Math.abs(live.txFrequencyHz() - data.txFrequencyHz()) > 0.5
                || Math.abs(live.powerDbm() - data.powerDbm()) > 0.05
                || Math.abs(live.gainDb() - data.gainDb()) > 0.05
                || !live.mode().equals(data.mode())
                || !live.antennaType().equals(data.antennaType())
                || Math.abs(live.azimuthDeg() - data.azimuthDeg()) > 0.5
                || Math.abs(live.elevationDeg() - data.elevationDeg()) > 0.5
                || Math.abs(live.antennaGainDbi() - data.antennaGainDbi()) > 0.05
                || live.powered() != data.powered()
                || live.ptt() != data.ptt()
                || live.forceLoad() != data.forceLoad()
                || Math.abs(live.squelchDbm() - data.squelchDbm()) > 0.1
                || Math.abs(live.hangMs() - data.hangMs()) > 1.0
                || !live.scriptPreset().equals(data.scriptPreset());
    }

    @Override
    public boolean isPauseScreen() {
        return false;
    }

    @Override
    public void render(GuiGraphics g, int mouseX, int mouseY, float partialTick) {
        int left = (this.width - PANEL_W) / 2;
        int top = (this.height - PANEL_H) / 2;

        g.fill(0, 0, this.width, this.height, 0x88000000);
        g.fill(left - 1, top - 1, left + PANEL_W + 1, top + PANEL_H + 1, 0xFF2B313B);
        g.fill(left, top, left + PANEL_W, top + PANEL_H, session.panel().background());
        g.fill(left, top, left + PANEL_W, top + 2, session.panel().accent());

        String title = (session.preview() ? "[PREVIEW] " : "") + session.panel().title()
                + "  [" + data.deviceId().toString().substring(0, 8) + "]";
        g.drawString(this.font, title, left + 10, top + 8, 0xFFF2F5F8, false);
        renderHostBadge(g, left + PANEL_W - 10, top + 8);

        if (data.isTrx()) {
            renderTrxLabels(g, left, top);
        } else {
            renderSimplexLabels(g, left, top);
        }

        int rx = left + 254;
        int rw = 142;
        if (session.panel().showSMeter()) {
            renderSMeter(g, rx, top + 22, rw);
        }
        if (session.panel().showWaterfall()) {
            renderWaterfall(g, rx, top + 86, rw, 114);
        }

        for (GuiEventListener child : this.children()) {
            if (child instanceof Renderable renderable) {
                renderable.render(g, mouseX, mouseY, partialTick);
            }
        }
    }

    private void renderSimplexLabels(GuiGraphics g, int left, int top) {
        g.drawString(this.font, "FREQ: " + RadioDeviceData.formatFrequencyMHz(data.frequencyHz()),
                left + 10, top + 23, session.panel().frequency(), false);

        String pwrLabel = data.isTransmitter()
                ? "PWR: " + RadioDeviceData.formatPower(data.powerDbm())
                : String.format(Locale.ROOT, "LNA GAIN: %+.1f dB", data.gainDb());
        g.drawString(this.font, pwrLabel, left + 10, top + 57, 0xFFFFD166, false);

        g.drawString(this.font, "MODE: " + data.mode(), left + 38, top + 107, 0xFFE6EDF3, false);
        g.drawString(this.font, "ANT: " + data.antennaType(), left + 38, top + 139, 0xFFE6EDF3, false);

        String ang = String.format(Locale.ROOT, "Az %.0f°  El %+.0f°  Gain %+.1f dBi",
                data.azimuthDeg(), data.elevationDeg(), data.antennaGainDbi());
        g.drawString(this.font, ang, left + 10, top + 158, 0xFFAAB4C0, false);
    }

    private void renderTrxLabels(GuiGraphics g, int left, int top) {
        if (advancedView) {
            g.drawString(this.font, "ADVANCED • LUA SCRIPTING", left + 10, top + 24, 0xFFC4B5FD, false);
            g.drawString(this.font, "PRESET: " + data.scriptPreset(), left + 38, top + 51, 0xFFE6EDF3, false);
            g.drawString(this.font, "Custom Lua (on_rx_frame(rx, tx, radio)):", left + 10, top + 72, 0xFFAAB4C0, false);
            g.drawString(this.font, "rx: rssi, snr, freq, mode, s_units", left + 10, top + 136, 0xFF8B949E, false);
            g.drawString(this.font, "tx: enabled, freq, power, mode", left + 10, top + 148, 0xFF8B949E, false);
            g.drawString(this.font, "radio: route_audio, unroute_audio, beep", left + 10, top + 160, 0xFF8B949E, false);
            g.drawString(this.font, "radio: timer_reset, timer_expired, param", left + 10, top + 172, 0xFF8B949E, false);
            g.drawString(this.font, "Leave empty or click Reset for built-in", left + 10, top + 188, 0xFF6E7681, false);
            return;
        }

        g.drawString(this.font, "RX: " + RadioDeviceData.formatFrequencyMHz(data.frequencyHz()),
                left + 10, top + 23, session.panel().frequency(), false);

        double offsetKHz = (data.txFrequencyHz() - data.frequencyHz()) / 1_000.0;
        String txText = String.format(Locale.ROOT, "TX: %s (%+.0f kHz)",
                RadioDeviceData.formatFrequencyMHz(data.txFrequencyHz()), offsetKHz);
        g.drawString(this.font, txText, left + 10, top + 57, 0xFFFFB86C, false);

        String psh = String.format(Locale.ROOT, "PWR %.0fdBm  SQL %.0fdBm  H %.0fms",
                data.powerDbm(), data.squelchDbm(), data.hangMs());
        g.drawString(this.font, psh, left + 10, top + 91, 0xFFFFD166, false);

        g.drawString(this.font, "MODE: " + data.mode(), left + 38, top + 141, 0xFFE6EDF3, false);

        String antShort = data.antennaType().length() > 16
                ? data.antennaType().substring(0, 14) + ".." : data.antennaType();
        g.drawString(this.font, antShort, left + 36, top + 175, 0xFFE6EDF3, false);
        g.drawString(this.font, String.format(Locale.ROOT, "ANT Az %.0f°", data.azimuthDeg()),
                left + 10, top + 159, 0xFFAAB4C0, false);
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
        String header = data.isTrx() && tel != null && !tel.status().isEmpty()
                ? "S-METER • " + tel.status()
                : "S-METER";
        int hdrColor = tel != null && "REPEATING".equals(tel.status()) ? 0xFF50FA7B
                : (tel != null && tel.status().contains("ERR") ? 0xFFFF6B6B : 0xFF9AA5B1);
        g.drawString(this.font, header, x, y, hdrColor, false);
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
            text = data.isTrx() ? "IDLE" : (data.isTransmitter() ? (data.ptt() ? "TRANSMITTING" : "STANDBY") : "NO TELEMETRY");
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
            r = 8; gr = 14 + val; b = 32 + val * 3;
        } else if (val < 128) {
            int t = val - 64; r = t; gr = 78 + t * 2; b = 224 - t;
        } else if (val < 192) {
            int t = val - 128; r = 64 + t * 3; gr = 206 + (t / 2); b = 160 - t * 2;
        } else {
            int t = val - 192; r = 255; gr = Math.max(40, 238 - t * 3); b = 32;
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

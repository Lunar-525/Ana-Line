package org.analine.mc.radio;

import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;

/**
 * Pure-Java configuration model for ANA-LINE radio blocks (TX, RX, and developer-defined TRX/Repeater).
 * Field names and enum strings align 1:1 with AnalogCore's RadioSceneTX / RadioSceneRX / RadioLuaRuntime.
 */
public final class RadioDeviceData {
    public static final double MIN_FREQ_HZ = 1_800_000.0;
    public static final double MAX_FREQ_HZ = 3_000_000_000.0;
    public static final double MIN_POWER_DBM = 0.0;
    public static final double MAX_POWER_DBM = 70.0;
    public static final double MIN_GAIN_DB = -20.0;
    public static final double MAX_GAIN_DB = 80.0;

    public static final String[] SCRIPT_PRESETS = {"repeater", "cw_beacon", "custom"};

    public static final String[] MODES = {
            "FM", "NBFM", "WFM", "AM", "USB", "LSB", "DSB-SC", "VSB",
            "PM", "PWM", "PPM", "CW", "RTTY", "PSK31", "FT8", "APRS",
            "POCSAG", "C4FM", "LoRa", "SSTV"
    };

    public static final String[] ANTENNA_TYPES = {
            "Isotropic", "Quarter-wave whip", "Ground plane", "Half-wave dipole",
            "Folded dipole", "J-pole", "Collinear", "Discone", "Small loop",
            "Inverted V", "Yagi-Uda", "Crossed Yagi", "Log-periodic", "Moxon",
            "Cubical quad", "Patch", "Panel", "Sector", "Axial-mode helix",
            "Horn", "Vivaldi", "Parabolic dish", "Phased array", "Custom antenna"
    };

    private UUID deviceId;
    private final String kind;
    private final RadioDeviceSpec.Role role;
    private double frequencyHz = 100_060_000.0;
    private double txFrequencyHz = 100_660_000.0; // +600 kHz default repeater offset
    private double powerDbm = 40.0; // 10 W
    private double gainDb = 30.0;
    private String mode = "FM";
    private String antennaType = "Isotropic";
    private double azimuthDeg = 0.0;
    private double elevationDeg = 0.0;
    private double antennaGainDbi = 0.0;
    private boolean powered = true;
    private boolean ptt = false;
    private boolean forceLoad = false;
    private double squelchDbm = -95.0;
    private double snrMinDb = 6.0;
    private double hangMs = 1200.0;
    private String scriptPreset = "repeater";
    private String luaScript = "";

    public RadioDeviceData(UUID deviceId, boolean transmitter) {
        this(deviceId, transmitter ? "creative_tx" : "creative_rx",
                transmitter ? RadioDeviceSpec.Role.TX : RadioDeviceSpec.Role.RX);
    }

    public RadioDeviceData(UUID deviceId, String kind, RadioDeviceSpec.Role role) {
        this.deviceId = deviceId == null ? UUID.randomUUID() : deviceId;
        this.kind = kind == null ? "creative_tx" : kind;
        this.role = role == null ? RadioDeviceSpec.Role.TX : role;
        if (this.role == RadioDeviceSpec.Role.TRX) {
            this.frequencyHz = 145_000_000.0;
            this.txFrequencyHz = 145_600_000.0;
            this.forceLoad = true;
        }
    }

    public RadioDeviceData copy() {
        RadioDeviceData c = new RadioDeviceData(deviceId, kind, role);
        c.frequencyHz = frequencyHz;
        c.txFrequencyHz = txFrequencyHz;
        c.powerDbm = powerDbm;
        c.gainDb = gainDb;
        c.mode = mode;
        c.antennaType = antennaType;
        c.azimuthDeg = azimuthDeg;
        c.elevationDeg = elevationDeg;
        c.antennaGainDbi = antennaGainDbi;
        c.powered = powered;
        c.ptt = ptt;
        c.forceLoad = forceLoad;
        c.squelchDbm = squelchDbm;
        c.snrMinDb = snrMinDb;
        c.hangMs = hangMs;
        c.scriptPreset = scriptPreset;
        c.luaScript = luaScript;
        return c;
    }

    public void copyFrom(RadioDeviceData other) {
        this.deviceId = other.deviceId;
        this.frequencyHz = clamp(other.frequencyHz, MIN_FREQ_HZ, MAX_FREQ_HZ);
        this.txFrequencyHz = clamp(other.txFrequencyHz, MIN_FREQ_HZ, MAX_FREQ_HZ);
        this.powerDbm = clamp(other.powerDbm, MIN_POWER_DBM, MAX_POWER_DBM);
        this.gainDb = clamp(other.gainDb, MIN_GAIN_DB, MAX_GAIN_DB);
        this.mode = other.mode == null || other.mode.isEmpty() ? "FM" : other.mode;
        this.antennaType = other.antennaType == null || other.antennaType.isEmpty() ? "Isotropic" : other.antennaType;
        this.azimuthDeg = wrapAzimuth(other.azimuthDeg);
        this.elevationDeg = clamp(other.elevationDeg, -90.0, 90.0);
        this.antennaGainDbi = clamp(other.antennaGainDbi, -30.0, 50.0);
        this.powered = other.powered;
        this.ptt = other.ptt;
        this.forceLoad = other.forceLoad;
        this.squelchDbm = clamp(other.squelchDbm, -140.0, 0.0);
        this.snrMinDb = clamp(other.snrMinDb, 0.0, 40.0);
        this.hangMs = clamp(other.hangMs, 0.0, 10_000.0);
        this.scriptPreset = other.scriptPreset == null || other.scriptPreset.isEmpty() ? "repeater" : other.scriptPreset;
        this.luaScript = other.luaScript == null ? "" : other.luaScript;
    }

    public String kind() { return kind; }
    public RadioDeviceSpec.Role role() { return role; }
    public UUID deviceId() { return deviceId; }
    public void setDeviceId(UUID id) { if (id != null) this.deviceId = id; }
    public boolean isTransmitter() { return role == RadioDeviceSpec.Role.TX; }
    public boolean isReceiver() { return role == RadioDeviceSpec.Role.RX; }
    public boolean isTrx() { return role == RadioDeviceSpec.Role.TRX; }

    public double frequencyHz() { return frequencyHz; }
    public void setFrequencyHz(double hz) {
        RadioDeviceSpec spec = RadioDeviceRegistry.get(kind);
        double lo = spec != null ? spec.minFreqHz() : MIN_FREQ_HZ;
        double hi = spec != null ? spec.maxFreqHz() : MAX_FREQ_HZ;
        this.frequencyHz = clamp(hz, lo, hi);
    }

    public double txFrequencyHz() { return txFrequencyHz; }
    public void setTxFrequencyHz(double hz) {
        RadioDeviceSpec spec = RadioDeviceRegistry.get(kind);
        double lo = spec != null ? spec.minFreqHz() : MIN_FREQ_HZ;
        double hi = spec != null ? spec.maxFreqHz() : MAX_FREQ_HZ;
        this.txFrequencyHz = clamp(hz, lo, hi);
    }

    public double powerDbm() { return powerDbm; }
    public void setPowerDbm(double dbm) {
        RadioDeviceSpec spec = RadioDeviceRegistry.get(kind);
        double lo = spec != null ? spec.minPowerDbm() : MIN_POWER_DBM;
        double hi = spec != null ? spec.maxPowerDbm() : MAX_POWER_DBM;
        this.powerDbm = clamp(dbm, lo, hi);
    }

    public double gainDb() { return gainDb; }
    public void setGainDb(double db) {
        RadioDeviceSpec spec = RadioDeviceRegistry.get(kind);
        double lo = spec != null ? spec.minGainDb() : MIN_GAIN_DB;
        double hi = spec != null ? spec.maxGainDb() : MAX_GAIN_DB;
        this.gainDb = clamp(db, lo, hi);
    }

    public String mode() { return mode; }
    public void setMode(String m) { if (m != null && !m.isEmpty()) this.mode = m; }

    public String antennaType() { return antennaType; }
    public void setAntennaType(String t) { if (t != null && !t.isEmpty()) this.antennaType = t; }

    public double azimuthDeg() { return azimuthDeg; }
    public void setAzimuthDeg(double deg) { this.azimuthDeg = wrapAzimuth(deg); }

    public double elevationDeg() { return elevationDeg; }
    public void setElevationDeg(double deg) { this.elevationDeg = clamp(deg, -90.0, 90.0); }

    public double antennaGainDbi() { return antennaGainDbi; }
    public void setAntennaGainDbi(double dbi) { this.antennaGainDbi = clamp(dbi, -30.0, 50.0); }

    public boolean powered() { return powered; }
    public void setPowered(boolean p) { this.powered = p; }

    public boolean ptt() { return ptt; }
    public void setPtt(boolean p) { this.ptt = p; }

    public boolean forceLoad() { return forceLoad; }
    public void setForceLoad(boolean f) { this.forceLoad = f; }

    public double squelchDbm() { return squelchDbm; }
    public void setSquelchDbm(double dbm) { this.squelchDbm = clamp(dbm, -140.0, 0.0); }

    public double snrMinDb() { return snrMinDb; }
    public void setSnrMinDb(double db) { this.snrMinDb = clamp(db, 0.0, 40.0); }

    public double hangMs() { return hangMs; }
    public void setHangMs(double ms) { this.hangMs = clamp(ms, 0.0, 10_000.0); }

    public String scriptPreset() { return scriptPreset; }
    public void setScriptPreset(String p) { if (p != null && !p.isEmpty()) this.scriptPreset = p; }

    public String luaScript() { return luaScript; }
    public void setLuaScript(String s) { this.luaScript = s == null ? "" : (s.length() > 4096 ? s.substring(0, 4096) : s); }

    public void cycleMode(int delta) {
        RadioDeviceSpec spec = RadioDeviceRegistry.get(kind);
        String[] list = (spec != null && !spec.allowedModes().isEmpty())
                ? spec.allowedModes().toArray(new String[0]) : MODES;
        int idx = indexOf(list, mode);
        mode = list[Math.floorMod(idx + delta, list.length)];
    }

    public void cycleAntennaType(int delta) {
        RadioDeviceSpec spec = RadioDeviceRegistry.get(kind);
        String[] list = (spec != null && !spec.allowedAntennas().isEmpty())
                ? spec.allowedAntennas().toArray(new String[0]) : ANTENNA_TYPES;
        int idx = indexOf(list, antennaType);
        antennaType = list[Math.floorMod(idx + delta, list.length)];
    }

    public void cycleScriptPreset(int delta) {
        int idx = indexOf(SCRIPT_PRESETS, scriptPreset);
        scriptPreset = SCRIPT_PRESETS[Math.floorMod(idx + delta, SCRIPT_PRESETS.length)];
    }

    public Map<String, Object> toStateMap() {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("role", role.name());
        map.put("frequencyHz", frequencyHz);
        if (role == RadioDeviceSpec.Role.TRX) {
            map.put("rxFrequencyHz", frequencyHz);
            map.put("txFrequencyHz", txFrequencyHz);
            map.put("powerDbm", powerDbm);
            map.put("gainDb", gainDb);
            map.put("squelchDbm", squelchDbm);
            map.put("snrMinDb", snrMinDb);
            map.put("hangMs", hangMs);
            map.put("scriptPreset", scriptPreset);
            if (!luaScript.isEmpty()) {
                map.put("luaScript", luaScript);
            }
            map.put("forceLoad", forceLoad);
        } else if (role == RadioDeviceSpec.Role.TX) {
            map.put("powerDbm", powerDbm);
            map.put("ptt", ptt);
        } else {
            map.put("gainDb", gainDb);
        }
        map.put("mode", mode);
        map.put("antennaType", antennaType);
        map.put("azimuthDeg", azimuthDeg);
        map.put("elevationDeg", elevationDeg);
        map.put("antennaGainDbi", antennaGainDbi);
        map.put("powered", powered);
        return map;
    }

    public static String formatFrequencyMHz(double hz) {
        return String.format(Locale.ROOT, "%.3f MHz", hz / 1_000_000.0);
    }

    public static String formatPower(double dbm) {
        double watts = Math.pow(10.0, (dbm - 30.0) / 10.0);
        if (watts >= 1000.0) {
            return String.format(Locale.ROOT, "%.1f dBm (%.2f kW)", dbm, watts / 1000.0);
        }
        if (watts >= 1.0) {
            return String.format(Locale.ROOT, "%.1f dBm (%.1f W)", dbm, watts);
        }
        return String.format(Locale.ROOT, "%.1f dBm (%.0f mW)", dbm, watts * 1000.0);
    }

    private static int indexOf(String[] arr, String val) {
        for (int i = 0; i < arr.length; i++) {
            if (arr[i].equals(val)) return i;
        }
        return 0;
    }

    private static double clamp(double v, double lo, double hi) {
        return Double.isFinite(v) ? Math.max(lo, Math.min(hi, v)) : lo;
    }

    private static double wrapAzimuth(double deg) {
        if (!Double.isFinite(deg)) return 0.0;
        double m = deg % 360.0;
        return m < 0 ? m + 360.0 : m;
    }
}

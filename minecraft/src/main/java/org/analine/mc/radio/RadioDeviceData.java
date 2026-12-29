package org.analine.mc.radio;

import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;

/**
 * Pure-Java configuration model for ANA-LINE Creative TX and Creative RX blocks.
 * Field names and enum strings align 1:1 with AnalogCore's RadioSceneTX / RadioSceneRX / RadioAntennaSettings.
 */
public final class RadioDeviceData {
    public static final double MIN_FREQ_HZ = 1_800_000.0;
    public static final double MAX_FREQ_HZ = 3_000_000_000.0;
    public static final double MIN_POWER_DBM = 0.0;
    public static final double MAX_POWER_DBM = 70.0;
    public static final double MIN_GAIN_DB = -20.0;
    public static final double MAX_GAIN_DB = 80.0;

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
    private final boolean transmitter;
    private double frequencyHz = 100_060_000.0;
    private double powerDbm = 40.0; // 10 W
    private double gainDb = 30.0;
    private String mode = "FM";
    private String antennaType = "Isotropic";
    private double azimuthDeg = 0.0;
    private double elevationDeg = 0.0;
    private double antennaGainDbi = 0.0;
    private boolean powered = true;
    private boolean ptt = false;

    public RadioDeviceData(UUID deviceId, boolean transmitter) {
        this.deviceId = deviceId == null ? UUID.randomUUID() : deviceId;
        this.transmitter = transmitter;
    }

    public RadioDeviceData copy() {
        RadioDeviceData c = new RadioDeviceData(deviceId, transmitter);
        c.frequencyHz = frequencyHz;
        c.powerDbm = powerDbm;
        c.gainDb = gainDb;
        c.mode = mode;
        c.antennaType = antennaType;
        c.azimuthDeg = azimuthDeg;
        c.elevationDeg = elevationDeg;
        c.antennaGainDbi = antennaGainDbi;
        c.powered = powered;
        c.ptt = ptt;
        return c;
    }

    public void copyFrom(RadioDeviceData other) {
        this.deviceId = other.deviceId;
        this.frequencyHz = clamp(other.frequencyHz, MIN_FREQ_HZ, MAX_FREQ_HZ);
        this.powerDbm = clamp(other.powerDbm, MIN_POWER_DBM, MAX_POWER_DBM);
        this.gainDb = clamp(other.gainDb, MIN_GAIN_DB, MAX_GAIN_DB);
        this.mode = other.mode == null || other.mode.isEmpty() ? "FM" : other.mode;
        this.antennaType = other.antennaType == null || other.antennaType.isEmpty() ? "Isotropic" : other.antennaType;
        this.azimuthDeg = wrapAzimuth(other.azimuthDeg);
        this.elevationDeg = clamp(other.elevationDeg, -90.0, 90.0);
        this.antennaGainDbi = clamp(other.antennaGainDbi, -30.0, 50.0);
        this.powered = other.powered;
        this.ptt = other.ptt;
    }

    public String kind() { return transmitter ? "creative_tx" : "creative_rx"; }
    public UUID deviceId() { return deviceId; }
    public void setDeviceId(UUID id) { if (id != null) this.deviceId = id; }
    public boolean isTransmitter() { return transmitter; }

    public double frequencyHz() { return frequencyHz; }
    public void setFrequencyHz(double hz) { this.frequencyHz = clamp(hz, MIN_FREQ_HZ, MAX_FREQ_HZ); }

    public double powerDbm() { return powerDbm; }
    public void setPowerDbm(double dbm) { this.powerDbm = clamp(dbm, MIN_POWER_DBM, MAX_POWER_DBM); }

    public double gainDb() { return gainDb; }
    public void setGainDb(double db) { this.gainDb = clamp(db, MIN_GAIN_DB, MAX_GAIN_DB); }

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

    public void cycleMode(int delta) {
        int idx = indexOf(MODES, mode);
        int next = Math.floorMod(idx + delta, MODES.length);
        mode = MODES[next];
    }

    public void cycleAntennaType(int delta) {
        int idx = indexOf(ANTENNA_TYPES, antennaType);
        int next = Math.floorMod(idx + delta, ANTENNA_TYPES.length);
        antennaType = ANTENNA_TYPES[next];
    }

    public Map<String, Object> toStateMap() {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("frequencyHz", frequencyHz);
        if (transmitter) {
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

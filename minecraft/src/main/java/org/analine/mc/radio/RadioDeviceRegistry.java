package org.analine.mc.radio;

import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Public registry for built-in and third-party custom radio device specifications.
 */
public final class RadioDeviceRegistry {
    private static final Map<String, RadioDeviceSpec> SPECS = new ConcurrentHashMap<>();

    static {
        List<String> allModes = Arrays.asList(RadioDeviceData.MODES);
        List<String> allAntennas = Arrays.asList(RadioDeviceData.ANTENNA_TYPES);
        SPECS.put("creative_tx", new RadioDeviceSpec(
                "creative_tx", RadioDeviceSpec.Role.TX,
                RadioDeviceData.MIN_FREQ_HZ, RadioDeviceData.MAX_FREQ_HZ,
                RadioDeviceData.MIN_POWER_DBM, RadioDeviceData.MAX_POWER_DBM,
                RadioDeviceData.MIN_GAIN_DB, RadioDeviceData.MAX_GAIN_DB,
                allModes, allAntennas
        ));
        SPECS.put("creative_rx", new RadioDeviceSpec(
                "creative_rx", RadioDeviceSpec.Role.RX,
                RadioDeviceData.MIN_FREQ_HZ, RadioDeviceData.MAX_FREQ_HZ,
                RadioDeviceData.MIN_POWER_DBM, RadioDeviceData.MAX_POWER_DBM,
                RadioDeviceData.MIN_GAIN_DB, RadioDeviceData.MAX_GAIN_DB,
                allModes, allAntennas
        ));
        SPECS.put("repeater", new RadioDeviceSpec(
                "repeater", RadioDeviceSpec.Role.TRX,
                RadioDeviceData.MIN_FREQ_HZ, RadioDeviceData.MAX_FREQ_HZ,
                RadioDeviceData.MIN_POWER_DBM, RadioDeviceData.MAX_POWER_DBM,
                RadioDeviceData.MIN_GAIN_DB, RadioDeviceData.MAX_GAIN_DB,
                allModes, allAntennas
        ));
    }

    private RadioDeviceRegistry() {}

    public static void register(RadioDeviceSpec spec) {
        if (spec == null || SPECS.putIfAbsent(spec.kind(), spec) != null) {
            throw new IllegalArgumentException("Duplicate or null radio device spec: " + (spec == null ? "null" : spec.kind()));
        }
    }

    public static void registerOrReplace(RadioDeviceSpec spec) {
        if (spec == null) {
            throw new IllegalArgumentException("Radio device spec must not be null");
        }
        SPECS.put(spec.kind(), spec);
    }

    public static RadioDeviceSpec get(String kind) {
        if (kind == null) return null;
        RadioDeviceSpec direct = SPECS.get(kind);
        if (direct != null) return direct;
        if (kind.startsWith("analine:")) {
            return SPECS.get(kind.substring("analine:".length()));
        }
        return SPECS.get("analine:" + kind);
    }

    public static Collection<RadioDeviceSpec> all() {
        return Collections.unmodifiableCollection(SPECS.values());
    }
}

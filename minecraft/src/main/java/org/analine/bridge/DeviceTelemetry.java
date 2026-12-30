package org.analine.bridge;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

public record DeviceTelemetry(
        UUID deviceId,
        UUID worldId,
        String dimension,
        double rssiDbm,
        double snrDb,
        double sUnits,
        String sText,
        boolean overloaded,
        int[] waterfallBins,
        String status
) {
    public DeviceTelemetry(
            UUID deviceId,
            UUID worldId,
            String dimension,
            double rssiDbm,
            double snrDb,
            double sUnits,
            String sText,
            boolean overloaded,
            int[] waterfallBins
    ) {
        this(deviceId, worldId, dimension, rssiDbm, snrDb, sUnits, sText, overloaded, waterfallBins, "");
    }

    public DeviceTelemetry {
        Objects.requireNonNull(deviceId, "deviceId");
        dimension = dimension == null ? "minecraft:overworld" : dimension;
        sText = sText == null ? "S0" : sText;
        waterfallBins = waterfallBins == null ? new int[0] : waterfallBins.clone();
        status = status == null ? "" : status;
    }

    public Map<String, Object> toPayload() {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("deviceId", deviceId.toString());
        if (worldId != null) {
            map.put("worldId", worldId.toString());
        }
        map.put("dimension", dimension);
        map.put("rssiDbm", rssiDbm);
        map.put("snrDb", snrDb);
        map.put("sUnits", sUnits);
        map.put("sText", sText);
        map.put("overloaded", overloaded);
        if (!status.isEmpty()) {
            map.put("status", status);
        }
        List<Integer> bins = new ArrayList<>(waterfallBins.length);
        for (int b : waterfallBins) {
            bins.add(Math.max(0, Math.min(255, b)));
        }
        map.put("waterfall", bins);
        return map;
    }

    public static DeviceTelemetry fromPayload(Map<String, Object> payload) {
        UUID devId = UUID.fromString(BridgeJson.getString(payload, "deviceId", ""));
        String rawWorld = BridgeJson.getString(payload, "worldId", null);
        UUID worldId = (rawWorld != null && !rawWorld.isEmpty()) ? UUID.fromString(rawWorld) : null;
        String dim = BridgeJson.getString(payload, "dimension", "minecraft:overworld");
        double rssi = toDouble(payload.get("rssiDbm"), -127.0);
        double snr = toDouble(payload.get("snrDb"), 0.0);
        double sUnits = toDouble(payload.get("sUnits"), 0.0);
        String sText = BridgeJson.getString(payload, "sText", "S0");
        boolean overloaded = Boolean.TRUE.equals(payload.get("overloaded"));
        String status = BridgeJson.getString(payload, "status", "");
        List<Object> rawWf = BridgeJson.getList(payload, "waterfall");
        int[] bins = new int[rawWf != null ? rawWf.size() : 0];
        if (rawWf != null) {
            for (int i = 0; i < rawWf.size(); i++) {
                Object v = rawWf.get(i);
                bins[i] = v instanceof Number ? Math.max(0, Math.min(255, ((Number) v).intValue())) : 0;
            }
        }
        return new DeviceTelemetry(devId, worldId, dim, rssi, snr, sUnits, sText, overloaded, bins, status);
    }

    private static double toDouble(Object v, double fallback) {
        return v instanceof Number ? ((Number) v).doubleValue() : fallback;
    }
}

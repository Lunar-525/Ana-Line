package org.analine.bridge;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

public record DeviceRecord(
        UUID deviceId,
        UUID worldId,
        String dimension,
        String kind,
        DevicePos pos,
        long revision,
        Map<String, Object> state
) {
    public DeviceRecord {
        Objects.requireNonNull(worldId, "worldId");
        Objects.requireNonNull(dimension, "dimension");
        Objects.requireNonNull(kind, "kind");
        Objects.requireNonNull(pos, "pos");
        state = state == null
                ? Collections.emptyMap()
                : Collections.unmodifiableMap(new LinkedHashMap<>(state));
    }

    public Map<String, Object> toUpsertPayload() {
        Map<String, Object> map = new LinkedHashMap<>();
        if (deviceId != null) {
            map.put("deviceId", deviceId.toString());
        }
        map.put("worldId", worldId.toString());
        map.put("dimension", dimension);
        map.put("kind", kind);
        map.put("pos", pos.toMap());
        map.put("state", state);
        return map;
    }

    public static DeviceRecord fromPayload(Map<String, Object> payload) {
        UUID devId = UUID.fromString(BridgeJson.getString(payload, "deviceId", ""));
        UUID wId = UUID.fromString(BridgeJson.getString(payload, "worldId", ""));
        String dim = BridgeJson.getString(payload, "dimension", "minecraft:overworld");
        String kind = BridgeJson.getString(payload, "kind", "unknown");
        DevicePos pos = DevicePos.fromMap(BridgeJson.getObject(payload, "pos"));
        long rev = BridgeJson.getLong(payload, "revision", 1L);
        Map<String, Object> st = BridgeJson.getObject(payload, "state");
        return new DeviceRecord(devId, wId, dim, kind, pos, rev, st);
    }
}

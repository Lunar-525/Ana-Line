package org.analine.bridge;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

public record WorldInfo(
        UUID worldId,
        String dimension,
        String worldName,
        Long seed,
        String seedHash,
        int seaLevel,
        int minY,
        int maxY
) {
    public WorldInfo(
            UUID worldId,
            String dimension,
            String worldName,
            String seedHash,
            int seaLevel,
            int minY,
            int maxY
    ) {
        this(worldId, dimension, worldName, null, seedHash, seaLevel, minY, maxY);
    }

    public WorldInfo {
        Objects.requireNonNull(worldId, "worldId");
        Objects.requireNonNull(dimension, "dimension");
        worldName = worldName == null ? "world" : worldName;
        seedHash = seedHash == null ? "" : seedHash;
    }

    public String key() {
        return worldId + "|" + dimension;
    }

    public Map<String, Object> toPayload() {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("worldId", worldId.toString());
        map.put("dimension", dimension);
        map.put("worldName", worldName);
        if (seed != null) {
            map.put("seed", seed);
        }
        map.put("seedHash", seedHash);
        map.put("seaLevel", seaLevel);
        map.put("minY", minY);
        map.put("maxY", maxY);
        return map;
    }
}

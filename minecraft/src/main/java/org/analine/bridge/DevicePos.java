package org.analine.bridge;

import java.util.LinkedHashMap;
import java.util.Map;

public record DevicePos(int x, int y, int z) {
    public Map<String, Object> toMap() {
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("x", x);
        map.put("y", y);
        map.put("z", z);
        return map;
    }

    public static DevicePos fromMap(Map<String, Object> map) {
        if (map == null) {
            return new DevicePos(0, 0, 0);
        }
        return new DevicePos(
                BridgeJson.getInt(map, "x", 0),
                BridgeJson.getInt(map, "y", 0),
                BridgeJson.getInt(map, "z", 0)
        );
    }
}

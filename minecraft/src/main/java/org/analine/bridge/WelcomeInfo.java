package org.analine.bridge;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;

public record WelcomeInfo(
        String sessionId,
        int protocolVersion,
        String serverVersion,
        long heartbeatIntervalMs,
        long heartbeatTimeoutMs,
        long serverSample,
        List<String> capabilities
) {
    public static WelcomeInfo fromPayload(Map<String, Object> payload) {
        List<String> caps = new ArrayList<>();
        List<Object> rawCaps = BridgeJson.getList(payload, "capabilities");
        if (rawCaps != null) {
            for (Object item : rawCaps) {
                if (item != null) caps.add(String.valueOf(item));
            }
        }
        return new WelcomeInfo(
                BridgeJson.getString(payload, "sessionId", ""),
                BridgeJson.getInt(payload, "protocolVersion", 0),
                BridgeJson.getString(payload, "serverVersion", ""),
                BridgeJson.getLong(payload, "heartbeatIntervalMs", 5_000L),
                BridgeJson.getLong(payload, "heartbeatTimeoutMs", 15_000L),
                BridgeJson.getLong(payload, "serverSample", 0L),
                Collections.unmodifiableList(caps)
        );
    }
}

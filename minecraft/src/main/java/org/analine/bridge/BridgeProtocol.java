package org.analine.bridge;

import java.util.LinkedHashMap;
import java.util.Map;

public final class BridgeProtocol {
    public static final int MIN_PROTOCOL_VERSION = 1;
    public static final int MAX_PROTOCOL_VERSION = 1;
    public static final String SUBPROTOCOL = "analine-bridge.v1";
    public static final int DEFAULT_PORT = 19841;

    public static final String TYPE_HELLO = "hello";
    public static final String TYPE_WELCOME = "welcome";
    public static final String TYPE_PING = "ping";
    public static final String TYPE_PONG = "pong";
    public static final String TYPE_WORLD_REGISTER = "world_register";
    public static final String TYPE_WORLD_REGISTERED = "world_registered";
    public static final String TYPE_WORLD_UNREGISTER = "world_unregister";
    public static final String TYPE_WORLD_UNREGISTERED = "world_unregistered";
    public static final String TYPE_DEVICE_UPSERT = "device_upsert";
    public static final String TYPE_DEVICE_PATCH = "device_patch";
    public static final String TYPE_DEVICE_REMOVE = "device_remove";
    public static final String TYPE_DEVICE_STATE = "device_state";
    public static final String TYPE_DEVICE_REMOVED = "device_removed";
    public static final String TYPE_DEVICE_SYNC_REQUEST = "device_sync_request";
    public static final String TYPE_DEVICE_SNAPSHOT = "device_snapshot";
    public static final String TYPE_DEVICE_TELEMETRY = "device_telemetry";
    public static final String TYPE_DEVICE_CONTROL = "device_control";
    public static final String TYPE_PLAYER_DISCONNECTED = "player_disconnected";
    public static final String TYPE_ERROR = "error";

    private BridgeProtocol() {}

    public static Map<String, Object> envelope(String type, String reqId, Map<String, Object> payload) {
        Map<String, Object> env = new LinkedHashMap<>();
        env.put("type", type);
        if (reqId != null && !reqId.isEmpty()) {
            env.put("reqId", reqId);
        }
        env.put("ts", System.currentTimeMillis());
        env.put("payload", payload);
        return env;
    }
}

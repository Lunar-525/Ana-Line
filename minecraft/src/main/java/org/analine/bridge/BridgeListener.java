package org.analine.bridge;

import java.util.List;
import java.util.Map;
import java.util.UUID;

public interface BridgeListener {
    default void onStateChanged(BridgeState previous, BridgeState current) {}
    default void onWelcome(WelcomeInfo welcome) {}
    default void onWorldRegistered(WorldInfo world, long revision, List<DeviceRecord> existingDevices) {}
    default void onDeviceUpdated(DeviceRecord device) {}
    default void onDeviceRemoved(UUID deviceId, UUID worldId, String dimension) {}
    default void onDeviceSnapshot(UUID worldId, String dimension, List<DeviceRecord> devices) {}
    default void onDeviceTelemetry(DeviceTelemetry telemetry) {}
    default void onAudioFrame(AlmpAudioFrame frame) {}
    default void onDeviceControl(UUID deviceId, UUID playerId, String playerName, Map<String, Object> state) {}
    default void onPlayerDisconnected(UUID playerId, String playerName) {}
    default void onError(String code, String message) {}
}

package org.analine.mc;

import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import org.analine.bridge.AlmpAudioFrame;
import org.analine.bridge.AnaLineBridgeClient;
import org.analine.bridge.BridgeConfig;
import org.analine.bridge.BridgeListener;
import org.analine.bridge.BridgeState;
import org.analine.bridge.BridgeVoiceAudio;
import org.analine.bridge.DevicePos;
import org.analine.bridge.DeviceRecord;
import org.analine.bridge.DeviceTelemetry;
import org.analine.bridge.WorldInfo;
import org.analine.mc.radio.RadioBackend;
import org.analine.mc.radio.RadioDeviceData;

/**
 * Server and client lifecycle bridge connecting in-world ANA-LINE blocks (SignalTest, Creative TX, Creative RX)
 * to the ANA-LINE Bridge Server (ws://127.0.0.1:19841/ws by default).
 */
public final class BridgeRuntime {
    static String urlOverride() {
        String value = readSetting("analine.bridge.url", "ANALINE_BRIDGE_URL");
        return value == null || value.isBlank() ? null : value;
    }

    private static final int WATERFALL_ROWS = 48;
    private static final Object LOCK = new Object();
    private static final Object PLAYER_LOCK = new Object();
    private static final AtomicBoolean SHUTDOWN_HOOK_ADDED = new AtomicBoolean(false);
    private static final ConcurrentHashMap<UUID, DeviceTelemetry> TELEMETRY = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<UUID, Deque<int[]>> WATERFALL = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<UUID, DeviceRecord> REMOTE_DEVICES = new ConcurrentHashMap<>();
    private static final BridgeVoiceAudio VOICE = new BridgeVoiceAudio();

    private static volatile String loaderName = "unknown";
    private static volatile String activeWorldKey;
    private static volatile MinecraftServer activeServer;
    private static volatile String serverEndpointUrl = HostSettings.DEFAULT;
    private static volatile AnaLineBridgeClient client;
    private static volatile AnaLineBridgeClient playerClient;

    static {
        String[] audio = HostSettings.readAudioDevices();
        VOICE.setInputDevice(audio[0]);
        VOICE.setOutputDevice(audio[1]);
        VOICE.setBufferMs(HostSettings.readAudioBufferMs());
    }

    private BridgeRuntime() {}

    public static void configureLoader(String loader) {
        if (loader != null && !loader.isEmpty()) {
            loaderName = loader;
        }
    }

    public static String advertisedHostUrl() {
        return serverEndpointUrl;
    }

    public static void applyAudioDevices(String inputDevice, String outputDevice) {
        VOICE.setInputDevice(inputDevice);
        VOICE.setOutputDevice(outputDevice);
    }

    public static void applyAudioSettings(String inputDevice, String outputDevice, int bufferMs) {
        VOICE.setInputDevice(inputDevice);
        VOICE.setOutputDevice(outputDevice);
        VOICE.setBufferMs(bufferMs);
    }

    public static BridgeState bridgeState() {
        AnaLineBridgeClient active = activeAudioOrUiClient();
        return active == null ? BridgeState.DISCONNECTED : active.state();
    }

    public static String bridgeError() {
        AnaLineBridgeClient active = activeAudioOrUiClient();
        return active == null ? "" : active.lastError();
    }

    public static boolean isDeviceOnline(UUID deviceId) {
        if (deviceId == null) return false;
        AnaLineBridgeClient active = activeAudioOrUiClient();
        if (active == null || active.state() != BridgeState.CONNECTED) return false;
        if (REMOTE_DEVICES.containsKey(deviceId) || TELEMETRY.containsKey(deviceId)) return true;
        return client != null && client.state() == BridgeState.CONNECTED;
    }

    public static DeviceRecord latestRemoteDevice(UUID deviceId) {
        return deviceId == null ? null : REMOTE_DEVICES.get(deviceId);
    }

    public static void onSignalBlockPlaced(ServerLevel level, BlockPos pos) {
        AnaLineBridgeClient active = ensureConnected(level);
        if (active == null) {
            return;
        }
        WorldInfo world = registerWorldIfNeeded(active, level);
        UUID deviceId = deterministicDeviceId(world.worldId(), world.dimension(), pos);
        Map<String, Object> state = new LinkedHashMap<>();
        state.put("lightLevel", 7);
        state.put("powered", true);
        DeviceRecord record = new DeviceRecord(
                deviceId,
                world.worldId(),
                world.dimension(),
                SignalTest.NAME,
                new DevicePos(pos.getX(), pos.getY(), pos.getZ()),
                0L,
                state
        );
        active.trackAndSyncDevice(record);
    }

    public static void onSignalBlockRemoved(ServerLevel level, BlockPos pos) {
        AnaLineBridgeClient active = client;
        if (active == null) {
            return;
        }
        WorldInfo world = buildWorldInfo(level);
        UUID deviceId = deterministicDeviceId(world.worldId(), world.dimension(), pos);
        active.removeDevice(deviceId).exceptionally(err -> null);
    }

    public static void syncRadioDevice(ServerLevel level, BlockPos pos, RadioDeviceData data) {
        AnaLineBridgeClient active = ensureConnected(level);
        if (active == null || data == null) {
            return;
        }
        WorldInfo world = registerWorldIfNeeded(active, level);
        DeviceRecord record = new DeviceRecord(
                data.deviceId(),
                world.worldId(),
                world.dimension(),
                data.kind(),
                new DevicePos(pos.getX(), pos.getY(), pos.getZ()),
                0L,
                data.toStateMap()
        );
        active.trackAndSyncDevice(record);
    }

    public static void removeRadioDevice(ServerLevel level, UUID deviceId) {
        AnaLineBridgeClient active = client;
        if (active == null || deviceId == null) {
            return;
        }
        TELEMETRY.remove(deviceId);
        WATERFALL.remove(deviceId);
        REMOTE_DEVICES.remove(deviceId);
        active.removeDevice(deviceId).exceptionally(err -> null);
    }

    /**
     * Connects a remote LAN / Dedicated Server player client independently to the Bridge Host
     * for multiplayer device control, live telemetry, and per-player voice audio.
     * URL priority: JVM/env override > player manual non-default config > server advertised URL > default.
     */
    public static boolean ensurePlayerConnected(UUID playerId, String playerName,
                                                String serverAdvertisedUrl, String mcVersion) {
        String enabled = readSetting("analine.bridge.enabled", "ANALINE_BRIDGE_ENABLED");
        if ("false".equalsIgnoreCase(enabled) || "0".equals(enabled)) {
            return false;
        }
        String resolvedUrl = resolvePlayerHostUrl(serverAdvertisedUrl);
        URI endpoint;
        try {
            endpoint = URI.create(resolvedUrl);
        } catch (IllegalArgumentException ignored) {
            return false;
        }
        AnaLineBridgeClient existing = playerClient;
        if (existing != null && existing.state() != BridgeState.CLOSED
                && existing.config().endpoint().equals(endpoint)) {
            return true;
        }
        synchronized (PLAYER_LOCK) {
            if (playerClient != null && playerClient.state() != BridgeState.CLOSED
                    && playerClient.config().endpoint().equals(endpoint)) {
                return true;
            }
            if (playerClient != null) {
                playerClient.close();
                playerClient = null;
            }
            String override = urlOverride();
            String token = readSetting("analine.bridge.token", "ANALINE_BRIDGE_TOKEN");
            if (override == null && !HostSettings.DEFAULT.equals(resolvedUrl)) {
                token = null;
            }
            BridgeConfig config = BridgeConfig.builder(endpoint)
                    .clientName("analine-player-" + (playerName == null ? "mc" : playerName))
                    .platform("minecraft-" + loaderName)
                    .modVersion("0.1.0")
                    .mcVersion(mcVersion == null ? "unknown" : mcVersion)
                    .sessionRole("player")
                    .playerIdentity(playerId, playerName)
                    .authToken(token == null ? "" : token)
                    .reconnectBackoffMs(1_000L, 5_000L)
                    .build();
            AnaLineBridgeClient created = new AnaLineBridgeClient(config);
            created.addListener(createTelemetryAndAudioListener());
            playerClient = created;
            ensureShutdownHook();
            created.connect().exceptionally(err -> null);
            return true;
        }
    }

    public static void sendRemoteControl(UUID deviceId, RadioDeviceData data) {
        AnaLineBridgeClient active = playerClient;
        if (active == null || deviceId == null || data == null) {
            return;
        }
        active.sendDeviceControl(deviceId, data.toStateMap());
    }

    public static void disconnectPlayerClient() {
        VOICE.shutdown();
        synchronized (PLAYER_LOCK) {
            AnaLineBridgeClient active = playerClient;
            playerClient = null;
            if (active != null) {
                active.close();
            }
        }
    }

    public static DeviceTelemetry latestTelemetry(UUID deviceId) {
        return deviceId == null ? null : TELEMETRY.get(deviceId);
    }

    public static List<int[]> waterfallHistory(UUID deviceId) {
        if (deviceId == null) {
            return Collections.emptyList();
        }
        Deque<int[]> q = WATERFALL.get(deviceId);
        if (q == null) {
            return Collections.emptyList();
        }
        synchronized (q) {
            return new ArrayList<>(q);
        }
    }

    public static void startVoiceCapture(UUID txDeviceId) {
        AnaLineBridgeClient active = activeAudioOrUiClient();
        if (active == null || txDeviceId == null) {
            return;
        }
        VOICE.startCapture(txDeviceId, active::sendAudioFrame);
    }

    public static void stopVoiceCapture() {
        VOICE.stopCapture();
    }

    public static void setMonitoringRx(UUID rxDeviceId) {
        VOICE.setMonitoringRx(rxDeviceId);
    }

    public static void setSpatialAudioProvider(BridgeVoiceAudio.SpatialGainProvider provider) {
        VOICE.setSpatialGainProvider(provider);
    }

    public static void shutdown() {
        disconnectPlayerClient();
        synchronized (LOCK) {
            AnaLineBridgeClient active = client;
            client = null;
            activeServer = null;
            activeWorldKey = null;
            TELEMETRY.clear();
            WATERFALL.clear();
            REMOTE_DEVICES.clear();
            if (active != null) {
                active.close();
            }
        }
    }

    private static AnaLineBridgeClient activeAudioOrUiClient() {
        AnaLineBridgeClient p = playerClient;
        if (p != null && p.state() != BridgeState.CLOSED) {
            return p;
        }
        return client;
    }

    private static String resolvePlayerHostUrl(String serverAdvertisedUrl) {
        String override = urlOverride();
        if (override != null) {
            return override.trim();
        }
        String localPref = HostSettings.read();
        if (!HostSettings.DEFAULT.equals(localPref)) {
            return localPref;
        }
        if (serverAdvertisedUrl != null && !serverAdvertisedUrl.isBlank()) {
            try {
                return HostSettings.validate(serverAdvertisedUrl);
            } catch (IllegalArgumentException ignored) {
            }
        }
        return HostSettings.DEFAULT;
    }

    private static AnaLineBridgeClient ensureConnected(ServerLevel level) {
        String enabled = readSetting("analine.bridge.enabled", "ANALINE_BRIDGE_ENABLED");
        if ("false".equalsIgnoreCase(enabled) || "0".equals(enabled)) {
            return null;
        }
        activeServer = level.getServer();
        AnaLineBridgeClient existing = client;
        if (existing != null && existing.state() != BridgeState.CLOSED) {
            return existing;
        }
        synchronized (LOCK) {
            if (client != null && client.state() != BridgeState.CLOSED) {
                return client;
            }
            String override = urlOverride();
            String rawUrl = override != null ? override
                    : level.getServer().isDedicatedServer() ? HostSettings.DEFAULT : HostSettings.read();
            URI endpoint;
            try {
                endpoint = URI.create(rawUrl.trim());
            } catch (IllegalArgumentException ignored) {
                return null;
            }
            serverEndpointUrl = rawUrl.trim();
            String token = readSetting("analine.bridge.token", "ANALINE_BRIDGE_TOKEN");
            // Never forward a deployment token to a player-selected endpoint.
            if (override == null && !HostSettings.DEFAULT.equals(rawUrl)) token = null;
            String mcVersion = level.getServer().getServerVersion();
            BridgeConfig config = BridgeConfig.builder(endpoint)
                    .clientName("analine-mc-" + mcVersion + "-" + loaderName)
                    .platform("minecraft-" + loaderName)
                    .modVersion("0.1.0")
                    .mcVersion(mcVersion)
                    .sessionRole("server")
                    .authToken(token == null ? "" : token)
                    .reconnectBackoffMs(1_000L, 5_000L)
                    .build();
            AnaLineBridgeClient created = new AnaLineBridgeClient(config);
            BridgeListener baseListener = createTelemetryAndAudioListener();
            created.addListener(new BridgeListener() {
                @Override
                public void onDeviceUpdated(DeviceRecord device) {
                    baseListener.onDeviceUpdated(device);
                }

                @Override
                public void onDeviceRemoved(UUID deviceId, UUID worldId, String dimension) {
                    baseListener.onDeviceRemoved(deviceId, worldId, dimension);
                }

                @Override
                public void onDeviceTelemetry(DeviceTelemetry telemetry) {
                    baseListener.onDeviceTelemetry(telemetry);
                }

                @Override
                public void onAudioFrame(AlmpAudioFrame frame) {
                    baseListener.onAudioFrame(frame);
                }

                @Override
                public void onDeviceControl(UUID deviceId, UUID playerId, String playerName, Map<String, Object> state) {
                    RadioBackend.handleRemoteControl(activeServer, deviceId, playerId, state);
                }

                @Override
                public void onPlayerDisconnected(UUID playerId, String playerName) {
                    RadioBackend.releasePlayerPtt(activeServer, playerId);
                }
            });
            client = created;
            ensureShutdownHook();
            created.connect().exceptionally(err -> null);
            return created;
        }
    }

    private static BridgeListener createTelemetryAndAudioListener() {
        return new BridgeListener() {
            @Override
            public void onDeviceUpdated(DeviceRecord device) {
                REMOTE_DEVICES.put(device.deviceId(), device);
            }

            @Override
            public void onDeviceRemoved(UUID deviceId, UUID worldId, String dimension) {
                REMOTE_DEVICES.remove(deviceId);
                TELEMETRY.remove(deviceId);
                WATERFALL.remove(deviceId);
            }

            @Override
            public void onDeviceTelemetry(DeviceTelemetry telemetry) {
                TELEMETRY.put(telemetry.deviceId(), telemetry);
                int[] bins = telemetry.waterfallBins();
                if (bins.length > 0) {
                    Deque<int[]> q = WATERFALL.computeIfAbsent(telemetry.deviceId(), k -> new ArrayDeque<>());
                    synchronized (q) {
                        q.addFirst(bins);
                        while (q.size() > WATERFALL_ROWS) {
                            q.removeLast();
                        }
                    }
                }
            }

            @Override
            public void onAudioFrame(AlmpAudioFrame frame) {
                VOICE.playRxFrame(frame);
            }
        };
    }

    private static void ensureShutdownHook() {
        if (SHUTDOWN_HOOK_ADDED.compareAndSet(false, true)) {
            Runtime.getRuntime().addShutdownHook(new Thread(BridgeRuntime::shutdown, "analine-bridge-shutdown"));
        }
    }

    private static WorldInfo registerWorldIfNeeded(AnaLineBridgeClient active, ServerLevel level) {
        WorldInfo info = buildWorldInfo(level);
        if (!info.key().equals(activeWorldKey)) {
            activeWorldKey = info.key();
            active.registerWorld(info).exceptionally(err -> null);
        }
        return info;
    }

    private static WorldInfo buildWorldInfo(ServerLevel level) {
        String levelName = level.getServer().getWorldData().getLevelName();
        long rawSeed = level.getSeed();
        String seedHash = sha256Hex(Long.toString(rawSeed));
        String dimension = level.dimension().location().toString();
        UUID worldId = UUID.nameUUIDFromBytes(
                ("analine:world:" + levelName + ":" + seedHash).getBytes(StandardCharsets.UTF_8)
        );
        return new WorldInfo(
                worldId,
                dimension,
                levelName,
                rawSeed,
                seedHash,
                level.getSeaLevel(),
                level.getMinBuildHeight(),
                level.getMaxBuildHeight()
        );
    }

    private static UUID deterministicDeviceId(UUID worldId, String dimension, BlockPos pos) {
        String key = "analine:device:" + worldId + ":" + dimension + ":"
                + pos.getX() + "," + pos.getY() + "," + pos.getZ();
        return UUID.nameUUIDFromBytes(key.getBytes(StandardCharsets.UTF_8));
    }

    private static String readSetting(String sysProp, String envVar) {
        String v = System.getProperty(sysProp);
        if (v != null && !v.isBlank()) {
            return v;
        }
        return System.getenv(envVar);
    }

    private static String sha256Hex(String input) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] digest = md.digest(input.getBytes(StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder(digest.length * 2);
            for (byte b : digest) {
                sb.append(Character.forDigit((b >> 4) & 0xF, 16));
                sb.append(Character.forDigit(b & 0xF, 16));
            }
            return sb.toString();
        } catch (NoSuchAlgorithmException e) {
            return "";
        }
    }
}

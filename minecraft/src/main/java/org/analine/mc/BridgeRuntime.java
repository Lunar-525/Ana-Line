package org.analine.mc;

import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import org.analine.bridge.AnaLineBridgeClient;
import org.analine.bridge.BridgeConfig;
import org.analine.bridge.BridgeState;
import org.analine.bridge.DevicePos;
import org.analine.bridge.DeviceRecord;
import org.analine.bridge.WorldInfo;

/**
 * Server-side Minecraft lifecycle bridge connecting in-world ANA-LINE blocks
 * to the local ANA-LINE App MC Host (ws://127.0.0.1:19841/ws by default).
 * Override via ANALINE_BRIDGE_URL / -Danaline.bridge.url, or disable via
 * ANALINE_BRIDGE_ENABLED=false / -Danaline.bridge.enabled=false.
 */
public final class BridgeRuntime {
    private static final String DEFAULT_BRIDGE_URL = "ws://127.0.0.1:19841/ws";
    private static final Object LOCK = new Object();
    private static final Set<String> REGISTERED_WORLDS = ConcurrentHashMap.newKeySet();
    private static final AtomicBoolean SHUTDOWN_HOOK_ADDED = new AtomicBoolean(false);

    private static volatile String loaderName = "unknown";
    private static volatile AnaLineBridgeClient client;

    private BridgeRuntime() {}

    public static void configureLoader(String loader) {
        if (loader != null && !loader.isEmpty()) {
            loaderName = loader;
        }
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

    public static void shutdown() {
        synchronized (LOCK) {
            AnaLineBridgeClient active = client;
            client = null;
            REGISTERED_WORLDS.clear();
            if (active != null) {
                active.close();
            }
        }
    }

    private static AnaLineBridgeClient ensureConnected(ServerLevel level) {
        String enabled = readSetting("analine.bridge.enabled", "ANALINE_BRIDGE_ENABLED");
        if ("false".equalsIgnoreCase(enabled) || "0".equals(enabled)) {
            return null;
        }
        String rawUrl = readSetting("analine.bridge.url", "ANALINE_BRIDGE_URL");
        if (rawUrl == null || rawUrl.isBlank()) {
            rawUrl = DEFAULT_BRIDGE_URL;
        }
        AnaLineBridgeClient existing = client;
        if (existing != null && existing.state() != BridgeState.CLOSED) {
            return existing;
        }
        synchronized (LOCK) {
            if (client != null && client.state() != BridgeState.CLOSED) {
                return client;
            }
            URI endpoint;
            try {
                endpoint = URI.create(rawUrl.trim());
            } catch (IllegalArgumentException ignored) {
                return null;
            }
            String token = readSetting("analine.bridge.token", "ANALINE_BRIDGE_TOKEN");
            String mcVersion = level.getServer().getServerVersion();
            BridgeConfig config = BridgeConfig.builder(endpoint)
                    .clientName("analine-mc-" + mcVersion + "-" + loaderName)
                    .platform("minecraft-" + loaderName)
                    .modVersion("0.1.0")
                    .mcVersion(mcVersion)
                    .authToken(token == null ? "" : token)
                    .reconnectBackoffMs(1_000L, 5_000L)
                    .build();
            AnaLineBridgeClient created = new AnaLineBridgeClient(config);
            client = created;
            if (SHUTDOWN_HOOK_ADDED.compareAndSet(false, true)) {
                Runtime.getRuntime().addShutdownHook(new Thread(BridgeRuntime::shutdown, "analine-bridge-shutdown"));
            }
            created.connect().exceptionally(err -> null);
            return created;
        }
    }

    private static WorldInfo registerWorldIfNeeded(AnaLineBridgeClient active, ServerLevel level) {
        WorldInfo info = buildWorldInfo(level);
        if (REGISTERED_WORLDS.add(info.key())) {
            active.registerWorld(info).exceptionally(err -> null);
        }
        return info;
    }

    private static WorldInfo buildWorldInfo(ServerLevel level) {
        String levelName = level.getServer().getWorldData().getLevelName();
        String seedHash = sha256Hex(Long.toString(level.getSeed()));
        String dimension = level.dimension().location().toString();
        UUID worldId = UUID.nameUUIDFromBytes(
                ("analine:world:" + levelName + ":" + seedHash).getBytes(StandardCharsets.UTF_8)
        );
        return new WorldInfo(
                worldId,
                dimension,
                levelName,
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

package org.analine.mc.radio;

import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.ChunkPos;

/**
 * Reference-counted chunk force-loader for distant repeater / transceiver blocks.
 * Uses vanilla ServerLevel.setChunkForced so it works identically on 1.20.1 & 1.21.1
 * across Fabric, Forge, and NeoForge without loader-specific chunk ticket APIs.
 */
public final class RepeaterChunkForcer {
    private record ChunkKey(String dimension, int chunkX, int chunkZ) {}

    private static final ConcurrentHashMap<ChunkKey, Set<UUID>> OWNERS = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<UUID, ChunkKey> DEVICE_CHUNK = new ConcurrentHashMap<>();

    private RepeaterChunkForcer() {}

    public static void update(ServerLevel level, BlockPos pos, UUID deviceId, boolean forceLoad) {
        if (level == null || pos == null || deviceId == null) {
            return;
        }
        if (!forceLoad) {
            release(level, deviceId);
            return;
        }
        ChunkPos cp = new ChunkPos(pos);
        ChunkKey nextKey = new ChunkKey(level.dimension().location().toString(), cp.x, cp.z);
        ChunkKey prevKey = DEVICE_CHUNK.put(deviceId, nextKey);
        if (prevKey != null && !prevKey.equals(nextKey)) {
            removeOwner(level, prevKey, deviceId);
        }
        Set<UUID> set = OWNERS.computeIfAbsent(nextKey, k -> ConcurrentHashMap.newKeySet());
        boolean firstInChunk = set.isEmpty();
        set.add(deviceId);
        if (firstInChunk) {
            level.setChunkForced(cp.x, cp.z, true);
        }
    }

    public static void release(ServerLevel level, UUID deviceId) {
        if (level == null || deviceId == null) {
            return;
        }
        ChunkKey prev = DEVICE_CHUNK.remove(deviceId);
        if (prev != null) {
            removeOwner(level, prev, deviceId);
        }
    }

    private static void removeOwner(ServerLevel level, ChunkKey key, UUID deviceId) {
        Set<UUID> set = OWNERS.get(key);
        if (set == null) {
            return;
        }
        set.remove(deviceId);
        if (set.isEmpty()) {
            OWNERS.remove(key, set);
            level.setChunkForced(key.chunkX(), key.chunkZ(), false);
        }
    }
}

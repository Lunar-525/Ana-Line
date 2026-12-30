package org.analine.mc.radio;

import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import net.minecraft.client.Minecraft;
import net.minecraft.client.multiplayer.ClientLevel;
import net.minecraft.core.BlockPos;
import org.analine.mc.BridgeRuntime;

/**
 * Client-side 3D world-space audio tracker for placed radio blocks.
 * Sound is emitted directly from powered RX / TRX blocks in the world with distance attenuation
 * and stereo panning relative to the player's position and look direction — no GUI required.
 */
public final class WorldRadioAudio {
    private static final double REF_DISTANCE = 2.0;
    private static final double MAX_DISTANCE = 24.0;

    private static final ConcurrentHashMap<UUID, BlockPos> LOADED_CLIENT_RADIOS = new ConcurrentHashMap<>();
    private static volatile ClientLevel trackedLevel;
    private static volatile boolean providerInstalled;

    private WorldRadioAudio() {}

    public static void onClientBlockLoaded(RadioBlockEntity be) {
        if (be == null || be.isRemoved() || be.getLevel() == null || !be.getLevel().isClientSide) {
            return;
        }
        if (!(be.getLevel() instanceof ClientLevel clientLevel)) {
            return;
        }
        if (trackedLevel != clientLevel) {
            LOADED_CLIENT_RADIOS.clear();
            trackedLevel = clientLevel;
        }
        if (!providerInstalled) {
            providerInstalled = true;
            BridgeRuntime.setSpatialAudioProvider(WorldRadioAudio::computeSpatialGain);
        }
        if (be.data().isReceiver()) {
            LOADED_CLIENT_RADIOS.put(be.data().deviceId(), be.getBlockPos().immutable());
            // On LAN / Dedicated servers, connect the player's audio Bridge automatically
            // so nearby radio blocks emit sound even without opening their GUI.
            Minecraft mc = Minecraft.getInstance();
            if (mc.getSingleplayerServer() == null && mc.player != null) {
                BridgeRuntime.ensurePlayerConnected(
                        mc.player.getUUID(),
                        mc.player.getName().getString(),
                        be.advertisedHostUrl(),
                        mc.getLaunchedVersion()
                );
            }
        }
    }

    public static void onClientBlockRemoved(UUID deviceId) {
        if (deviceId != null) {
            LOADED_CLIENT_RADIOS.remove(deviceId);
        }
    }

    public static void clear() {
        LOADED_CLIENT_RADIOS.clear();
        trackedLevel = null;
    }

    private static float[] computeSpatialGain(UUID deviceId) {
        if (deviceId == null) {
            return null;
        }
        Minecraft mc = Minecraft.getInstance();
        ClientLevel level = mc.level;
        var player = mc.player;
        if (level == null || player == null || level != trackedLevel) {
            if (level == null && !LOADED_CLIENT_RADIOS.isEmpty()) {
                LOADED_CLIENT_RADIOS.clear();
                trackedLevel = null;
            }
            return null;
        }
        BlockPos pos = LOADED_CLIENT_RADIOS.get(deviceId);
        if (pos == null || !level.hasChunkAt(pos)) {
            return null;
        }
        if (!(level.getBlockEntity(pos) instanceof RadioBlockEntity be)
                || be.isRemoved()
                || !be.data().deviceId().equals(deviceId)
                || !be.data().powered()
                || !be.data().isReceiver()) {
            return null;
        }

        double dx = (pos.getX() + 0.5) - player.getX();
        double dy = (pos.getY() + 0.5) - player.getEyeY();
        double dz = (pos.getZ() + 0.5) - player.getZ();
        double dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
        if (dist >= MAX_DISTANCE) {
            return null;
        }

        float atten;
        if (dist <= REF_DISTANCE) {
            atten = 1.0f;
        } else {
            double norm = Math.max(0.0, 1.0 - (dist - REF_DISTANCE) / (MAX_DISTANCE - REF_DISTANCE));
            atten = (float) Math.pow(norm, 1.6);
        }

        double yawRad = Math.toRadians(player.getYRot());
        double rightX = -Math.cos(yawRad);
        double rightZ = -Math.sin(yawRad);
        double horiz = Math.hypot(dx, dz);
        double pan = horiz > 0.25 ? Math.max(-1.0, Math.min(1.0, (dx * rightX + dz * rightZ) / horiz)) : 0.0;
        double angle = (pan + 1.0) * (Math.PI * 0.25);
        float left = atten * (float) (0.15 + 0.85 * Math.cos(angle));
        float right = atten * (float) (0.15 + 0.85 * Math.sin(angle));
        return new float[]{left, right};
    }
}

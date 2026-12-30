package org.analine.mc.radio;

import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import org.analine.mc.BridgeRuntime;

/** Server thread only. A session identifies a particular radio, never just a coordinate. */
public final class RadioBackend {
    private RadioBackend() {}

    private static RadioBlockEntity resolve(ServerLevel level, BlockPos pos, ServerPlayer player) {
        if (player == null || player.level() != level || !player.isAlive() || player.isSpectator()
                || player.distanceToSqr(pos.getX()+0.5, pos.getY()+0.5, pos.getZ()+0.5) > 64
                || !level.hasChunkAt(pos) || !level.mayInteract(player, pos)) return null;
        return level.getBlockEntity(pos) instanceof RadioBlockEntity radio && !radio.isRemoved()
                ? radio : null;
    }

    public static RadioDeviceData read(ServerLevel level, BlockPos pos, ServerPlayer player) {
        RadioBlockEntity radio = resolve(level, pos, player);
        return radio == null ? null : radio.data().copy();
    }

    public static boolean submit(ServerLevel level, BlockPos pos, ServerPlayer player,
                                 UUID expected, RadioDeviceData next) {
        RadioBlockEntity radio = resolve(level, pos, player);
        if (radio == null || !radio.data().deviceId().equals(expected)
                || !next.deviceId().equals(expected) || next.isTransmitter() != radio.data().isTransmitter()
                || !java.util.Arrays.asList(RadioDeviceData.MODES).contains(next.mode())
                || !java.util.Arrays.asList(RadioDeviceData.ANTENNA_TYPES).contains(next.antennaType())) return false;
        radio.applyData(next);
        return true;
    }

    static void publish(ServerLevel level, BlockPos pos, RadioDeviceData data) {
        BridgeRuntime.syncRadioDevice(level, pos, data);
    }

    static void withdraw(ServerLevel level, UUID id) {
        BridgeRuntime.removeRadioDevice(level, id);
    }
}

package org.analine.mc.radio;

import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import org.analine.mc.BridgeRuntime;

/**
 * Server thread authoritative controller for radio devices.
 * Validates player distance/permissions/UUID/spec, handles PTT holder conflicts,
 * processes remote multiplayer device_control requests, and releases PTT on player disconnect.
 */
public final class RadioBackend {
    private record LoadedRadio(ServerLevel level, BlockPos pos) {}

    private static final ConcurrentHashMap<UUID, LoadedRadio> LOADED = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<UUID, UUID> PTT_HOLDER = new ConcurrentHashMap<>();
    private static volatile MinecraftServer activeServer;
    private static final ScheduledExecutorService PTT_WATCHDOG = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "analine-ptt-watchdog");
        t.setDaemon(true);
        return t;
    });

    static {
        PTT_WATCHDOG.scheduleAtFixedRate(RadioBackend::checkPttHolders, 500L, 500L, TimeUnit.MILLISECONDS);
    }

    private RadioBackend() {}

    private static RadioBlockEntity resolve(ServerLevel level, BlockPos pos, ServerPlayer player) {
        if (player == null || player.level() != level || !player.isAlive() || player.isSpectator()
                || player.distanceToSqr(pos.getX() + 0.5, pos.getY() + 0.5, pos.getZ() + 0.5) > 64.0
                || !level.hasChunkAt(pos) || !level.mayInteract(player, pos)) {
            return null;
        }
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
                || !next.deviceId().equals(expected)
                || next.role() != radio.data().role()) {
            return false;
        }
        RadioDeviceSpec spec = RadioDeviceRegistry.get(radio.data().kind());
        if (spec == null || !spec.supports(next)) {
            return false;
        }
        UUID playerId = player.getUUID();
        if (next.isTransmitter()) {
            UUID currentHolder = PTT_HOLDER.get(expected);
            if (next.ptt() && next.powered()) {
                if (currentHolder != null && !currentHolder.equals(playerId)) {
                    // Another player currently holds PTT on this TX; preserve their PTT lock
                    next.setPtt(radio.data().ptt());
                } else {
                    PTT_HOLDER.put(expected, playerId);
                }
            } else if (currentHolder == null || currentHolder.equals(playerId)) {
                PTT_HOLDER.remove(expected);
            } else {
                // Non-holder editing frequency/power while another player holds PTT keeps PTT active
                next.setPtt(radio.data().ptt());
            }
        }
        radio.applyData(next);
        return true;
    }

    public static void handleRemoteControl(MinecraftServer server, UUID deviceId, UUID playerId,
                                           Map<String, Object> stateMap) {
        if (server == null || deviceId == null || playerId == null || stateMap == null) {
            return;
        }
        LoadedRadio loc = LOADED.get(deviceId);
        if (loc == null) {
            return;
        }
        server.execute(() -> {
            ServerPlayer player = server.getPlayerList().getPlayer(playerId);
            RadioBlockEntity radio = resolve(loc.level(), loc.pos(), player);
            if (radio == null || !radio.data().deviceId().equals(deviceId)) {
                return;
            }
            RadioDeviceData edited = radio.data().copy();
            applyStateMap(edited, stateMap);
            submit(loc.level(), loc.pos(), player, deviceId, edited);
        });
    }

    public static void releasePlayerPtt(MinecraftServer server, UUID playerId) {
        if (server == null || playerId == null) {
            return;
        }
        for (Map.Entry<UUID, UUID> entry : PTT_HOLDER.entrySet()) {
            if (!playerId.equals(entry.getValue())) {
                continue;
            }
            UUID deviceId = entry.getKey();
            PTT_HOLDER.remove(deviceId, playerId);
            LoadedRadio loc = LOADED.get(deviceId);
            if (loc == null) {
                continue;
            }
            server.execute(() -> {
                if (loc.level().hasChunkAt(loc.pos())
                        && loc.level().getBlockEntity(loc.pos()) instanceof RadioBlockEntity radio
                        && !radio.isRemoved()
                        && radio.data().deviceId().equals(deviceId)
                        && radio.data().ptt()) {
                    RadioDeviceData cleared = radio.data().copy();
                    cleared.setPtt(false);
                    radio.applyData(cleared);
                }
            });
        }
    }

    private static void checkPttHolders() {
        MinecraftServer server = activeServer;
        if (server == null || PTT_HOLDER.isEmpty()) {
            return;
        }
        server.execute(() -> {
            for (Map.Entry<UUID, UUID> entry : PTT_HOLDER.entrySet()) {
                UUID deviceId = entry.getKey();
                UUID playerId = entry.getValue();
                LoadedRadio loc = LOADED.get(deviceId);
                if (loc == null) {
                    PTT_HOLDER.remove(deviceId, playerId);
                    continue;
                }
                ServerPlayer player = server.getPlayerList().getPlayer(playerId);
                if (resolve(loc.level(), loc.pos(), player) == null) {
                    PTT_HOLDER.remove(deviceId, playerId);
                    if (loc.level().hasChunkAt(loc.pos())
                            && loc.level().getBlockEntity(loc.pos()) instanceof RadioBlockEntity radio
                            && !radio.isRemoved()
                            && radio.data().deviceId().equals(deviceId)
                            && radio.data().ptt()) {
                        RadioDeviceData cleared = radio.data().copy();
                        cleared.setPtt(false);
                        radio.applyData(cleared);
                    }
                }
            }
        });
    }

    static void publish(ServerLevel level, BlockPos pos, RadioDeviceData data) {
        activeServer = level.getServer();
        LOADED.put(data.deviceId(), new LoadedRadio(level, pos.immutable()));
        BridgeRuntime.syncRadioDevice(level, pos, data);
    }

    static void withdraw(ServerLevel level, UUID id) {
        LOADED.remove(id);
        PTT_HOLDER.remove(id);
        BridgeRuntime.removeRadioDevice(level, id);
    }

    private static void applyStateMap(RadioDeviceData target, Map<String, Object> map) {
        if (map.get("frequencyHz") instanceof Number n) target.setFrequencyHz(n.doubleValue());
        if (map.get("rxFrequencyHz") instanceof Number n) target.setFrequencyHz(n.doubleValue());
        if (map.get("txFrequencyHz") instanceof Number n) target.setTxFrequencyHz(n.doubleValue());
        if (map.get("powerDbm") instanceof Number n) target.setPowerDbm(n.doubleValue());
        if (map.get("gainDb") instanceof Number n) target.setGainDb(n.doubleValue());
        if (map.get("mode") instanceof String s) target.setMode(s);
        if (map.get("antennaType") instanceof String s) target.setAntennaType(s);
        if (map.get("azimuthDeg") instanceof Number n) target.setAzimuthDeg(n.doubleValue());
        if (map.get("elevationDeg") instanceof Number n) target.setElevationDeg(n.doubleValue());
        if (map.get("antennaGainDbi") instanceof Number n) target.setAntennaGainDbi(n.doubleValue());
        if (map.get("powered") instanceof Boolean b) target.setPowered(b);
        if (map.get("ptt") instanceof Boolean b) target.setPtt(b);
        if (map.get("forceLoad") instanceof Boolean b) target.setForceLoad(b);
        if (map.get("squelchDbm") instanceof Number n) target.setSquelchDbm(n.doubleValue());
        if (map.get("snrMinDb") instanceof Number n) target.setSnrMinDb(n.doubleValue());
        if (map.get("hangMs") instanceof Number n) target.setHangMs(n.doubleValue());
        if (map.get("scriptPreset") instanceof String s) target.setScriptPreset(s);
        if (map.get("luaScript") instanceof String s) target.setLuaScript(s);
    }
}

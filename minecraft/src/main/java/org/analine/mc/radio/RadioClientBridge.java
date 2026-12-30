package org.analine.mc.radio;

import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import org.analine.mc.BridgeRuntime;

/**
 * Client-side transport supporting both singleplayer (integrated server)
 * and LAN / Dedicated Server multiplayer via BridgeRuntime's independent player session.
 */
public final class RadioClientBridge {
    private RadioClientBridge() {}

    public static void openScreen(BlockPos target, RadioDeviceData fallback) {
        Minecraft mc = Minecraft.getInstance();
        var server = mc.getSingleplayerServer();
        var world = mc.level;
        if (world == null || mc.player == null) return;
        BlockPos pos = target.immutable();

        if (server == null) {
            // Remote LAN or Dedicated Server player: read synced BlockEntity state & connect independent player Bridge session
            String advertisedHost = "";
            RadioDeviceData initial = fallback.copy();
            if (world.getBlockEntity(pos) instanceof RadioBlockEntity clientBe) {
                initial = clientBe.data().copy();
                advertisedHost = clientBe.advertisedHostUrl();
            }
            boolean connected = BridgeRuntime.ensurePlayerConnected(
                    mc.player.getUUID(),
                    mc.player.getName().getString(),
                    advertisedHost,
                    mc.getLaunchedVersion()
            );
            var id = initial.deviceId();
            mc.setScreen(RadioFrontend.create(pos, initial, !connected, edit -> {
                if (mc.level != world || mc.player == null) return;
                BridgeRuntime.sendRemoteControl(id, edit.copy());
            }));
            return;
        }

        var playerId = mc.player.getUUID();
        var dimension = world.dimension();
        var previous = mc.screen;
        server.execute(() -> {
            var level = server.getLevel(dimension);
            if (level == null) return;
            var initial = RadioBackend.read(level, pos, server.getPlayerList().getPlayer(playerId));
            if (initial == null) return;
            var id = initial.deviceId();
            mc.execute(() -> {
                if (mc.level != world || mc.screen != previous || mc.player == null) return;
                mc.setScreen(RadioFrontend.create(pos, initial, false, edit -> {
                    if (mc.level != world || mc.getSingleplayerServer() != server) return;
                    var snapshot = edit.copy();
                    server.execute(() -> RadioBackend.submit(level, pos,
                            server.getPlayerList().getPlayer(playerId), id, snapshot));
                }));
            });
        });
    }
}

package org.analine.mc.radio;

import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import net.minecraft.network.chat.Component;

/** Integrated transport. Never read a server Level from the render thread. */
public final class RadioClientBridge {
    private RadioClientBridge() {}

    public static void openScreen(BlockPos target, RadioDeviceData fallback) {
        Minecraft mc = Minecraft.getInstance();
        var server = mc.getSingleplayerServer();
        var world = mc.level;
        if (world == null || mc.player == null) return;
        BlockPos pos = target.immutable();
        if (server == null) {
            mc.player.displayClientMessage(Component.literal("ANA-LINE: local preview only"), true);
            mc.setScreen(RadioFrontend.create(pos, fallback.copy(), true, ignored -> {}));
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

package org.analine.mc.radio;

import net.minecraft.client.Minecraft;
import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;

/**
 * Client-only bridge isolated behind level.isClientSide so dedicated servers never load client classes.
 */
public final class RadioClientBridge {
    private RadioClientBridge() {}

    public static void openScreen(BlockPos pos, RadioDeviceData fallback) {
        Minecraft mc = Minecraft.getInstance();
        RadioDeviceData initial = fallback;
        MinecraftServer server = mc.getSingleplayerServer();
        if (server != null && mc.level != null) {
            ServerLevel sLevel = server.getLevel(mc.level.dimension());
            if (sLevel != null && sLevel.getBlockEntity(pos) instanceof RadioBlockEntity sbe) {
                initial = sbe.data().copy();
            }
        }
        mc.setScreen(new RadioDeviceScreen(pos, initial));
    }

    public static void pushToIntegratedServer(BlockPos pos, RadioDeviceData updated) {
        Minecraft mc = Minecraft.getInstance();
        MinecraftServer server = mc.getSingleplayerServer();
        if (server != null && mc.level != null) {
            var dim = mc.level.dimension();
            RadioDeviceData snapshot = updated.copy();
            server.execute(() -> {
                ServerLevel sLevel = server.getLevel(dim);
                if (sLevel != null && sLevel.getBlockEntity(pos) instanceof RadioBlockEntity sbe) {
                    sbe.applyData(snapshot);
                }
            });
        }
    }
}

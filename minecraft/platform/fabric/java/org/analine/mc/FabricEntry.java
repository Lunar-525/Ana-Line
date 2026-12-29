package org.analine.mc;

import net.fabricmc.fabric.api.event.lifecycle.v1.ServerLifecycleEvents;
import net.fabricmc.api.ModInitializer;
import net.minecraft.core.Registry;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;

public final class FabricEntry implements ModInitializer {
    @Override
    public void onInitialize() {
        ServerLifecycleEvents.SERVER_STARTED.register(WorldBridge::start);
        ServerLifecycleEvents.SERVER_STOPPING.register(WorldBridge::stop);
        String id = SignalTest.MOD + ":" + SignalTest.NAME;
        Registry.register(BuiltInRegistries.BLOCK, id, SignalTest.BLOCK);
        Registry.register(BuiltInRegistries.ITEM, id,
                new BlockItem(SignalTest.BLOCK, new Item.Properties()));
    }
}

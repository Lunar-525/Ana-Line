package org.analine.mc;

import net.neoforged.neoforge.common.NeoForge;
import net.neoforged.neoforge.event.server.ServerStartedEvent;
import net.neoforged.neoforge.event.server.ServerStoppingEvent;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;
import net.neoforged.fml.common.Mod;
import net.neoforged.bus.api.IEventBus;
import net.neoforged.neoforge.registries.DeferredRegister;

@Mod(SignalTest.MOD)
public final class NeoForgeEntry {
    public NeoForgeEntry(IEventBus bus) {
        NeoForge.EVENT_BUS.addListener((ServerStartedEvent event) -> WorldBridge.start(event.getServer()));
        NeoForge.EVENT_BUS.addListener((ServerStoppingEvent event) -> WorldBridge.stop(event.getServer()));
        var blocks = DeferredRegister.createBlocks(SignalTest.MOD);
        var items = DeferredRegister.createItems(SignalTest.MOD);
        blocks.register(SignalTest.NAME, () -> SignalTest.BLOCK);
        items.register(SignalTest.NAME, () -> new BlockItem(SignalTest.BLOCK, new Item.Properties()));
        blocks.register(bus);
        items.register(bus);
    }
}

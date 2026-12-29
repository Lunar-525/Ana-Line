package org.analine.mc;

import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;
import net.neoforged.fml.common.Mod;
import net.neoforged.bus.api.IEventBus;
import net.neoforged.neoforge.registries.DeferredRegister;

@Mod(SignalTest.MOD)
public final class NeoForgeEntry {
    public NeoForgeEntry(IEventBus bus) {
        BridgeRuntime.configureLoader("neoforge");
        var blocks = DeferredRegister.createBlocks(SignalTest.MOD);
        var items = DeferredRegister.createItems(SignalTest.MOD);
        blocks.register(SignalTest.NAME, () -> SignalTest.BLOCK);
        items.register(SignalTest.NAME, () -> new BlockItem(SignalTest.BLOCK, new Item.Properties()));
        blocks.register(bus);
        items.register(bus);
    }
}

package org.analine.mc;

import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;
import net.minecraftforge.fml.common.Mod;
import net.minecraftforge.fml.javafmlmod.FMLJavaModLoadingContext;
import net.minecraftforge.registries.DeferredRegister;
import net.minecraftforge.registries.ForgeRegistries;

@Mod(SignalTest.MOD)
public final class ForgeEntry {
    public ForgeEntry() {
        BridgeRuntime.configureLoader("forge");
        var bus = FMLJavaModLoadingContext.get().getModEventBus();
        var blocks = DeferredRegister.create(ForgeRegistries.BLOCKS, SignalTest.MOD);
        var items = DeferredRegister.create(ForgeRegistries.ITEMS, SignalTest.MOD);
        blocks.register(SignalTest.NAME, () -> SignalTest.BLOCK);
        items.register(SignalTest.NAME, () -> new BlockItem(SignalTest.BLOCK, new Item.Properties()));
        blocks.register(bus);
        items.register(bus);
    }
}

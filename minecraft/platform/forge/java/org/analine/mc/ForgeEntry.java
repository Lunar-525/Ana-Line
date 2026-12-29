package org.analine.mc;

import net.minecraftforge.common.MinecraftForge;
import net.minecraftforge.event.server.ServerStartedEvent;
import net.minecraftforge.event.server.ServerStoppingEvent;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.Item;
import net.minecraftforge.fml.common.Mod;
import net.minecraftforge.fml.javafmlmod.FMLJavaModLoadingContext;
import net.minecraftforge.registries.DeferredRegister;
import net.minecraftforge.registries.ForgeRegistries;

@Mod(SignalTest.MOD)
public final class ForgeEntry {
    public ForgeEntry() {
        var bus = FMLJavaModLoadingContext.get().getModEventBus();
        MinecraftForge.EVENT_BUS.addListener((ServerStartedEvent event) -> WorldBridge.start(event.getServer()));
        MinecraftForge.EVENT_BUS.addListener((ServerStoppingEvent event) -> WorldBridge.stop(event.getServer()));
        var blocks = DeferredRegister.create(ForgeRegistries.BLOCKS, SignalTest.MOD);
        var items = DeferredRegister.create(ForgeRegistries.ITEMS, SignalTest.MOD);
        blocks.register(SignalTest.NAME, () -> SignalTest.BLOCK);
        items.register(SignalTest.NAME, () -> new BlockItem(SignalTest.BLOCK, new Item.Properties()));
        blocks.register(bus);
        items.register(bus);
    }
}

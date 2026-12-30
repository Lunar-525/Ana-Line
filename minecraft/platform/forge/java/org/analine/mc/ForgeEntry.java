package org.analine.mc;

import net.minecraft.core.registries.Registries;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.CreativeModeTab;
import net.minecraft.world.item.Item;
import net.minecraftforge.fml.common.Mod;
import net.minecraftforge.fml.javafmlmod.FMLJavaModLoadingContext;
import net.minecraftforge.registries.DeferredRegister;
import net.minecraftforge.registries.ForgeRegistries;
import org.analine.mc.radio.RadioBlocks;
import org.analine.mc.radio.RadioCreativeTabs;

@Mod(SignalTest.MOD)
public final class ForgeEntry {
    public ForgeEntry() {
        BridgeRuntime.configureLoader("forge");
        org.analine.mc.radio.pack.RadioPackRegistry.loadDefault();
        if (net.minecraftforge.fml.loading.FMLEnvironment.dist.isClient()) Client.register();
        var bus = FMLJavaModLoadingContext.get().getModEventBus();
        var blocks = DeferredRegister.create(ForgeRegistries.BLOCKS, SignalTest.MOD);
        var items = DeferredRegister.create(ForgeRegistries.ITEMS, SignalTest.MOD);
        var blockEntities = DeferredRegister.create(ForgeRegistries.BLOCK_ENTITY_TYPES, SignalTest.MOD);
        var creativeTabs = DeferredRegister.create(Registries.CREATIVE_MODE_TAB, SignalTest.MOD);

        blocks.register(SignalTest.NAME, () -> SignalTest.BLOCK);
        items.register(SignalTest.NAME, () -> new BlockItem(SignalTest.BLOCK, new Item.Properties()));

        blocks.register(RadioBlocks.CREATIVE_TX_NAME, () -> RadioBlocks.CREATIVE_TX_BLOCK);
        items.register(RadioBlocks.CREATIVE_TX_NAME, () -> new BlockItem(RadioBlocks.CREATIVE_TX_BLOCK, new Item.Properties()));

        blocks.register(RadioBlocks.CREATIVE_RX_NAME, () -> RadioBlocks.CREATIVE_RX_BLOCK);
        items.register(RadioBlocks.CREATIVE_RX_NAME, () -> new BlockItem(RadioBlocks.CREATIVE_RX_BLOCK, new Item.Properties()));

        blocks.register(RadioBlocks.REPEATER_NAME, () -> RadioBlocks.REPEATER_BLOCK);
        items.register(RadioBlocks.REPEATER_NAME, () -> new BlockItem(RadioBlocks.REPEATER_BLOCK, new Item.Properties()));

        for (RadioBlocks.BasicBlockDef def : RadioBlocks.BASIC_BLOCKS) {
            blocks.register(def.name(), def::block);
            items.register(def.name(), () -> new BlockItem(def.block(), new Item.Properties()));
        }

        blockEntities.register(RadioBlocks.BLOCK_ENTITY_NAME, RadioBlocks::createBlockEntityType);

        for (RadioCreativeTabs.TabSpec tab : RadioCreativeTabs.buildTabs()) {
            creativeTabs.register(tab.id(), () -> tab.applyTo(CreativeModeTab.builder()).build());
        }

        blocks.register(bus);
        items.register(bus);
        blockEntities.register(bus);
        creativeTabs.register(bus);
    }

    private static final class Client {
        static void register() {
            net.minecraftforge.fml.ModLoadingContext.get().registerExtensionPoint(
                    net.minecraftforge.client.ConfigScreenHandler.ConfigScreenFactory.class,
                    () -> new net.minecraftforge.client.ConfigScreenHandler.ConfigScreenFactory(
                            (mc, parent) -> new HostConfigScreen(parent)));
        }
    }
}

package org.analine.mc;

import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.core.registries.Registries;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.CreativeModeTab;
import net.minecraft.world.item.Item;
import net.neoforged.bus.api.IEventBus;
import net.neoforged.fml.common.Mod;
import net.neoforged.neoforge.registries.DeferredRegister;
import org.analine.mc.radio.RadioBlocks;
import org.analine.mc.radio.RadioCreativeTabs;

@Mod(SignalTest.MOD)
public final class NeoForgeEntry {
    public NeoForgeEntry(IEventBus bus, net.neoforged.fml.ModContainer container) {
        if (net.neoforged.fml.loading.FMLEnvironment.dist.isClient()) Client.register(container);
        BridgeRuntime.configureLoader("neoforge");
        org.analine.mc.radio.pack.RadioPackRegistry.loadDefault();
        var blocks = DeferredRegister.createBlocks(SignalTest.MOD);
        var items = DeferredRegister.createItems(SignalTest.MOD);
        var blockEntities = DeferredRegister.create(BuiltInRegistries.BLOCK_ENTITY_TYPE, SignalTest.MOD);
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
        static void register(net.neoforged.fml.ModContainer container) {
            net.neoforged.neoforge.client.gui.IConfigScreenFactory factory =
                    (mod, parent) -> new HostConfigScreen(parent);
            container.registerExtensionPoint(net.neoforged.neoforge.client.gui.IConfigScreenFactory.class, factory);
        }
    }
}

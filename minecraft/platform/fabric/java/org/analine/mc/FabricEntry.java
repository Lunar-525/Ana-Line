package org.analine.mc;

import net.fabricmc.api.ModInitializer;
import net.minecraft.core.Registry;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.item.BlockItem;
import net.minecraft.world.item.CreativeModeTab;
import net.minecraft.world.item.Item;
import net.minecraft.world.level.block.Block;
import org.analine.mc.radio.RadioBlocks;
import org.analine.mc.radio.RadioCreativeTabs;

public final class FabricEntry implements ModInitializer {
    @Override
    public void onInitialize() {
        BridgeRuntime.configureLoader("fabric");
        org.analine.mc.radio.pack.RadioPackRegistry.loadDefault();
        registerBlock(SignalTest.NAME, SignalTest.BLOCK);
        registerBlock(RadioBlocks.CREATIVE_TX_NAME, RadioBlocks.CREATIVE_TX_BLOCK);
        registerBlock(RadioBlocks.CREATIVE_RX_NAME, RadioBlocks.CREATIVE_RX_BLOCK);
        registerBlock(RadioBlocks.REPEATER_NAME, RadioBlocks.REPEATER_BLOCK);
        for (RadioBlocks.BasicBlockDef def : RadioBlocks.BASIC_BLOCKS) {
            registerBlock(def.name(), def.block());
        }
        Registry.register(BuiltInRegistries.BLOCK_ENTITY_TYPE,
                SignalTest.MOD + ":" + RadioBlocks.BLOCK_ENTITY_NAME,
                RadioBlocks.createBlockEntityType());
        for (RadioCreativeTabs.TabSpec tab : RadioCreativeTabs.buildTabs()) {
            Registry.register(BuiltInRegistries.CREATIVE_MODE_TAB,
                    SignalTest.MOD + ":" + tab.id(),
                    tab.applyTo(CreativeModeTab.builder(CreativeModeTab.Row.TOP, 0)).build());
        }
    }

    private static void registerBlock(String name, Block block) {
        String id = SignalTest.MOD + ":" + name;
        Registry.register(BuiltInRegistries.BLOCK, id, block);
        Registry.register(BuiltInRegistries.ITEM, id, new BlockItem(block, new Item.Properties()));
    }
}

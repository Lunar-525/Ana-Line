package org.analine.mc.radio;

import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.entity.BlockEntityType;
import net.minecraft.world.level.block.state.BlockBehaviour;
import org.analine.mc.RadioVersionCompat;

public final class RadioBlocks {
    public static final String CREATIVE_TX_NAME = "creative_tx";
    public static final String CREATIVE_RX_NAME = "creative_rx";
    public static final String REPEATER_NAME = "repeater";
    public static final String BLOCK_ENTITY_NAME = "radio_device";

    public static final Block CREATIVE_TX_BLOCK = RadioVersionCompat.createRadioBlock(
            BlockBehaviour.Properties.of().strength(1.5f).lightLevel(state -> 4).noOcclusion(), true);
    public static final Block CREATIVE_RX_BLOCK = RadioVersionCompat.createRadioBlock(
            BlockBehaviour.Properties.of().strength(1.5f).lightLevel(state -> 4).noOcclusion(), false);
    public static final Block REPEATER_BLOCK = RadioVersionCompat.createRepeaterBlock(
            BlockBehaviour.Properties.of().strength(2.0f).lightLevel(state -> 6).noOcclusion());

    public static volatile BlockEntityType<RadioBlockEntity> BLOCK_ENTITY_TYPE;

    private RadioBlocks() {}

    public static BlockEntityType<RadioBlockEntity> createBlockEntityType() {
        BlockEntityType<RadioBlockEntity> type = BlockEntityType.Builder.of(
                (pos, state) -> {
                    if (state.is(REPEATER_BLOCK)) {
                        return RadioVersionCompat.createBlockEntity(pos, state, REPEATER_NAME, RadioDeviceSpec.Role.TRX);
                    }
                    return RadioVersionCompat.createBlockEntity(pos, state, state.is(CREATIVE_TX_BLOCK));
                },
                CREATIVE_TX_BLOCK,
                CREATIVE_RX_BLOCK,
                REPEATER_BLOCK
        ).build(null);
        BLOCK_ENTITY_TYPE = type;
        return type;
    }
}

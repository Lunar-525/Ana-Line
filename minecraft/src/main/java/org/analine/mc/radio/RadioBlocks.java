package org.analine.mc.radio;

import java.util.ArrayList;
import java.util.List;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.entity.BlockEntityType;
import net.minecraft.world.level.block.state.BlockBehaviour;
import org.analine.mc.RadioVersionCompat;

public final class RadioBlocks {
    public record BasicBlockDef(String name, String kind, RadioDeviceSpec.Role role, Block block) {}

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

    /** Additional radios bundled in the official ANA-LINE Basic 1.0.0 Radio Pack. */
    public static final List<BasicBlockDef> BASIC_BLOCKS = List.of(
            basicDef("creative_trx", RadioDeviceSpec.Role.TRX),
            basicDef("classic_tx_at4b", RadioDeviceSpec.Role.TX),
            basicDef("classic_tx_at56", RadioDeviceSpec.Role.TX),
            basicDef("classic_tx_at100", RadioDeviceSpec.Role.TX),
            basicDef("classic_rx_ar7", RadioDeviceSpec.Role.RX),
            basicDef("classic_rx_ar28", RadioDeviceSpec.Role.RX),
            basicDef("classic_rx_ar75", RadioDeviceSpec.Role.RX),
            basicDef("classic_trx_ax101", RadioDeviceSpec.Role.TRX),
            basicDef("classic_trx_ax520", RadioDeviceSpec.Role.TRX),
            basicDef("classic_trx_ax730", RadioDeviceSpec.Role.TRX)
    );

    public static volatile BlockEntityType<RadioBlockEntity> BLOCK_ENTITY_TYPE;

    private RadioBlocks() {}

    private static BasicBlockDef basicDef(String name, RadioDeviceSpec.Role role) {
        String kind = "analine:" + name;
        Block block = RadioVersionCompat.createPackRadioBlock(
                BlockBehaviour.Properties.of().strength(1.5f).lightLevel(state -> 4).noOcclusion(),
                kind, role);
        return new BasicBlockDef(name, kind, role, block);
    }

    public static Block blockForKind(String kind) {
        if (kind == null) return null;
        String shortKind = kind.startsWith("analine:") ? kind.substring("analine:".length()) : kind;
        if (CREATIVE_TX_NAME.equals(shortKind)) return CREATIVE_TX_BLOCK;
        if (CREATIVE_RX_NAME.equals(shortKind)) return CREATIVE_RX_BLOCK;
        if (REPEATER_NAME.equals(shortKind)) return REPEATER_BLOCK;
        for (BasicBlockDef def : BASIC_BLOCKS) {
            if (def.name().equals(shortKind) || def.kind().equals(kind)) {
                return def.block();
            }
        }
        return null;
    }

    public static BlockEntityType<RadioBlockEntity> createBlockEntityType() {
        List<Block> allBlocks = new ArrayList<>();
        allBlocks.add(CREATIVE_TX_BLOCK);
        allBlocks.add(CREATIVE_RX_BLOCK);
        allBlocks.add(REPEATER_BLOCK);
        for (BasicBlockDef def : BASIC_BLOCKS) {
            allBlocks.add(def.block());
        }
        BlockEntityType<RadioBlockEntity> type = BlockEntityType.Builder.of(
                (pos, state) -> {
                    if (state.is(REPEATER_BLOCK)) {
                        return RadioVersionCompat.createBlockEntity(pos, state, REPEATER_NAME, RadioDeviceSpec.Role.TRX);
                    }
                    for (BasicBlockDef def : BASIC_BLOCKS) {
                        if (state.is(def.block())) {
                            return RadioVersionCompat.createBlockEntity(pos, state, def.kind(), def.role());
                        }
                    }
                    return RadioVersionCompat.createBlockEntity(pos, state, state.is(CREATIVE_TX_BLOCK));
                },
                allBlocks.toArray(new Block[0])
        ).build(null);
        BLOCK_ENTITY_TYPE = type;
        return type;
    }
}

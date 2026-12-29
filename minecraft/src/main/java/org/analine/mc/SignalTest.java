package org.analine.mc;

import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockBehaviour;

public final class SignalTest {
    public static final String MOD = "analine";
    public static final String NAME = "signal_test";
    public static final Block BLOCK = new Block(BlockBehaviour.Properties.of()
            .strength(1.0f).lightLevel(state -> 7));

    private SignalTest() {}
}

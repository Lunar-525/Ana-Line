package org.analine.mc;

import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockState;

public final class SignalTest extends Block {
    public static final String MOD = "analine";
    public static final String NAME = "signal_test";
    public static final Block BLOCK = new SignalTest();

    private SignalTest() {
        super(Properties.of().strength(1.0f).lightLevel(state -> 7));
    }

    @Override public void onPlace(BlockState state, Level level, BlockPos pos, BlockState old, boolean moving) {
        super.onPlace(state, level, pos, old, moving);
        if (level instanceof ServerLevel server) WorldBridge.update(server, pos, true);
    }

    @Override public void neighborChanged(BlockState state, Level level, BlockPos pos, Block source,
                                          BlockPos from, boolean moving) {
        super.neighborChanged(state, level, pos, source, from, moving);
        if (level instanceof ServerLevel server) WorldBridge.update(server, pos, true);
    }

    @Override public void onRemove(BlockState state, Level level, BlockPos pos, BlockState next, boolean moving) {
        if (level instanceof ServerLevel server && !next.is(this)) WorldBridge.update(server, pos, false);
        super.onRemove(state, level, pos, next, moving);
    }
}

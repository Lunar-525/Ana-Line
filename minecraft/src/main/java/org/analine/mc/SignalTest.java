package org.analine.mc;

import net.minecraft.core.BlockPos;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.level.block.state.BlockState;

public final class SignalTest {
    public static final String MOD = "analine";
    public static final String NAME = "signal_test";
    public static final Block BLOCK = new SignalTestBlock(BlockBehaviour.Properties.of()
            .strength(1.0f).lightLevel(state -> 7));

    private SignalTest() {}

    private static final class SignalTestBlock extends Block {
        private SignalTestBlock(Properties properties) {
            super(properties);
        }

        @Override
        public void onPlace(BlockState state, Level level, BlockPos pos, BlockState oldState, boolean movedByPiston) {
            super.onPlace(state, level, pos, oldState, movedByPiston);
            if (!oldState.is(this) && level instanceof ServerLevel serverLevel) {
                BridgeRuntime.onSignalBlockPlaced(serverLevel, pos);
            }
        }

        @Override
        public void onRemove(BlockState state, Level level, BlockPos pos, BlockState newState, boolean movedByPiston) {
            if (!newState.is(this) && level instanceof ServerLevel serverLevel) {
                BridgeRuntime.onSignalBlockRemoved(serverLevel, pos);
            }
            super.onRemove(state, level, pos, newState, movedByPiston);
        }
    }
}

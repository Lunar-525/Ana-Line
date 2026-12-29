package org.analine.mc;

import net.minecraft.core.BlockPos;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.EntityBlock;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.BlockHitResult;
import org.analine.mc.radio.RadioBlockEntity;
import org.analine.mc.radio.RadioClientBridge;

/**
 * Minecraft 1.20.1 compatibility adapter for RadioBlockEntity NBT and Block interaction.
 */
public final class RadioVersionCompat {
    private RadioVersionCompat() {}

    public static RadioBlockEntity createBlockEntity(BlockPos pos, BlockState state, boolean transmitter) {
        return new RadioBlockEntity120(pos, state, transmitter);
    }

    public static Block createRadioBlock(BlockBehaviour.Properties properties, boolean transmitter) {
        return new RadioBlock120(properties, transmitter);
    }

    private static final class RadioBlockEntity120 extends RadioBlockEntity {
        private RadioBlockEntity120(BlockPos pos, BlockState state, boolean transmitter) {
            super(pos, state, transmitter);
        }

        @Override
        protected void saveAdditional(CompoundTag tag) {
            super.saveAdditional(tag);
            writeRadioTag(tag);
        }

        @Override
        public void load(CompoundTag tag) {
            super.load(tag);
            readRadioTag(tag);
        }
    }

    private static final class RadioBlock120 extends Block implements EntityBlock {
        private final boolean transmitter;

        private RadioBlock120(Properties properties, boolean transmitter) {
            super(properties);
            this.transmitter = transmitter;
        }

        @Override
        public BlockEntity newBlockEntity(BlockPos pos, BlockState state) {
            return createBlockEntity(pos, state, transmitter);
        }

        @Override
        public void onPlace(BlockState state, Level level, BlockPos pos, BlockState oldState, boolean movedByPiston) {
            super.onPlace(state, level, pos, oldState, movedByPiston);
            if (!oldState.is(this) && level.getBlockEntity(pos) instanceof RadioBlockEntity be) {
                be.syncToBridge();
            }
        }

        @Override
        public void onRemove(BlockState state, Level level, BlockPos pos, BlockState newState, boolean movedByPiston) {
            if (!newState.is(this) && level.getBlockEntity(pos) instanceof RadioBlockEntity be) {
                be.onBlockRemoved();
            }
            super.onRemove(state, level, pos, newState, movedByPiston);
        }

        @Override
        public InteractionResult use(BlockState state, Level level, BlockPos pos, Player player, InteractionHand hand, BlockHitResult hit) {
            if (level.isClientSide && level.getBlockEntity(pos) instanceof RadioBlockEntity be) {
                RadioClientBridge.openScreen(pos, be.data().copy());
            }
            return InteractionResult.sidedSuccess(level.isClientSide);
        }
    }
}

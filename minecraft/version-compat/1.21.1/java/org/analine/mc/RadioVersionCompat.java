package org.analine.mc;

import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.core.HolderLookup;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.context.BlockPlaceContext;
import net.minecraft.world.level.BlockGetter;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.LevelAccessor;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.EntityBlock;
import net.minecraft.world.level.block.Mirror;
import net.minecraft.world.level.block.Rotation;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.state.StateDefinition;
import net.minecraft.world.level.block.state.properties.BlockStateProperties;
import net.minecraft.world.level.block.state.properties.DirectionProperty;
import net.minecraft.world.level.block.state.properties.DoubleBlockHalf;
import net.minecraft.world.level.block.state.properties.EnumProperty;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.shapes.CollisionContext;
import net.minecraft.world.phys.shapes.VoxelShape;
import org.analine.mc.radio.RadioBlockEntity;
import org.analine.mc.radio.RadioClientBridge;
import org.analine.mc.radio.RadioDeviceSpec;

/**
 * Minecraft 1.21.1 compatibility adapter for RadioBlockEntity NBT and Block interaction.
 */
public final class RadioVersionCompat {
    private static final DirectionProperty FACING = BlockStateProperties.HORIZONTAL_FACING;
    private static final EnumProperty<DoubleBlockHalf> HALF = BlockStateProperties.DOUBLE_BLOCK_HALF;

    private static final VoxelShape RX_SHAPE = Block.box(0.0, 0.0, 0.0, 16.0, 8.0, 16.0);
    private static final VoxelShape TX_SHAPE_NORTH = Block.box(0.5, 0.0, 1.6, 15.5, 16.0, 13.75);
    private static final VoxelShape TX_SHAPE_EAST = Block.box(2.25, 0.0, 0.5, 14.4, 16.0, 15.5);
    private static final VoxelShape TX_SHAPE_SOUTH = Block.box(0.5, 0.0, 2.25, 15.5, 16.0, 14.4);
    private static final VoxelShape TX_SHAPE_WEST = Block.box(1.6, 0.0, 0.5, 13.75, 16.0, 15.5);

    private RadioVersionCompat() {}

    public static RadioBlockEntity createBlockEntity(BlockPos pos, BlockState state, boolean transmitter) {
        return new RadioBlockEntity121(pos, state, transmitter);
    }

    public static RadioBlockEntity createBlockEntity(BlockPos pos, BlockState state, String kind, RadioDeviceSpec.Role role) {
        return new RadioBlockEntity121(pos, state, kind, role);
    }

    public static Block createRadioBlock(BlockBehaviour.Properties properties, boolean transmitter) {
        return transmitter ? new CreativeTxBlock121(properties)
                : new CreativeRxBlock121(properties, "creative_rx", RadioDeviceSpec.Role.RX);
    }

    public static Block createRepeaterBlock(BlockBehaviour.Properties properties) {
        return new CreativeRxBlock121(properties, "repeater", RadioDeviceSpec.Role.TRX);
    }

    public static Block createPackRadioBlock(BlockBehaviour.Properties properties, String kind, RadioDeviceSpec.Role role) {
        return new CreativeRxBlock121(properties, kind, role);
    }

    private static VoxelShape txShapeFor(Direction facing) {
        return switch (facing) {
            case EAST -> TX_SHAPE_EAST;
            case SOUTH -> TX_SHAPE_SOUTH;
            case WEST -> TX_SHAPE_WEST;
            default -> TX_SHAPE_NORTH;
        };
    }

    private static final class RadioBlockEntity121 extends RadioBlockEntity {
        private RadioBlockEntity121(BlockPos pos, BlockState state, boolean transmitter) {
            super(pos, state, transmitter);
        }

        private RadioBlockEntity121(BlockPos pos, BlockState state, String kind, RadioDeviceSpec.Role role) {
            super(pos, state, kind, role);
        }

        @Override
        protected void saveAdditional(CompoundTag tag, HolderLookup.Provider registries) {
            super.saveAdditional(tag, registries);
            writeRadioTag(tag);
        }

        @Override
        protected void loadAdditional(CompoundTag tag, HolderLookup.Provider registries) {
            super.loadAdditional(tag, registries);
            readRadioTag(tag);
        }

        @Override
        public CompoundTag getUpdateTag(HolderLookup.Provider registries) {
            return writeClientSyncTag();
        }
    }

    private static final class CreativeRxBlock121 extends Block implements EntityBlock {
        private final String kind;
        private final RadioDeviceSpec.Role role;

        private CreativeRxBlock121(Properties properties, String kind, RadioDeviceSpec.Role role) {
            super(properties);
            this.kind = kind;
            this.role = role;
            this.registerDefaultState(this.stateDefinition.any().setValue(FACING, Direction.NORTH));
        }

        @Override
        protected void createBlockStateDefinition(StateDefinition.Builder<Block, BlockState> builder) {
            builder.add(FACING);
        }

        @Override
        public BlockState getStateForPlacement(BlockPlaceContext context) {
            return this.defaultBlockState().setValue(FACING, context.getHorizontalDirection().getOpposite());
        }

        @Override
        protected BlockState rotate(BlockState state, Rotation rotation) {
            return state.setValue(FACING, rotation.rotate(state.getValue(FACING)));
        }

        @Override
        protected BlockState mirror(BlockState state, Mirror mirror) {
            return state.rotate(mirror.getRotation(state.getValue(FACING)));
        }

        @Override
        protected VoxelShape getShape(BlockState state, BlockGetter level, BlockPos pos, CollisionContext context) {
            return RX_SHAPE;
        }

        @Override
        public BlockEntity newBlockEntity(BlockPos pos, BlockState state) {
            return createBlockEntity(pos, state, kind, role);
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
        protected InteractionResult useWithoutItem(BlockState state, Level level, BlockPos pos, Player player, BlockHitResult hit) {
            if (level.isClientSide && level.getBlockEntity(pos) instanceof RadioBlockEntity be) {
                RadioClientBridge.openScreen(pos, be.data().copy());
            }
            return InteractionResult.sidedSuccess(level.isClientSide);
        }
    }

    private static final class CreativeTxBlock121 extends Block implements EntityBlock {
        private CreativeTxBlock121(Properties properties) {
            super(properties);
            this.registerDefaultState(this.stateDefinition.any()
                    .setValue(FACING, Direction.NORTH)
                    .setValue(HALF, DoubleBlockHalf.LOWER));
        }

        @Override
        protected void createBlockStateDefinition(StateDefinition.Builder<Block, BlockState> builder) {
            builder.add(FACING, HALF);
        }

        @Override
        public BlockState getStateForPlacement(BlockPlaceContext context) {
            BlockPos pos = context.getClickedPos();
            Level level = context.getLevel();
            if (pos.getY() < level.getMaxBuildHeight() - 1 && level.getBlockState(pos.above()).canBeReplaced(context)) {
                return this.defaultBlockState()
                        .setValue(FACING, context.getHorizontalDirection().getOpposite())
                        .setValue(HALF, DoubleBlockHalf.LOWER);
            }
            return null;
        }

        @Override
        public void setPlacedBy(Level level, BlockPos pos, BlockState state, LivingEntity placer, ItemStack stack) {
            level.setBlock(pos.above(), state.setValue(HALF, DoubleBlockHalf.UPPER), Block.UPDATE_ALL);
        }

        @Override
        protected BlockState updateShape(BlockState state, Direction direction, BlockState neighborState,
                                         LevelAccessor level, BlockPos pos, BlockPos neighborPos) {
            DoubleBlockHalf half = state.getValue(HALF);
            if (direction.getAxis() == Direction.Axis.Y
                    && ((half == DoubleBlockHalf.LOWER && direction == Direction.UP)
                    || (half == DoubleBlockHalf.UPPER && direction == Direction.DOWN))) {
                if (!neighborState.is(this) || neighborState.getValue(HALF) == half) {
                    return Blocks.AIR.defaultBlockState();
                }
            }
            return super.updateShape(state, direction, neighborState, level, pos, neighborPos);
        }

        @Override
        protected BlockState rotate(BlockState state, Rotation rotation) {
            return state.setValue(FACING, rotation.rotate(state.getValue(FACING)));
        }

        @Override
        protected BlockState mirror(BlockState state, Mirror mirror) {
            return state.rotate(mirror.getRotation(state.getValue(FACING)));
        }

        @Override
        protected VoxelShape getShape(BlockState state, BlockGetter level, BlockPos pos, CollisionContext context) {
            return txShapeFor(state.getValue(FACING));
        }

        @Override
        public BlockEntity newBlockEntity(BlockPos pos, BlockState state) {
            return state.getValue(HALF) == DoubleBlockHalf.LOWER ? createBlockEntity(pos, state, true) : null;
        }

        @Override
        public void onPlace(BlockState state, Level level, BlockPos pos, BlockState oldState, boolean movedByPiston) {
            super.onPlace(state, level, pos, oldState, movedByPiston);
            if (state.getValue(HALF) == DoubleBlockHalf.LOWER
                    && !oldState.is(this)
                    && level.getBlockEntity(pos) instanceof RadioBlockEntity be) {
                be.syncToBridge();
            }
        }

        @Override
        public void onRemove(BlockState state, Level level, BlockPos pos, BlockState newState, boolean movedByPiston) {
            if (state.getValue(HALF) == DoubleBlockHalf.LOWER
                    && !newState.is(this)
                    && level.getBlockEntity(pos) instanceof RadioBlockEntity be) {
                be.onBlockRemoved();
            }
            super.onRemove(state, level, pos, newState, movedByPiston);
        }

        @Override
        protected InteractionResult useWithoutItem(BlockState state, Level level, BlockPos pos, Player player, BlockHitResult hit) {
            BlockPos basePos = state.getValue(HALF) == DoubleBlockHalf.UPPER ? pos.below() : pos;
            if (level.isClientSide && level.getBlockEntity(basePos) instanceof RadioBlockEntity be) {
                RadioClientBridge.openScreen(basePos, be.data().copy());
            }
            return InteractionResult.sidedSuccess(level.isClientSide);
        }
    }
}

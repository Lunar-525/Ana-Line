package org.analine.mc.radio;

import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.BlockState;


/**
 * Version-agnostic base BlockEntity for Creative TX and Creative RX blocks.
 * Version-specific NBT hooks live in version-compat/<mc>/java/org/analine/mc/RadioVersionCompat.java.
 */
public class RadioBlockEntity extends BlockEntity {
    private final RadioDeviceData data;
    private UUID publishedId;

    public RadioBlockEntity(BlockPos pos, BlockState state, boolean transmitter) {
        super(RadioBlocks.BLOCK_ENTITY_TYPE, pos, state);
        this.data = new RadioDeviceData(UUID.randomUUID(), transmitter);
    }

    public RadioDeviceData data() {
        return data;
    }

    void applyData(RadioDeviceData updated) {
        this.data.copyFrom(updated);
        if (!data.powered() || !data.isTransmitter()) data.setPtt(false);
        setChanged();
        syncToBridge();
    }

    @Override
    public void setLevel(Level level) {
        super.setLevel(level);
        if (!isRemoved()) syncToBridge();
    }

    @Override
    public void clearRemoved() {
        super.clearRemoved();
        if (publishedId == null) syncToBridge();
    }

    @Override
    public void setRemoved() {
        onBlockRemoved();
        super.setRemoved();
    }

    public void syncToBridge() {
        if (!isRemoved() && level instanceof ServerLevel server) {
            if (publishedId != null && !publishedId.equals(data.deviceId())) onBlockRemoved();
            publishedId = data.deviceId();
            RadioBackend.publish(server, worldPosition, data);
        }
    }

    public void onBlockRemoved() {
        if (publishedId != null && level instanceof ServerLevel server) {
            RadioBackend.withdraw(server, publishedId);
            publishedId = null;
        }
    }

    protected void writeRadioTag(CompoundTag tag) {
        tag.putString("DeviceId", data.deviceId().toString());
        tag.putDouble("FrequencyHz", data.frequencyHz());
        tag.putDouble("PowerDbm", data.powerDbm());
        tag.putDouble("GainDb", data.gainDb());
        tag.putString("Mode", data.mode());
        tag.putString("AntennaType", data.antennaType());
        tag.putDouble("AzimuthDeg", data.azimuthDeg());
        tag.putDouble("ElevationDeg", data.elevationDeg());
        tag.putDouble("AntennaGainDbi", data.antennaGainDbi());
        tag.putBoolean("Powered", data.powered());
    }

    protected void readRadioTag(CompoundTag tag) {
        if (tag.contains("DeviceId")) {
            try {
                data.setDeviceId(UUID.fromString(tag.getString("DeviceId")));
            } catch (IllegalArgumentException ignored) {
            }
        }
        if (tag.contains("FrequencyHz")) data.setFrequencyHz(tag.getDouble("FrequencyHz"));
        if (tag.contains("PowerDbm")) data.setPowerDbm(tag.getDouble("PowerDbm"));
        if (tag.contains("GainDb")) data.setGainDb(tag.getDouble("GainDb"));
        if (tag.contains("Mode")) data.setMode(tag.getString("Mode"));
        if (tag.contains("AntennaType")) data.setAntennaType(tag.getString("AntennaType"));
        if (tag.contains("AzimuthDeg")) data.setAzimuthDeg(tag.getDouble("AzimuthDeg"));
        if (tag.contains("ElevationDeg")) data.setElevationDeg(tag.getDouble("ElevationDeg"));
        if (tag.contains("AntennaGainDbi")) data.setAntennaGainDbi(tag.getDouble("AntennaGainDbi"));
        if (tag.contains("Powered")) data.setPowered(tag.getBoolean("Powered"));
        data.setPtt(false); // A live microphone session cannot survive a reload.
        syncToBridge();
    }
}

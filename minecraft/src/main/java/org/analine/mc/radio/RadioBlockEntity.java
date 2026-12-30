package org.analine.mc.radio;

import java.util.UUID;
import net.minecraft.core.BlockPos;
import net.minecraft.nbt.CompoundTag;
import net.minecraft.network.protocol.Packet;
import net.minecraft.network.protocol.game.ClientGamePacketListener;
import net.minecraft.network.protocol.game.ClientboundBlockEntityDataPacket;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.entity.BlockEntity;
import net.minecraft.world.level.block.state.BlockState;
import org.analine.mc.BridgeRuntime;
import org.analine.mc.radio.pack.RadioPackRegistry;


/**
 * Version-agnostic base BlockEntity for Creative TX and Creative RX blocks.
 * Version-specific NBT hooks live in version-compat/<mc>/java/org/analine/mc/RadioVersionCompat.java.
 */
public class RadioBlockEntity extends BlockEntity {
    private final RadioDeviceData data;
    private UUID publishedId;
    private String advertisedHostUrl = "";

    public RadioBlockEntity(BlockPos pos, BlockState state, boolean transmitter) {
        this(pos, state, transmitter ? "creative_tx" : "creative_rx",
                transmitter ? RadioDeviceSpec.Role.TX : RadioDeviceSpec.Role.RX);
    }

    public RadioBlockEntity(BlockPos pos, BlockState state, String kind, RadioDeviceSpec.Role role) {
        super(RadioBlocks.BLOCK_ENTITY_TYPE, pos, state);
        RadioDeviceData fromPack = RadioPackRegistry.createInitialData(kind, UUID.randomUUID());
        this.data = fromPack != null ? fromPack : new RadioDeviceData(UUID.randomUUID(), kind, role);
    }

    public RadioDeviceData data() {
        return data;
    }

    public String advertisedHostUrl() {
        return advertisedHostUrl;
    }

    void applyData(RadioDeviceData updated) {
        this.data.copyFrom(updated);
        if (!data.powered() || !data.isTransmitter()) data.setPtt(false);
        setChanged();
        if (level != null && !level.isClientSide) {
            level.sendBlockUpdated(worldPosition, getBlockState(), getBlockState(), 3);
        }
        syncToBridge();
    }

    @Override
    public Packet<ClientGamePacketListener> getUpdatePacket() {
        return ClientboundBlockEntityDataPacket.create(this);
    }

    protected CompoundTag writeClientSyncTag() {
        CompoundTag tag = new CompoundTag();
        writeRadioTag(tag);
        tag.putBoolean("Ptt", data.ptt());
        String host = BridgeRuntime.advertisedHostUrl();
        if (host != null && !host.isBlank()) {
            tag.putString("HostUrl", host);
        }
        return tag;
    }

    @Override
    public void setLevel(Level level) {
        super.setLevel(level);
        if (!isRemoved()) {
            if (level != null && level.isClientSide) {
                WorldRadioAudio.onClientBlockLoaded(this);
            } else {
                syncToBridge();
            }
        }
    }

    @Override
    public void clearRemoved() {
        super.clearRemoved();
        if (level != null && level.isClientSide) {
            WorldRadioAudio.onClientBlockLoaded(this);
        } else if (publishedId == null) {
            syncToBridge();
        }
    }

    @Override
    public void setRemoved() {
        if (level != null && level.isClientSide) {
            WorldRadioAudio.onClientBlockRemoved(data.deviceId());
        }
        onBlockRemoved();
        super.setRemoved();
    }

    public void syncToBridge() {
        if (!isRemoved() && level instanceof ServerLevel server) {
            if (publishedId != null && !publishedId.equals(data.deviceId())) onBlockRemoved();
            publishedId = data.deviceId();
            RepeaterChunkForcer.update(server, worldPosition, data.deviceId(), data.forceLoad());
            RadioBackend.publish(server, worldPosition, data);
        }
    }

    public void onBlockRemoved() {
        if (publishedId != null && level instanceof ServerLevel server) {
            RepeaterChunkForcer.release(server, publishedId);
            RadioBackend.withdraw(server, publishedId);
            publishedId = null;
        }
    }

    protected void writeRadioTag(CompoundTag tag) {
        tag.putString("DeviceId", data.deviceId().toString());
        tag.putDouble("FrequencyHz", data.frequencyHz());
        tag.putDouble("TxFrequencyHz", data.txFrequencyHz());
        tag.putDouble("PowerDbm", data.powerDbm());
        tag.putDouble("GainDb", data.gainDb());
        tag.putString("Mode", data.mode());
        tag.putString("AntennaType", data.antennaType());
        tag.putDouble("AzimuthDeg", data.azimuthDeg());
        tag.putDouble("ElevationDeg", data.elevationDeg());
        tag.putDouble("AntennaGainDbi", data.antennaGainDbi());
        tag.putBoolean("Powered", data.powered());
        tag.putBoolean("ForceLoad", data.forceLoad());
        tag.putDouble("SquelchDbm", data.squelchDbm());
        tag.putDouble("SnrMinDb", data.snrMinDb());
        tag.putDouble("HangMs", data.hangMs());
        tag.putString("ScriptPreset", data.scriptPreset());
        if (!data.luaScript().isEmpty()) {
            tag.putString("LuaScript", data.luaScript());
        }
    }

    protected void readRadioTag(CompoundTag tag) {
        if (tag.contains("DeviceId")) {
            try {
                data.setDeviceId(UUID.fromString(tag.getString("DeviceId")));
            } catch (IllegalArgumentException ignored) {
            }
        }
        if (tag.contains("FrequencyHz")) data.setFrequencyHz(tag.getDouble("FrequencyHz"));
        if (tag.contains("TxFrequencyHz")) data.setTxFrequencyHz(tag.getDouble("TxFrequencyHz"));
        if (tag.contains("PowerDbm")) data.setPowerDbm(tag.getDouble("PowerDbm"));
        if (tag.contains("GainDb")) data.setGainDb(tag.getDouble("GainDb"));
        if (tag.contains("Mode")) data.setMode(tag.getString("Mode"));
        if (tag.contains("AntennaType")) data.setAntennaType(tag.getString("AntennaType"));
        if (tag.contains("AzimuthDeg")) data.setAzimuthDeg(tag.getDouble("AzimuthDeg"));
        if (tag.contains("ElevationDeg")) data.setElevationDeg(tag.getDouble("ElevationDeg"));
        if (tag.contains("AntennaGainDbi")) data.setAntennaGainDbi(tag.getDouble("AntennaGainDbi"));
        if (tag.contains("Powered")) data.setPowered(tag.getBoolean("Powered"));
        if (tag.contains("ForceLoad")) data.setForceLoad(tag.getBoolean("ForceLoad"));
        if (tag.contains("SquelchDbm")) data.setSquelchDbm(tag.getDouble("SquelchDbm"));
        if (tag.contains("SnrMinDb")) data.setSnrMinDb(tag.getDouble("SnrMinDb"));
        if (tag.contains("HangMs")) data.setHangMs(tag.getDouble("HangMs"));
        if (tag.contains("ScriptPreset")) data.setScriptPreset(tag.getString("ScriptPreset"));
        if (tag.contains("LuaScript")) data.setLuaScript(tag.getString("LuaScript"));
        if (tag.contains("HostUrl")) advertisedHostUrl = tag.getString("HostUrl");
        if (level != null && level.isClientSide && tag.contains("Ptt")) {
            data.setPtt(tag.getBoolean("Ptt"));
        } else {
            data.setPtt(false); // A live microphone session cannot survive a server reload.
        }
        if (level != null && level.isClientSide) {
            WorldRadioAudio.onClientBlockLoaded(this);
        } else {
            syncToBridge();
        }
    }
}

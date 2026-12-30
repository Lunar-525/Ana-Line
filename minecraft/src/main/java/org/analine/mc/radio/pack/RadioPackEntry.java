package org.analine.mc.radio.pack;

import java.util.UUID;
import org.analine.mc.radio.RadioDeviceData;
import org.analine.mc.radio.RadioDeviceSpec;

/**
 * Immutable definition of a single radio loaded from an ANA-LINE Radio Pack.
 * Combines authoritative hardware limits (RadioDeviceSpec), default operating parameters,
 * optional Lua behavior script, and declarative GUI panel theme/layout flags.
 */
public record RadioPackEntry(
        String id,
        String packId,
        String displayName,
        RadioDeviceSpec spec,
        double defaultRxFrequencyHz,
        double defaultTxFrequencyHz,
        double defaultPowerDbm,
        double defaultGainDb,
        String defaultMode,
        String defaultAntenna,
        boolean chunkForceLoadDefault,
        String scriptPreset,
        String luaScript,
        String panelTitle,
        String panelScreen,
        int panelBackground,
        int panelAccent,
        int panelFrequencyColor,
        boolean showWaterfall,
        boolean showSMeter,
        boolean showAdvancedLua,
        String modelId
) {
    public RadioDeviceData createInitialData(UUID deviceId) {
        RadioDeviceData d = new RadioDeviceData(deviceId == null ? UUID.randomUUID() : deviceId, id, spec.role());
        d.setFrequencyHz(defaultRxFrequencyHz);
        d.setTxFrequencyHz(defaultTxFrequencyHz);
        d.setPowerDbm(defaultPowerDbm);
        d.setGainDb(defaultGainDb);
        d.setMode(defaultMode);
        d.setAntennaType(defaultAntenna);
        d.setForceLoad(chunkForceLoadDefault);
        d.setScriptPreset(scriptPreset);
        d.setLuaScript(luaScript);
        return d;
    }
}

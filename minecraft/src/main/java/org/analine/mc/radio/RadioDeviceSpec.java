package org.analine.mc.radio;

import java.util.List;
import java.util.Objects;

/**
 * Public specification for a radio device type (built-in or third-party addon mod).
 * Defines allowed frequency band, power/gain bounds, modulation modes, and antenna types.
 */
public record RadioDeviceSpec(
        String kind,
        boolean transmitter,
        double minFreqHz,
        double maxFreqHz,
        double minPowerDbm,
        double maxPowerDbm,
        double minGainDb,
        double maxGainDb,
        List<String> allowedModes,
        List<String> allowedAntennas
) {
    public RadioDeviceSpec {
        Objects.requireNonNull(kind, "kind");
        if (!kind.matches("[a-z0-9_.-]+(:[a-z0-9_./-]+)?")) {
            throw new IllegalArgumentException("Invalid device kind: " + kind);
        }
        if (minFreqHz <= 0 || minFreqHz > maxFreqHz) {
            throw new IllegalArgumentException("Invalid frequency range");
        }
        if (minPowerDbm > maxPowerDbm || minGainDb > maxGainDb) {
            throw new IllegalArgumentException("Invalid power/gain range");
        }
        allowedModes = List.copyOf(Objects.requireNonNull(allowedModes, "allowedModes"));
        allowedAntennas = List.copyOf(Objects.requireNonNull(allowedAntennas, "allowedAntennas"));
        if (allowedModes.isEmpty() || allowedAntennas.isEmpty()) {
            throw new IllegalArgumentException("Modes and antennas must not be empty");
        }
    }

    public boolean supports(RadioDeviceData data) {
        if (data == null || data.isTransmitter() != transmitter) {
            return false;
        }
        if (!allowedModes.contains(data.mode()) || !allowedAntennas.contains(data.antennaType())) {
            return false;
        }
        if (!Double.isFinite(data.frequencyHz())
                || data.frequencyHz() < minFreqHz || data.frequencyHz() > maxFreqHz) {
            return false;
        }
        if (transmitter) {
            return Double.isFinite(data.powerDbm())
                    && data.powerDbm() >= minPowerDbm && data.powerDbm() <= maxPowerDbm;
        }
        return Double.isFinite(data.gainDb())
                && data.gainDb() >= minGainDb && data.gainDb() <= maxGainDb;
    }

    public void clamp(RadioDeviceData data) {
        data.setFrequencyHz(Math.max(minFreqHz, Math.min(maxFreqHz, data.frequencyHz())));
        data.setPowerDbm(Math.max(minPowerDbm, Math.min(maxPowerDbm, data.powerDbm())));
        data.setGainDb(Math.max(minGainDb, Math.min(maxGainDb, data.gainDb())));
        if (!allowedModes.contains(data.mode())) {
            data.setMode(allowedModes.get(0));
        }
        if (!allowedAntennas.contains(data.antennaType())) {
            data.setAntennaType(allowedAntennas.get(0));
        }
    }
}

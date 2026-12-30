package org.analine.mc.radio;

import java.util.List;
import java.util.Objects;

/**
 * Developer-configured specification for a radio device type (built-in or third-party addon mod).
 * The hardware role (RX, TX, or TRX) is fixed by the developer here and is not user-editable in GUI.
 */
public record RadioDeviceSpec(
        String kind,
        Role role,
        double minFreqHz,
        double maxFreqHz,
        double minPowerDbm,
        double maxPowerDbm,
        double minGainDb,
        double maxGainDb,
        List<String> allowedModes,
        List<String> allowedAntennas
) {
    public enum Role {
        RX,
        TX,
        TRX;

        public boolean hasTx() { return this == TX || this == TRX; }
        public boolean hasRx() { return this == RX || this == TRX; }
    }

    public RadioDeviceSpec(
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
        this(kind, transmitter ? Role.TX : Role.RX, minFreqHz, maxFreqHz, minPowerDbm, maxPowerDbm,
                minGainDb, maxGainDb, allowedModes, allowedAntennas);
    }

    public RadioDeviceSpec {
        Objects.requireNonNull(kind, "kind");
        Objects.requireNonNull(role, "role");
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

    public boolean transmitter() {
        return role.hasTx();
    }

    public boolean supports(RadioDeviceData data) {
        if (data == null || data.role() != role) {
            return false;
        }
        if (!allowedModes.contains(data.mode()) || !allowedAntennas.contains(data.antennaType())) {
            return false;
        }
        if (!Double.isFinite(data.frequencyHz())
                || data.frequencyHz() < minFreqHz || data.frequencyHz() > maxFreqHz) {
            return false;
        }
        if (role == Role.TRX) {
            if (!Double.isFinite(data.txFrequencyHz())
                    || data.txFrequencyHz() < minFreqHz || data.txFrequencyHz() > maxFreqHz) {
                return false;
            }
        }
        if (role.hasTx()) {
            if (!Double.isFinite(data.powerDbm())
                    || data.powerDbm() < minPowerDbm || data.powerDbm() > maxPowerDbm) {
                return false;
            }
        }
        if (role.hasRx()) {
            if (!Double.isFinite(data.gainDb())
                    || data.gainDb() < minGainDb || data.gainDb() > maxGainDb) {
                return false;
            }
        }
        return true;
    }

    public void clamp(RadioDeviceData data) {
        data.setFrequencyHz(Math.max(minFreqHz, Math.min(maxFreqHz, data.frequencyHz())));
        data.setTxFrequencyHz(Math.max(minFreqHz, Math.min(maxFreqHz, data.txFrequencyHz())));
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

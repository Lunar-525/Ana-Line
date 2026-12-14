#pragma once

#include "RadioDAWBridge.h"
#include <juce_audio_processors/juce_audio_processors.h>
#include <array>
#include <cmath>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace analine {

// Exact match with AnalogCore RadioSceneMode.allCases (34 modes)
inline juce::StringArray radioModeChoices() {
    return {
        "AM", "DSB-SC", "VSB", "FM", "NBFM", "WFM", "USB", "LSB",
        "PM", "PWM", "PPM", "CW", "RTTY", "PSK31", "PSK63", "PSK125",
        "FT8", "APRS", "POCSAG", "C4FM", "LoRa", "SSTV",
        "FT4", "WSPR", "JT65", "JT9", "JS8",
        "Olivia", "Contestia", "MFSK16", "MT63",
        "Hellschreiber", "THOR", "DominoEX"
    };
}

// Exact match with RadioAntennaType.allCases (30 types)
inline juce::StringArray antennaTypeChoices() {
    return {
        "Isotropic", "Quarter-wave whip", "Ground plane", "Half-wave dipole",
        "Folded dipole", "Sleeve dipole", "J-pole", "Collinear",
        "Biconical", "Discone", "Small loop", "Turnstile",
        "Inverted V", "Yagi-Uda", "Crossed Yagi", "Log-periodic",
        "Moxon", "Cubical quad", "Biquad w/ reflector", "Corner reflector",
        "Patch", "Panel", "Sector", "Axial-mode helix",
        "Horn", "Vivaldi", "Parabolic dish", "Parabolic grid",
        "Phased array", "Custom antenna"
    };
}

inline juce::StringArray antennaPatternChoices() {
    return { "Uniform", "Axial", "Bidirectional", "Directional" };
}

inline juce::StringArray antennaPolarizationChoices() {
    return { "Ideal", "Linear", "RHCP", "LHCP" };
}

inline juce::StringArray rttyPolarityChoices() { return { "Normal", "Reverse" }; }
inline juce::StringArray rttyStopBitsChoices() { return { "1.0", "1.5", "2.0" }; }
inline juce::StringArray pocsagBaudChoices() { return { "512", "1200", "2400" }; }
inline juce::StringArray pocsagPolarityChoices() { return { "Normal", "Inverted" }; }
inline juce::StringArray c4fmSymbolRateChoices() { return { "4800 bps", "9600 bps" }; }
inline juce::StringArray loraSFChoices() { return { "SF7", "SF8", "SF9", "SF10" }; }
inline juce::StringArray loraBWChoices() { return { "64 kHz", "128 kHz" }; }
inline juce::StringArray sstvModeChoices() { return { "Robot36", "Martin M1", "Scottie S1", "PD120" }; }
inline juce::StringArray sstvPatternChoices() { return { "Color Bars", "ISS Horizon", "Test Grid" }; }
inline juce::StringArray ft8SpeedChoices() { return { "WSJT-X (6.25 Bd)", "Standard (6.25 Bd)", "Fast Lab (25 Bd)" }; }

inline juce::StringArray txSlotChoices() {
    juce::StringArray a;
    for (int i = 1; i <= RADIO_DAW_MAX_TX; ++i) a.add("TX " + juce::String(i));
    return a;
}

inline juce::StringArray rxSlotChoices() {
    juce::StringArray a;
    for (int i = 1; i <= RADIO_DAW_MAX_RX; ++i) a.add("RX " + juce::String(i));
    return a;
}

// Helpers to add parameters concisely
inline void addFloat(juce::AudioProcessorValueTreeState::ParameterLayout& layout,
                     const char* id, const char* name, float minV, float maxV, float defV,
                     float step = 0.0f, float skew = 1.0f, const char* unit = "") {
    juce::NormalisableRange<float> range(minV, maxV, step, skew);
    layout.add(std::make_unique<juce::AudioParameterFloat>(
        juce::ParameterID{ id, 1 }, name, range, defV,
        juce::AudioParameterFloatAttributes().withLabel(unit)));
}

inline void addBool(juce::AudioProcessorValueTreeState::ParameterLayout& layout,
                    const char* id, const char* name, bool defV) {
    layout.add(std::make_unique<juce::AudioParameterBool>(
        juce::ParameterID{ id, 1 }, name, defV));
}

inline void addChoice(juce::AudioProcessorValueTreeState::ParameterLayout& layout,
                      const char* id, const char* name, const juce::StringArray& choices, int defIdx) {
    layout.add(std::make_unique<juce::AudioParameterChoice>(
        juce::ParameterID{ id, 1 }, name, choices, defIdx));
}

// ============================================================================
// TX Parameter Layout (Full Automation Coverage)
// ============================================================================
inline juce::AudioProcessorValueTreeState::ParameterLayout createTXParameterLayout() {
    juce::AudioProcessorValueTreeState::ParameterLayout layout;

    // Plugin routing & local audio controls
    addChoice(layout, "slot", "TX Slot", txSlotChoices(), 0);
    addFloat(layout, "inputGainDB", "Input Gain", -24.0f, 24.0f, 0.0f, 0.1f, 1.0f, "dB");
    addBool(layout, "muteDry", "Mute Dry Thru", true);

    // Core RF controls
    addBool(layout, "enabled", "TX Power", true);
    addChoice(layout, "mode", "Modulation Mode", radioModeChoices(), 0);
    addFloat(layout, "carrierCoarseMHz", "Carrier Coarse", 1.8f, 3000.0f, 100.0f, 0.001f, 0.35f, "MHz");
    addFloat(layout, "carrierFineKHz", "Carrier Fine", -384.0f, 384.0f, 0.0f, 0.01f, 1.0f, "kHz");
    addFloat(layout, "powerDBm", "TX Power Level", 0.0f, 70.0f, 40.0f, 0.1f, 1.0f, "dBm");
    addFloat(layout, "posXKm", "Position X", -10.0f, 10.0f, 1.0f, 0.01f, 1.0f, "km");
    addFloat(layout, "posYKm", "Position Y", -10.0f, 10.0f, 0.0f, 0.01f, 1.0f, "km");
    addFloat(layout, "heightM", "Antenna Height", 2.0f, 300.0f, 40.0f, 0.5f, 0.6f, "m");
    addFloat(layout, "toneHz", "Test Tone Freq", 80.0f, 5000.0f, 440.0f, 1.0f, 0.5f, "Hz");
    addFloat(layout, "cwWpm", "CW Speed", 5.0f, 60.0f, 20.0f, 0.5f, 1.0f, "WPM");

    // Antenna controls
    addChoice(layout, "antType", "Antenna Type", antennaTypeChoices(), 0);
    addChoice(layout, "antPattern", "Antenna Pattern", antennaPatternChoices(), 0);
    addChoice(layout, "antPolarization", "Antenna Polarization", antennaPolarizationChoices(), 0);
    addFloat(layout, "antAzimuthDeg", "Antenna Azimuth", 0.0f, 360.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antElevationDeg", "Antenna Elevation", -90.0f, 90.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antPolAngleDeg", "Antenna Pol Angle", 0.0f, 180.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antPeakGainDBi", "Antenna Gain", -30.0f, 50.0f, 0.0f, 0.1f, 1.0f, "dBi");
    addFloat(layout, "antHBeamwidthDeg", "Antenna H-Beamwidth", 1.0f, 180.0f, 60.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antVBeamwidthDeg", "Antenna V-Beamwidth", 1.0f, 180.0f, 78.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antOffAxisLimitDB", "Antenna Off-Axis Limit", 0.0f, 80.0f, 30.0f, 0.5f, 1.0f, "dB");
    addFloat(layout, "antFeedLossDB", "Antenna Feed Loss", 0.0f, 80.0f, 0.0f, 0.1f, 1.0f, "dB");
    addFloat(layout, "antOobRejectionDB", "Antenna OOB Rejection", 0.0f, 80.0f, 50.0f, 0.5f, 1.0f, "dB");

    // Per-mode modulation controls
    addFloat(layout, "amAudioBwHz", "AM Audio BW", 1000.0f, 15000.0f, 5000.0f, 10.0f, 0.6f, "Hz");
    addFloat(layout, "amModIndex", "AM Mod Index", 0.05f, 1.5f, 0.8f, 0.01f, 1.0f, "");
    addFloat(layout, "dsbscAudioBwHz", "DSB-SC Audio BW", 1000.0f, 15000.0f, 5000.0f, 10.0f, 0.6f, "Hz");
    addFloat(layout, "vsbAudioBwHz", "VSB Audio BW", 1000.0f, 15000.0f, 5000.0f, 10.0f, 0.6f, "Hz");
    addFloat(layout, "vsbVestigeBwHz", "VSB Vestige BW", 250.0f, 4000.0f, 1250.0f, 10.0f, 1.0f, "Hz");
    addFloat(layout, "vsbCarrierLevel", "VSB Carrier Level", 0.0f, 1.0f, 0.25f, 0.01f, 1.0f, "");
    addFloat(layout, "fmDeviationHz", "FM Deviation", 5000.0f, 150000.0f, 75000.0f, 100.0f, 0.6f, "Hz");
    addFloat(layout, "fmAudioBwHz", "FM Audio BW", 3000.0f, 20000.0f, 15000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "fmEmphasisUs", "FM Pre-Emphasis", 0.0f, 100.0f, 50.0f, 1.0f, 1.0f, "us");
    addFloat(layout, "nbfmDeviationHz", "NBFM Deviation", 1000.0f, 15000.0f, 5000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "nbfmAudioBwHz", "NBFM Audio BW", 1000.0f, 6000.0f, 3000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "nbfmEmphasisUs", "NBFM Pre-Emphasis", 0.0f, 100.0f, 75.0f, 1.0f, 1.0f, "us");
    addFloat(layout, "wfmDeviationHz", "WFM Deviation", 20000.0f, 150000.0f, 75000.0f, 100.0f, 1.0f, "Hz");
    addFloat(layout, "wfmAudioBwHz", "WFM Audio BW", 5000.0f, 20000.0f, 15000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "wfmEmphasisUs", "WFM Pre-Emphasis", 0.0f, 100.0f, 50.0f, 1.0f, 1.0f, "us");
    addBool(layout, "wfmStereoEnabled", "WFM Stereo Pilot", true);
    addBool(layout, "wfmRdsEnabled", "WFM RDS Subcarrier", true);
    addFloat(layout, "ssbAudioBwHz", "SSB Audio BW", 500.0f, 6000.0f, 3000.0f, 10.0f, 1.0f, "Hz");
    addFloat(layout, "pmAudioBwHz", "PM Audio BW", 1000.0f, 15000.0f, 10000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "pmPhaseDevRad", "PM Phase Deviation", 0.1f, 6.0f, 1.0f, 0.01f, 1.0f, "rad");
    addFloat(layout, "pwmPulseRateHz", "PWM Pulse Rate", 2000.0f, 16000.0f, 8000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "pwmModDepth", "PWM Mod Depth", 0.1f, 0.95f, 0.70f, 0.01f, 1.0f, "");
    addFloat(layout, "pwmAudioBwHz", "PWM Audio BW", 1000.0f, 8000.0f, 3000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "ppmPulseRateHz", "PPM Pulse Rate", 2000.0f, 12000.0f, 6000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "ppmPosDepth", "PPM Position Depth", 0.1f, 0.95f, 0.70f, 0.01f, 1.0f, "");
    addFloat(layout, "ppmPulseWidthFrac", "PPM Pulse Width", 0.05f, 0.40f, 0.16f, 0.005f, 1.0f, "");
    addFloat(layout, "ppmAudioBwHz", "PPM Audio BW", 1000.0f, 6000.0f, 2400.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "cwPitchHz", "CW Pitch", 300.0f, 1500.0f, 700.0f, 5.0f, 1.0f, "Hz");
    addFloat(layout, "cwRiseMs", "CW Rise Time", 1.0f, 25.0f, 5.0f, 0.5f, 1.0f, "ms");
    addFloat(layout, "rttyBaudRate", "RTTY Baud Rate", 45.45f, 300.0f, 45.45f, 0.05f, 0.5f, "Bd");
    addFloat(layout, "rttyShiftHz", "RTTY Shift", 85.0f, 850.0f, 170.0f, 1.0f, 1.0f, "Hz");
    addChoice(layout, "rttyPolarity", "RTTY Polarity", rttyPolarityChoices(), 0);
    addChoice(layout, "rttyStopBits", "RTTY Stop Bits", rttyStopBitsChoices(), 1);
    addFloat(layout, "rttyPitchHz", "RTTY Pitch", 500.0f, 2500.0f, 1500.0f, 5.0f, 1.0f, "Hz");
    addFloat(layout, "pskPitchHz", "PSK Pitch", 500.0f, 2500.0f, 1000.0f, 5.0f, 1.0f, "Hz");
    addFloat(layout, "aprsDeviationHz", "APRS Deviation", 1000.0f, 8000.0f, 3000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "aprsRepeatSec", "APRS Repeat", 1.0f, 30.0f, 3.5f, 0.1f, 1.0f, "s");
    addChoice(layout, "pocsagBaud", "POCSAG Baud", pocsagBaudChoices(), 1);
    addFloat(layout, "pocsagDeviationHz", "POCSAG Deviation", 1500.0f, 8000.0f, 4500.0f, 50.0f, 1.0f, "Hz");
    addChoice(layout, "pocsagPolarity", "POCSAG Polarity", pocsagPolarityChoices(), 0);
    addFloat(layout, "pocsagRepeatSec", "POCSAG Repeat", 1.0f, 30.0f, 3.5f, 0.1f, 1.0f, "s");
    addChoice(layout, "c4fmSymbolRate", "C4FM Rate", c4fmSymbolRateChoices(), 1);
    addFloat(layout, "c4fmPeakDevHz", "C4FM Peak Dev", 1000.0f, 6000.0f, 2700.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "c4fmRepeatSec", "C4FM Repeat", 1.0f, 30.0f, 2.0f, 0.1f, 1.0f, "s");
    addChoice(layout, "loraSF", "LoRa SF", loraSFChoices(), 0);
    addChoice(layout, "loraBW", "LoRa BW", loraBWChoices(), 1);
    addFloat(layout, "loraRepeatSec", "LoRa Repeat", 1.0f, 30.0f, 2.5f, 0.1f, 1.0f, "s");
    addChoice(layout, "sstvMode", "SSTV Mode", sstvModeChoices(), 0);
    addFloat(layout, "sstvDeviationHz", "SSTV Deviation", 1000.0f, 6000.0f, 3500.0f, 50.0f, 1.0f, "Hz");
    addChoice(layout, "sstvPattern", "SSTV Pattern", sstvPatternChoices(), 0);
    addChoice(layout, "ft8SpeedMode", "FT8 Speed", ft8SpeedChoices(), 2);
    addFloat(layout, "ft8PitchHz", "FT8 Pitch", 500.0f, 2500.0f, 1500.0f, 5.0f, 1.0f, "Hz");
    addFloat(layout, "ft8RepeatSec", "FT8 Repeat", 2.0f, 30.0f, 4.5f, 0.1f, 1.0f, "s");

    return layout;
}

// ============================================================================
// RX Parameter Layout (Full Automation Coverage)
// ============================================================================
inline juce::AudioProcessorValueTreeState::ParameterLayout createRXParameterLayout() {
    juce::AudioProcessorValueTreeState::ParameterLayout layout;

    // Plugin routing & local audio controls
    addChoice(layout, "slot", "RX Slot", rxSlotChoices(), 0);
    addFloat(layout, "outputGainDB", "Output Gain", -24.0f, 24.0f, 0.0f, 0.1f, 1.0f, "dB");

    // Core RF controls
    addBool(layout, "enabled", "RX Power", true);
    addChoice(layout, "mode", "Demodulation Mode", radioModeChoices(), 0);
    addFloat(layout, "tuningCoarseMHz", "Tuning Coarse", 1.8f, 3000.0f, 100.0f, 0.001f, 0.35f, "MHz");
    addFloat(layout, "tuningFineKHz", "Tuning Fine", -384.0f, 384.0f, 0.0f, 0.01f, 1.0f, "kHz");
    addFloat(layout, "gainDB", "RF/IF Gain", -20.0f, 80.0f, 30.0f, 0.1f, 1.0f, "dB");
    addFloat(layout, "noiseFigureDB", "Noise Figure", 0.0f, 30.0f, 6.0f, 0.1f, 1.0f, "dB");
    addFloat(layout, "posXKm", "Position X", -10.0f, 10.0f, 0.0f, 0.01f, 1.0f, "km");
    addFloat(layout, "posYKm", "Position Y", -10.0f, 10.0f, 0.0f, 0.01f, 1.0f, "km");
    addFloat(layout, "heightM", "Antenna Height", 2.0f, 150.0f, 15.0f, 0.5f, 0.6f, "m");
    addBool(layout, "overloadEnabled", "RF Overload Model", false);
    addFloat(layout, "tuningOffsetHz", "Fine Tuning Offset", -5000.0f, 5000.0f, 0.0f, 1.0f, 1.0f, "Hz");

    // Antenna controls
    addChoice(layout, "antType", "Antenna Type", antennaTypeChoices(), 0);
    addChoice(layout, "antPattern", "Antenna Pattern", antennaPatternChoices(), 0);
    addChoice(layout, "antPolarization", "Antenna Polarization", antennaPolarizationChoices(), 0);
    addFloat(layout, "antAzimuthDeg", "Antenna Azimuth", 0.0f, 360.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antElevationDeg", "Antenna Elevation", -90.0f, 90.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antPolAngleDeg", "Antenna Pol Angle", 0.0f, 180.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antPeakGainDBi", "Antenna Gain", -30.0f, 50.0f, 0.0f, 0.1f, 1.0f, "dBi");
    addFloat(layout, "antHBeamwidthDeg", "Antenna H-Beamwidth", 1.0f, 180.0f, 60.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antVBeamwidthDeg", "Antenna V-Beamwidth", 1.0f, 180.0f, 78.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "antOffAxisLimitDB", "Antenna Off-Axis Limit", 0.0f, 80.0f, 30.0f, 0.5f, 1.0f, "dB");
    addFloat(layout, "antFeedLossDB", "Antenna Feed Loss", 0.0f, 80.0f, 0.0f, 0.1f, 1.0f, "dB");
    addFloat(layout, "antOobRejectionDB", "Antenna OOB Rejection", 0.0f, 80.0f, 50.0f, 0.5f, 1.0f, "dB");

    // Per-mode demodulation controls
    addFloat(layout, "amAudioBwHz", "AM Audio BW", 1000.0f, 15000.0f, 5000.0f, 10.0f, 0.6f, "Hz");
    addFloat(layout, "amModIndex", "AM Mod Calibration", 0.05f, 1.5f, 0.8f, 0.01f, 1.0f, "");
    addBool(layout, "amAgcEnabled", "AM AGC", false);
    addFloat(layout, "amAgcAttackMs", "AM AGC Attack", 1.0f, 200.0f, 15.0f, 0.5f, 0.6f, "ms");
    addFloat(layout, "amAgcReleaseMs", "AM AGC Release", 20.0f, 2000.0f, 250.0f, 1.0f, 0.6f, "ms");
    addFloat(layout, "amAgcMaxGainDB", "AM AGC Max Gain", 0.0f, 60.0f, 40.0f, 0.5f, 1.0f, "dB");
    addFloat(layout, "dsbscAudioBwHz", "DSB-SC Audio BW", 1000.0f, 15000.0f, 5000.0f, 10.0f, 0.6f, "Hz");
    addBool(layout, "dsbscCostasEnabled", "DSB-SC Costas Loop", true);
    addFloat(layout, "dsbscLoopBwHz", "DSB-SC Loop BW", 2.0f, 200.0f, 25.0f, 0.5f, 0.6f, "Hz");
    addFloat(layout, "dsbscManualPhaseDeg", "DSB-SC Manual Phase", -180.0f, 180.0f, 0.0f, 0.5f, 1.0f, "deg");
    addFloat(layout, "vsbAudioBwHz", "VSB Audio BW", 1000.0f, 15000.0f, 5000.0f, 10.0f, 0.6f, "Hz");
    addFloat(layout, "vsbVestigeBwHz", "VSB Vestige BW", 250.0f, 4000.0f, 1250.0f, 10.0f, 1.0f, "Hz");
    addFloat(layout, "vsbCarrierLevel", "VSB Carrier Level", 0.0f, 1.0f, 0.25f, 0.01f, 1.0f, "");
    addFloat(layout, "fmDeviationHz", "FM Deviation", 5000.0f, 150000.0f, 75000.0f, 100.0f, 0.6f, "Hz");
    addFloat(layout, "fmAudioBwHz", "FM Audio BW", 3000.0f, 20000.0f, 15000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "fmEmphasisUs", "FM De-Emphasis", 0.0f, 100.0f, 50.0f, 1.0f, 1.0f, "us");
    addFloat(layout, "nbfmDeviationHz", "NBFM Deviation", 1000.0f, 15000.0f, 5000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "nbfmAudioBwHz", "NBFM Audio BW", 1000.0f, 6000.0f, 3000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "nbfmEmphasisUs", "NBFM De-Emphasis", 0.0f, 100.0f, 75.0f, 1.0f, 1.0f, "us");
    addFloat(layout, "nbfmSquelchDB", "NBFM Squelch", -140.0f, -40.0f, -130.0f, 0.5f, 1.0f, "dBm");
    addFloat(layout, "wfmDeviationHz", "WFM Deviation", 20000.0f, 150000.0f, 75000.0f, 100.0f, 1.0f, "Hz");
    addFloat(layout, "wfmAudioBwHz", "WFM Audio BW", 5000.0f, 20000.0f, 15000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "wfmEmphasisUs", "WFM De-Emphasis", 0.0f, 100.0f, 50.0f, 1.0f, 1.0f, "us");
    addBool(layout, "wfmStereoEnabled", "WFM Stereo Decode", true);
    addBool(layout, "wfmRdsEnabled", "WFM RDS Decode", true);
    addFloat(layout, "ssbAudioBwHz", "SSB Audio BW", 500.0f, 6000.0f, 3000.0f, 10.0f, 1.0f, "Hz");
    addFloat(layout, "pmAudioBwHz", "PM Audio BW", 1000.0f, 15000.0f, 10000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "pmPhaseDevRad", "PM Phase Deviation", 0.1f, 6.0f, 1.0f, 0.01f, 1.0f, "rad");
    addFloat(layout, "pwmPulseRateHz", "PWM Pulse Rate", 2000.0f, 16000.0f, 8000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "pwmModDepth", "PWM Mod Depth", 0.1f, 0.95f, 0.70f, 0.01f, 1.0f, "");
    addFloat(layout, "pwmAudioBwHz", "PWM Audio BW", 1000.0f, 8000.0f, 3000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "ppmPulseRateHz", "PPM Pulse Rate", 2000.0f, 12000.0f, 6000.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "ppmPosDepth", "PPM Position Depth", 0.1f, 0.95f, 0.70f, 0.01f, 1.0f, "");
    addFloat(layout, "ppmPulseWidthFrac", "PPM Pulse Width", 0.05f, 0.40f, 0.16f, 0.005f, 1.0f, "");
    addFloat(layout, "ppmAudioBwHz", "PPM Audio BW", 1000.0f, 6000.0f, 2400.0f, 50.0f, 1.0f, "Hz");
    addFloat(layout, "cwPitchHz", "CW BFO Pitch", 300.0f, 1500.0f, 700.0f, 5.0f, 1.0f, "Hz");
    addFloat(layout, "cwReceiveBwHz", "CW Receive BW", 100.0f, 2400.0f, 800.0f, 10.0f, 1.0f, "Hz");
    addFloat(layout, "rttyBaudRate", "RTTY Baud Rate", 45.45f, 300.0f, 45.45f, 0.05f, 0.5f, "Bd");
    addFloat(layout, "rttyShiftHz", "RTTY Shift", 85.0f, 850.0f, 170.0f, 1.0f, 1.0f, "Hz");
    addChoice(layout, "rttyPolarity", "RTTY Polarity", rttyPolarityChoices(), 0);
    addFloat(layout, "rttyPitchHz", "RTTY Pitch", 500.0f, 2500.0f, 1500.0f, 5.0f, 1.0f, "Hz");
    addFloat(layout, "pskPitchHz", "PSK Pitch", 500.0f, 2500.0f, 1000.0f, 5.0f, 1.0f, "Hz");
    addChoice(layout, "ft8SpeedMode", "FT8 Speed", ft8SpeedChoices(), 2);
    addFloat(layout, "ft8PitchHz", "FT8 Pitch", 500.0f, 2500.0f, 1500.0f, 5.0f, 1.0f, "Hz");
    addChoice(layout, "loraSF", "LoRa SF", loraSFChoices(), 0);
    addChoice(layout, "loraBW", "LoRa BW", loraBWChoices(), 1);
    addChoice(layout, "c4fmSymbolRate", "C4FM Rate", c4fmSymbolRateChoices(), 1);
    addFloat(layout, "c4fmPeakDevHz", "C4FM Peak Dev", 1000.0f, 6000.0f, 2700.0f, 50.0f, 1.0f, "Hz");
    addChoice(layout, "pocsagBaud", "POCSAG Baud", pocsagBaudChoices(), 1);
    addChoice(layout, "pocsagPolarity", "POCSAG Polarity", pocsagPolarityChoices(), 0);
    addChoice(layout, "sstvMode", "SSTV Mode", sstvModeChoices(), 0);

    return layout;
}

// ============================================================================
// Change-tracking Dirty-Bit Publisher (only pushes parameters actually changed
// by DAW automation or user interaction, never stomping untouched host state)
// ============================================================================
struct ParamBinding {
    std::atomic<float>* raw = nullptr;
    int bit = 0;
    float lastSent = 0.0f;
    bool initialized = false;
};

inline void setBitMask(uint64_t& lo, uint64_t& hi, int bit) noexcept {
    if (bit < 64) lo |= (uint64_t(1) << static_cast<unsigned>(bit));
    else hi |= (uint64_t(1) << static_cast<unsigned>(bit - 64));
}

class TXAutomationSync {
public:
    void bind(juce::AudioProcessorValueTreeState& apvts) {
        bindings_.clear();
        auto add = [&](const char* id, int bit) {
            ParamBinding b;
            b.raw = apvts.getRawParameterValue(id);
            b.bit = bit;
            if (b.raw) {
                b.lastSent = b.raw->load(std::memory_order_relaxed);
                b.initialized = true;
            }
            bindings_.push_back(b);
        };

        add("enabled", RADIO_DAW_TX_BIT_ENABLED);
        add("mode", RADIO_DAW_TX_BIT_MODE);
        add("carrierCoarseMHz", RADIO_DAW_TX_BIT_CARRIER_COARSE_MHZ);
        add("carrierFineKHz", RADIO_DAW_TX_BIT_CARRIER_FINE_KHZ);
        add("powerDBm", RADIO_DAW_TX_BIT_POWER_DBM);
        add("posXKm", RADIO_DAW_TX_BIT_POS_X_KM);
        add("posYKm", RADIO_DAW_TX_BIT_POS_Y_KM);
        add("heightM", RADIO_DAW_TX_BIT_HEIGHT_M);
        add("toneHz", RADIO_DAW_TX_BIT_TONE_HZ);
        add("cwWpm", RADIO_DAW_TX_BIT_CW_WPM);

        add("antType", RADIO_DAW_TX_BIT_ANT_TYPE);
        add("antPattern", RADIO_DAW_TX_BIT_ANT_PATTERN);
        add("antPolarization", RADIO_DAW_TX_BIT_ANT_POLARIZATION);
        add("antAzimuthDeg", RADIO_DAW_TX_BIT_ANT_AZIMUTH);
        add("antElevationDeg", RADIO_DAW_TX_BIT_ANT_ELEVATION);
        add("antPolAngleDeg", RADIO_DAW_TX_BIT_ANT_POL_ANGLE);
        add("antPeakGainDBi", RADIO_DAW_TX_BIT_ANT_PEAK_GAIN);
        add("antHBeamwidthDeg", RADIO_DAW_TX_BIT_ANT_H_BEAMWIDTH);
        add("antVBeamwidthDeg", RADIO_DAW_TX_BIT_ANT_V_BEAMWIDTH);
        add("antOffAxisLimitDB", RADIO_DAW_TX_BIT_ANT_OFF_AXIS_LIMIT);
        add("antFeedLossDB", RADIO_DAW_TX_BIT_ANT_FEED_LOSS);
        add("antOobRejectionDB", RADIO_DAW_TX_BIT_ANT_OOB_REJECTION);

        add("amAudioBwHz", RADIO_DAW_TX_BIT_AM_AUDIO_BW);
        add("amModIndex", RADIO_DAW_TX_BIT_AM_MOD_INDEX);
        add("dsbscAudioBwHz", RADIO_DAW_TX_BIT_DSBSC_AUDIO_BW);
        add("vsbAudioBwHz", RADIO_DAW_TX_BIT_VSB_AUDIO_BW);
        add("vsbVestigeBwHz", RADIO_DAW_TX_BIT_VSB_VESTIGE_BW);
        add("vsbCarrierLevel", RADIO_DAW_TX_BIT_VSB_CARRIER_LEVEL);
        add("fmDeviationHz", RADIO_DAW_TX_BIT_FM_DEVIATION);
        add("fmAudioBwHz", RADIO_DAW_TX_BIT_FM_AUDIO_BW);
        add("fmEmphasisUs", RADIO_DAW_TX_BIT_FM_EMPHASIS_US);
        add("nbfmDeviationHz", RADIO_DAW_TX_BIT_NBFM_DEVIATION);
        add("nbfmAudioBwHz", RADIO_DAW_TX_BIT_NBFM_AUDIO_BW);
        add("nbfmEmphasisUs", RADIO_DAW_TX_BIT_NBFM_EMPHASIS_US);
        add("wfmDeviationHz", RADIO_DAW_TX_BIT_WFM_DEVIATION);
        add("wfmAudioBwHz", RADIO_DAW_TX_BIT_WFM_AUDIO_BW);
        add("wfmEmphasisUs", RADIO_DAW_TX_BIT_WFM_EMPHASIS_US);
        add("wfmStereoEnabled", RADIO_DAW_TX_BIT_WFM_STEREO);
        add("wfmRdsEnabled", RADIO_DAW_TX_BIT_WFM_RDS);
        add("ssbAudioBwHz", RADIO_DAW_TX_BIT_SSB_AUDIO_BW);
        add("pmAudioBwHz", RADIO_DAW_TX_BIT_PM_AUDIO_BW);
        add("pmPhaseDevRad", RADIO_DAW_TX_BIT_PM_PHASE_DEV);
        add("pwmPulseRateHz", RADIO_DAW_TX_BIT_PWM_PULSE_RATE);
        add("pwmModDepth", RADIO_DAW_TX_BIT_PWM_MOD_DEPTH);
        add("pwmAudioBwHz", RADIO_DAW_TX_BIT_PWM_AUDIO_BW);
        add("ppmPulseRateHz", RADIO_DAW_TX_BIT_PPM_PULSE_RATE);
        add("ppmPosDepth", RADIO_DAW_TX_BIT_PPM_POS_DEPTH);
        add("ppmPulseWidthFrac", RADIO_DAW_TX_BIT_PPM_PULSE_WIDTH);
        add("ppmAudioBwHz", RADIO_DAW_TX_BIT_PPM_AUDIO_BW);
        add("cwPitchHz", RADIO_DAW_TX_BIT_CW_PITCH);
        add("cwRiseMs", RADIO_DAW_TX_BIT_CW_RISE_MS);
        add("rttyBaudRate", RADIO_DAW_TX_BIT_RTTY_BAUD);
        add("rttyShiftHz", RADIO_DAW_TX_BIT_RTTY_SHIFT);
        add("rttyPolarity", RADIO_DAW_TX_BIT_RTTY_POLARITY);
        add("rttyStopBits", RADIO_DAW_TX_BIT_RTTY_STOP_BITS);
        add("rttyPitchHz", RADIO_DAW_TX_BIT_RTTY_PITCH);
        add("pskPitchHz", RADIO_DAW_TX_BIT_PSK_PITCH);
        add("aprsDeviationHz", RADIO_DAW_TX_BIT_APRS_DEVIATION);
        add("aprsRepeatSec", RADIO_DAW_TX_BIT_APRS_REPEAT);
        add("pocsagBaud", RADIO_DAW_TX_BIT_POCSAG_BAUD);
        add("pocsagDeviationHz", RADIO_DAW_TX_BIT_POCSAG_DEVIATION);
        add("pocsagPolarity", RADIO_DAW_TX_BIT_POCSAG_POLARITY);
        add("pocsagRepeatSec", RADIO_DAW_TX_BIT_POCSAG_REPEAT);
        add("c4fmSymbolRate", RADIO_DAW_TX_BIT_C4FM_SYMBOL_RATE);
        add("c4fmPeakDevHz", RADIO_DAW_TX_BIT_C4FM_PEAK_DEV);
        add("c4fmRepeatSec", RADIO_DAW_TX_BIT_C4FM_REPEAT);
        add("loraSF", RADIO_DAW_TX_BIT_LORA_SF);
        add("loraBW", RADIO_DAW_TX_BIT_LORA_BW);
        add("loraRepeatSec", RADIO_DAW_TX_BIT_LORA_REPEAT);
        add("sstvMode", RADIO_DAW_TX_BIT_SSTV_MODE);
        add("sstvDeviationHz", RADIO_DAW_TX_BIT_SSTV_DEVIATION);
        add("sstvPattern", RADIO_DAW_TX_BIT_SSTV_PATTERN);
        add("ft8SpeedMode", RADIO_DAW_TX_BIT_FT8_SPEED);
        add("ft8PitchHz", RADIO_DAW_TX_BIT_FT8_PITCH);
        add("ft8RepeatSec", RADIO_DAW_TX_BIT_FT8_REPEAT);
    }

    /// Force pushing all parameters on next sync (e.g., after DAW state recall or user clicks "Push All").
    void markAllDirty() noexcept {
        forceAll_ = true;
    }

    void syncToSlot(RadioDAWTXSlot& slot) noexcept {
        uint64_t lo = 0, hi = 0;
        const bool force = forceAll_;
        forceAll_ = false;

        for (auto& b : bindings_) {
            if (!b.raw) continue;
            const float val = b.raw->load(std::memory_order_relaxed);
            if (!force && b.initialized && std::abs(val - b.lastSent) <= 1e-6f) continue;
            b.lastSent = val;
            b.initialized = true;
            setBitMask(lo, hi, b.bit);
            writeParam(slot.dawParams, b.bit, val);
        }

        if (lo != 0 || hi != 0) {
            radio_daw_atomic_fetch_or_u64(&slot.dirtyMaskLo, lo);
            radio_daw_atomic_fetch_or_u64(&slot.dirtyMaskHi, hi);
            const int64_t seq = radio_daw_atomic_load_i64(&slot.dawSeq) + 1;
            radio_daw_atomic_store_i64(&slot.dawSeq, seq);
        }
    }

private:
    static void writeParam(RadioDAWTXParams& p, int bit, float v) noexcept {
        switch (bit) {
            case RADIO_DAW_TX_BIT_ENABLED: p.enabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_TX_BIT_MODE: p.mode = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_CARRIER_COARSE_MHZ: p.carrierCoarseMHz = static_cast<double>(v); break;
            case RADIO_DAW_TX_BIT_CARRIER_FINE_KHZ: p.carrierFineKHz = static_cast<double>(v); break;
            case RADIO_DAW_TX_BIT_POWER_DBM: p.powerDBm = v; break;
            case RADIO_DAW_TX_BIT_POS_X_KM: p.posXKm = v; break;
            case RADIO_DAW_TX_BIT_POS_Y_KM: p.posYKm = v; break;
            case RADIO_DAW_TX_BIT_HEIGHT_M: p.heightM = v; break;
            case RADIO_DAW_TX_BIT_TONE_HZ: p.toneHz = v; break;
            case RADIO_DAW_TX_BIT_CW_WPM: p.cwWpm = v; break;
            case RADIO_DAW_TX_BIT_ANT_TYPE: p.antenna.type = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_ANT_PATTERN: p.antenna.pattern = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_ANT_POLARIZATION: p.antenna.polarization = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_ANT_AZIMUTH: p.antenna.azimuthDeg = v; break;
            case RADIO_DAW_TX_BIT_ANT_ELEVATION: p.antenna.elevationDeg = v; break;
            case RADIO_DAW_TX_BIT_ANT_POL_ANGLE: p.antenna.polarizationAngleDeg = v; break;
            case RADIO_DAW_TX_BIT_ANT_PEAK_GAIN: p.antenna.peakGainDBi = v; break;
            case RADIO_DAW_TX_BIT_ANT_H_BEAMWIDTH: p.antenna.hBeamwidthDeg = v; break;
            case RADIO_DAW_TX_BIT_ANT_V_BEAMWIDTH: p.antenna.vBeamwidthDeg = v; break;
            case RADIO_DAW_TX_BIT_ANT_OFF_AXIS_LIMIT: p.antenna.offAxisLimitDB = v; break;
            case RADIO_DAW_TX_BIT_ANT_FEED_LOSS: p.antenna.feedLossDB = v; break;
            case RADIO_DAW_TX_BIT_ANT_OOB_REJECTION: p.antenna.oobRejectionDB = v; break;
            case RADIO_DAW_TX_BIT_AM_AUDIO_BW: p.amAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_AM_MOD_INDEX: p.amModIndex = v; break;
            case RADIO_DAW_TX_BIT_DSBSC_AUDIO_BW: p.dsbscAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_VSB_AUDIO_BW: p.vsbAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_VSB_VESTIGE_BW: p.vsbVestigeBwHz = v; break;
            case RADIO_DAW_TX_BIT_VSB_CARRIER_LEVEL: p.vsbCarrierLevel = v; break;
            case RADIO_DAW_TX_BIT_FM_DEVIATION: p.fmDeviationHz = v; break;
            case RADIO_DAW_TX_BIT_FM_AUDIO_BW: p.fmAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_FM_EMPHASIS_US: p.fmEmphasisUs = v; break;
            case RADIO_DAW_TX_BIT_NBFM_DEVIATION: p.nbfmDeviationHz = v; break;
            case RADIO_DAW_TX_BIT_NBFM_AUDIO_BW: p.nbfmAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_NBFM_EMPHASIS_US: p.nbfmEmphasisUs = v; break;
            case RADIO_DAW_TX_BIT_WFM_DEVIATION: p.wfmDeviationHz = v; break;
            case RADIO_DAW_TX_BIT_WFM_AUDIO_BW: p.wfmAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_WFM_EMPHASIS_US: p.wfmEmphasisUs = v; break;
            case RADIO_DAW_TX_BIT_WFM_STEREO: p.wfmStereoEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_TX_BIT_WFM_RDS: p.wfmRdsEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_TX_BIT_SSB_AUDIO_BW: p.ssbAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_PM_AUDIO_BW: p.pmAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_PM_PHASE_DEV: p.pmPhaseDevRad = v; break;
            case RADIO_DAW_TX_BIT_PWM_PULSE_RATE: p.pwmPulseRateHz = v; break;
            case RADIO_DAW_TX_BIT_PWM_MOD_DEPTH: p.pwmModDepth = v; break;
            case RADIO_DAW_TX_BIT_PWM_AUDIO_BW: p.pwmAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_PPM_PULSE_RATE: p.ppmPulseRateHz = v; break;
            case RADIO_DAW_TX_BIT_PPM_POS_DEPTH: p.ppmPosDepth = v; break;
            case RADIO_DAW_TX_BIT_PPM_PULSE_WIDTH: p.ppmPulseWidthFrac = v; break;
            case RADIO_DAW_TX_BIT_PPM_AUDIO_BW: p.ppmAudioBwHz = v; break;
            case RADIO_DAW_TX_BIT_CW_PITCH: p.cwPitchHz = v; break;
            case RADIO_DAW_TX_BIT_CW_RISE_MS: p.cwRiseMs = v; break;
            case RADIO_DAW_TX_BIT_RTTY_BAUD: p.rttyBaudRate = v; break;
            case RADIO_DAW_TX_BIT_RTTY_SHIFT: p.rttyShiftHz = v; break;
            case RADIO_DAW_TX_BIT_RTTY_POLARITY: p.rttyPolarity = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_RTTY_STOP_BITS: p.rttyStopBits = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_RTTY_PITCH: p.rttyPitchHz = v; break;
            case RADIO_DAW_TX_BIT_PSK_PITCH: p.pskPitchHz = v; break;
            case RADIO_DAW_TX_BIT_APRS_DEVIATION: p.aprsDeviationHz = v; break;
            case RADIO_DAW_TX_BIT_APRS_REPEAT: p.aprsRepeatSec = v; break;
            case RADIO_DAW_TX_BIT_POCSAG_BAUD: p.pocsagBaud = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_POCSAG_DEVIATION: p.pocsagDeviationHz = v; break;
            case RADIO_DAW_TX_BIT_POCSAG_POLARITY: p.pocsagPolarity = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_POCSAG_REPEAT: p.pocsagRepeatSec = v; break;
            case RADIO_DAW_TX_BIT_C4FM_SYMBOL_RATE: p.c4fmSymbolRate = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_C4FM_PEAK_DEV: p.c4fmPeakDevHz = v; break;
            case RADIO_DAW_TX_BIT_C4FM_REPEAT: p.c4fmRepeatSec = v; break;
            case RADIO_DAW_TX_BIT_LORA_SF: p.loraSF = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_LORA_BW: p.loraBW = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_LORA_REPEAT: p.loraRepeatSec = v; break;
            case RADIO_DAW_TX_BIT_SSTV_MODE: p.sstvMode = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_SSTV_DEVIATION: p.sstvDeviationHz = v; break;
            case RADIO_DAW_TX_BIT_SSTV_PATTERN: p.sstvPattern = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_FT8_SPEED: p.ft8SpeedMode = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_TX_BIT_FT8_PITCH: p.ft8PitchHz = v; break;
            case RADIO_DAW_TX_BIT_FT8_REPEAT: p.ft8RepeatSec = v; break;
            default: break;
        }
    }

    std::vector<ParamBinding> bindings_;
    bool forceAll_ = false;
};

class RXAutomationSync {
public:
    void bind(juce::AudioProcessorValueTreeState& apvts) {
        bindings_.clear();
        auto add = [&](const char* id, int bit) {
            ParamBinding b;
            b.raw = apvts.getRawParameterValue(id);
            b.bit = bit;
            if (b.raw) {
                b.lastSent = b.raw->load(std::memory_order_relaxed);
                b.initialized = true;
            }
            bindings_.push_back(b);
        };

        add("enabled", RADIO_DAW_RX_BIT_ENABLED);
        add("mode", RADIO_DAW_RX_BIT_MODE);
        add("tuningCoarseMHz", RADIO_DAW_RX_BIT_TUNING_COARSE_MHZ);
        add("tuningFineKHz", RADIO_DAW_RX_BIT_TUNING_FINE_KHZ);
        add("gainDB", RADIO_DAW_RX_BIT_GAIN_DB);
        add("noiseFigureDB", RADIO_DAW_RX_BIT_NOISE_FIGURE_DB);
        add("posXKm", RADIO_DAW_RX_BIT_POS_X_KM);
        add("posYKm", RADIO_DAW_RX_BIT_POS_Y_KM);
        add("heightM", RADIO_DAW_RX_BIT_HEIGHT_M);
        add("overloadEnabled", RADIO_DAW_RX_BIT_OVERLOAD);
        add("tuningOffsetHz", RADIO_DAW_RX_BIT_TUNING_OFFSET_HZ);

        add("antType", RADIO_DAW_RX_BIT_ANT_TYPE);
        add("antPattern", RADIO_DAW_RX_BIT_ANT_PATTERN);
        add("antPolarization", RADIO_DAW_RX_BIT_ANT_POLARIZATION);
        add("antAzimuthDeg", RADIO_DAW_RX_BIT_ANT_AZIMUTH);
        add("antElevationDeg", RADIO_DAW_RX_BIT_ANT_ELEVATION);
        add("antPolAngleDeg", RADIO_DAW_RX_BIT_ANT_POL_ANGLE);
        add("antPeakGainDBi", RADIO_DAW_RX_BIT_ANT_PEAK_GAIN);
        add("antHBeamwidthDeg", RADIO_DAW_RX_BIT_ANT_H_BEAMWIDTH);
        add("antVBeamwidthDeg", RADIO_DAW_RX_BIT_ANT_V_BEAMWIDTH);
        add("antOffAxisLimitDB", RADIO_DAW_RX_BIT_ANT_OFF_AXIS_LIMIT);
        add("antFeedLossDB", RADIO_DAW_RX_BIT_ANT_FEED_LOSS);
        add("antOobRejectionDB", RADIO_DAW_RX_BIT_ANT_OOB_REJECTION);

        add("amAudioBwHz", RADIO_DAW_RX_BIT_AM_AUDIO_BW);
        add("amModIndex", RADIO_DAW_RX_BIT_AM_MOD_INDEX);
        add("amAgcEnabled", RADIO_DAW_RX_BIT_AM_AGC_ENABLED);
        add("amAgcAttackMs", RADIO_DAW_RX_BIT_AM_AGC_ATTACK_MS);
        add("amAgcReleaseMs", RADIO_DAW_RX_BIT_AM_AGC_RELEASE_MS);
        add("amAgcMaxGainDB", RADIO_DAW_RX_BIT_AM_AGC_MAX_GAIN);
        add("dsbscAudioBwHz", RADIO_DAW_RX_BIT_DSBSC_AUDIO_BW);
        add("dsbscCostasEnabled", RADIO_DAW_RX_BIT_DSBSC_COSTAS);
        add("dsbscLoopBwHz", RADIO_DAW_RX_BIT_DSBSC_LOOP_BW);
        add("dsbscManualPhaseDeg", RADIO_DAW_RX_BIT_DSBSC_MANUAL_PHASE);
        add("vsbAudioBwHz", RADIO_DAW_RX_BIT_VSB_AUDIO_BW);
        add("vsbVestigeBwHz", RADIO_DAW_RX_BIT_VSB_VESTIGE_BW);
        add("vsbCarrierLevel", RADIO_DAW_RX_BIT_VSB_CARRIER_LEVEL);
        add("fmDeviationHz", RADIO_DAW_RX_BIT_FM_DEVIATION);
        add("fmAudioBwHz", RADIO_DAW_RX_BIT_FM_AUDIO_BW);
        add("fmEmphasisUs", RADIO_DAW_RX_BIT_FM_EMPHASIS_US);
        add("nbfmDeviationHz", RADIO_DAW_RX_BIT_NBFM_DEVIATION);
        add("nbfmAudioBwHz", RADIO_DAW_RX_BIT_NBFM_AUDIO_BW);
        add("nbfmEmphasisUs", RADIO_DAW_RX_BIT_NBFM_EMPHASIS_US);
        add("nbfmSquelchDB", RADIO_DAW_RX_BIT_NBFM_SQUELCH_DB);
        add("wfmDeviationHz", RADIO_DAW_RX_BIT_WFM_DEVIATION);
        add("wfmAudioBwHz", RADIO_DAW_RX_BIT_WFM_AUDIO_BW);
        add("wfmEmphasisUs", RADIO_DAW_RX_BIT_WFM_EMPHASIS_US);
        add("wfmStereoEnabled", RADIO_DAW_RX_BIT_WFM_STEREO);
        add("wfmRdsEnabled", RADIO_DAW_RX_BIT_WFM_RDS);
        add("ssbAudioBwHz", RADIO_DAW_RX_BIT_SSB_AUDIO_BW);
        add("pmAudioBwHz", RADIO_DAW_RX_BIT_PM_AUDIO_BW);
        add("pmPhaseDevRad", RADIO_DAW_RX_BIT_PM_PHASE_DEV);
        add("pwmPulseRateHz", RADIO_DAW_RX_BIT_PWM_PULSE_RATE);
        add("pwmModDepth", RADIO_DAW_RX_BIT_PWM_MOD_DEPTH);
        add("pwmAudioBwHz", RADIO_DAW_RX_BIT_PWM_AUDIO_BW);
        add("ppmPulseRateHz", RADIO_DAW_RX_BIT_PPM_PULSE_RATE);
        add("ppmPosDepth", RADIO_DAW_RX_BIT_PPM_POS_DEPTH);
        add("ppmPulseWidthFrac", RADIO_DAW_RX_BIT_PPM_PULSE_WIDTH);
        add("ppmAudioBwHz", RADIO_DAW_RX_BIT_PPM_AUDIO_BW);
        add("cwPitchHz", RADIO_DAW_RX_BIT_CW_PITCH);
        add("cwReceiveBwHz", RADIO_DAW_RX_BIT_CW_RECEIVE_BW);
        add("rttyBaudRate", RADIO_DAW_RX_BIT_RTTY_BAUD);
        add("rttyShiftHz", RADIO_DAW_RX_BIT_RTTY_SHIFT);
        add("rttyPolarity", RADIO_DAW_RX_BIT_RTTY_POLARITY);
        add("rttyPitchHz", RADIO_DAW_RX_BIT_RTTY_PITCH);
        add("pskPitchHz", RADIO_DAW_RX_BIT_PSK_PITCH);
        add("ft8SpeedMode", RADIO_DAW_RX_BIT_FT8_SPEED);
        add("ft8PitchHz", RADIO_DAW_RX_BIT_FT8_PITCH);
        add("loraSF", RADIO_DAW_RX_BIT_LORA_SF);
        add("loraBW", RADIO_DAW_RX_BIT_LORA_BW);
        add("c4fmSymbolRate", RADIO_DAW_RX_BIT_C4FM_SYMBOL_RATE);
        add("c4fmPeakDevHz", RADIO_DAW_RX_BIT_C4FM_PEAK_DEV);
        add("pocsagBaud", RADIO_DAW_RX_BIT_POCSAG_BAUD);
        add("pocsagPolarity", RADIO_DAW_RX_BIT_POCSAG_POLARITY);
        add("sstvMode", RADIO_DAW_RX_BIT_SSTV_MODE);
    }

    void markAllDirty() noexcept {
        forceAll_ = true;
    }

    void syncToSlot(RadioDAWRXSlot& slot) noexcept {
        uint64_t lo = 0, hi = 0;
        const bool force = forceAll_;
        forceAll_ = false;

        for (auto& b : bindings_) {
            if (!b.raw) continue;
            const float val = b.raw->load(std::memory_order_relaxed);
            if (!force && b.initialized && std::abs(val - b.lastSent) <= 1e-6f) continue;
            b.lastSent = val;
            b.initialized = true;
            setBitMask(lo, hi, b.bit);
            writeParam(slot.dawParams, b.bit, val);
        }

        if (lo != 0 || hi != 0) {
            radio_daw_atomic_fetch_or_u64(&slot.dirtyMaskLo, lo);
            radio_daw_atomic_fetch_or_u64(&slot.dirtyMaskHi, hi);
            const int64_t seq = radio_daw_atomic_load_i64(&slot.dawSeq) + 1;
            radio_daw_atomic_store_i64(&slot.dawSeq, seq);
        }
    }

private:
    static void writeParam(RadioDAWRXParams& p, int bit, float v) noexcept {
        switch (bit) {
            case RADIO_DAW_RX_BIT_ENABLED: p.enabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_RX_BIT_MODE: p.mode = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_TUNING_COARSE_MHZ: p.tuningCoarseMHz = static_cast<double>(v); break;
            case RADIO_DAW_RX_BIT_TUNING_FINE_KHZ: p.tuningFineKHz = static_cast<double>(v); break;
            case RADIO_DAW_RX_BIT_GAIN_DB: p.gainDB = v; break;
            case RADIO_DAW_RX_BIT_NOISE_FIGURE_DB: p.noiseFigureDB = v; break;
            case RADIO_DAW_RX_BIT_POS_X_KM: p.posXKm = v; break;
            case RADIO_DAW_RX_BIT_POS_Y_KM: p.posYKm = v; break;
            case RADIO_DAW_RX_BIT_HEIGHT_M: p.heightM = v; break;
            case RADIO_DAW_RX_BIT_OVERLOAD: p.overloadEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_RX_BIT_TUNING_OFFSET_HZ: p.tuningOffsetHz = v; break;
            case RADIO_DAW_RX_BIT_ANT_TYPE: p.antenna.type = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_ANT_PATTERN: p.antenna.pattern = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_ANT_POLARIZATION: p.antenna.polarization = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_ANT_AZIMUTH: p.antenna.azimuthDeg = v; break;
            case RADIO_DAW_RX_BIT_ANT_ELEVATION: p.antenna.elevationDeg = v; break;
            case RADIO_DAW_RX_BIT_ANT_POL_ANGLE: p.antenna.polarizationAngleDeg = v; break;
            case RADIO_DAW_RX_BIT_ANT_PEAK_GAIN: p.antenna.peakGainDBi = v; break;
            case RADIO_DAW_RX_BIT_ANT_H_BEAMWIDTH: p.antenna.hBeamwidthDeg = v; break;
            case RADIO_DAW_RX_BIT_ANT_V_BEAMWIDTH: p.antenna.vBeamwidthDeg = v; break;
            case RADIO_DAW_RX_BIT_ANT_OFF_AXIS_LIMIT: p.antenna.offAxisLimitDB = v; break;
            case RADIO_DAW_RX_BIT_ANT_FEED_LOSS: p.antenna.feedLossDB = v; break;
            case RADIO_DAW_RX_BIT_ANT_OOB_REJECTION: p.antenna.oobRejectionDB = v; break;
            case RADIO_DAW_RX_BIT_AM_AUDIO_BW: p.amAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_AM_MOD_INDEX: p.amModIndex = v; break;
            case RADIO_DAW_RX_BIT_AM_AGC_ENABLED: p.amAgcEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_RX_BIT_AM_AGC_ATTACK_MS: p.amAgcAttackMs = v; break;
            case RADIO_DAW_RX_BIT_AM_AGC_RELEASE_MS: p.amAgcReleaseMs = v; break;
            case RADIO_DAW_RX_BIT_AM_AGC_MAX_GAIN: p.amAgcMaxGainDB = v; break;
            case RADIO_DAW_RX_BIT_DSBSC_AUDIO_BW: p.dsbscAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_DSBSC_COSTAS: p.dsbscCostasEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_RX_BIT_DSBSC_LOOP_BW: p.dsbscLoopBwHz = v; break;
            case RADIO_DAW_RX_BIT_DSBSC_MANUAL_PHASE: p.dsbscManualPhaseDeg = v; break;
            case RADIO_DAW_RX_BIT_VSB_AUDIO_BW: p.vsbAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_VSB_VESTIGE_BW: p.vsbVestigeBwHz = v; break;
            case RADIO_DAW_RX_BIT_VSB_CARRIER_LEVEL: p.vsbCarrierLevel = v; break;
            case RADIO_DAW_RX_BIT_FM_DEVIATION: p.fmDeviationHz = v; break;
            case RADIO_DAW_RX_BIT_FM_AUDIO_BW: p.fmAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_FM_EMPHASIS_US: p.fmEmphasisUs = v; break;
            case RADIO_DAW_RX_BIT_NBFM_DEVIATION: p.nbfmDeviationHz = v; break;
            case RADIO_DAW_RX_BIT_NBFM_AUDIO_BW: p.nbfmAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_NBFM_EMPHASIS_US: p.nbfmEmphasisUs = v; break;
            case RADIO_DAW_RX_BIT_NBFM_SQUELCH_DB: p.nbfmSquelchDB = v; break;
            case RADIO_DAW_RX_BIT_WFM_DEVIATION: p.wfmDeviationHz = v; break;
            case RADIO_DAW_RX_BIT_WFM_AUDIO_BW: p.wfmAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_WFM_EMPHASIS_US: p.wfmEmphasisUs = v; break;
            case RADIO_DAW_RX_BIT_WFM_STEREO: p.wfmStereoEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_RX_BIT_WFM_RDS: p.wfmRdsEnabled = (v >= 0.5f) ? 1 : 0; break;
            case RADIO_DAW_RX_BIT_SSB_AUDIO_BW: p.ssbAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_PM_AUDIO_BW: p.pmAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_PM_PHASE_DEV: p.pmPhaseDevRad = v; break;
            case RADIO_DAW_RX_BIT_PWM_PULSE_RATE: p.pwmPulseRateHz = v; break;
            case RADIO_DAW_RX_BIT_PWM_MOD_DEPTH: p.pwmModDepth = v; break;
            case RADIO_DAW_RX_BIT_PWM_AUDIO_BW: p.pwmAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_PPM_PULSE_RATE: p.ppmPulseRateHz = v; break;
            case RADIO_DAW_RX_BIT_PPM_POS_DEPTH: p.ppmPosDepth = v; break;
            case RADIO_DAW_RX_BIT_PPM_PULSE_WIDTH: p.ppmPulseWidthFrac = v; break;
            case RADIO_DAW_RX_BIT_PPM_AUDIO_BW: p.ppmAudioBwHz = v; break;
            case RADIO_DAW_RX_BIT_CW_PITCH: p.cwPitchHz = v; break;
            case RADIO_DAW_RX_BIT_CW_RECEIVE_BW: p.cwReceiveBwHz = v; break;
            case RADIO_DAW_RX_BIT_RTTY_BAUD: p.rttyBaudRate = v; break;
            case RADIO_DAW_RX_BIT_RTTY_SHIFT: p.rttyShiftHz = v; break;
            case RADIO_DAW_RX_BIT_RTTY_POLARITY: p.rttyPolarity = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_RTTY_PITCH: p.rttyPitchHz = v; break;
            case RADIO_DAW_RX_BIT_PSK_PITCH: p.pskPitchHz = v; break;
            case RADIO_DAW_RX_BIT_FT8_SPEED: p.ft8SpeedMode = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_FT8_PITCH: p.ft8PitchHz = v; break;
            case RADIO_DAW_RX_BIT_LORA_SF: p.loraSF = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_LORA_BW: p.loraBW = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_C4FM_SYMBOL_RATE: p.c4fmSymbolRate = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_C4FM_PEAK_DEV: p.c4fmPeakDevHz = v; break;
            case RADIO_DAW_RX_BIT_POCSAG_BAUD: p.pocsagBaud = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_POCSAG_POLARITY: p.pocsagPolarity = static_cast<int32_t>(std::lround(v)); break;
            case RADIO_DAW_RX_BIT_SSTV_MODE: p.sstvMode = static_cast<int32_t>(std::lround(v)); break;
            default: break;
        }
    }

    std::vector<ParamBinding> bindings_;
    bool forceAll_ = false;
};

} // namespace analine

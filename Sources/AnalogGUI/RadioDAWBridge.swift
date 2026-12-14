import Foundation
import SwiftUI
import AnalogCore
import CRadioDAW

// MARK: - Helper Conversions (Swift <-> C ABI)

private extension Array {
    subscript(safeIndex index: Int32) -> Element? {
        let i = Int(index)
        guard i >= 0 && i < count else { return nil }
        return self[i]
    }
}

private func clampDouble(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
    guard v.isFinite else { return lo }
    return min(hi, max(lo, v))
}

private func clampFloat(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
    guard v.isFinite else { return lo }
    return min(hi, max(lo, v))
}

private func hasBit(_ lo: UInt64, _ hi: UInt64, _ bit: Int) -> Bool {
    if bit < 64 {
        return (lo & (UInt64(1) << UInt64(bit))) != 0
    } else {
        return (hi & (UInt64(1) << UInt64(bit - 64))) != 0
    }
}

private func enumIndex<T: CaseIterable & Equatable>(_ value: T) -> Int32 {
    for (idx, item) in T.allCases.enumerated() where item == value {
        return Int32(idx)
    }
    return 0
}

private func antennaToC(_ a: RadioAntennaSettings) -> RadioDAWAntennaParams {
    var p = RadioDAWAntennaParams()
    p.type = enumIndex(a.type)
    p.pattern = enumIndex(a.pattern)
    p.polarization = enumIndex(a.polarization)
    p.azimuthDeg = Float(a.azimuthDegrees)
    p.elevationDeg = Float(a.elevationDegrees)
    p.polarizationAngleDeg = Float(a.polarizationAngleDegrees)
    p.peakGainDBi = Float(a.peakGainDBi)
    p.hBeamwidthDeg = Float(a.horizontalBeamwidthDegrees)
    p.vBeamwidthDeg = Float(a.verticalBeamwidthDegrees)
    p.offAxisLimitDB = Float(a.offAxisLimitDB)
    p.feedLossDB = Float(a.feedLossDB)
    p.oobRejectionDB = Float(a.outOfBandRejectionDB)
    return p
}

private func applyAntennaFromC(_ p: RadioDAWAntennaParams, lo: UInt64, hi: UInt64, baseBit: Int, to antenna: inout RadioAntennaSettings) {
    if hasBit(lo, hi, baseBit + 0), let t = Array(RadioAntennaType.allCases)[safeIndex: p.type] {
        antenna = RadioAntennaSettings(type: t)
    }
    if hasBit(lo, hi, baseBit + 1), let pat = Array(RadioAntennaPattern.allCases)[safeIndex: p.pattern] {
        antenna.pattern = pat
    }
    if hasBit(lo, hi, baseBit + 2), let pol = Array(RadioAntennaPolarization.allCases)[safeIndex: p.polarization] {
        antenna.polarization = pol
    }
    if hasBit(lo, hi, baseBit + 3) {
        antenna.azimuthDegrees = clampDouble(Double(p.azimuthDeg), 0, 360)
    }
    if hasBit(lo, hi, baseBit + 4) {
        antenna.elevationDegrees = clampDouble(Double(p.elevationDeg), -90, 90)
    }
    if hasBit(lo, hi, baseBit + 5) {
        antenna.polarizationAngleDegrees = clampDouble(Double(p.polarizationAngleDeg), 0, 180)
    }
    if hasBit(lo, hi, baseBit + 6) {
        antenna.peakGainDBi = clampDouble(Double(p.peakGainDBi), -30, 50)
    }
    if hasBit(lo, hi, baseBit + 7) {
        antenna.horizontalBeamwidthDegrees = clampDouble(Double(p.hBeamwidthDeg), 1, 180)
    }
    if hasBit(lo, hi, baseBit + 8) {
        antenna.verticalBeamwidthDegrees = clampDouble(Double(p.vBeamwidthDeg), 1, 180)
    }
    if hasBit(lo, hi, baseBit + 9) {
        antenna.offAxisLimitDB = clampDouble(Double(p.offAxisLimitDB), 0, 80)
    }
    if hasBit(lo, hi, baseBit + 10) {
        antenna.feedLossDB = clampDouble(Double(p.feedLossDB), 0, 80)
    }
    if hasBit(lo, hi, baseBit + 11) {
        antenna.outOfBandRejectionDB = clampDouble(Double(p.oobRejectionDB), 0, 80)
    }
}

private func txToC(_ tx: RadioSceneTX) -> RadioDAWTXParams {
    var p = RadioDAWTXParams()
    p.enabled = tx.enabled ? 1 : 0
    p.mode = enumIndex(tx.mode)
    let coarseMHz = (tx.carrierHz / 1_000_000.0).rounded(.down)
    p.carrierCoarseMHz = clampDouble(tx.carrierHz / 1_000_000.0, 1.8, 3000.0)
    p.carrierFineKHz = clampDouble((tx.carrierHz - coarseMHz * 1_000_000.0) / 1_000.0, -384.0, 384.0)
    // Represent carrier cleanly as exact MHz integer + fine kHz offset when within range, else full MHz + 0 fine.
    if abs(tx.carrierHz - coarseMHz * 1_000_000.0) <= 384_000.0 {
        p.carrierCoarseMHz = clampDouble(coarseMHz, 1.8, 3000.0)
        p.carrierFineKHz = (tx.carrierHz - p.carrierCoarseMHz * 1_000_000.0) / 1_000.0
    } else {
        p.carrierCoarseMHz = clampDouble(tx.carrierHz / 1_000_000.0, 1.8, 3000.0)
        p.carrierFineKHz = 0
    }
    p.powerDBm = tx.powerDBm
    p.posXKm = Float(tx.positionKm)
    p.posYKm = Float(tx.positionYKm)
    p.heightM = Float(tx.heightM)
    p.toneHz = Float(tx.toneHz)
    p.cwWpm = Float(tx.wordsPerMinute)
    p.antenna = antennaToC(tx.antenna)

    let sp = tx.parameters
    p.amAudioBwHz = Float(sp.am.audioBandwidthHz)
    p.amModIndex = Float(sp.am.modulationIndex)
    p.dsbscAudioBwHz = Float(sp.dsbsc.audioBandwidthHz)
    p.vsbAudioBwHz = Float(sp.vsb.audioBandwidthHz)
    p.vsbVestigeBwHz = Float(sp.vsb.vestigeBandwidthHz)
    p.vsbCarrierLevel = Float(sp.vsb.carrierLevel)
    p.fmDeviationHz = Float(sp.fm.deviationHz)
    p.fmAudioBwHz = Float(sp.fm.audioBandwidthHz)
    p.fmEmphasisUs = Float(sp.fm.emphasisSeconds * 1e6)
    p.nbfmDeviationHz = Float(sp.nbfm.deviationHz)
    p.nbfmAudioBwHz = Float(sp.nbfm.audioBandwidthHz)
    p.nbfmEmphasisUs = Float(sp.nbfm.emphasisSeconds * 1e6)
    p.wfmDeviationHz = Float(sp.wfm.deviationHz)
    p.wfmAudioBwHz = Float(sp.wfm.audioBandwidthHz)
    p.wfmEmphasisUs = Float(sp.wfm.emphasisSeconds * 1e6)
    p.wfmStereoEnabled = sp.wfm.stereoEnabled ? 1 : 0
    p.wfmRdsEnabled = sp.wfm.rdsEnabled ? 1 : 0
    p.ssbAudioBwHz = Float(sp.ssb.audioBandwidthHz)
    p.pmAudioBwHz = Float(sp.pm.audioBandwidthHz)
    p.pmPhaseDevRad = Float(sp.pm.phaseDeviationRadians)
    p.pwmPulseRateHz = Float(sp.pwm.pulseRateHz)
    p.pwmModDepth = Float(sp.pwm.modulationDepth)
    p.pwmAudioBwHz = Float(sp.pwm.audioBandwidthHz)
    p.ppmPulseRateHz = Float(sp.ppm.pulseRateHz)
    p.ppmPosDepth = Float(sp.ppm.positionDepth)
    p.ppmPulseWidthFrac = Float(sp.ppm.pulseWidthFraction)
    p.ppmAudioBwHz = Float(sp.ppm.audioBandwidthHz)
    p.cwPitchHz = Float(sp.cw.pitchHz)
    p.cwRiseMs = Float(sp.cw.riseMilliseconds)
    p.rttyBaudRate = Float(sp.rtty.baudRate)
    p.rttyShiftHz = Float(sp.rtty.shiftHz)
    p.rttyPolarity = enumIndex(sp.rtty.polarity)
    p.rttyStopBits = enumIndex(sp.rtty.stopBits)
    p.rttyPitchHz = Float(sp.rtty.pitchHz)
    p.pskPitchHz = Float(sp.psk31.pitchHz)
    p.aprsDeviationHz = Float(sp.aprs.deviationHz)
    p.aprsRepeatSec = Float(sp.aprs.repeatIntervalSeconds)
    p.pocsagBaud = enumIndex(sp.pocsag.baudRate)
    p.pocsagDeviationHz = Float(sp.pocsag.deviationHz)
    p.pocsagPolarity = enumIndex(sp.pocsag.polarity)
    p.pocsagRepeatSec = Float(sp.pocsag.repeatIntervalSeconds)
    p.c4fmSymbolRate = enumIndex(sp.c4fm.symbolRate)
    p.c4fmPeakDevHz = Float(sp.c4fm.peakDeviationHz)
    p.c4fmRepeatSec = Float(sp.c4fm.repeatIntervalSeconds)
    p.loraSF = enumIndex(sp.lora.spreadingFactor)
    p.loraBW = enumIndex(sp.lora.bandwidth)
    p.loraRepeatSec = Float(sp.lora.repeatIntervalSeconds)
    p.sstvMode = enumIndex(sp.sstv.sstvMode)
    p.sstvDeviationHz = Float(sp.sstv.deviationHz)
    p.sstvPattern = enumIndex(sp.sstv.pattern)
    p.ft8SpeedMode = enumIndex(sp.ft8.speedMode)
    p.ft8PitchHz = Float(sp.ft8.pitchHz)
    p.ft8RepeatSec = Float(sp.ft8.repeatIntervalSeconds)
    return p
}

private func applyTXFromC(_ p: RadioDAWTXParams, lo: UInt64, hi: UInt64, to tx: inout RadioSceneTX) {
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_ENABLED.rawValue)) {
        tx.enabled = p.enabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_MODE.rawValue)),
       let mode = Array(RadioSceneMode.allCases)[safeIndex: p.mode] {
        tx.mode = mode
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_CARRIER_COARSE_MHZ.rawValue)) ||
        hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_CARRIER_FINE_KHZ.rawValue)) {
        let hz = p.carrierCoarseMHz * 1_000_000.0 + p.carrierFineKHz * 1_000.0
        tx.carrierHz = clampDouble(hz, RadioSceneSettings.minFrequencyHz, RadioSceneSettings.maxFrequencyHz)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POWER_DBM.rawValue)) {
        tx.powerDBm = clampFloat(p.powerDBm, RadioSceneTX.powerRangeDBm.lowerBound, RadioSceneTX.powerRangeDBm.upperBound)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POS_X_KM.rawValue)) {
        tx.positionKm = clampDouble(Double(p.posXKm), -10, 10)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POS_Y_KM.rawValue)) {
        tx.positionYKm = clampDouble(Double(p.posYKm), -10, 10)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_HEIGHT_M.rawValue)) {
        tx.heightM = clampDouble(Double(p.heightM), 2, 300)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_TONE_HZ.rawValue)) {
        tx.toneHz = clampDouble(Double(p.toneHz), 80, 5000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_CW_WPM.rawValue)) {
        tx.wordsPerMinute = clampDouble(Double(p.cwWpm), 5, 60)
    }

    var ant = tx.antenna
    applyAntennaFromC(p.antenna, lo: lo, hi: hi, baseBit: Int(RADIO_DAW_TX_BIT_ANT_TYPE.rawValue), to: &ant)
    tx.antenna = ant

    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_AM_AUDIO_BW.rawValue)) {
        tx.parameters.am.audioBandwidthHz = clampDouble(Double(p.amAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_AM_MOD_INDEX.rawValue)) {
        tx.parameters.am.modulationIndex = clampDouble(Double(p.amModIndex), 0.05, 1.5)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_DSBSC_AUDIO_BW.rawValue)) {
        tx.parameters.dsbsc.audioBandwidthHz = clampDouble(Double(p.dsbscAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_VSB_AUDIO_BW.rawValue)) {
        tx.parameters.vsb.audioBandwidthHz = clampDouble(Double(p.vsbAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_VSB_VESTIGE_BW.rawValue)) {
        tx.parameters.vsb.vestigeBandwidthHz = clampDouble(Double(p.vsbVestigeBwHz), 250, 4000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_VSB_CARRIER_LEVEL.rawValue)) {
        tx.parameters.vsb.carrierLevel = clampDouble(Double(p.vsbCarrierLevel), 0, 1)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_FM_DEVIATION.rawValue)) {
        tx.parameters.fm.deviationHz = clampDouble(Double(p.fmDeviationHz), 5000, 150000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_FM_AUDIO_BW.rawValue)) {
        tx.parameters.fm.audioBandwidthHz = clampDouble(Double(p.fmAudioBwHz), 3000, 20000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_FM_EMPHASIS_US.rawValue)) {
        tx.parameters.fm.emphasisSeconds = clampDouble(Double(p.fmEmphasisUs), 0, 100) * 1e-6
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_NBFM_DEVIATION.rawValue)) {
        tx.parameters.nbfm.deviationHz = clampDouble(Double(p.nbfmDeviationHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_NBFM_AUDIO_BW.rawValue)) {
        tx.parameters.nbfm.audioBandwidthHz = clampDouble(Double(p.nbfmAudioBwHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_NBFM_EMPHASIS_US.rawValue)) {
        tx.parameters.nbfm.emphasisSeconds = clampDouble(Double(p.nbfmEmphasisUs), 0, 100) * 1e-6
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_WFM_DEVIATION.rawValue)) {
        tx.parameters.wfm.deviationHz = clampDouble(Double(p.wfmDeviationHz), 20000, 150000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_WFM_AUDIO_BW.rawValue)) {
        tx.parameters.wfm.audioBandwidthHz = clampDouble(Double(p.wfmAudioBwHz), 5000, 20000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_WFM_EMPHASIS_US.rawValue)) {
        tx.parameters.wfm.emphasisSeconds = clampDouble(Double(p.wfmEmphasisUs), 0, 100) * 1e-6
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_WFM_STEREO.rawValue)) {
        tx.parameters.wfm.stereoEnabled = p.wfmStereoEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_WFM_RDS.rawValue)) {
        tx.parameters.wfm.rdsEnabled = p.wfmRdsEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_SSB_AUDIO_BW.rawValue)) {
        tx.parameters.ssb.audioBandwidthHz = clampDouble(Double(p.ssbAudioBwHz), 500, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PM_AUDIO_BW.rawValue)) {
        tx.parameters.pm.audioBandwidthHz = clampDouble(Double(p.pmAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PM_PHASE_DEV.rawValue)) {
        tx.parameters.pm.phaseDeviationRadians = clampDouble(Double(p.pmPhaseDevRad), 0.1, 6.0)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PWM_PULSE_RATE.rawValue)) {
        tx.parameters.pwm.pulseRateHz = clampDouble(Double(p.pwmPulseRateHz), 2000, 16000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PWM_MOD_DEPTH.rawValue)) {
        tx.parameters.pwm.modulationDepth = clampDouble(Double(p.pwmModDepth), 0.1, 0.95)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PWM_AUDIO_BW.rawValue)) {
        tx.parameters.pwm.audioBandwidthHz = clampDouble(Double(p.pwmAudioBwHz), 1000, 8000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PPM_PULSE_RATE.rawValue)) {
        tx.parameters.ppm.pulseRateHz = clampDouble(Double(p.ppmPulseRateHz), 2000, 12000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PPM_POS_DEPTH.rawValue)) {
        tx.parameters.ppm.positionDepth = clampDouble(Double(p.ppmPosDepth), 0.1, 0.95)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PPM_PULSE_WIDTH.rawValue)) {
        tx.parameters.ppm.pulseWidthFraction = clampDouble(Double(p.ppmPulseWidthFrac), 0.05, 0.40)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PPM_AUDIO_BW.rawValue)) {
        tx.parameters.ppm.audioBandwidthHz = clampDouble(Double(p.ppmAudioBwHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_CW_PITCH.rawValue)) {
        tx.parameters.cw.pitchHz = clampDouble(Double(p.cwPitchHz), 300, 1500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_CW_RISE_MS.rawValue)) {
        tx.parameters.cw.riseMilliseconds = clampDouble(Double(p.cwRiseMs), 1, 25)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_RTTY_BAUD.rawValue)) {
        tx.parameters.rtty.baudRate = clampDouble(Double(p.rttyBaudRate), 45.45, 300)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_RTTY_SHIFT.rawValue)) {
        tx.parameters.rtty.shiftHz = clampDouble(Double(p.rttyShiftHz), 85, 850)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_RTTY_POLARITY.rawValue)),
       let pol = Array(RTTYPolarity.allCases)[safeIndex: p.rttyPolarity] {
        tx.parameters.rtty.polarity = pol
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_RTTY_STOP_BITS.rawValue)),
       let sb = Array(RTTYStopBits.allCases)[safeIndex: p.rttyStopBits] {
        tx.parameters.rtty.stopBits = sb
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_RTTY_PITCH.rawValue)) {
        tx.parameters.rtty.pitchHz = clampDouble(Double(p.rttyPitchHz), 500, 2500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_PSK_PITCH.rawValue)) {
        tx.parameters.psk31.pitchHz = clampDouble(Double(p.pskPitchHz), 500, 2500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_APRS_DEVIATION.rawValue)) {
        tx.parameters.aprs.deviationHz = clampDouble(Double(p.aprsDeviationHz), 1000, 8000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_APRS_REPEAT.rawValue)) {
        tx.parameters.aprs.repeatIntervalSeconds = clampDouble(Double(p.aprsRepeatSec), 1, 30)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POCSAG_BAUD.rawValue)),
       let b = Array(POCSAGBaudRate.allCases)[safeIndex: p.pocsagBaud] {
        tx.parameters.pocsag.baudRate = b
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POCSAG_DEVIATION.rawValue)) {
        tx.parameters.pocsag.deviationHz = clampDouble(Double(p.pocsagDeviationHz), 1500, 8000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POCSAG_POLARITY.rawValue)),
       let pol = Array(POCSAGPolarity.allCases)[safeIndex: p.pocsagPolarity] {
        tx.parameters.pocsag.polarity = pol
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_POCSAG_REPEAT.rawValue)) {
        tx.parameters.pocsag.repeatIntervalSeconds = clampDouble(Double(p.pocsagRepeatSec), 1, 30)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_C4FM_SYMBOL_RATE.rawValue)),
       let sr = Array(C4FMSymbolRate.allCases)[safeIndex: p.c4fmSymbolRate] {
        tx.parameters.c4fm.symbolRate = sr
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_C4FM_PEAK_DEV.rawValue)) {
        tx.parameters.c4fm.peakDeviationHz = clampDouble(Double(p.c4fmPeakDevHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_C4FM_REPEAT.rawValue)) {
        tx.parameters.c4fm.repeatIntervalSeconds = clampDouble(Double(p.c4fmRepeatSec), 1, 30)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_LORA_SF.rawValue)),
       let sf = Array(LoRaSpreadingFactor.allCases)[safeIndex: p.loraSF] {
        tx.parameters.lora.spreadingFactor = sf
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_LORA_BW.rawValue)),
       let bw = Array(LoRaBandwidth.allCases)[safeIndex: p.loraBW] {
        tx.parameters.lora.bandwidth = bw
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_LORA_REPEAT.rawValue)) {
        tx.parameters.lora.repeatIntervalSeconds = clampDouble(Double(p.loraRepeatSec), 1, 30)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_SSTV_MODE.rawValue)),
       let m = Array(SSTVMode.allCases)[safeIndex: p.sstvMode] {
        tx.parameters.sstv.sstvMode = m
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_SSTV_DEVIATION.rawValue)) {
        tx.parameters.sstv.deviationHz = clampDouble(Double(p.sstvDeviationHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_SSTV_PATTERN.rawValue)),
       let pat = Array(RadioSSTVPattern.allCases)[safeIndex: p.sstvPattern] {
        tx.parameters.sstv.pattern = pat
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_FT8_SPEED.rawValue)),
       let spd = Array(FT8SpeedMode.allCases)[safeIndex: p.ft8SpeedMode] {
        tx.parameters.ft8.speedMode = spd
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_FT8_PITCH.rawValue)) {
        tx.parameters.ft8.pitchHz = clampDouble(Double(p.ft8PitchHz), 500, 2500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_TX_BIT_FT8_REPEAT.rawValue)) {
        tx.parameters.ft8.repeatIntervalSeconds = clampDouble(Double(p.ft8RepeatSec), 2, 30)
    }
}

private func rxToC(_ rx: RadioSceneRX) -> RadioDAWRXParams {
    var p = RadioDAWRXParams()
    p.enabled = rx.enabled ? 1 : 0
    p.mode = enumIndex(rx.mode)
    let coarseMHz = (rx.tuningHz / 1_000_000.0).rounded(.down)
    if abs(rx.tuningHz - coarseMHz * 1_000_000.0) <= 384_000.0 {
        p.tuningCoarseMHz = clampDouble(coarseMHz, 1.8, 3000.0)
        p.tuningFineKHz = (rx.tuningHz - p.tuningCoarseMHz * 1_000_000.0) / 1_000.0
    } else {
        p.tuningCoarseMHz = clampDouble(rx.tuningHz / 1_000_000.0, 1.8, 3000.0)
        p.tuningFineKHz = 0
    }
    p.gainDB = rx.gainDB
    p.noiseFigureDB = rx.noiseFigureDB
    p.posXKm = Float(rx.positionKm)
    p.posYKm = Float(rx.positionYKm)
    p.heightM = Float(rx.heightM)
    p.overloadEnabled = rx.overloadEnabled ? 1 : 0
    p.tuningOffsetHz = Float(rx.parameters.am.tuningOffsetHz)
    p.antenna = antennaToC(rx.antenna)

    let sp = rx.parameters
    p.amAudioBwHz = Float(sp.am.audioBandwidthHz)
    p.amModIndex = Float(sp.am.modulationIndex)
    p.amAgcEnabled = sp.am.agcEnabled ? 1 : 0
    p.amAgcAttackMs = Float(sp.am.agcAttackMS)
    p.amAgcReleaseMs = Float(sp.am.agcReleaseMS)
    p.amAgcMaxGainDB = sp.am.agcMaxGainDB
    p.dsbscAudioBwHz = Float(sp.dsbsc.audioBandwidthHz)
    p.dsbscCostasEnabled = sp.dsbsc.costasEnabled ? 1 : 0
    p.dsbscLoopBwHz = Float(sp.dsbsc.loopBandwidthHz)
    p.dsbscManualPhaseDeg = Float(sp.dsbsc.manualPhaseDeg)
    p.vsbAudioBwHz = Float(sp.vsb.audioBandwidthHz)
    p.vsbVestigeBwHz = Float(sp.vsb.vestigeBandwidthHz)
    p.vsbCarrierLevel = Float(sp.vsb.carrierLevel)
    p.fmDeviationHz = Float(sp.fm.deviationHz)
    p.fmAudioBwHz = Float(sp.fm.audioBandwidthHz)
    p.fmEmphasisUs = Float(sp.fm.emphasisSeconds * 1e6)
    p.nbfmDeviationHz = Float(sp.nbfm.deviationHz)
    p.nbfmAudioBwHz = Float(sp.nbfm.audioBandwidthHz)
    p.nbfmEmphasisUs = Float(sp.nbfm.emphasisSeconds * 1e6)
    p.nbfmSquelchDB = sp.nbfm.squelchDB
    p.wfmDeviationHz = Float(sp.wfm.deviationHz)
    p.wfmAudioBwHz = Float(sp.wfm.audioBandwidthHz)
    p.wfmEmphasisUs = Float(sp.wfm.emphasisSeconds * 1e6)
    p.wfmStereoEnabled = sp.wfm.stereoEnabled ? 1 : 0
    p.wfmRdsEnabled = sp.wfm.rdsEnabled ? 1 : 0
    p.ssbAudioBwHz = Float(sp.ssb.audioBandwidthHz)
    p.pmAudioBwHz = Float(sp.pm.audioBandwidthHz)
    p.pmPhaseDevRad = Float(sp.pm.phaseDeviationRadians)
    p.pwmPulseRateHz = Float(sp.pwm.pulseRateHz)
    p.pwmModDepth = Float(sp.pwm.modulationDepth)
    p.pwmAudioBwHz = Float(sp.pwm.audioBandwidthHz)
    p.ppmPulseRateHz = Float(sp.ppm.pulseRateHz)
    p.ppmPosDepth = Float(sp.ppm.positionDepth)
    p.ppmPulseWidthFrac = Float(sp.ppm.pulseWidthFraction)
    p.ppmAudioBwHz = Float(sp.ppm.audioBandwidthHz)
    p.cwPitchHz = Float(sp.cw.pitchHz)
    p.cwReceiveBwHz = Float(sp.cw.receiveBandwidthHz)
    p.rttyBaudRate = Float(sp.rtty.baudRate)
    p.rttyShiftHz = Float(sp.rtty.shiftHz)
    p.rttyPolarity = enumIndex(sp.rtty.polarity)
    p.rttyPitchHz = Float(sp.rtty.pitchHz)
    p.pskPitchHz = Float(sp.psk31.pitchHz)
    p.ft8SpeedMode = enumIndex(sp.ft8.speedMode)
    p.ft8PitchHz = Float(sp.ft8.pitchHz)
    p.loraSF = enumIndex(sp.lora.spreadingFactor)
    p.loraBW = enumIndex(sp.lora.bandwidth)
    p.c4fmSymbolRate = enumIndex(sp.c4fm.symbolRate)
    p.c4fmPeakDevHz = Float(sp.c4fm.peakDeviationHz)
    p.pocsagBaud = enumIndex(sp.pocsag.baudRate)
    p.pocsagPolarity = enumIndex(sp.pocsag.polarity)
    p.sstvMode = enumIndex(sp.sstv.sstvMode)
    return p
}

private func applyRXFromC(_ p: RadioDAWRXParams, lo: UInt64, hi: UInt64, to rx: inout RadioSceneRX) {
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_ENABLED.rawValue)) {
        rx.enabled = p.enabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_MODE.rawValue)),
       let mode = Array(RadioSceneMode.allCases)[safeIndex: p.mode] {
        rx.mode = mode
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_TUNING_COARSE_MHZ.rawValue)) ||
        hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_TUNING_FINE_KHZ.rawValue)) {
        let hz = p.tuningCoarseMHz * 1_000_000.0 + p.tuningFineKHz * 1_000.0
        rx.tuningHz = clampDouble(hz, RadioSceneSettings.minFrequencyHz, RadioSceneSettings.maxFrequencyHz)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_GAIN_DB.rawValue)) {
        rx.gainDB = clampFloat(p.gainDB, RadioRFCalibration.rxGainRangeDB.lowerBound, RadioRFCalibration.rxGainRangeDB.upperBound)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_NOISE_FIGURE_DB.rawValue)) {
        rx.noiseFigureDB = clampFloat(p.noiseFigureDB, 0, 30)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_POS_X_KM.rawValue)) {
        rx.positionKm = clampDouble(Double(p.posXKm), -10, 10)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_POS_Y_KM.rawValue)) {
        rx.positionYKm = clampDouble(Double(p.posYKm), -10, 10)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_HEIGHT_M.rawValue)) {
        rx.heightM = clampDouble(Double(p.heightM), 2, 150)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_OVERLOAD.rawValue)) {
        rx.overloadEnabled = p.overloadEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_TUNING_OFFSET_HZ.rawValue)) {
        let off = clampDouble(Double(p.tuningOffsetHz), -5000, 5000)
        rx.parameters.am.tuningOffsetHz = off
        rx.parameters.dsbsc.tuningOffsetHz = off
        rx.parameters.vsb.tuningOffsetHz = off
        rx.parameters.fm.tuningOffsetHz = off
        rx.parameters.nbfm.tuningOffsetHz = off
        rx.parameters.wfm.tuningOffsetHz = off
        rx.parameters.ssb.tuningOffsetHz = off
        rx.parameters.pm.tuningOffsetHz = off
        rx.parameters.cw.tuningOffsetHz = off
    }

    var ant = rx.antenna
    applyAntennaFromC(p.antenna, lo: lo, hi: hi, baseBit: Int(RADIO_DAW_RX_BIT_ANT_TYPE.rawValue), to: &ant)
    rx.antenna = ant

    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_AM_AUDIO_BW.rawValue)) {
        rx.parameters.am.audioBandwidthHz = clampDouble(Double(p.amAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_AM_MOD_INDEX.rawValue)) {
        rx.parameters.am.modulationIndex = clampDouble(Double(p.amModIndex), 0.05, 1.5)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_AM_AGC_ENABLED.rawValue)) {
        rx.parameters.am.agcEnabled = p.amAgcEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_AM_AGC_ATTACK_MS.rawValue)) {
        rx.parameters.am.agcAttackMS = clampDouble(Double(p.amAgcAttackMs), 1, 200)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_AM_AGC_RELEASE_MS.rawValue)) {
        rx.parameters.am.agcReleaseMS = clampDouble(Double(p.amAgcReleaseMs), 20, 2000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_AM_AGC_MAX_GAIN.rawValue)) {
        rx.parameters.am.agcMaxGainDB = clampFloat(p.amAgcMaxGainDB, 0, 60)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_DSBSC_AUDIO_BW.rawValue)) {
        rx.parameters.dsbsc.audioBandwidthHz = clampDouble(Double(p.dsbscAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_DSBSC_COSTAS.rawValue)) {
        rx.parameters.dsbsc.costasEnabled = p.dsbscCostasEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_DSBSC_LOOP_BW.rawValue)) {
        rx.parameters.dsbsc.loopBandwidthHz = clampDouble(Double(p.dsbscLoopBwHz), 2, 200)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_DSBSC_MANUAL_PHASE.rawValue)) {
        rx.parameters.dsbsc.manualPhaseDeg = clampDouble(Double(p.dsbscManualPhaseDeg), -180, 180)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_VSB_AUDIO_BW.rawValue)) {
        rx.parameters.vsb.audioBandwidthHz = clampDouble(Double(p.vsbAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_VSB_VESTIGE_BW.rawValue)) {
        rx.parameters.vsb.vestigeBandwidthHz = clampDouble(Double(p.vsbVestigeBwHz), 250, 4000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_VSB_CARRIER_LEVEL.rawValue)) {
        rx.parameters.vsb.carrierLevel = clampDouble(Double(p.vsbCarrierLevel), 0, 1)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_FM_DEVIATION.rawValue)) {
        rx.parameters.fm.deviationHz = clampDouble(Double(p.fmDeviationHz), 5000, 150000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_FM_AUDIO_BW.rawValue)) {
        rx.parameters.fm.audioBandwidthHz = clampDouble(Double(p.fmAudioBwHz), 3000, 20000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_FM_EMPHASIS_US.rawValue)) {
        rx.parameters.fm.emphasisSeconds = clampDouble(Double(p.fmEmphasisUs), 0, 100) * 1e-6
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_NBFM_DEVIATION.rawValue)) {
        rx.parameters.nbfm.deviationHz = clampDouble(Double(p.nbfmDeviationHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_NBFM_AUDIO_BW.rawValue)) {
        rx.parameters.nbfm.audioBandwidthHz = clampDouble(Double(p.nbfmAudioBwHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_NBFM_EMPHASIS_US.rawValue)) {
        rx.parameters.nbfm.emphasisSeconds = clampDouble(Double(p.nbfmEmphasisUs), 0, 100) * 1e-6
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_NBFM_SQUELCH_DB.rawValue)) {
        rx.parameters.nbfm.squelchDB = clampFloat(p.nbfmSquelchDB, -140, -40)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_WFM_DEVIATION.rawValue)) {
        rx.parameters.wfm.deviationHz = clampDouble(Double(p.wfmDeviationHz), 20000, 150000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_WFM_AUDIO_BW.rawValue)) {
        rx.parameters.wfm.audioBandwidthHz = clampDouble(Double(p.wfmAudioBwHz), 5000, 20000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_WFM_EMPHASIS_US.rawValue)) {
        rx.parameters.wfm.emphasisSeconds = clampDouble(Double(p.wfmEmphasisUs), 0, 100) * 1e-6
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_WFM_STEREO.rawValue)) {
        rx.parameters.wfm.stereoEnabled = p.wfmStereoEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_WFM_RDS.rawValue)) {
        rx.parameters.wfm.rdsEnabled = p.wfmRdsEnabled != 0
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_SSB_AUDIO_BW.rawValue)) {
        rx.parameters.ssb.audioBandwidthHz = clampDouble(Double(p.ssbAudioBwHz), 500, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PM_AUDIO_BW.rawValue)) {
        rx.parameters.pm.audioBandwidthHz = clampDouble(Double(p.pmAudioBwHz), 1000, 15000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PM_PHASE_DEV.rawValue)) {
        rx.parameters.pm.phaseDeviationRadians = clampDouble(Double(p.pmPhaseDevRad), 0.1, 6.0)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PWM_PULSE_RATE.rawValue)) {
        rx.parameters.pwm.pulseRateHz = clampDouble(Double(p.pwmPulseRateHz), 2000, 16000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PWM_MOD_DEPTH.rawValue)) {
        rx.parameters.pwm.modulationDepth = clampDouble(Double(p.pwmModDepth), 0.1, 0.95)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PWM_AUDIO_BW.rawValue)) {
        rx.parameters.pwm.audioBandwidthHz = clampDouble(Double(p.pwmAudioBwHz), 1000, 8000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PPM_PULSE_RATE.rawValue)) {
        rx.parameters.ppm.pulseRateHz = clampDouble(Double(p.ppmPulseRateHz), 2000, 12000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PPM_POS_DEPTH.rawValue)) {
        rx.parameters.ppm.positionDepth = clampDouble(Double(p.ppmPosDepth), 0.1, 0.95)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PPM_PULSE_WIDTH.rawValue)) {
        rx.parameters.ppm.pulseWidthFraction = clampDouble(Double(p.ppmPulseWidthFrac), 0.05, 0.40)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PPM_AUDIO_BW.rawValue)) {
        rx.parameters.ppm.audioBandwidthHz = clampDouble(Double(p.ppmAudioBwHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_CW_PITCH.rawValue)) {
        rx.parameters.cw.pitchHz = clampDouble(Double(p.cwPitchHz), 300, 1500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_CW_RECEIVE_BW.rawValue)) {
        rx.parameters.cw.receiveBandwidthHz = clampDouble(Double(p.cwReceiveBwHz), 100, 2400)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_RTTY_BAUD.rawValue)) {
        rx.parameters.rtty.baudRate = clampDouble(Double(p.rttyBaudRate), 45.45, 300)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_RTTY_SHIFT.rawValue)) {
        rx.parameters.rtty.shiftHz = clampDouble(Double(p.rttyShiftHz), 85, 850)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_RTTY_POLARITY.rawValue)),
       let pol = Array(RTTYPolarity.allCases)[safeIndex: p.rttyPolarity] {
        rx.parameters.rtty.polarity = pol
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_RTTY_PITCH.rawValue)) {
        rx.parameters.rtty.pitchHz = clampDouble(Double(p.rttyPitchHz), 500, 2500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_PSK_PITCH.rawValue)) {
        rx.parameters.psk31.pitchHz = clampDouble(Double(p.pskPitchHz), 500, 2500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_FT8_SPEED.rawValue)),
       let spd = Array(FT8SpeedMode.allCases)[safeIndex: p.ft8SpeedMode] {
        rx.parameters.ft8.speedMode = spd
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_FT8_PITCH.rawValue)) {
        rx.parameters.ft8.pitchHz = clampDouble(Double(p.ft8PitchHz), 500, 2500)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_LORA_SF.rawValue)),
       let sf = Array(LoRaSpreadingFactor.allCases)[safeIndex: p.loraSF] {
        rx.parameters.lora.spreadingFactor = sf
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_LORA_BW.rawValue)),
       let bw = Array(LoRaBandwidth.allCases)[safeIndex: p.loraBW] {
        rx.parameters.lora.bandwidth = bw
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_C4FM_SYMBOL_RATE.rawValue)),
       let sr = Array(C4FMSymbolRate.allCases)[safeIndex: p.c4fmSymbolRate] {
        rx.parameters.c4fm.symbolRate = sr
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_C4FM_PEAK_DEV.rawValue)) {
        rx.parameters.c4fm.peakDeviationHz = clampDouble(Double(p.c4fmPeakDevHz), 1000, 6000)
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_POCSAG_BAUD.rawValue)),
       let b = Array(POCSAGBaudRate.allCases)[safeIndex: p.pocsagBaud] {
        rx.parameters.pocsag.baudRate = b
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_POCSAG_POLARITY.rawValue)),
       let pol = Array(POCSAGPolarity.allCases)[safeIndex: p.pocsagPolarity] {
        rx.parameters.pocsag.polarity = pol
    }
    if hasBit(lo, hi, Int(RADIO_DAW_RX_BIT_SSTV_MODE.rawValue)),
       let m = Array(SSTVMode.allCases)[safeIndex: p.sstvMode] {
        rx.parameters.sstv.sstvMode = m
    }
}

// MARK: - Lock-Free DSP / Audio Thread Handle

/// Thread-safe handle to the POSIX shared memory segment, safe to use directly
/// from the Radio DSP queue without crossing MainActor.
final class RadioDAWIO: @unchecked Sendable {
    private let lock = NSLock()
    private var shm: UnsafeMutablePointer<RadioDAWSharedMemory>?
    private var fd: Int32 = -1
    private var _active = false

    /// Minimum safe TX latency trim floor (~32 ms @ 48 kHz); dynamically raised for larger DAW buffers.
    private static let minTXLatencyTrimSamples: Int32 = 1536

    var isActive: Bool {
        lock.lock()
        let v = _active && shm != nil
        lock.unlock()
        return v
    }

    var isMapped: Bool {
        lock.lock()
        let v = shm != nil
        lock.unlock()
        return v
    }

    @discardableResult
    func ensureOpen() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if shm != nil { return true }
        var outFd: Int32 = -1
        guard let ptr = radio_daw_shm_open(1, &outFd) else {
            return false
        }
        shm = ptr
        fd = outFd
        ptr.pointee.hostPid = UInt32(getpid())
        ptr.pointee.hostSampleRate = RADIO_DAW_SAMPLE_RATE
        ptr.pointee.hostBlockSize = RADIO_DAW_BLOCK_SIZE
        radio_daw_atomic_store_i64(&ptr.pointee.hostHeartbeatNs, radio_daw_now_ns())
        return true
    }

    func setActive(_ active: Bool) {
        if active { _ = ensureOpen() }
        lock.lock()
        _active = active
        if let ptr = shm {
            radio_daw_atomic_store_i32(&ptr.pointee.hostModeActive, active ? 1 : 0)
            radio_daw_atomic_store_i64(&ptr.pointee.hostHeartbeatNs, radio_daw_now_ns())
        }
        lock.unlock()
    }

    func updateHostHeartbeat(engineRunning: Bool) {
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard let ptr else { return }
        radio_daw_atomic_store_i32(&ptr.pointee.hostModeActive, active ? 1 : 0)
        radio_daw_atomic_store_i32(&ptr.pointee.hostEngineRunning, engineRunning ? 1 : 0)
        radio_daw_atomic_store_i64(&ptr.pointee.hostHeartbeatNs, radio_daw_now_ns())
    }

    func connectedTXSlots(nowNs: Int64 = radio_daw_now_ns()) -> Set<Int> {
        lock.lock()
        let ptr = shm
        lock.unlock()
        guard let ptr else { return [] }
        var set = Set<Int>()
        withUnsafeMutablePointer(to: &ptr.pointee.tx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                for i in 0..<Int(RADIO_DAW_MAX_TX) {
                    let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                    if hb > 0 && (nowNs - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS {
                        set.insert(i)
                    }
                }
            }
        }
        return set
    }

    func connectedRXSlots(nowNs: Int64 = radio_daw_now_ns()) -> Set<Int> {
        lock.lock()
        let ptr = shm
        lock.unlock()
        guard let ptr else { return [] }
        var set = Set<Int>()
        withUnsafeMutablePointer(to: &ptr.pointee.rx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                for i in 0..<Int(RADIO_DAW_MAX_RX) {
                    let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                    if hb > 0 && (nowNs - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS {
                        set.insert(i)
                    }
                }
            }
        }
        return set
    }

    /// Returns the maximum available 48 kHz samples across all actively connected TX plugins,
    /// or `nil` if no TX plugin is connected. Using max prevents an idle/muted TX track from stalling DSP.
    func maxConnectedTXAvailable(nowNs: Int64 = radio_daw_now_ns()) -> Int? {
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard active, let ptr else { return nil }
        var maxAvail: Int? = nil
        withUnsafeMutablePointer(to: &ptr.pointee.tx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                for i in 0..<Int(RADIO_DAW_MAX_TX) {
                    let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                    if hb > 0 && (nowNs - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS {
                        let avail = Int(radio_daw_ring_available(&slots[i].audio))
                        maxAvail = maxAvail.map { max($0, avail) } ?? avail
                    }
                }
            }
        }
        return maxAvail
    }

    /// True when any connected plugin or the DAW host is currently running an Offline Bounce.
    func isOfflineBounceActive(nowNs: Int64 = radio_daw_now_ns()) -> Bool {
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard active, let ptr else { return false }
        if radio_daw_atomic_load_i32(&ptr.pointee.transportMode) == Int32(RADIO_DAW_TRANSPORT_OFFLINE_BOUNCE.rawValue) {
            // Confirm at least one plugin is still alive so stale offline flags don't wedge host.
            var anyAlive = false
            withUnsafeMutablePointer(to: &ptr.pointee.tx) { tuplePtr in
                tuplePtr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                    for i in 0..<Int(RADIO_DAW_MAX_TX) {
                        let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                        if hb > 0 && (nowNs - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS && slots[i].pluginIsOffline != 0 {
                            anyAlive = true
                            break
                        }
                    }
                }
            }
            if !anyAlive {
                withUnsafeMutablePointer(to: &ptr.pointee.rx) { tuplePtr in
                    tuplePtr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                        for i in 0..<Int(RADIO_DAW_MAX_RX) {
                            let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                            if hb > 0 && (nowNs - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS && slots[i].pluginIsOffline != 0 {
                                anyAlive = true
                                break
                            }
                        }
                    }
                }
            }
            return anyAlive
        }
        return false
    }

    /// Checks whether an offline RX plugin has requested a lock-step DSP block.
    func pendingOfflineRequest() -> (seq: Int64, samples: Int)? {
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard active, let ptr else { return nil }
        let req = radio_daw_atomic_load_i64(&ptr.pointee.bounceReqSeq)
        let done = radio_daw_atomic_load_i64(&ptr.pointee.bounceDoneSeq)
        guard req > done else { return nil }
        let samples = Int(radio_daw_atomic_load_i32(&ptr.pointee.bounceReqSamples))
        let clamped = min(8192, max(1, samples))
        return (req, clamped)
    }

    /// Signals completion of the lock-step offline DSP block back to waiting RX plugins.
    func completeOfflineRequest(seq: Int64) {
        lock.lock()
        let ptr = shm
        lock.unlock()
        guard let ptr else { return }
        radio_daw_atomic_store_i64(&ptr.pointee.bounceDoneSeq, seq)
    }

    func currentBounceSessionId() -> Int32 {
        lock.lock()
        let ptr = shm
        lock.unlock()
        guard let ptr else { return 0 }
        return radio_daw_atomic_load_i32(&ptr.pointee.bounceSessionId)
    }

    /// Resets all RX ring read/write tails cleanly at the start of a new Offline Bounce session.
    func resetAllRXRings() {
        lock.lock()
        let ptr = shm
        lock.unlock()
        guard let ptr else { return }
        withUnsafeMutablePointer(to: &ptr.pointee.rx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                for i in 0..<Int(RADIO_DAW_MAX_RX) {
                    radio_daw_ring_reset(&slots[i].audio)
                }
            }
        }
    }

    /// Called on the Radio DSP queue for each TX slot (0..<16).
    /// Returns stereo/mono PCM if a DAW TX plugin is actively connected to this slot.
    func popTXAudio(slot: Int, count: Int, offlineBounce: Bool = false) -> (left: [Float], right: [Float]?)? {
        guard slot >= 0 && slot < Int(RADIO_DAW_MAX_TX), count > 0 else { return nil }
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard active, let ptr else { return nil }

        let now = radio_daw_now_ns()
        var outL = [Float](repeating: 0, count: count)
        var outR = [Float](repeating: 0, count: count)
        var isConnected = false
        var isStereo = false

        withUnsafeMutablePointer(to: &ptr.pointee.tx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                let hb = radio_daw_atomic_load_i64(&slots[slot].pluginHeartbeatNs)
                guard hb > 0 && (now - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS else { return }
                isConnected = true
                isStereo = radio_daw_atomic_load_i32(&slots[slot].audio.stereo) != 0
                // Dynamically size the latency ceiling above the DAW host's block size so
                // a freshly pushed host block is never truncated mid-buffer.
                let hostRate = max(8000, Int(slots[slot].pluginSampleRate))
                let hostBlock = max(64, Int(slots[slot].pluginBlockSize))
                let hostBlock48k = Int32(ceil(Double(hostBlock) * 48_000.0 / Double(hostRate)))
                let maxLat: Int32 = offlineBounce ? 0 : max(Self.minTXLatencyTrimSamples, hostBlock48k * 2 + 512)
                outL.withUnsafeMutableBufferPointer { lBuf in
                    outR.withUnsafeMutableBufferPointer { rBuf in
                        _ = radio_daw_ring_pop(&slots[slot].audio, lBuf.baseAddress, rBuf.baseAddress, Int32(count), maxLat)
                    }
                }
            }
        }
        guard isConnected else { return nil }
        return (outL, isStereo ? outR : nil)
    }

    /// Called on the Radio DSP queue after `RadioSceneEngine.process(...)` finishes.
    /// Routes each receiver's demodulated audio to its corresponding SHM RX ring.
    func pushRXAudio(slot: Int, left: [Float], right: [Float]?, levelDB: Float, overloaded: Bool, enabled: Bool) {
        guard slot >= 0 && slot < Int(RADIO_DAW_MAX_RX), !left.isEmpty else { return }
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard active, let ptr else { return }

        withUnsafeMutablePointer(to: &ptr.pointee.rx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                slots[slot].hostLevelDB = levelDB
                slots[slot].hostOverloaded = overloaded ? 1 : 0
                slots[slot].hostSlotEnabled = enabled ? 1 : 0
                let hb = radio_daw_atomic_load_i64(&slots[slot].pluginHeartbeatNs)
                guard hb > 0 && (radio_daw_now_ns() - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS else { return }
                left.withUnsafeBufferPointer { lBuf in
                    if let right, right.count == left.count {
                        right.withUnsafeBufferPointer { rBuf in
                            _ = radio_daw_ring_push(&slots[slot].audio, lBuf.baseAddress, rBuf.baseAddress, Int32(left.count))
                        }
                    } else {
                        _ = radio_daw_ring_push(&slots[slot].audio, lBuf.baseAddress, nil, Int32(left.count))
                    }
                }
            }
        }
    }

    /// Pulls any dirty DAW automation parameter changes from SHM into `settings`.
    func pullAutomation(into settings: inout RadioSceneSettings) -> (changedTX: [Int], changedRX: [Int]) {
        lock.lock()
        let ptr = shm
        let active = _active
        lock.unlock()
        guard active, let ptr else { return ([], []) }

        let now = radio_daw_now_ns()
        var changedTX: [Int] = []
        var changedRX: [Int] = []

        withUnsafeMutablePointer(to: &ptr.pointee.tx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                let count = min(settings.transmitters.count, Int(RADIO_DAW_MAX_TX))
                for i in 0..<count {
                    let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                    guard hb > 0 && (now - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS else { continue }
                    let lo = radio_daw_atomic_exchange_u64(&slots[i].dirtyMaskLo, 0)
                    let hi = radio_daw_atomic_exchange_u64(&slots[i].dirtyMaskHi, 0)
                    guard lo != 0 || hi != 0 else { continue }
                    let params = slots[i].dawParams
                    applyTXFromC(params, lo: lo, hi: hi, to: &settings.transmitters[i])
                    changedTX.append(i)
                }
            }
        }

        withUnsafeMutablePointer(to: &ptr.pointee.rx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                let count = min(settings.receivers.count, Int(RADIO_DAW_MAX_RX))
                for i in 0..<count {
                    let hb = radio_daw_atomic_load_i64(&slots[i].pluginHeartbeatNs)
                    guard hb > 0 && (now - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS else { continue }
                    let lo = radio_daw_atomic_exchange_u64(&slots[i].dirtyMaskLo, 0)
                    let hi = radio_daw_atomic_exchange_u64(&slots[i].dirtyMaskHi, 0)
                    guard lo != 0 || hi != 0 else { continue }
                    let params = slots[i].dawParams
                    applyRXFromC(params, lo: lo, hi: hi, to: &settings.receivers[i])
                    changedRX.append(i)
                }
            }
        }

        return (changedTX, changedRX)
    }

    /// Mirrors AnaLine's current TX/RX settings into SHM so connected plugins can display
    /// live frequency, power, mode, and sync their initial state.
    func publishHostMirror(from settings: RadioSceneSettings) {
        lock.lock()
        let ptr = shm
        lock.unlock()
        guard let ptr else { return }

        withUnsafeMutablePointer(to: &ptr.pointee.tx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                let count = min(settings.transmitters.count, Int(RADIO_DAW_MAX_TX))
                for i in 0..<count {
                    let tx = settings.transmitters[i]
                    slots[i].hostParams = txToC(tx)
                    slots[i].hostCarrierMHz = Float(tx.carrierHz / 1_000_000.0)
                    slots[i].hostPowerDBm = tx.powerDBm
                    slots[i].hostSlotEnabled = tx.enabled ? 1 : 0
                    let nextSeq = radio_daw_atomic_load_i64(&slots[i].hostSeq) &+ 1
                    radio_daw_atomic_store_i64(&slots[i].hostSeq, nextSeq)
                }
            }
        }

        withUnsafeMutablePointer(to: &ptr.pointee.rx) { tuplePtr in
            tuplePtr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                let count = min(settings.receivers.count, Int(RADIO_DAW_MAX_RX))
                for i in 0..<count {
                    let rx = settings.receivers[i]
                    slots[i].hostParams = rxToC(rx)
                    slots[i].hostSlotEnabled = rx.enabled ? 1 : 0
                    let nextSeq = radio_daw_atomic_load_i64(&slots[i].hostSeq) &+ 1
                    radio_daw_atomic_store_i64(&slots[i].hostSeq, nextSeq)
                }
            }
        }
    }

    func shutdown() {
        lock.lock()
        _active = false
        if let ptr = shm {
            radio_daw_atomic_store_i32(&ptr.pointee.hostModeActive, 0)
            radio_daw_atomic_store_i32(&ptr.pointee.hostEngineRunning, 0)
            radio_daw_atomic_store_i64(&ptr.pointee.hostHeartbeatNs, 0)
            radio_daw_shm_close(ptr, fd, 0)
            shm = nil
            fd = -1
        }
        lock.unlock()
    }

    deinit {
        shutdown()
    }
}

// MARK: - MainActor Manager for SwiftUI & RadioSceneModel

@MainActor
final class RadioDAWManager: ObservableObject {
    let io = RadioDAWIO()

    @Published private(set) var active = false
    @Published private(set) var shmReady = false
    @Published private(set) var connectedTXSlots: Set<Int> = []
    @Published private(set) var connectedRXSlots: Set<Int> = []
    @Published private(set) var offlineBouncing = false
    @Published var muteLocalMonitorInDAW = true

    private var pollTask: Task<Void, Never>?
    private weak var attachedModel: RadioSceneModel?

    var totalConnectedCount: Int {
        connectedTXSlots.count + connectedRXSlots.count
    }

    func isTXConnected(slotIndex: Int) -> Bool {
        active && connectedTXSlots.contains(slotIndex)
    }

    func isRXConnected(slotIndex: Int) -> Bool {
        active && connectedRXSlots.contains(slotIndex)
    }

    func attach(to model: RadioSceneModel) {
        attachedModel = model
    }

    func setActive(_ isActive: Bool) {
        guard active != isActive else { return }
        active = isActive
        if isActive {
            shmReady = io.ensureOpen()
            io.setActive(true)
            if let model = attachedModel {
                io.publishHostMirror(from: model.settings)
                io.updateHostHeartbeat(engineRunning: model.clock.playing)
            }
            startPolling()
        } else {
            stopPolling()
            io.setActive(false)
            connectedTXSlots = []
            connectedRXSlots = []
        }
    }

    func notifyHostSettingsChanged(_ settings: RadioSceneSettings) {
        guard active else { return }
        io.publishHostMirror(from: settings)
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            var tickCount = 0
            while !Task.isCancelled {
                guard let self, self.active else { break }
                self.pollOnce(refreshConnection: tickCount % 8 == 0)
                tickCount &+= 1
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func pollOnce(refreshConnection: Bool) {
        guard let model = attachedModel else { return }
        io.updateHostHeartbeat(engineRunning: model.clock.playing)

        // During Offline Bounce, automation is pulled synchronously per-block on the DSP queue
        // so rapid non-realtime renders stay 100% block-accurate without MainActor lag.
        let isBouncing = io.isOfflineBounceActive()
        if isBouncing != offlineBouncing {
            offlineBouncing = isBouncing
        }
        let (changedTX, changedRX): ([Int], [Int]) = isBouncing ? ([], []) : model.applyDAWAutomation(from: io)

        if refreshConnection || !changedTX.isEmpty || !changedRX.isEmpty {
            let now = radio_daw_now_ns()
            let nextTX = io.connectedTXSlots(nowNs: now)
            let nextRX = io.connectedRXSlots(nowNs: now)
            if nextTX != connectedTXSlots {
                let diff = nextTX.symmetricDifference(connectedTXSlots)
                connectedTXSlots = nextTX
                for idx in diff where idx < model.settings.transmitters.count {
                    model.stationSignal(model.settings.transmitters[idx].id).notify()
                }
            }
            if nextRX != connectedRXSlots {
                let diff = nextRX.symmetricDifference(connectedRXSlots)
                connectedRXSlots = nextRX
                for idx in diff where idx < model.settings.receivers.count {
                    model.stationSignal(model.settings.receivers[idx].id).notify()
                }
            }
        }
    }
}

// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
let dest=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
func save(_ name:String,_ values:[Float]) throws {
    let words=values.map{$0.bitPattern.littleEndian}
    try words.withUnsafeBytes {try Data($0).write(to:dest.appendingPathComponent(name+".f32le"))}
}
func configure(_ s:TVStandard,_ kind:String,_ frame:Int64)->TerrestrialSettings {
    var p=TerrestrialSettings(system:TerrestrialSystem(video:s))
    p.execution=kind=="clean" ? .reference : .accelerated
    p.carrierToNoiseDB=65
    if kind=="weather" {
        p.performance = .mobile
        p.signalDB = -3
        p.tuningOffsetKHz = 0.73
        p.echoGain=0.08
        p.echoDelayMicroseconds=1.17
        p.echoPhaseDegrees=21
        p.propagation.enabled=true
        p.propagation.frequencyMHz=191
        p.propagation.distanceKm=11
        p.propagation.transmitterHeightM=140
        p.propagation.receiverHeightM=14
        p.propagation.ridgeEnabled=true
        p.propagation.ridgeHeightM=56
        p.propagation.ridgePosition=0.65
        p.propagation.groundReflection=0.26
        p.propagation.weather.enabled=true
        p.propagation.weather.rainMMHour=30
        p.propagation.weather.snowMMHour=2
        p.propagation.weather.fogGramsM3=0.08
        p.propagation.weather.humidityPercent=86
        p.propagation.weather.temperatureC=8
        p.propagation.weather.sunlight=0.3
        p.propagation.weather.lightning=0.12
        p.propagation.weather.lightningRatePerMinute=120
        p.propagation.weather.ionization=0.06
        p.frontEnd.agcEnabled=true
        p.frontEnd.videoLowpassEnabled=true
        p.frontEnd.soundDetection=frame<2 ? .splitSound : .intercarrier
        p.receiverDamage.agcEnabled=true
        p.receiverDamage.agcResponseMS=115
        p.receiverDamage.agcOvershoot=0.36
        p.receiverDamage.agcPictureSensitivity=0.17
        p.receiverDamage.syncEnabled=true
        p.receiverDamage.horizontalResponseMS=1.3
        p.receiverDamage.horizontalDeadZoneUS=0.17
        p.receiverDamage.horizontalJitterUS=0.6
        p.receiverDamage.horizontalOscillatorPPM=36
        p.receiverDamage.verticalHoldHz=0.019
        p.receiverDamage.verticalCaptureLines=7
    }
    if kind=="dropout" {
        p.performance = .hot
        if (1...10).contains(frame) {p.signalDB = -80; p.carrierToNoiseDB=4}
        else {p.tuningOffsetKHz = 0.62}
    }
    return p
}
for s in TVStandard.allCases {
    let system=TerrestrialSystem(video:s)
    for (kind,frames) in [("clean",3),("weather",5),("dropout",13)] {
        var engine=TVUnifiedChannelEngine(system:system,seed:42)
        let still=TVFrame.colorBars(s)
        for n in 0..<Int64(frames) {
            let tag="\(s.rawValue)-\(kind)-\(n)"
            let p=configure(s,kind,n)
            let cvbs=try TVEngine.encode(still,frameIndex:n,execution:.reference)
            var audio:[Float]?
            if kind != "dropout", n != 2 {
                let start=TVSoundClock.offset(frame:n,standard:s)
                let c=TVSoundClock.count(frame:n,standard:s)
                audio=(0..<c).map {i in
                    n==1 ? 0 : (Float((start+Int64(i))%79)-39)/160
                }
            }
            let v=try engine.process(cvbs,settings:p,audio:audio)
            try save(tag+".rgb",v.frame.rgb.flatMap{[$0.x,$0.y,$0.z]})
            if audio != nil {try save(tag+".audio",v.audio)}
            let id=v.frameIdentity!
            let events=v.lightningEvents.map{String($0.token)}.joined(separator:",")
            print("\(tag) count=\(id.sampleCount) start=\(id.sampleStart) lock=\(v.lock.rawValue) h=\(v.synchronization.horizontal.rawValue) v=\(v.synchronization.vertical.rawValue) color=\(v.synchronization.color.rawValue) lines=\(v.recoveredLines) color_lines=\(v.colorLockedLines) tracked=\(v.carrierTracked) decimation=\(v.carrierEstimationDecimation) stride=\(v.carrierPLLStrideUsed) agc=\(v.agcDB) target=\(v.agcTargetDB) confidence=\(v.syncConfidence) error_hz=\(v.carrierErrorHz) sound_db=\(v.soundCarrierDB) front_db=\(v.frontEndGainDB) events=\(events)")
        }
    }
}

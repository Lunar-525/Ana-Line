// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
let output=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
func save(_ tag:String,_ kind:String,_ data:[Float]) throws {
    let words=data.map { $0.bitPattern.littleEndian }
    try words.withUnsafeBytes { try Data($0).write(to:output.appendingPathComponent("\(tag).\(kind).f32le")) }
}
func iq(_ tag:String,_ kind:String,_ i:[Float],_ q:[Float]) throws {
    try save(tag,kind+"-i",i);try save(tag,kind+"-q",q)
}
for s in TVStandard.allCases {
    let system=TerrestrialSystem(video:s)
    let profiles:[(String,TVChainProfile)]=[("full",.full),("mobile",.mobile),("hot",.hot),("switch",.full)]
    for (label,initialProfile) in profiles {
        var tx=TVTransmitChain(system:system,seed:91)
        var vsb=VSBModulator(system:system)
        var fm=TVSoundModulator(system:system)
        var demod=TVSoundDemodulator(system:system,projectFrontEnd:false)
        var legacy=TVSoundDemodulator(system:system,projectFrontEnd:true)
        var extractor=TVSoundExtractor(system:system)
        var front=TVReceiverFrontEnd(system:system)
        var notch=TVSoundNotch(frequency:system.soundCarrierHz,rate:s.sampleRate)
        let bars=TVFrame.colorBars(s)
        for n:Int64 in 0..<3 {
            let profile:TVChainProfile=label=="switch" ? [TVChainProfile.full,.mobile,.hot][Int(n)] : initialProfile
            let tag="\(s.rawValue)-\(label)-\(n)"
            var p=TerrestrialSettings(system:system)
            p.performance=profile
            p.execution=profile == .full ? .reference : .accelerated
            p.transmitter.enabled=n != 0
            p.transmitter.powerDB=n==0 ? 0 : 1.2
            p.transmitter.backoffDB = -2
            p.transmitter.phaseDegrees=11
            p.transmitter.sharedCoupling=0.17
            p.transmitter.loadVSWR=n==0 ? 1 : 1.6
            p.transmitter.audioDriveDB=4
            p.transmitter.vsb.enabled=n != 0
            p.transmitter.vsb.transitionMHz=0.29
            p.transmitter.vsb.groupDelayNS=35
            p.transmitter.vsb.peakingDB=1.1
            p.echoGain=0.19
            p.echoDelayMicroseconds=1.81
            p.echoPhaseDegrees=23
            p.signalDB = -2
            p.carrierToNoiseDB=42
            p.frontEnd.enabled=n != 0
            p.frontEnd.gainDB=n==0 ? 0 : 4
            p.frontEnd.inputSaturationDB = -4
            p.frontEnd.inputAMPMDegrees=17
            p.frontEnd.ifSaturationDB = -7
            p.frontEnd.ifAMPMDegrees = -9
            p.rfBandwidthMHz=n==2 ? (s == .pal ? 5.1 : 4.4) : system.channelMHz
            p.tuningOffsetKHz=n==0 ? 0 : (n==1 ? 0.7 : -1.1)
            let y=try TVEngine.encode(bars,frameIndex:n,execution:.reference)
            let start=TVSoundClock.offset(frame:n,standard:s)
            let count=TVSoundClock.count(frame:n,standard:s)
            var audio=[Float](repeating:0,count:count)
            if n != 1 {
                for j in 0..<count {audio[j]=(Float((start+Int64(j))%79)-39)/78}
            }
            let v=try vsb.modulate(y,execution:p.execution,filter:p.transmitter.vsb)
            if n<2 {try iq(tag,"vsb",v.i,v.q)}
            let mod=fm.modulate(audio,frameIndex:n,settings:p,rate:384_000)
            try iq(tag,"fm",mod.i,mod.q)
            let dem=demod.demodulate(mod,settings:p,visionCorrectionHz:0,receiverGain:1)
            try save(tag,"pcm",dem.samples)
            let result=try tx.transmit(y,settings:p,audio:n==2 ? nil : audio,measuringFrom:.now)
            let rf=result.channel
            try iq(tag,"rf",rf.i,rf.q)
            let tuned=try front.process(rf,settings:p)
            try iq(tag,"if",tuned.i,tuned.q)
            let notchOutput=notch.process(tuned.i)
            if n==1 { try save(tag,"notch",notchOutput) }
            let shift=system.soundCarrierHz-Double(p.tuningOffsetKHz)*1000
            var legacyP=p
            legacyP.receiverDamage.agcEnabled=n != 0
            legacyP.seed=77
            let legacyAudio=legacy.demodulate(mod,settings:legacyP,visionCorrectionHz:230,receiverGain:2.3)
            try save(tag,"legacy-pcm",legacyAudio.samples)
            let split=extractor.extract(i:tuned.i,q:tuned.q,frameIndex:n,firstSampleIndex:tuned.firstSampleIndex,
                                        sampleRate:tuned.sampleRate,shiftHz:shift,profile:profile)
            try iq(tag,"split",split.i,split.q)
            if n==1 {
                var inter=TVSoundExtractor(system:system)
                let sound=inter.extractIntercarrier(tuned.i,frameIndex:n,firstSampleIndex:tuned.firstSampleIndex,
                    sampleRate:rf.sampleRate,carrierHz:system.soundCarrierHz,profile:profile)
                try iq(tag,"inter",sound.i,sound.q)
            }
            let reflected=result.forwardPower*p.transmitter.reflectedFraction
            print("\(tag) count=\(rf.count) start=\(rf.firstSampleIndex) has_audio=\(n != 2) saturated=\(result.saturated) over=\(result.overmodulated) v_over=\(vsb.overmodulated) a_limit=\(fm.overmodulated) forward=\(result.forwardPower) reflected=\(reflected) carrier=\(dem.carrierDB) overload=\(tuned.overloaded) front_db=\(tuned.inputPowerDB)")
        }
    }
}

import Foundation

public extension RadioSceneSettings {
    static func demo(_ kind: Int) -> Self {
        var next = RadioSceneSettings.defaultScene()
        let baseHz = RadioSceneSettings.defaultFrequencyHz
        for slot in next.transmitters.indices {
            next.transmitters[slot].enabled = slot < 2
            next.transmitters[slot].mode = .am
            next.transmitters[slot].powerDB = slot == 1 ? -3 : 0
            next.transmitters[slot].carrierHz = slot == 1 ? baseHz + 1_500 : baseHz
            next.transmitters[slot].positionKm = slot == 0 ? 1.0 : -1.0
            next.transmitters[slot].positionYKm = 0
        }
        next.transmitters[0].toneHz = 440
        next.transmitters[1].toneHz = 880
        next.receivers[0].mode = .am; next.receivers[0].tuningHz = baseHz
        next.receivers[0].positionKm = 0; next.receivers[0].positionYKm = 0
        var secondRX = RadioSceneRX(); secondRX.mode = .usb; secondRX.tuningHz = baseHz
        secondRX.positionKm = 0.2; secondRX.positionYKm = 0
        next.receivers[1] = secondRX
        if kind == 1 {
            next.transmitters[1].carrierHz = baseHz + 12_000
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = baseHz + 12_000
        } else if kind == 2 {
            for n in next.transmitters.indices { next.transmitters[n].mode = .fm; next.transmitters[n].carrierHz = baseHz }
            next.transmitters[1].powerDB = -12
            for n in next.receivers.indices { next.receivers[n].mode = .fm; next.receivers[n].tuningHz = baseHz }
        } else if kind == 3 {
            next.propagation.dimension = .twoD
            next.propagation.ridgeEnabled = true
            next.propagation.ridgeHeightM = 95
            next.propagation.ridgePositionXKm = 2.0
            next.propagation.ridgePositionYKm = 0.0
            next.propagation.groundReflection = 0.5
            next.transmitters[0].mode = .fm; next.transmitters[0].carrierHz = 50_100_000
            next.transmitters[0].positionKm = 4.0; next.transmitters[0].positionYKm = 0.5; next.transmitters[0].powerDB = 0
            next.transmitters[1].mode = .fm; next.transmitters[1].carrierHz = 2_412_000_000
            next.transmitters[1].positionKm = 4.0; next.transmitters[1].positionYKm = -0.5; next.transmitters[1].powerDB = 0
            next.receivers[0].mode = .fm; next.receivers[0].tuningHz = 50_100_000
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 2_412_000_000
        } else if kind == 4 {
            // WFM Stereo + RDS broadcast demo (98.5 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .wfm
            next.transmitters[0].carrierHz = 98_500_000
            next.transmitters[0].toneHz = 440
            next.transmitters[0].positionKm = 1.5
            next.transmitters[0].parameters.wfm.stationName = "ANALINE"
            next.transmitters[0].parameters.wfm.radioText = "WFM STEREO 98.5 MHZ"
            next.receivers[0].mode = .wfm; next.receivers[0].tuningHz = 98_500_000
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 98_500_000
        } else if kind == 5 {
            // RTTY 45.45 baud / 170 Hz shift demo (145.0 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .rtty
            next.transmitters[0].carrierHz = 145_000_000
            next.transmitters[0].rttyText = "RYRYRY CQ DE ANA LINE 73"
            next.transmitters[0].parameters.rtty.baudRate = 45.45
            next.transmitters[0].parameters.rtty.shiftHz = 170
            next.transmitters[0].parameters.rtty.polarity = .normal
            next.transmitters[0].parameters.rtty.stopBits = .onePointFive
            next.receivers[0].mode = .rtty; next.receivers[0].tuningHz = 145_000_000
            next.receivers[0].parameters.rtty.polarity = .normal
            next.receivers[1].mode = .rtty; next.receivers[1].tuningHz = 145_000_000
            next.receivers[1].parameters.rtty.polarity = .reverse
        } else if kind == 6 {
            // APRS 1200 Bell 202 / AX.25 packet demo (144.800 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .aprs
            next.transmitters[0].carrierHz = 144_800_000
            next.transmitters[0].positionKm = 1.2
            next.transmitters[0].parameters.aprs.sourceCallsign = "BG1ANA-9"
            next.transmitters[0].parameters.aprs.destinationCallsign = "APRS"
            next.transmitters[0].parameters.aprs.digipeaterPath = "WIDE1-1"
            next.transmitters[0].parameters.aprs.payload = "!3954.25N/11623.85E>AnaLine APRS Beacon"
            next.transmitters[0].parameters.aprs.repeatIntervalSeconds = 2.5
            next.receivers[0].mode = .aprs; next.receivers[0].tuningHz = 144_800_000
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 144_800_000
        } else if kind == 7 {
            // POCSAG 1200 bps pager demo (152.480 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .pocsag
            next.transmitters[0].carrierHz = 152_480_000
            next.transmitters[0].positionKm = 1.0
            next.transmitters[0].parameters.pocsag.baudRate = .baud1200
            next.transmitters[0].parameters.pocsag.ric = 1_234_560
            next.transmitters[0].parameters.pocsag.functionBits = 3
            next.transmitters[0].parameters.pocsag.encoding = .alphanumeric
            next.transmitters[0].parameters.pocsag.message = "ANA-LINE PAGER TEST 73"
            next.transmitters[0].parameters.pocsag.repeatIntervalSeconds = 2.5
            next.receivers[0].mode = .pocsag; next.receivers[0].tuningHz = 152_480_000
            next.receivers[0].parameters.pocsag.baudRate = .baud1200
            next.receivers[0].parameters.pocsag.encoding = .alphanumeric
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 152_480_000
        } else if kind == 8 {
            // BPSK31 Varicode ultra-narrowband demo (145.070 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .psk31
            next.transmitters[0].carrierHz = 145_070_000
            next.transmitters[0].parameters.psk31.baudRate = .psk31
            next.transmitters[0].parameters.psk31.text = "CQ CQ DE ANA-LINE PSK31 K "
            next.receivers[0].mode = .psk31; next.receivers[0].tuningHz = 145_070_000
            next.receivers[0].parameters.psk31.baudRate = .psk31
            next.receivers[1].mode = .usb; next.receivers[1].tuningHz = 145_069_000
        } else if kind == 9 {
            // LoRa SF7 / 128 kHz CSS demo (433.920 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .lora
            next.transmitters[0].carrierHz = 433_920_000
            next.transmitters[0].positionKm = 2.0
            next.transmitters[0].parameters.lora.spreadingFactor = .sf7
            next.transmitters[0].parameters.lora.bandwidth = .bw128k
            next.transmitters[0].parameters.lora.payload = "ANA-LINE LORA CSS 73"
            next.transmitters[0].parameters.lora.repeatIntervalSeconds = 2.0
            next.receivers[0].mode = .lora; next.receivers[0].tuningHz = 433_920_000
            next.receivers[0].parameters.lora.spreadingFactor = .sf7
            next.receivers[0].parameters.lora.bandwidth = .bw128k
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = 433_920_000
        } else if kind == 10 {
            // DSB-SC Costas Loop carrier recovery demo (100.000 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .dsbsc
            next.transmitters[0].carrierHz = baseHz
            next.transmitters[0].toneHz = 660
            next.receivers[0].mode = .dsbsc; next.receivers[0].tuningHz = baseHz
            next.receivers[0].parameters.dsbsc.costasEnabled = true
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = baseHz
        } else if kind == 11 {
            // SSTV Robot36 ISS 145.800 MHz FM image transmission demo
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .sstv
            next.transmitters[0].carrierHz = 145_800_000
            next.transmitters[0].positionKm = 1.5
            next.transmitters[0].parameters.sstv.sstvMode = .robot36
            next.transmitters[0].parameters.sstv.pattern = .colorBars
            next.receivers[0].mode = .sstv; next.receivers[0].tuningHz = 145_800_000
            next.receivers[0].parameters.sstv.sstvMode = .robot36
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 145_800_000
        } else if kind == 12 {
            // FT8 8-FSK Weak Signal demo (50.313 MHz 6m FT8)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .ft8
            next.transmitters[0].carrierHz = 50_313_000
            next.transmitters[0].positionKm = 3.0
            next.transmitters[0].parameters.ft8.speedMode = .fast
            next.transmitters[0].parameters.ft8.message = "CQ BG1ANA OM89"
            next.receivers[0].mode = .ft8; next.receivers[0].tuningHz = 50_313_000
            next.receivers[0].parameters.ft8.speedMode = .fast
            next.receivers[1].mode = .usb; next.receivers[1].tuningHz = 50_311_500
        } else if kind == 13 {
            // 4-FSK / C4FM 9600 bps digital demo (439.500 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .c4fm
            next.transmitters[0].carrierHz = 439_500_000
            next.transmitters[0].positionKm = 1.2
            next.transmitters[0].parameters.c4fm.symbolRate = .baud4800
            next.transmitters[0].parameters.c4fm.callsign = "BG1ANA"
            next.transmitters[0].parameters.c4fm.message = "C4FM 9600 BPS 4-FSK DIGITAL TEST"
            next.receivers[0].mode = .c4fm; next.receivers[0].tuningHz = 439_500_000
            next.receivers[0].parameters.c4fm.symbolRate = .baud4800
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 439_500_000
        }
        return next
    }
}

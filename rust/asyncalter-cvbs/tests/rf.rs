// SPDX-License-Identifier: AGPL-3.0-only
use asyncalter_cvbs::{rf::*, EncoderDamage, Engine, Error, Standard};

#[test]
fn distinct_integer_pcm_and_rf_clocks_do_not_drift() {
    assert_eq!(audio_count(Standard::Pal, 0, PCM_RATE), Some(1920));
    assert_eq!(audio_count(Standard::Pal, 0, SOUND_RATE), Some(15360));
    assert_eq!(audio_count(Standard::Ntsc, 0, PCM_RATE), Some(1601));
    assert_eq!(audio_count(Standard::Ntsc, 1, PCM_RATE), Some(1602));
    for rate in [PCM_RATE, SOUND_RATE] {
        let n: usize = (0..1001)
            .map(|f| audio_count(Standard::Ntsc, f, rate).unwrap())
            .sum();
        assert_eq!(n as u64, audio_offset(Standard::Ntsc, 1001, rate).unwrap());
    }
    assert_eq!(audio_count(Standard::Ntsc, u64::MAX, SOUND_RATE), None);
}

#[test]
fn transmit_distinguishes_silent_carrier_from_missing_audio() {
    let e = Engine::new(3).unwrap();
    let s = Standard::Ntsc;
    let y = e
        .encode(s, 0, &s.color_bars(), EncoderDamage::default())
        .unwrap();
    let silent = vec![0.; audio_count(s, 0, PCM_RATE).unwrap()];
    let mut off = TransmitChain::new(s, 42);
    let mut on = off.clone();
    let a = off
        .transmit(&e, 0, &y, None, TxSettings::default(), None)
        .unwrap();
    let b = on
        .transmit(&e, 0, &y, Some(&silent), TxSettings::default(), None)
        .unwrap();
    assert!(!a.sound_present && b.sound_present);
    assert_eq!(
        (a.telemetry.reference_power, b.telemetry.reference_power),
        (1., 1.1)
    );
    assert_eq!(a.identity, b.identity);
    let rms = (a
        .iq
        .0
        .iter()
        .zip(&b.iq.0)
        .map(|(&x, &y)| (x - y).powi(2))
        .sum::<f32>()
        / y.len() as f32)
        .sqrt();
    assert!(rms > 0.1);
}

#[test]
fn order_checks_and_failed_input_leave_committed_history_intact() {
    let e = Engine::new(2).unwrap();
    let s = Standard::Ntsc;
    let rgb = s.color_bars();
    let x0 = e.encode(s, 0, &rgb, EncoderDamage::default()).unwrap();
    let x1 = e.encode(s, 1, &rgb, EncoderDamage::default()).unwrap();
    let x3 = e.encode(s, 3, &rgb, EncoderDamage::default()).unwrap();
    let mut engine = TransmitChain::new(s, 19);
    let tx = TxSettings::default();
    let p = Some(RfPathSettings {
        echo_gain: 0.24,
        ..Default::default()
    });
    assert_eq!(
        engine.transmit(&e, 0, &x0, None, tx, p).unwrap().continuity,
        Continuity::First
    );
    let mut control = engine.clone();
    engine.set_strict_frame_order(true);
    assert_eq!(
        engine.transmit(&e, 0, &x0, None, tx, p).unwrap_err(),
        Error::OutOfOrderFrame
    );
    assert_eq!(
        engine
            .transmit(&e, 1, &x1, Some(&[f32::NAN]), tx, p)
            .unwrap_err(),
        Error::InvalidSignal
    );
    let a = engine.transmit(&e, 1, &x1, None, tx, p).unwrap();
    let b = control.transmit(&e, 1, &x1, None, tx, p).unwrap();
    assert_eq!(a.iq, b.iq);
    assert_eq!(a.continuity, Continuity::Continuous);
    let gap = engine.transmit(&e, 3, &x3, None, tx, p).unwrap();
    assert!(matches!(
        gap.continuity,
        Continuity::ForwardGap {
            skipped_frames: 1,
            ..
        }
    ));
    control.set_strict_frame_order(false);
    assert_eq!(
        control
            .transmit(&e, 1, &x1, None, tx, p)
            .unwrap()
            .continuity,
        Continuity::RepeatOrRewind
    );
}

#[test]
fn resampler_whole_block_and_two_causal_blocks_match() {
    let e = Engine::new(3).unwrap();
    let input = (0..480).map(|x| (x % 17) as f32 / 17.).collect::<Vec<_>>();
    for coarse in [false, true] {
        let mut a = ComplexResampler::new(48_000., 384_000., 6, 512, coarse).unwrap();
        let mut b = a.clone();
        let all = a
            .process(&e, &(input.clone(), input.clone()), 0, 0, 3840)
            .unwrap();
        let first = b
            .process(
                &e,
                &(input[..240].to_vec(), input[..240].to_vec()),
                0,
                0,
                1920,
            )
            .unwrap();
        let next = b
            .process(
                &e,
                &(input[240..].to_vec(), input[240..].to_vec()),
                240,
                1920,
                1920,
            )
            .unwrap();
        assert_eq!(all.0, [first.0, next.0].concat());
        assert_eq!(all.1, [first.1, next.1].concat());
    }
}

#[test]
fn front_end_reports_passband_and_receiver_overload() {
    let e = Engine::new(4).unwrap();
    let s = Standard::Pal;
    let y = e
        .encode(s, 0, &s.color_bars(), EncoderDamage::default())
        .unwrap();
    let frame = TransmitChain::new(s, 42)
        .transmit(&e, 0, &y, None, TxSettings::default(), None)
        .unwrap();
    let mut front = receiver::FrontEnd::new(s);
    let p = receiver::FrontSettings {
        enabled: true,
        gain_db: 21.,
        tuning_offset_khz: 4.,
        rf_bandwidth_mhz: 6.8,
        input_saturation_db: -8.,
        if_saturation_db: -8.,
        ..receiver::FrontSettings::for_standard(s)
    };
    let result = front.process(&e, &frame, p).unwrap();
    assert!(result.overloaded && result.input_power_db > 5.);
    assert_eq!(result.passband_lower_hz, -1.25e6);
    assert!((result.passband_upper_hz - 5.55e6).abs() < 1.);
    let mut notch = receiver::SoundNotch::new(sound_carrier(s), result.sample_rate).unwrap();
    let constant = vec![0.4; 16384];
    assert!((notch.process(&constant)[16383] - 0.4).abs() < 1e-5);
}

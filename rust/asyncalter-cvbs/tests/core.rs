// SPDX-License-Identifier: AGPL-3.0-only
use asyncalter_cvbs::{
    ChannelSettings, DecoderSettings, EncoderDamage, Engine, Error, Standard, SyncTiming,
};

#[test]
fn continuous_four_fsc_clock_and_interlaced_shapes() {
    for s in [Standard::Pal, Standard::Ntsc] {
        for frame in [0, 1, 29, 1001, 999_999_999] {
            let a = s.sample_offset(frame).unwrap();
            let b = s.sample_offset(frame + 1).unwrap();
            assert_eq!(s.sample_count(frame), Some((b - a) as usize));
            assert!((477_000..710_000).contains(&((b - a) as usize)));
        }
        assert_eq!(s.sample_offset(0), Some(0));
        assert!(s.sample_count(1_000_000_000).is_none());
        assert!(s.sample_count(u64::MAX).is_none());
    }
}

#[test]
fn pal_ntsc_clean_bars_recover_lines_and_luma() {
    let engine = Engine::new(3).unwrap();
    for s in [Standard::Pal, Standard::Ntsc] {
        let image = s.color_bars();
        let n = 29;
        let tx = engine
            .encode(s, n, &image, EncoderDamage::default())
            .unwrap();
        assert_eq!(tx.len(), s.sample_count(n).unwrap());
        assert!(tx.iter().any(|&x| x == -0.3));
        let d = engine
            .decode(s, n, &tx, DecoderSettings::default(), None)
            .unwrap();
        assert_eq!(
            (d.recovered_lines, d.color_locked_lines),
            (s.height(), s.height())
        );
        assert!((0.09..0.2).contains(&d.mean_burst_amplitude));
        let center = s.height() / 2 * Standard::WIDTH;
        for x in [40, 680] {
            for k in 0..3 {
                assert!((d.rgb[center + x][k] - image[center + x][k]).abs() < 0.05);
            }
        }
    }
}

#[test]
fn parallel_matches_scalar_exactly_with_damage_and_noise() {
    let scalar = Engine::new(1).unwrap();
    let parallel = Engine::new(4).unwrap();
    for s in [Standard::Pal, Standard::Ntsc] {
        let frame = 1;
        let p = EncoderDamage {
            enabled: true,
            differential_gain: 0.21,
            differential_phase_degrees: 14.,
            burst_phase_degrees: -11.,
            burst_drift_degrees: 8.,
            ..EncoderDamage::default()
        };
        let image = s.color_bars();
        let a = scalar.encode(s, frame, &image, p).unwrap();
        assert_eq!(a, parallel.encode(s, frame, &image, p).unwrap());
        let c = ChannelSettings {
            noise: 0.002,
            ghost_gain: 0.05,
            bandwidth_mhz: 5.2,
            ..ChannelSettings::default()
        };
        let a = scalar.channel(s, frame, &a, c).unwrap();
        assert_eq!(
            a,
            parallel
                .channel(s, frame, &parallel.encode(s, frame, &image, p).unwrap(), c)
                .unwrap()
        );
        let r = DecoderSettings {
            comb: true,
            comb_failure: 0.2,
            chroma_leakage: 0.07,
            ..DecoderSettings::default()
        };
        let d = scalar.decode(s, frame, &a, r, None).unwrap();
        let e = parallel.decode(s, frame, &a, r, None).unwrap();
        assert_eq!(d.rgb, e.rgb);
        assert_eq!(d.recovered_lines, e.recovered_lines);
        assert_eq!(d.color_locked_lines, e.color_locked_lines);
        assert_eq!(d.mean_burst_amplitude, e.mean_burst_amplitude);
    }
}

#[test]
fn bad_inputs_and_sync_loss_are_reported() {
    let e = Engine::new(1).unwrap();
    let s = Standard::Pal;
    assert_eq!(
        e.encode(s, 0, &[[0.; 3]], EncoderDamage::default())
            .unwrap_err(),
        Error::InvalidFrame
    );
    assert_eq!(
        e.decode(s, 0, &[0.], DecoderSettings::default(), None)
            .unwrap_err(),
        Error::InvalidSignal
    );
    let signal = vec![0.; s.sample_count(0).unwrap()];
    assert_eq!(
        e.decode(s, 0, &signal, DecoderSettings::default(), None)
            .unwrap_err(),
        Error::SyncLost
    );
    let timing = SyncTiming {
        origin: 0.,
        samples_per_line: 1135.,
        edges: &[900, 100],
        wrap_frame: false,
    };
    assert_eq!(
        e.decode(s, 0, &signal, DecoderSettings::default(), Some(timing))
            .unwrap_err(),
        Error::InvalidSettings
    );
}

// SPDX-License-Identifier: AGPL-3.0-only
use asyncalter_cvbs::{
    rf::{scene::*, unified::*, *},
    EncoderDamage, Engine, Error, Standard,
};

#[test]
fn lightning_overlap_has_same_token_and_intensity_across_blocks() {
    let s = SceneSettings {
        enabled: true,
        weather: Weather {
            enabled: true,
            lightning: 0.3,
            strikes_per_min: 120.,
            ..Weather::default()
        },
        ..SceneSettings::default()
    };
    let a = lightning_events(0., 0.2, 42, s);
    assert_eq!(a.len(), 1);
    assert!((a[0].time - 0.05743648432135501).abs() < 1e-12);
    assert_eq!(lightning_events(a[0].time + 0.001, 0.001, 42, s), a);
    assert!(lightning_events(a[0].time + 0.004, 0.001, 42, s).is_empty());
}

#[test]
fn propagation_reports_reference_loss_and_ridge_diffraction() {
    let dry = SceneSettings::default();
    let clean = evaluate(dry, 0.).unwrap();
    assert!((clean.space_loss_db - 108.).abs() < 1.);
    assert!(clean.weather_loss_db.abs() < 1e-12);
    let blocking = SceneSettings {
        enabled: true,
        ridge_enabled: true,
        ridge_height_m: 280.,
        weather: Weather {
            enabled: true,
            rain_mm_hour: 60.,
            humidity_percent: 91.,
            ..Weather::default()
        },
        ..dry
    };
    let shadow = evaluate(blocking, 0.).unwrap();
    assert!(
        shadow.diffraction_loss_db > 10.
            && shadow.ridge_clearance_m < 0.
            && shadow.relative_gain_db < clean.relative_gain_db - 10.
            && shadow.weather_loss_db > 0.3
    );
    assert!(evaluate(
        SceneSettings {
            distance_km: 0.,
            ..dry
        },
        0.
    )
    .is_err());
}

#[test]
fn unified_rolls_back_late_failures_and_decodes_again_identically() {
    let e = Engine::new(3).unwrap();
    let s = Standard::Pal;
    let mut u = Unified::new(s, 42);
    let image = s.color_bars();
    let mut flags = Settings::for_standard(s);
    flags.accelerated = false;
    flags.rf.carrier_to_noise_db = 65.;
    let a = e.encode(s, 0, &image, EncoderDamage::default()).unwrap();
    let b = e.encode(s, 1, &image, EncoderDamage::default()).unwrap();
    let p0 = vec![0.; audio_count(s, 0, PCM_RATE).unwrap()];
    let p1 = vec![0.; audio_count(s, 1, PCM_RATE).unwrap()];
    let first = u.process(&e, 0, &a, Some(&p0), flags).unwrap();
    assert_eq!(first.vision.lock, Lock::Locked);
    assert_eq!(first.continuity, Continuity::First);
    let mut pristine = u.clone();
    for cut in [Fault::AfterFrontEnd, Fault::AfterSound, Fault::BeforeCommit] {
        assert_eq!(
            u.process_with_fault(&e, 1, &b, Some(&p1), flags, Some(cut))
                .unwrap_err(),
            Error::InjectedFault
        );
        assert_eq!(u.progress(Stage::Decode).commits, 1);
        assert_eq!(u.progress(Stage::Sound).commits, 1);
    }
    let a = u.process(&e, 1, &b, Some(&p1), flags).unwrap();
    let b = pristine.process(&e, 1, &b, Some(&p1), flags).unwrap();
    assert_eq!(a.continuity, Continuity::Continuous);
    assert_eq!(a.vision.rgb, b.vision.rgb);
    assert_eq!(a.audio.unwrap().samples, b.audio.unwrap().samples);
    assert_eq!(u.progress(Stage::Decode).commits, 2);
}

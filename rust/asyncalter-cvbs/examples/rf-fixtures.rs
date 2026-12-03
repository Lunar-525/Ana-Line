// SPDX-License-Identifier: AGPL-3.0-only
use asyncalter_cvbs::{rf::*, EncoderDamage, Engine, Standard};
use std::{
    error::Error,
    fs::{self, File},
    io::{BufWriter, Write},
    path::Path,
};
type Result<T> = std::result::Result<T, Box<dyn Error>>;
fn save(out: &Path, name: &str, id: &str, data: &[f32]) -> Result<()> {
    let mut w = BufWriter::new(File::create(out.join(format!("{id}.{name}.f32le")))?);
    for &x in data {
        w.write_all(&x.to_le_bytes())?;
    }
    w.flush()?;
    Ok(())
}
fn iq(out: &Path, name: &str, id: &str, data: &Iq) -> Result<()> {
    save(out, &format!("{name}-i"), id, &data.0)?;
    save(out, &format!("{name}-q"), id, &data.1)
}
fn pcm(s: Standard, n: u64, silence: bool) -> Vec<f32> {
    let a = audio_offset(s, n, PCM_RATE).unwrap() as usize;
    let count = audio_count(s, n, PCM_RATE).unwrap();
    (a..a + count)
        .map(|j| {
            if silence {
                0.
            } else {
                ((j % 79) as f32 - 39.) / 78.
            }
        })
        .collect()
}
fn main() -> Result<()> {
    let a = std::env::args().skip(1).collect::<Vec<_>>();
    if a.len() != 2 {
        return Err("rf-fixtures <workers> <directory>".into());
    }
    let e = Engine::new(a[0].parse()?)?;
    let out = Path::new(&a[1]);
    fs::create_dir_all(out)?;
    for (code, s) in [("pal", Standard::Pal), ("ntsc", Standard::Ntsc)] {
        for (label, initial_profile) in [
            ("full", Profile::Full),
            ("mobile", Profile::Mobile),
            ("hot", Profile::Hot),
            ("switch", Profile::Full),
        ] {
            let mut chain = TransmitChain::new(s, 91);
            let mut vsb = VsbModulator::new(s);
            let mut fm = FmModulator::new(s);
            let mut demod = FmDemodulator::new(s, false);
            let mut legacy = FmDemodulator::new(s, true);
            let mut extractor = SoundExtractor::new(s, SOUND_RATE, 12)?;
            let mut front = receiver::FrontEnd::new(s);
            let mut notch = receiver::SoundNotch::new(sound_carrier(s), s.sample_rate())?;
            let picture = s.color_bars();
            for n in 0..3 {
                let profile = if label == "switch" {
                    [Profile::Full, Profile::Mobile, Profile::Hot][n as usize]
                } else {
                    initial_profile
                };
                let tag = format!("{code}-{label}-{n}");
                let tx = TxSettings {
                    profile,
                    pa_enabled: n != 0,
                    power_db: if n == 0 { 0. } else { 1.2 },
                    backoff_db: -2.,
                    phase_degrees: 11.,
                    shared_coupling: 0.17,
                    load_vswr: if n == 0 { 1. } else { 1.6 },
                    audio_drive_db: 4.,
                    vsb: VsbSettings {
                        enabled: n != 0,
                        transition_mhz: 0.29,
                        group_delay_ns: 35.,
                        peaking_db: 1.1,
                    },
                    ..TxSettings::default()
                };
                let y = e.encode(s, n, &picture, EncoderDamage::default())?;
                let audio = pcm(s, n, n == 1);
                let (vs, over) = vsb.modulate(&e, n, &y, tx.vsb)?;
                if n < 2 {
                    iq(out, "vsb", &tag, &vs)?;
                }
                let (narrow, limited) = fm.modulate(n, &audio, SOUND_RATE, tx)?;
                iq(out, "fm", &tag, &narrow)?;
                let demod = demod.demodulate(n, SOUND_RATE, &narrow, SoundRxSettings::default())?;
                save(out, "pcm", &tag, &demod.samples)?;
                let path = RfPathSettings {
                    echo_gain: 0.19,
                    echo_delay_us: 1.81,
                    echo_phase_degrees: 23.,
                    signal_db: -2.,
                    carrier_to_noise_db: 42.,
                    reference_noise: profile == Profile::Full,
                };
                let result = chain.transmit(
                    &e,
                    n,
                    &y,
                    if n == 2 { None } else { Some(&audio) },
                    tx,
                    Some(path),
                )?;
                iq(out, "rf", &tag, &result.iq)?;
                let p = receiver::FrontSettings {
                    enabled: n != 0,
                    gain_db: if n == 0 { 0. } else { 4. },
                    input_saturation_db: -4.,
                    input_ampm_degrees: 17.,
                    if_saturation_db: -7.,
                    if_ampm_degrees: -9.,
                    rf_bandwidth_mhz: if n == 2 {
                        if s == Standard::Pal {
                            5.1
                        } else {
                            4.4
                        }
                    } else if s == Standard::Pal {
                        8.
                    } else {
                        6.
                    },
                    tuning_offset_khz: match n {
                        0 => 0.,
                        1 => 0.7,
                        _ => -1.1,
                    },
                    ..receiver::FrontSettings::for_standard(s)
                };
                let tuned = front.process(&e, &result, p)?;
                iq(out, "if", &tag, &tuned.iq)?;
                let notched = notch.process(&tuned.iq.0);
                if n == 1 {
                    save(out, "notch", &tag, &notched)?;
                }
                let shift = sound_carrier(s) - f64::from(p.tuning_offset_khz) * 1000.;
                let legacy_audio = legacy.demodulate(
                    n,
                    SOUND_RATE,
                    &narrow,
                    SoundRxSettings {
                        rf_bandwidth_mhz: p.rf_bandwidth_mhz,
                        tuning_offset_khz: p.tuning_offset_khz,
                        vision_correction_hz: 230.0,
                        agc_enabled: n != 0,
                        receiver_gain: 2.3,
                        seed: 77,
                        ..SoundRxSettings::default()
                    },
                )?;
                save(out, "legacy-pcm", &tag, &legacy_audio.samples)?;
                let split = extractor.split(
                    &e,
                    tuned.identity,
                    tuned.sample_rate,
                    &tuned.iq,
                    shift,
                    profile,
                )?;
                iq(out, "split", &tag, &split)?;
                // A fresh intercarrier state demonstrates the alternate convention,
                // so switching this test cannot alter the split-sound trajectory.
                let mut inter = SoundExtractor::new(s, SOUND_RATE, 12)?;
                let ic = inter.intercarrier(
                    &e,
                    result.identity,
                    result.sample_rate,
                    &tuned.iq.0,
                    sound_carrier(s),
                    profile,
                )?;
                if n == 1 {
                    iq(out, "inter", &tag, &ic)?;
                }
                let a = result.telemetry;
                println!("{tag} count={} start={} has_audio={} saturated={} over={} v_over={} a_limit={} forward={:.9} reflected={:.9} carrier={:.9} overload={} front_db={:.9}",
                    result.identity.count,result.identity.first_sample,result.sound_present,a.saturated,a.overmodulated,over,limited,
                    a.forward_power,a.reflected_power,demod.carrier_db,tuned.overloaded,tuned.input_power_db);
            }
        }
    }
    Ok(())
}

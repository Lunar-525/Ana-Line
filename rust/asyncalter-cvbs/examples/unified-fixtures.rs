// SPDX-License-Identifier: AGPL-3.0-only
use asyncalter_cvbs::{
    rf::{scene::*, unified::*, *},
    Engine, Standard,
};
use std::{
    error::Error,
    fs::{self, File},
    io::{BufWriter, Write},
    path::Path,
};
type Result<T> = std::result::Result<T, Box<dyn Error>>;
fn save(out: &Path, name: &str, data: impl IntoIterator<Item = f32>) -> Result<()> {
    let mut f = BufWriter::new(File::create(out.join(format!("{name}.f32le")))?);
    for x in data {
        f.write_all(&x.to_le_bytes())?;
    }
    f.flush()?;
    Ok(())
}
fn configure(s: Standard, kind: &str, frame: u64) -> Settings {
    let mut p = Settings::for_standard(s);
    p.accelerated = kind != "clean";
    p.rf.carrier_to_noise_db = 65.;
    if kind == "weather" {
        p.tx.profile = Profile::Mobile;
        p.rf.signal_db = -3.;
        p.rf.echo_gain = 0.08;
        p.rf.echo_delay_us = 1.17;
        p.rf.echo_phase_degrees = 21.;
        p.front.tuning_offset_khz = 0.73;
        p.scene = SceneSettings {
            enabled: true,
            frequency_mhz: 191.,
            distance_km: 11.,
            tx_height_m: 140.,
            rx_height_m: 14.,
            ridge_enabled: true,
            ridge_height_m: 56.,
            ridge_position: 0.65,
            ground_reflection: 0.26,
            weather: Weather {
                enabled: true,
                rain_mm_hour: 30.,
                snow_mm_hour: 2.,
                fog_g_m3: 0.08,
                humidity_percent: 86.,
                temperature_c: 8.,
                sunlight: 0.3,
                lightning: 0.12,
                strikes_per_min: 120.,
                ionization: 0.06,
                ..Weather::default()
            },
            ..SceneSettings::default()
        };
        p.shared_agc = true;
        p.video_lowpass = true;
        p.sound_mode = if frame < 2 {
            SoundMode::Split
        } else {
            SoundMode::Intercarrier
        };
        p.damage = ReceiverDamage {
            agc_enabled: true,
            agc_response_ms: 115.,
            agc_overshoot: 0.36,
            agc_picture_sensitivity: 0.17,
            sync_enabled: true,
            horizontal_response_ms: 1.3,
            horizontal_dead_zone_us: 0.17,
            horizontal_jitter_us: 0.6,
            horizontal_oscillator_ppm: 36.,
            vertical_hold_hz: 0.019,
            vertical_capture_lines: 7.,
        };
    }
    if kind == "dropout" {
        p.tx.profile = Profile::Hot;
        if (1..=10).contains(&frame) {
            p.rf.signal_db = -80.;
            p.rf.carrier_to_noise_db = 4.;
        } else {
            p.front.tuning_offset_khz = 0.62;
        }
    }
    p
}
fn lock(l: Lock) -> &'static str {
    match l {
        Lock::Locked => "locked",
        Lock::Holding => "holding",
        Lock::Searching => "searching",
    }
}
fn main() -> Result<()> {
    let a = std::env::args().skip(1).collect::<Vec<_>>();
    if a.len() != 2 {
        return Err("unified-fixtures <workers> <directory>".into());
    }
    let e = Engine::new(a[0].parse()?)?;
    let out = Path::new(&a[1]);
    fs::create_dir_all(out)?;
    for (format, s) in [("pal", Standard::Pal), ("ntsc", Standard::Ntsc)] {
        for (kind, frames) in [("clean", 3), ("weather", 5), ("dropout", 13)] {
            let mut unified = Unified::new(s, 42);
            let image = s.color_bars();
            for n in 0..frames {
                let tag = format!("{format}-{kind}-{n}");
                let p = configure(s, kind, n);
                let pcm = if kind != "dropout" && n != 2 {
                    let start = audio_offset(s, n, PCM_RATE).unwrap();
                    let c = audio_count(s, n, PCM_RATE).unwrap() as u64;
                    Some(
                        (start..start + c)
                            .map(|i| {
                                if n == 1 {
                                    0.
                                } else {
                                    ((i % 79) as f32 - 39.) / 160.
                                }
                            })
                            .collect::<Vec<_>>(),
                    )
                } else {
                    None
                };
                let v = unified.process_rgb(&e, n, &image, pcm.as_deref(), p)?;
                let picture = &v.vision;
                save(
                    out,
                    &format!("{tag}.rgb"),
                    picture.rgb.iter().flatten().copied(),
                )?;
                let mut sound_db = -120.;
                if let Some(a) = v.audio {
                    sound_db = a.carrier_db;
                    save(out, &format!("{tag}.audio"), a.samples)?;
                }
                let id = v.identity;
                let events = v
                    .lightning
                    .iter()
                    .map(|x| x.token.to_string())
                    .collect::<Vec<_>>()
                    .join(",");
                println!("{tag} count={} start={} lock={} h={} v={} color={} lines={} color_lines={} tracked={} decimation={} stride={} agc={} target={} confidence={} error_hz={} sound_db={} front_db={} events={events}",
                    id.count,id.first_sample,lock(picture.lock),lock(picture.synchronization.horizontal),lock(picture.synchronization.vertical),
                    lock(picture.synchronization.color),picture.recovered_lines,picture.color_locked_lines,picture.carrier_tracked,
                    picture.carrier_estimation_decimation,picture.carrier_pll_stride,picture.agc_db,picture.agc_target_db,picture.sync_confidence,
                    picture.carrier_error_hz,sound_db,v.front_gain_db);
            }
        }
    }
    Ok(())
}

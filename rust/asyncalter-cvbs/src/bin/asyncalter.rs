// SPDX-License-Identifier: AGPL-3.0-only
use asyncalter_cvbs::{
    rf::unified::{Settings, Unified},
    ChannelSettings, DecoderSettings, EncoderDamage, Engine, Pixel, Standard,
};
use std::{
    env,
    error::Error,
    fs::{self, File},
    hint::black_box,
    io::{self, BufRead, BufReader, BufWriter, Read, Write},
    path::Path,
    time::{Duration, Instant},
};

type AnyResult<T> = Result<T, Box<dyn Error>>;
const USAGE:&str="asyncalter <encode|decode|roundtrip|unified> <pal|ntsc> <workers> <input.f32le> <output.f32le> [frame-start]\nasyncalter fixtures <workers> <directory>\nasyncalter bench <pal|ntsc> <workers> <frames> <clean|stress>";

fn standard(s: &str) -> AnyResult<Standard> {
    match s {
        "pal" => Ok(Standard::Pal),
        "ntsc" => Ok(Standard::Ntsc),
        _ => Err("standard must be pal or ntsc".into()),
    }
}
fn write_f32(w: &mut impl Write, samples: impl IntoIterator<Item = f32>) -> io::Result<()> {
    let mut bytes = Vec::with_capacity(64 * 1024);
    for x in samples {
        bytes.extend_from_slice(&x.to_le_bytes());
        if bytes.len() == 64 * 1024 {
            w.write_all(&bytes)?;
            bytes.clear();
        }
    }
    w.write_all(&bytes)
}
fn read_frame(r: &mut impl Read, bytes: &mut Vec<u8>, n: usize) -> io::Result<bool> {
    bytes.resize(n * 4, 0);
    loop {
        match r.read(&mut bytes[..1]) {
            Ok(0) => return Ok(false),
            Ok(_) => break,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        }
    }
    r.read_exact(&mut bytes[1..])?;
    Ok(true)
}
fn floats(c: &[u8]) -> impl Iterator<Item = f32> + '_ {
    c.chunks_exact(4)
        .map(|x| f32::from_le_bytes(x.try_into().unwrap()))
}
fn media(args: &[String]) -> AnyResult<()> {
    let mode = &args[0];
    let s = standard(&args[1])?;
    let engine = Engine::new(args[2].parse()?)?;
    let mut unified = (mode == "unified").then(|| Unified::new(s, 42));
    let input = Path::new(&args[3]);
    let output = Path::new(&args[4]);
    let mut frame: u64 = args.get(5).map(|x| x.parse()).transpose()?.unwrap_or(0);
    if s.sample_count(frame).is_none() {
        return Err("frame-start out of range".into());
    }

    // Write to a new temporary sibling and rename only if every frame succeeds.
    // This preserves input files and any existing output on malformed input.
    let canonical = fs::canonicalize(input)?;
    if fs::canonicalize(output).ok().as_ref() == Some(&canonical) || input == output {
        return Err("input and output must differ".into());
    }
    let name = output
        .file_name()
        .ok_or("missing output name")?
        .to_string_lossy();
    let temp_path = output.with_file_name(format!(".{name}.{}.partial", std::process::id()));
    let created = File::options()
        .write(true)
        .create_new(true)
        .open(&temp_path)?;
    let result = (|| -> AnyResult<()> {
        let mut r = BufReader::new(File::open(input)?);
        let mut w = BufWriter::new(created);
        let mut bytes = Vec::new();
        let mut total = 0;
        while !r.fill_buf()?.is_empty() {
            let signal_len = s.sample_count(frame).ok_or("frame number overflow")?;
            let n = if mode == "decode" {
                signal_len
            } else {
                Standard::WIDTH * s.height() * 3
            };
            if !read_frame(&mut r, &mut bytes, n)? {
                break;
            }
            if mode == "decode" {
                let signal = floats(&bytes).collect::<Vec<_>>();
                let out = engine.decode(s, frame, &signal, DecoderSettings::default(), None)?;
                write_f32(&mut w, out.rgb.into_iter().flatten())?;
            } else {
                let rgb: Vec<Pixel> = bytes
                    .chunks_exact(12)
                    .map(|c| {
                        let mut it = floats(c);
                        [it.next().unwrap(), it.next().unwrap(), it.next().unwrap()]
                    })
                    .collect();
                if let Some(state) = unified.as_mut() {
                    let out =
                        state.process_rgb(&engine, frame, &rgb, None, Settings::for_standard(s))?;
                    write_f32(&mut w, out.vision.rgb.into_iter().flatten())?;
                } else {
                    let y = engine.encode(s, frame, &rgb, EncoderDamage::default())?;
                    if mode == "encode" {
                        write_f32(&mut w, y)?;
                    } else {
                        let out = engine.decode(s, frame, &y, DecoderSettings::default(), None)?;
                        write_f32(&mut w, out.rgb.into_iter().flatten())?;
                    }
                }
            }
            total += 1;
            frame += 1;
        }
        if total == 0 {
            return Err("empty input".into());
        }
        w.flush()?;
        eprintln!("processed {total} frame(s)");
        Ok(())
    })();
    if result.is_ok() {
        if let Err(e) = fs::rename(&temp_path, output) {
            let _ = fs::remove_file(&temp_path);
            return Err(e.into());
        }
    } else {
        let _ = fs::remove_file(&temp_path);
    }
    result
}
fn texture(s: Standard) -> Vec<Pixel> {
    (0..Standard::WIDTH * s.height())
        .map(|i| {
            let (x, y) = (i % Standard::WIDTH, i / Standard::WIDTH);
            [
                ((5 * x + 3 * y) % 256) as f32 / 255.,
                ((2 * x + 7 * y) % 256) as f32 / 255.,
                ((13 * x + y) % 256) as f32 / 255.,
            ]
        })
        .collect()
}
fn params(stress: bool) -> (EncoderDamage, ChannelSettings, DecoderSettings) {
    if stress {
        (
            EncoderDamage {
                enabled: true,
                differential_gain: -0.13,
                differential_phase_degrees: 11.,
                burst_amplitude: 0.82,
                burst_phase_degrees: 7.,
                burst_drift_degrees: 2.,
                burst_drift_hz: 0.25,
            },
            ChannelSettings {
                noise: 0.002,
                gain: 0.97,
                bandwidth_mhz: 5.2,
                ghost_gain: 0.07,
                ghost_delay_microseconds: 1.25,
                seed: 91,
            },
            DecoderSettings {
                comb: true,
                pal_delay_line: true,
                comb_failure: 0.17,
                chroma_leakage: 0.06,
            },
        )
    } else {
        (
            EncoderDamage::default(),
            ChannelSettings::default(),
            DecoderSettings::default(),
        )
    }
}
fn fixtures(workers: usize, out: &Path) -> AnyResult<()> {
    let e = Engine::new(workers)?;
    fs::create_dir_all(out)?;
    for (tag, s) in [("pal", Standard::Pal), ("ntsc", Standard::Ntsc)] {
        let bars = s.color_bars();
        let texture = texture(s);
        for f in [0, 1, 29] {
            for stress in [false, true] {
                let (d, c, r) = params(stress);
                let name = format!("{tag}-{f}-{}", if stress { "stress" } else { "clean" });
                let signal = e.encode(s, f, if stress { &texture } else { &bars }, d)?;
                write_f32(
                    &mut File::create(out.join(format!("{name}.cvbs.f32le")))?,
                    signal.iter().copied(),
                )?;
                let rx = if stress {
                    e.channel(s, f, &signal, c)?
                } else {
                    signal
                };
                if stress {
                    write_f32(
                        &mut File::create(out.join(format!("{name}.rx.f32le")))?,
                        rx.iter().copied(),
                    )?;
                }
                let result = e.decode(s, f, &rx, r, None)?;
                write_f32(
                    &mut File::create(out.join(format!("{name}.rgb.f32le")))?,
                    result.rgb.into_iter().flatten(),
                )?;
                println!(
                    "{name} samples={} recovered={} locked={} burst={}",
                    rx.len(),
                    result.recovered_lines,
                    result.color_locked_lines,
                    result.mean_burst_amplitude
                );
            }
        }
    }
    Ok(())
}
fn bench(s: Standard, workers: usize, frames: usize, stress: bool) -> AnyResult<()> {
    if !(1..=100_000).contains(&frames) {
        return Err("invalid frame count".into());
    }
    let engine = Engine::new(workers)?;
    let image = if stress { texture(s) } else { s.color_bars() };
    let (d, c, r) = params(stress);
    let (mut total, mut enc, mut channel, mut dec) =
        (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    let mut hash = 0_u64;
    for n in 0..frames + 8 {
        let begin = Instant::now();
        let cvbs = engine.encode(s, n as u64, &image, d)?;
        let encoded = begin.elapsed();
        let begin_c = Instant::now();
        let cvbs = if stress {
            engine.channel(s, n as u64, &cvbs, c)?
        } else {
            cvbs
        };
        let applied = begin_c.elapsed();
        let begin_d = Instant::now();
        let rgb = engine.decode(s, n as u64, &cvbs, r, None)?;
        let decoded = begin_d.elapsed();
        let elapsed = begin.elapsed();
        if n >= 8 {
            total.push(elapsed);
            enc.push(encoded);
            channel.push(applied);
            dec.push(decoded);
            hash =
                hash.rotate_left(7) ^ u64::from(rgb.rgb[(n * 17) % rgb.rgb.len()][n % 3].to_bits());
        }
        black_box(&rgb);
    }
    let budget = Duration::from_secs_f64(s.frame_duration());
    let over = total.iter().filter(|&&x| x > budget).count();
    let seconds = total.iter().copied().sum::<Duration>().as_secs_f64();
    println!("mode={s:?} profile={} workers={workers} frames={frames} fps={:.2} above_budget={over}/{frames} digest={hash:016x}",
             if stress {"stress"} else {"clean"},frames as f64/seconds);
    for (name, v) in [
        ("total", total),
        ("encode", enc),
        ("channel", channel),
        ("decode", dec),
    ] {
        let mut v = v;
        v.sort_unstable();
        let [a, b, c] =
            [50, 95, 99].map(|p| v[(frames * p).div_ceil(100) - 1].as_secs_f64() * 1000.);
        println!("{name}_ms p50={a:.3} p95={b:.3} p99={c:.3}");
    }
    Ok(())
}
fn run(a: &[String]) -> AnyResult<()> {
    match a.first().map(String::as_str) {
        Some("encode" | "decode" | "roundtrip" | "unified") if (5..=6).contains(&a.len()) => {
            media(a)
        }
        Some("fixtures") if a.len() == 3 => fixtures(a[1].parse()?, Path::new(&a[2])),
        Some("bench") if a.len() == 5 => bench(
            standard(&a[1])?,
            a[2].parse()?,
            a[3].parse()?,
            match a[4].as_str() {
                "clean" => false,
                "stress" => true,
                _ => return Err("profile must be clean or stress".into()),
            },
        ),
        None | Some("-h" | "--help") => {
            println!("{USAGE}");
            Ok(())
        }
        _ => Err(USAGE.into()),
    }
}
fn main() {
    if let Err(e) = run(&env::args().skip(1).collect::<Vec<_>>()) {
        eprintln!("error: {e}");
        std::process::exit(2);
    }
}

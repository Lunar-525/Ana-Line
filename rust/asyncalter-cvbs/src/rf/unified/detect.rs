// SPDX-License-Identifier: AGPL-3.0-only
//! Vision detection and raster recovery from Ana-Line's TerrestrialReceiver.
use super::*;
use crate::rf::{
    complex_kernel, finite, in_range, map_indices, sound_carrier, taper, video_bw, Fir, PI, STEP,
    TAU,
};
use crate::{Pixel, SignedTiming};

#[derive(Debug, Clone, Copy)]
pub struct ReceiverDamage {
    pub agc_enabled: bool,
    pub agc_response_ms: f32,
    pub agc_overshoot: f32,
    pub agc_picture_sensitivity: f32,
    pub sync_enabled: bool,
    pub horizontal_response_ms: f32,
    pub horizontal_dead_zone_us: f32,
    pub horizontal_jitter_us: f32,
    pub horizontal_oscillator_ppm: f32,
    pub vertical_hold_hz: f32,
    pub vertical_capture_lines: f32,
}
impl Default for ReceiverDamage {
    fn default() -> Self {
        Self {
            agc_enabled: false,
            agc_response_ms: 250.,
            agc_overshoot: 0.,
            agc_picture_sensitivity: 0.,
            sync_enabled: false,
            horizontal_response_ms: 1.,
            horizontal_dead_zone_us: 0.,
            horizontal_jitter_us: 0.,
            horizontal_oscillator_ppm: 0.,
            vertical_hold_hz: 0.,
            vertical_capture_lines: 8.,
        }
    }
}
impl ReceiverDamage {
    pub(super) fn valid(self) -> bool {
        [
            (self.agc_response_ms, 10., 1000.),
            (self.agc_overshoot, 0., 1.),
            (self.agc_picture_sensitivity, 0., 1.),
            (self.horizontal_response_ms, 0.05, 50.),
            (self.horizontal_dead_zone_us, 0., 5.),
            (self.horizontal_jitter_us, 0., 8.),
            (self.horizontal_oscillator_ppm, -500., 500.),
            (self.vertical_hold_hz, -2., 2.),
            (self.vertical_capture_lines, 0., 40.),
        ]
        .into_iter()
        .all(|(x, l, h)| in_range(x, l, h))
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Lock {
    Searching,
    Holding,
    Locked,
}
#[derive(Debug, Clone, Copy)]
pub struct Synchronization {
    pub horizontal: Lock,
    pub vertical: Lock,
    pub color: Lock,
}
fn sync_state(locked: bool, miss: &mut Option<u8>) -> Lock {
    if locked {
        *miss = Some(0);
        return Lock::Locked;
    }
    let Some(n) = *miss else {
        return Lock::Searching;
    };
    *miss = Some((n + 1).min(4));
    if n < 3 {
        Lock::Holding
    } else {
        Lock::Searching
    }
}

#[derive(Clone, Default)]
struct Agc {
    position: Option<f64>,
    velocity: f64,
}
impl Agc {
    fn step(&mut self, target: f32, seconds: f64, response: f32, overshoot: f32) -> f32 {
        let goal = f64::from(target.clamp(0.05, 10_000.)).ln();
        let Some(pos) = self.position else {
            self.position = Some(goal);
            return goal.exp() as f32;
        };
        let omega = 4. / (f64::from(response) * 0.001);
        let damping = 1. - 0.85 * f64::from(overshoot);
        let x = pos - goal;
        let decay = (-damping * omega * seconds).exp();
        let vel = self.velocity;
        let (a, b) = if damping > 0.9999 {
            let b = vel + omega * x;
            (
                decay * (x + b * seconds),
                decay * (vel - omega * b * seconds),
            )
        } else {
            let wd = omega * (1. - damping * damping).sqrt();
            let (c, s) = ((wd * seconds).cos(), (wd * seconds).sin());
            (
                decay * (x * c + (vel + damping * omega * x) * s / wd),
                decay * (vel * c - (damping * omega * vel + omega * omega * x) * s / wd),
            )
        };
        let position = (goal + a).clamp(0.05_f64.ln(), 10_000_f64.ln());
        self.position = Some(position);
        self.velocity = b;
        position.exp() as f32
    }
}

#[derive(Clone, Default)]
struct Raster {
    h: f64,
    v: f64,
    rng: Option<u64>,
}
#[derive(Clone)]
struct RasterInput {
    origin: f64,
    period: f64,
    edges: Vec<i64>,
    h_detected: bool,
    v_detected: bool,
}
impl Raster {
    fn apply(
        &mut self,
        s: Standard,
        p: ReceiverDamage,
        seed: u64,
        mut t: RasterInput,
    ) -> (RasterInput, bool, bool, bool) {
        if !p.sync_enabled {
            *self = Self::default();
            return (t, true, true, false);
        }
        let mut rng = self.rng.unwrap_or(seed ^ 0x504c4c);
        let rate = s.sample_rate();
        let field = t.period * s.lines() as f64 / 2.;
        self.v += f64::from(p.vertical_hold_hz) * s.frame_duration() * field;
        self.v = (self.v + field / 2.).rem_euclid(field) - field / 2.;
        let vl = t.v_detected && self.v.abs() <= f64::from(p.vertical_capture_lines) * t.period;
        if vl {
            self.v *= (-s.frame_duration() / 0.1).exp();
        }
        let alpha = 1. - (-s.line_duration() / (f64::from(p.horizontal_response_ms) * 0.001)).exp();
        let dz = f64::from(p.horizontal_dead_zone_us) * 1e-6 * rate;
        let drift = t.period * f64::from(p.horizontal_oscillator_ppm) * 1e-6;
        let jitter = f64::from(p.horizontal_jitter_us) * 1e-6 * rate;
        let (mut maximum, mut prior) = (0_f64, 0_i64);
        for e in &mut t.edges {
            let elapsed = ((*e - prior) as f64 / t.period).max(1.);
            prior = *e;
            rng = rng.wrapping_add(STEP);
            let noise = 2. * f64::from(crate::rf::uniform(rng)) - 1.;
            self.h += drift * elapsed + jitter * noise * 0.2 * elapsed.sqrt();
            if t.h_detected && self.h.abs() > dz {
                self.h *= 1. - alpha;
            }
            self.h = self.h.clamp(-0.1 * t.period, 0.1 * t.period);
            maximum = maximum.max(self.h.abs());
            *e += self.h.round() as i64;
        }
        self.rng = Some(rng);
        t.origin += self.v;
        (t, maximum < rate * 2e-6, vl, self.v.abs() > 0.001)
    }
}

#[derive(Clone)]
pub(super) struct Detector {
    standard: Standard,
    carrier: [Fir; 2],
    sync: Fir,
    notch: SoundNotch,
    video_lpf: Option<Fir>,
    phase: f64,
    tracked: bool,
    since_lock: usize,
    gain: f32,
    gain_acquired: bool,
    agc: Agc,
    raster: Raster,
    picture_reference: Option<f32>,
    clamp: Option<[f32; 2]>,
    origin: Option<f64>,
    period: f64,
    hold: usize,
    h_miss: Option<u8>,
    v_miss: Option<u8>,
    c_miss: Option<u8>,
    r_miss: Option<u8>,
}
#[derive(Debug)]
pub struct VisionResult {
    pub rgb: Vec<Pixel>,
    pub lock: Lock,
    pub synchronization: Synchronization,
    pub recovered_lines: usize,
    pub color_locked_lines: usize,
    pub agc_db: f32,
    pub agc_target_db: f32,
    pub sync_confidence: f32,
    pub carrier_error_hz: f64,
    pub carrier_tracked: bool,
    pub carrier_estimation_decimation: usize,
    pub carrier_pll_stride: usize,
    pub raster_origin: f64,
    pub raster_period: f64,
}
impl Detector {
    pub(super) fn new(s: Standard) -> Self {
        let rate = s.sample_rate();
        let (carrier, _) = complex_kernel(rate, 24, true, |_| 0., |f| taper(f, 250_000., 200_000.));
        let (sync, _) = complex_kernel(rate, 12, true, |_| 0., |f| taper(f, 700_000., 400_000.));
        Self {
            standard: s,
            carrier: [Fir::new(carrier.clone()), Fir::new(carrier)],
            sync: Fir::new(sync),
            notch: SoundNotch::new(sound_carrier(s), rate).expect("valid television rate"),
            video_lpf: None,
            phase: 0.,
            tracked: false,
            since_lock: 0,
            gain: 1.,
            gain_acquired: false,
            agc: Agc::default(),
            raster: Raster::default(),
            picture_reference: None,
            clamp: None,
            origin: None,
            period: s.line_samples(),
            hold: 0,
            h_miss: None,
            v_miss: None,
            c_miss: None,
            r_miss: None,
        }
    }
    pub(super) fn gain(&self) -> f32 {
        self.gain
    }
    pub(super) fn detect(
        &mut self,
        e: &Engine,
        front: &FrontOutput,
        p: Settings,
    ) -> Result<(VisionResult, Option<Vec<f32>>), Error> {
        let s = self.standard;
        let rate = front.sample_rate;
        let n = front.iq.0.len();
        let re = &front.iq.0;
        let im = &front.iq.1;
        let entry = self.tracked || self.since_lock >= 8;
        let cut = if entry {
            match p.tx.profile {
                Profile::Full => 1,
                Profile::Mobile => 8,
                Profile::Hot => 16,
            }
        } else {
            1
        };
        let stride = if entry && p.accelerated && p.tx.profile != Profile::Full {
            2
        } else {
            1
        };
        let acquire = 2048.min(n / 4);
        let (a, b) = if cut == 1 {
            (
                self.carrier[0].run(re, Some(e)),
                self.carrier[1].run(im, Some(e)),
            )
        } else {
            (
                self.carrier[0].decimate(re, cut, 0, e),
                self.carrier[1].decimate(im, cut, 0, e),
            )
        };
        let m = a.len();
        let begin = (acquire / cut).max(1).min(m / 4);
        let unwrap = |x: f64| {
            if x > PI {
                x - TAU
            } else if x < -PI {
                x + TAU
            } else {
                x
            }
        };
        let angle = |i: usize| {
            if p.accelerated {
                f64::from(b[i].atan2(a[i]))
            } else {
                f64::from(b[i]).atan2(f64::from(a[i]))
            }
        };
        let (mut winding, mut power, mut prev) = (0., 0., angle(begin));
        for k in begin + 1..m {
            let phase = angle(k);
            winding += unwrap(phase - prev);
            prev = phase;
            power += f64::from(a[k] * a[k] + b[k] * b[k]);
        }
        let measured = winding * (rate / cut as f64) / (TAU * (m - begin - 1).max(1) as f64);
        let captured = power / m as f64 > 1e-10 && measured.abs() < 150_000.;
        let freq = if p.automatic_fine_tuning && captured {
            measured
        } else {
            0.
        };
        let omega = TAU * freq / rate;
        let loop_gain = TAU * 800. / rate;
        let mut correction_sum = 0.;
        let mut demod = if p.accelerated {
            let mut theta = self.phase;
            let mut correction = 0.;
            let mut phases = Vec::with_capacity(n);
            let feedback = map_indices(e, n.div_ceil(stride), |k| {
                im[k * stride].atan2(re[k * stride])
            });
            for k in 0..n {
                phases.push(theta as f32);
                if k % stride == 0 {
                    let error = if re[k] == 0. && im[k] == 0. {
                        0.
                    } else {
                        unwrap(f64::from(feedback[k / stride]) - theta).clamp(-0.2, 0.2)
                    };
                    correction = loop_gain * error;
                    if k > acquire {
                        correction_sum += correction * stride as f64;
                    }
                }
                theta = unwrap(theta + omega + correction);
            }
            self.phase = theta;
            map_indices(e, n, |k| re[k] * phases[k].cos() + im[k] * phases[k].sin())
        } else {
            let (mut x, mut y) = (self.phase.cos(), self.phase.sin());
            let (c, s) = (omega.cos(), omega.sin());
            let mut out = Vec::with_capacity(n);
            for k in 0..n {
                let (a, b) = (
                    re[k] * x as f32 + im[k] * y as f32,
                    im[k] * x as f32 - re[k] * y as f32,
                );
                out.push(a);
                let correction = loop_gain * f64::from(b).atan2(f64::from(a)).clamp(-0.2, 0.2);
                let (u, v) = (x * c - y * s, x * s + y * c);
                let z = 1. - correction * correction / 2.;
                (x, y) = (u * z - v * correction, u * correction + v * z);
                if k > acquire {
                    correction_sum += correction;
                }
                if k & 1023 == 0 {
                    let norm = x.hypot(y);
                    x /= norm;
                    y /= norm;
                }
            }
            self.phase = y.atan2(x);
            out
        };
        let pre_notch = (p.sound_mode == SoundMode::Intercarrier).then(|| demod.clone());
        if p.sound_notch {
            demod = self.notch.process(&demod);
        }
        if p.video_lowpass {
            let f = self.video_lpf.get_or_insert_with(|| {
                let (k, _) = complex_kernel(
                    rate,
                    24,
                    true,
                    |_| 0.,
                    |f| taper(f, video_bw(s) + 0.6e6, 0.6e6),
                );
                Fir::new(k)
            });
            demod = f.run(&demod, Some(e));
        }
        if !finite(&demod) {
            return Err(Error::InvalidSignal);
        }
        let mut probes: Vec<_> = demod.iter().skip(128).step_by(97).copied().collect();
        probes.sort_unstable_by(f32::total_cmp);
        let tip = probes[((probes.len() as f64 * 0.96) as usize).min(probes.len() - 1)].max(1e-5);
        let target_db;
        let damage = p.damage;
        if p.automatic_gain {
            let target = (1. / tip).clamp(0.05, 10_000.);
            target_db = 20. * target.log10();
            if damage.agc_enabled {
                let sum: f32 = demod.iter().sum();
                let average = (sum / n as f32 / tip).max(0.01);
                let reference = *self.picture_reference.get_or_insert(average);
                self.gain = self.agc.step(
                    target * (reference / average).powf(damage.agc_picture_sensitivity),
                    s.frame_duration(),
                    damage.agc_response_ms,
                    damage.agc_overshoot,
                );
            } else {
                self.reset_agc();
                self.gain = if self.gain_acquired {
                    0.8 * target + 0.2 * self.gain
                } else {
                    target
                };
            }
            self.gain_acquired = true;
        } else {
            target_db = p.manual_gain_db;
            self.gain = 10_f32.powf(target_db / 20.);
            self.reset_agc();
        }
        let gain = if p.shared_agc { 1. } else { self.gain };
        let mut voltage: Vec<f32> = if p.accelerated {
            let scale = -gain / 0.875;
            let offset = 0.7375 / 0.875;
            demod.iter().map(|x| x * scale + offset).collect()
        } else {
            demod.iter().map(|x| (0.7375 - x * gain) / 0.875).collect()
        };
        let smooth = self.sync.run(&voltage, Some(e));
        let (mut edges, mut broad, mut start) = (Vec::<i64>::new(), Vec::<i64>::new(), None);
        for (i, &x) in smooth.iter().enumerate() {
            if start.is_none() && x < -0.17 {
                start = Some(i);
            }
            if let Some(a) = start.filter(|_| x > -0.10) {
                let width = (i - a) as f64 / rate;
                let edge = a.saturating_sub(12) as i64;
                if (3.0e-6..=6.8e-6).contains(&width) {
                    edges.push(edge);
                }
                if (19e-6..=31e-6).contains(&width) {
                    broad.push(edge);
                }
                start = None;
            }
        }
        let half = s.line_samples() / 2.;
        let tolerance = rate * 0.8e-6;
        let vertical = broad
            .windows(3)
            .find(|w| {
                ((w[1] - w[0]) as f64 - half).abs() < tolerance
                    && ((w[2] - w[1]) as f64 - half).abs() < tolerance
            })
            .map(|w| w[0]);
        let mut intervals: Vec<_> = edges
            .windows(2)
            .map(|w| (w[1] - w[0]) as f64)
            .filter(|x| (x - s.line_samples()).abs() < tolerance)
            .collect();
        intervals.sort_unstable_by(f64::total_cmp);
        if intervals.len() > s.height() / 2 {
            let center = intervals[intervals.len() / 2];
            let (mut sum, mut len) = (0., 0);
            for x in &intervals {
                if (x - center).abs() <= 1.5 {
                    sum += x;
                    len += 1;
                }
            }
            self.period = 0.5 * self.period + 0.5 * sum / len as f64;
        }
        let origin = vertical.map(|v| v as f64 - s.eq() as f64 * self.period / 2.);
        let mut confidence = 0.;
        if let Some(origin) = origin.filter(|_| !edges.is_empty()) {
            let mut matches = 0;
            let mut cursor = 0;
            for field in 0..2 {
                for row in (field..s.height()).step_by(2) {
                    let wanted = origin + s.active_line(row) * self.period;
                    while cursor + 1 < edges.len()
                        && (edges[cursor + 1] as f64 - wanted).abs()
                            < (edges[cursor] as f64 - wanted).abs()
                    {
                        cursor += 1;
                    }
                    if (edges[cursor] as f64 - wanted).abs() < rate * 1e-6 {
                        matches += 1;
                    }
                }
            }
            confidence = matches as f32 / s.height() as f32;
        }
        let ready = captured && (p.automatic_fine_tuning || measured.abs() < 1500.);
        let good = ready && confidence > 0.65;
        self.tracked = good;
        self.since_lock = if good {
            0
        } else {
            (self.since_lock + 1).min(1_000_000)
        };
        let mut lock = if good {
            self.origin = origin;
            self.hold = 0;
            Lock::Locked
        } else {
            let earlier = self.hold;
            self.hold = self.hold.saturating_add(1);
            if self.origin.is_some() && earlier < 3 {
                Lock::Holding
            } else {
                Lock::Searching
            }
        };
        let raster_origin = self.origin.unwrap_or(0.);
        if good {
            let (mut porch, mut sync) = (Vec::new(), Vec::new());
            for &edge in &edges {
                let a = edge + (rate * 2e-6) as i64;
                let b = edge + (rate * (s.active_start() - 0.3e-6)) as i64;
                if a >= 0 && b < n as i64 {
                    sync.push(voltage[a as usize]);
                    porch.push(voltage[b as usize]);
                }
            }
            if !porch.is_empty() {
                porch.sort_unstable_by(f32::total_cmp);
                sync.sort_unstable_by(f32::total_cmp);
                let black = porch[porch.len() / 2];
                let bottom = sync[sync.len() / 2];
                let scale = (0.3 / (black - bottom).max(0.02)).clamp(0.2, 3.);
                let mut clamp = [black, scale];
                if damage.agc_enabled && p.automatic_gain {
                    if let Some(old) = self.clamp {
                        let alpha = (1.
                            - (-s.frame_duration() / (f64::from(damage.agc_response_ms) * 0.001))
                                .exp()) as f32;
                        for k in 0..2 {
                            clamp[k] = old[k] + (clamp[k] - old[k]) * alpha;
                        }
                    }
                    self.clamp = Some(clamp);
                }
                let [x, y] = clamp;
                if p.accelerated {
                    let offset = -x * y;
                    for v in &mut voltage {
                        *v = *v * y + offset;
                    }
                } else {
                    for v in &mut voltage {
                        *v = (*v - x) * y;
                    }
                }
            }
        }
        let h_detected = ready && intervals.len() > s.height() * 65 / 100;
        let v_detected = ready && vertical.is_some();
        if !good {
            edges = (0..s.height())
                .map(|row| (raster_origin + s.active_line(row) * self.period).round() as i64)
                .collect();
            edges.sort_unstable();
        }
        let input = RasterInput {
            origin: raster_origin,
            period: self.period,
            edges,
            h_detected,
            v_detected,
        };
        let (t, h_l, v_l, wrap) = self.raster.apply(s, damage, p.seed, input);
        if damage.sync_enabled {
            let circuit = sync_state(good && h_l && v_l, &mut self.r_miss);
            if good {
                lock = circuit;
            }
        } else {
            self.r_miss = None;
        }
        let timing = SignedTiming {
            origin: t.origin,
            samples_per_line: t.period,
            edges: &t.edges,
            wrap_frame: wrap,
        };
        let mut decoded =
            e.decode_signed(s, front.identity.frame, &voltage, p.decoder, Some(timing))?;
        if s == Standard::Ntsc {
            for rgb in &mut decoded.rgb {
                for x in rgb {
                    *x = ((*x - 0.075) / 0.925).max(0.);
                }
            }
        }
        let synchronization = Synchronization {
            horizontal: sync_state(h_detected && h_l, &mut self.h_miss),
            vertical: sync_state(v_detected && v_l, &mut self.v_miss),
            color: sync_state(
                h_detected && decoded.color_locked_lines > s.height() * 65 / 100,
                &mut self.c_miss,
            ),
        };
        Ok((
            VisionResult {
                rgb: decoded.rgb,
                lock,
                synchronization,
                recovered_lines: if good { decoded.recovered_lines } else { 0 },
                color_locked_lines: if good { decoded.color_locked_lines } else { 0 },
                agc_db: 20. * self.gain.log10(),
                agc_target_db: target_db,
                sync_confidence: confidence,
                carrier_error_hz: measured
                    - freq
                    - correction_sum * rate / (TAU * (n - acquire - 1) as f64),
                carrier_tracked: good,
                carrier_estimation_decimation: cut,
                carrier_pll_stride: stride,
                raster_origin: t.origin,
                raster_period: t.period,
            },
            pre_notch,
        ))
    }
    fn reset_agc(&mut self) {
        self.agc = Agc::default();
        self.picture_reference = None;
        self.clamp = None;
    }
}

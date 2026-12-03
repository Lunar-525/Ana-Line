// SPDX-License-Identifier: AGPL-3.0-only
//! PAL/NTSC baseband CVBS port of Ana-Line's TVEngine and TVStandard.
//! Derived from Lunar-525/Ana-Line, commit 28ba89adf17d7ead6d98fda44594e495918bbd76.
//! Rust translation and parallel implementation added 2026-12-03.
use rayon::{prelude::*, ThreadPool, ThreadPoolBuilder};
use std::f64::consts::PI;
use std::fmt;

mod ffi;
pub mod rf;

pub type Pixel = [f32; 3];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Standard {
    Pal,
    Ntsc,
}

impl Standard {
    pub const WIDTH: usize = 720;
    pub fn height(self) -> usize {
        if self == Self::Pal {
            576
        } else {
            480
        }
    }
    pub fn lines(self) -> usize {
        if self == Self::Pal {
            625
        } else {
            525
        }
    }
    fn fsc(self) -> f64 {
        if self == Self::Pal {
            4_433_618.75
        } else {
            3_579_545.4545454546
        }
    }
    pub fn sample_rate(self) -> f64 {
        4.0 * self.fsc()
    }
    fn line_duration(self) -> f64 {
        if self == Self::Pal {
            64e-6
        } else {
            227.5 / self.fsc()
        }
    }
    pub fn frame_duration(self) -> f64 {
        self.line_duration() * self.lines() as f64
    }
    fn line_samples(self) -> f64 {
        self.sample_rate() * self.line_duration()
    }
    fn active_start(self) -> f64 {
        if self == Self::Pal {
            10.5e-6
        } else {
            9.4e-6
        }
    }
    fn active_duration(self) -> f64 {
        if self == Self::Pal {
            52e-6
        } else {
            52.66e-6
        }
    }
    fn burst_duration(self) -> f64 {
        if self == Self::Pal {
            10.0 / self.fsc()
        } else {
            9.0 / self.fsc()
        }
    }
    fn eq(self) -> usize {
        if self == Self::Pal {
            5
        } else {
            6
        }
    }
    fn active_line(self, row: usize) -> f64 {
        let first = if self == Self::Pal { 22 } else { 20 };
        (first + row / 2) as f64
            + if row % 2 == 0 {
                0.0
            } else {
                self.lines() as f64 / 2.0
            }
    }
    fn sign(self, line: f64, frame: u64) -> f32 {
        if (frame * self.lines() as u64 + line.floor() as u64) % 2 == 0 {
            1.0
        } else {
            -1.0
        }
    }
    pub fn sample_offset(self, frame: u64) -> Option<u64> {
        (frame <= 1_000_000_000)
            .then(|| (frame as f64 * self.frame_duration() * self.sample_rate()).floor() as u64)
    }
    pub fn sample_count(self, frame: u64) -> Option<usize> {
        Some((self.sample_offset(frame.checked_add(1)?)? - self.sample_offset(frame)?) as usize)
    }
    pub fn color_bars(self) -> Vec<Pixel> {
        let colors = [
            [1., 1., 1.],
            [1., 1., 0.],
            [0., 1., 1.],
            [0., 1., 0.],
            [1., 0., 1.],
            [1., 0., 0.],
            [0., 0., 1.],
            [0., 0., 0.],
        ];
        (0..Self::WIDTH * self.height())
            .map(|i| colors[(i % Self::WIDTH) * 8 / Self::WIDTH].map(|x| x * 0.75))
            .collect()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    InvalidFrame,
    InvalidSignal,
    InvalidSettings,
    SyncLost,
    ThreadPool,
    OutOfOrderFrame,
    InjectedFault,
}
impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::InvalidFrame => "invalid RGB frame",
            Self::InvalidSignal => "invalid or incomplete CVBS frame",
            Self::InvalidSettings => "invalid TV settings",
            Self::SyncLost => "unable to recover sync",
            Self::ThreadPool => "unable to create DSP thread pool",
            Self::OutOfOrderFrame => "frame repeated or rewound",
            Self::InjectedFault => "injected frame fault",
        })
    }
}
impl std::error::Error for Error {}

#[derive(Debug, Clone, Copy)]
pub struct EncoderDamage {
    pub enabled: bool,
    pub differential_gain: f32,
    pub differential_phase_degrees: f32,
    pub burst_amplitude: f32,
    pub burst_phase_degrees: f32,
    pub burst_drift_degrees: f32,
    pub burst_drift_hz: f32,
}
impl Default for EncoderDamage {
    fn default() -> Self {
        Self {
            enabled: false,
            differential_gain: 0.,
            differential_phase_degrees: 0.,
            burst_amplitude: 1.,
            burst_phase_degrees: 0.,
            burst_drift_degrees: 0.,
            burst_drift_hz: 0.25,
        }
    }
}
impl EncoderDamage {
    fn valid(self) -> bool {
        [
            (-1., 1., self.differential_gain),
            (-90., 90., self.differential_phase_degrees),
            (0., 2., self.burst_amplitude),
            (-180., 180., self.burst_phase_degrees),
            (0., 90., self.burst_drift_degrees),
            (0., 3., self.burst_drift_hz),
        ]
        .iter()
        .all(|&(lo, hi, x)| (lo..=hi).contains(&x))
    }
}

#[derive(Debug, Clone, Copy)]
pub struct DecoderSettings {
    pub comb: bool,
    pub pal_delay_line: bool,
    pub comb_failure: f32,
    pub chroma_leakage: f32,
}
impl Default for DecoderSettings {
    fn default() -> Self {
        Self {
            comb: false,
            pal_delay_line: true,
            comb_failure: 0.,
            chroma_leakage: 0.,
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct ChannelSettings {
    pub noise: f32,
    pub gain: f32,
    pub bandwidth_mhz: f32,
    pub ghost_gain: f32,
    pub ghost_delay_microseconds: f32,
    pub seed: u64,
}
impl Default for ChannelSettings {
    fn default() -> Self {
        Self {
            noise: 0.,
            gain: 1.,
            bandwidth_mhz: 6.,
            ghost_gain: 0.,
            ghost_delay_microseconds: 2.,
            seed: 42,
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct SyncTiming<'a> {
    pub origin: f64,
    pub samples_per_line: f64,
    pub edges: &'a [usize],
    pub wrap_frame: bool,
}

#[derive(Clone, Copy)]
pub(crate) struct SignedTiming<'a> {
    pub origin: f64,
    pub samples_per_line: f64,
    pub edges: &'a [i64],
    pub wrap_frame: bool,
}

#[derive(Debug)]
pub struct Decoded {
    pub rgb: Vec<Pixel>,
    pub recovered_lines: usize,
    pub color_locked_lines: usize,
    pub mean_burst_amplitude: f32,
}

const WIDTH: usize = Standard::WIDTH;
const SYNC: f64 = 4.7e-6;
const BURST: f64 = 5.6e-6;

fn kernel(cutoff: f64, rate: f64, radius: usize) -> Vec<f32> {
    let fc = (cutoff / rate).min(0.49);
    let r = radius as i32;
    let mut k: Vec<f32> = (-r..=r)
        .map(|i| {
            let x = i as f64;
            let sinc = if i == 0 {
                2. * fc
            } else {
                (2. * PI * fc * x).sin() / (PI * x)
            };
            (sinc * (0.54 + 0.46 * (PI * x / radius as f64).cos())) as f32
        })
        .collect();
    let sum: f32 = k.iter().sum();
    for x in &mut k {
        *x /= sum;
    }
    k
}

#[derive(Default)]
struct Scratch {
    y: Vec<f32>,
    u: Vec<f32>,
    v: Vec<f32>,
    fy: Vec<f32>,
    fu: Vec<f32>,
    fv: Vec<f32>,
}
impl Scratch {
    fn resize(&mut self, n: usize) {
        self.y.resize(n, 0.);
        self.u.resize(n, 0.);
        self.v.resize(n, 0.);
    }
}

// Interior windows have no per-tap bounds or clamping branches. Accumulate in
// source order, with no fast-math or fused multiply-add.
fn filter_inner(input: &[f32], k: &[f32], out: &mut [f32]) {
    // Lay out 8 independent outputs across lanes. LLVM can vectorize across
    // these lanes while every output retains exactly the Swift tap order.
    const LANES: usize = 8;
    #[cfg(not(feature = "scalar-fir"))]
    let n_full = out.len() / LANES * LANES;
    #[cfg(feature = "scalar-fir")]
    let n_full = 0;
    for (block, chunk) in out[..n_full].chunks_exact_mut(LANES).enumerate() {
        let base = block * LANES;
        let mut acc = [0.0; LANES];
        for (&weight, window) in k.iter().zip(input[base..].windows(LANES)) {
            let window: &[f32; LANES] = window.try_into().unwrap();
            for i in 0..LANES {
                acc[i] += window[i] * weight;
            }
        }
        chunk.copy_from_slice(&acc);
    }
    for (x, window) in out[n_full..]
        .iter_mut()
        .zip(input[n_full..].windows(k.len()))
    {
        *x = window.iter().zip(k).fold(0., |a, (&v, &w)| a + v * w);
    }
}

fn filter(input: &[f32], k: &[f32], output: &mut Vec<f32>) {
    filter_on(input, k, output, None)
}
fn filter_on(input: &[f32], k: &[f32], output: &mut Vec<f32>, pool: Option<&ThreadPool>) {
    output.resize(input.len(), 0.);
    let r = k.len() / 2;
    if input.is_empty() {
        return;
    }
    let edge = |i: usize| {
        k.iter().enumerate().fold(0., |acc, (j, &w)| {
            acc + input[(i + j).saturating_sub(r).min(input.len() - 1)] * w
        })
    };
    if input.len() < k.len() {
        for (i, x) in output.iter_mut().enumerate() {
            *x = edge(i);
        }
        return;
    }
    let mid_end = input.len() - r;
    for (i, x) in output[..r].iter_mut().enumerate() {
        *x = edge(i);
    }
    let interior = &mut output[r..mid_end];
    const CHUNK: usize = 8192;
    if let Some(pool) = pool.filter(|_| interior.len() >= CHUNK * 4) {
        pool.install(|| {
            interior
                .par_chunks_mut(CHUNK)
                .enumerate()
                .for_each(|(i, dst)| {
                    let start = i * CHUNK;
                    filter_inner(&input[start..start + dst.len() + k.len() - 1], k, dst);
                });
        });
    } else {
        filter_inner(input, k, interior);
    }
    for (i, x) in output[mid_end..].iter_mut().enumerate() {
        *x = edge(mid_end + i);
    }
}

#[inline]
fn carrier(i: u64) -> (f32, f32) {
    match i & 3 {
        0 => (1., 0.),
        1 => (0., 1.),
        2 => (-1., 0.),
        _ => (0., -1.),
    }
}
fn components(rgb: Pixel, pal: bool) -> Pixel {
    let [r, g, b] = rgb.map(|x| x.clamp(0., 1.));
    let y = 0.299 * r + 0.587 * g + 0.114 * b;
    if pal {
        [y, 0.492 * (b - y), 0.877 * (r - y)]
    } else {
        [
            y,
            0.596 * r - 0.274 * g - 0.322 * b,
            0.211 * r - 0.523 * g + 0.312 * b,
        ]
    }
}
fn interp(i: usize, source: usize, dest: usize) -> (usize, usize, f32) {
    let p = (i as f64 + 0.5) * source as f64 / dest as f64 - 0.5;
    let j = (p.floor() as usize).min(source - 1);
    (j, (j + 1).min(source - 1), (p - j as f64).max(0.) as f32)
}
fn finite(samples: &[f32]) -> bool {
    samples.iter().all(|x| x.is_finite())
}

struct Kernels {
    y: Vec<f32>,
    u: Vec<f32>,
    v: Vec<f32>,
}
impl Kernels {
    fn new(s: Standard, decoder: bool) -> Self {
        let (y, u, v) = if s == Standard::Pal {
            (5e6, 1.3e6, 1.3e6)
        } else {
            (4.2e6, 1.5e6, 0.5e6)
        };
        Self {
            y: kernel(y, s.sample_rate(), if decoder { 8 } else { 16 }),
            u: kernel(u, s.sample_rate(), 16),
            v: kernel(v, s.sample_rate(), 16),
        }
    }
}

/// A persistent pool and cached kernels. Do not create a new Engine per frame.
/// Encode and decode have no hidden temporal state; a receiver supplies sync
/// timing explicitly if its own PLL is active.
pub struct Engine {
    pool: Option<ThreadPool>,
    enc: [Kernels; 2],
    dec: [Kernels; 2],
    encode_interp: [[Vec<(usize, usize, f32)>; 2]; 2],
    decode_interp: [Vec<(usize, usize, f32)>; 2],
}
impl Engine {
    pub fn new(workers: usize) -> Result<Self, Error> {
        if !(1..=256).contains(&workers) {
            return Err(Error::InvalidSettings);
        }
        let pool = if workers == 1 {
            None
        } else {
            Some(
                ThreadPoolBuilder::new()
                    .num_threads(workers)
                    .build()
                    .map_err(|_| Error::ThreadPool)?,
            )
        };
        let standards = [Standard::Pal, Standard::Ntsc];
        let encode_interp = standards.map(|s| {
            let n = (s.active_duration() * s.sample_rate()).floor() as usize;
            [n, n + 1].map(|n| (0..n).map(|x| interp(x, WIDTH, n)).collect())
        });
        let decode_interp = standards.map(|s| {
            let n = (s.active_duration() * s.sample_rate()).round() as usize;
            (0..WIDTH).map(|x| interp(x, n, WIDTH)).collect()
        });
        Ok(Self {
            pool,
            encode_interp,
            decode_interp,
            enc: [
                Kernels::new(Standard::Pal, false),
                Kernels::new(Standard::Ntsc, false),
            ],
            dec: [
                Kernels::new(Standard::Pal, true),
                Kernels::new(Standard::Ntsc, true),
            ],
        })
    }

    pub fn encode(
        &self,
        s: Standard,
        frame: u64,
        rgb: &[Pixel],
        damage: EncoderDamage,
    ) -> Result<Vec<f32>, Error> {
        if !damage.valid() {
            return Err(Error::InvalidSettings);
        }
        if rgb.len() != WIDTH * s.height() || !rgb.iter().all(|p| finite(p)) {
            return Err(Error::InvalidFrame);
        }
        let count = s.sample_count(frame).ok_or(Error::InvalidSignal)?;
        let offset = s.sample_offset(frame).ok_or(Error::InvalidSignal)?;
        let pal = s == Standard::Pal;
        let mut samples = vec![0.; count];
        let index = |t: f64| {
            (((frame as f64 * s.frame_duration() + t) * s.sample_rate() - offset as f64 - 1e-6)
                .ceil() as usize)
                .min(count)
        };
        for field in 0..2 {
            let origin = field as f64 * s.frame_duration() / 2.;
            let n = s.eq();
            for half in 0..n * 3 {
                let t = origin + half as f64 * s.line_duration() / 2.;
                let width = if (n..n * 2).contains(&half) {
                    s.line_duration() / 2. - SYNC
                } else {
                    SYNC / 2.
                };
                samples[index(t)..index(t + width)].fill(-0.3);
            }
            for line in (n * 3).div_ceil(2)..s.lines().div_ceil(2) {
                let t = origin + line as f64 * s.line_duration();
                samples[index(t)..index(t + SYNC)].fill(-0.3);
                let sign = s.sign(field as f64 * s.lines() as f64 / 2. + line as f64, frame);
                let phase = if damage.enabled {
                    damage.burst_phase_degrees as f64 * PI / 180.
                        + damage.burst_drift_degrees as f64 * PI / 180.
                            * (2.
                                * PI
                                * damage.burst_drift_hz as f64
                                * (frame as f64 * s.frame_duration() + t))
                                .sin()
                } else {
                    0.
                };
                let (bc, bs) = (phase.cos() as f32, phase.sin() as f32);
                let a = index(t + BURST);
                let b = index(t + BURST + s.burst_duration());
                for (local, x) in samples[a..b].iter_mut().enumerate() {
                    let (cx, cy) = carrier(offset + (a + local) as u64);
                    *x = if damage.enabled {
                        let (rx, ry) = if pal {
                            (-0.15 / 2_f32.sqrt(), 0.15 * sign / 2_f32.sqrt())
                        } else {
                            (-0.15, 0.)
                        };
                        let (bx, by) = (rx * bc - ry * bs, rx * bs + ry * bc);
                        (bx * cx + by * cy) * damage.burst_amplitude
                    } else if pal {
                        0.15 * (-cx + sign * cy) / 2_f32.sqrt()
                    } else {
                        -0.15 * cx
                    };
                }
            }
        }

        let table: Vec<_> = if damage.enabled {
            (0..=256)
                .map(|n| {
                    let y = n as f32 / 256.;
                    let phase = damage.differential_phase_degrees * std::f32::consts::PI / 180. * y;
                    let gain = 1. + damage.differential_gain * y;
                    (gain * phase.cos(), gain * phase.sin())
                })
                .collect()
        } else {
            Vec::new()
        };
        let kernels = &self.enc[usize::from(!pal)];
        let plans = &self.encode_interp[usize::from(!pal)];
        let mut rest = samples.as_mut_slice();
        let mut cursor = 0;
        let mut rows = Vec::with_capacity(s.height());
        // Field-major mapping gives disjoint mutable slices without unsafe.
        for field in 0..2 {
            for row in (field..s.height()).step_by(2) {
                let line = s.active_line(row);
                let t = line * s.line_duration() + s.active_start();
                let (a, b) = (index(t), index(t + s.active_duration()));
                let (_, after) = rest.split_at_mut(a - cursor);
                let (dst, after) = after.split_at_mut(b - a);
                rest = after;
                cursor = b;
                rows.push((row, line, a, dst));
            }
        }
        let process = |q: &mut Scratch, (row, line, a, dst): (usize, f64, usize, &mut [f32])| {
            let n = dst.len();
            q.resize(n);
            let pixels = &rgb[row * WIDTH..(row + 1) * WIDTH];
            let plan = plans.iter().find(|p| p.len() == n);
            for x in 0..n {
                let (j, k, f) = plan.map_or_else(|| interp(x, WIDTH, n), |p| p[x]);
                let p = std::array::from_fn(|c| pixels[j][c] * (1. - f) + pixels[k][c] * f);
                [q.y[x], q.u[x], q.v[x]] = components(p, pal);
            }
            filter(&q.y, &kernels.y, &mut q.fy);
            filter(&q.u, &kernels.u, &mut q.fu);
            filter(&q.v, &kernels.v, &mut q.fv);
            let sign = if pal { s.sign(line, frame) } else { 1. };
            for (x, value) in dst.iter_mut().enumerate() {
                let (cx, cy) = carrier(offset + (a + x) as u64);
                let (mut u, mut v) = (q.fu[x], sign * q.fv[x]);
                if damage.enabled {
                    let p = (q.fy[x] * 256.).clamp(0., 256.);
                    let n = (p as usize).min(255);
                    let f = p - n as f32;
                    let (g, h) = (table[n], table[n + 1]);
                    let re = g.0 + (h.0 - g.0) * f;
                    let im = g.1 + (h.1 - g.1) * f;
                    (u, v) = (u * re - v * im, u * im + v * re);
                }
                *value = 0.7 * (q.fy[x] + u * cx + v * cy);
            }
        };
        if let Some(pool) = &self.pool {
            pool.install(|| {
                rows.into_par_iter()
                    .for_each_init(Scratch::default, process)
            });
        } else {
            let mut q = Scratch::default();
            for row in rows {
                process(&mut q, row);
            }
        }
        if !finite(&samples) {
            return Err(Error::InvalidSignal);
        }
        Ok(samples)
    }

    pub fn channel(
        &self,
        s: Standard,
        frame: u64,
        input: &[f32],
        p: ChannelSettings,
    ) -> Result<Vec<f32>, Error> {
        if s.sample_count(frame) != Some(input.len()) || !finite(input) {
            return Err(Error::InvalidSignal);
        }
        if ![
            (0., 1., p.noise),
            (0., 4., p.gain),
            (0.1, 10., p.bandwidth_mhz),
            (-1., 1., p.ghost_gain),
            (0., 64., p.ghost_delay_microseconds),
        ]
        .iter()
        .all(|&(lo, hi, x)| (lo..=hi).contains(&x))
        {
            return Err(Error::InvalidSettings);
        }
        let delay = p.ghost_delay_microseconds as f64 * 1e-6 * s.sample_rate();
        const STEP: u64 = 0x9e3779b97f4a7c15;
        let seed = p.seed ^ frame.wrapping_mul(STEP);
        let random = |index: u64| {
            let mut z = seed.wrapping_add(STEP.wrapping_mul(index));
            z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
            ((z ^ (z >> 31)) >> 40) as f32 / 16_777_216.
        };
        let sample = |i: usize| {
            let off = i as f64 - delay;
            let ghost = if p.ghost_gain != 0. && off >= 0. {
                let j = off as usize;
                let f = (off - j as f64) as f32;
                input[j] * (1. - f) + input[(j + 1).min(input.len() - 1)] * f
            } else {
                0.
            };
            let ix = 2 * i as u64 + 1;
            let noise = if p.noise == 0. {
                0.
            } else {
                (-2. * random(ix).max(1e-7).ln()).sqrt()
                    * (2. * std::f32::consts::PI * random(ix + 1)).cos()
                    * p.noise
            };
            (input[i] + p.ghost_gain * ghost) * p.gain + noise
        };
        let output: Vec<_> = if let Some(pool) = &self.pool {
            pool.install(|| {
                (0..input.len())
                    .into_par_iter()
                    .with_min_len(4096)
                    .map(sample)
                    .collect()
            })
        } else {
            (0..input.len()).map(sample).collect()
        };
        let output = if p.bandwidth_mhz < 6. {
            let k = kernel(p.bandwidth_mhz as f64 * 1e6, s.sample_rate(), 16);
            let mut f = Vec::new();
            filter_on(&output, &k, &mut f, self.pool.as_ref());
            f
        } else {
            output
        };
        if !finite(&output) {
            return Err(Error::InvalidSignal);
        }
        Ok(output)
    }

    pub fn decode(
        &self,
        s: Standard,
        frame: u64,
        samples: &[f32],
        settings: DecoderSettings,
        timing: Option<SyncTiming<'_>>,
    ) -> Result<Decoded, Error> {
        let edges: Vec<i64>;
        let timing = if let Some(t) = timing {
            if t.edges.iter().any(|&e| e >= samples.len()) {
                return Err(Error::InvalidSettings);
            }
            edges = t.edges.iter().map(|&e| e as i64).collect();
            Some(SignedTiming {
                origin: t.origin,
                samples_per_line: t.samples_per_line,
                edges: &edges,
                wrap_frame: t.wrap_frame,
            })
        } else {
            None
        };
        self.decode_signed(s, frame, samples, settings, timing)
    }

    pub(crate) fn decode_signed(
        &self,
        s: Standard,
        frame: u64,
        samples: &[f32],
        settings: DecoderSettings,
        timing: Option<SignedTiming<'_>>,
    ) -> Result<Decoded, Error> {
        let count = samples.len();
        if s.sample_count(frame) != Some(count) || !finite(samples) {
            return Err(Error::InvalidSignal);
        }
        if !(0.0..=1.0).contains(&settings.comb_failure)
            || !(0.0..=1.0).contains(&settings.chroma_leakage)
        {
            return Err(Error::InvalidSettings);
        }
        let offset = s.sample_offset(frame).ok_or(Error::InvalidSignal)?;
        let pal = s == Standard::Pal;
        let mut detected = Vec::new();
        let (edges, origin, line_period, wrap) = if let Some(t) = timing {
            if !t.samples_per_line.is_finite()
                || t.samples_per_line <= 0.
                || !t.origin.is_finite()
                || t.edges.iter().any(|&e| e.unsigned_abs() > 2 * count as u64)
                || t.edges.windows(2).any(|p| p[0] >= p[1])
            {
                return Err(Error::InvalidSettings);
            }
            (t.edges, t.origin, t.samples_per_line, t.wrap_frame)
        } else {
            let (mut start, mut first_broad) = (None, None);
            for i in 0..=count {
                let low = i < count && samples[i] < -0.15;
                if low {
                    if start.is_none() {
                        start = Some(i);
                    }
                } else if let Some(a) = start.take() {
                    let width = (i - a) as f64 / s.sample_rate();
                    if (3.5e-6..=5.8e-6).contains(&width) {
                        detected.push(a as i64);
                    }
                    if (20e-6..=30e-6).contains(&width) {
                        first_broad.get_or_insert(a);
                    }
                }
            }
            if detected.len() <= s.height() / 2 {
                return Err(Error::SyncLost);
            }
            let broad = first_broad.ok_or(Error::SyncLost)?;
            (
                &detected[..],
                broad as f64 - s.eq() as f64 * s.line_samples() / 2.,
                s.line_samples(),
                false,
            )
        };
        if edges.is_empty() {
            return Err(Error::SyncLost);
        }
        let mut lines = vec![None; s.height()];
        let mut edge_cursor = 0;
        let mut prior = f64::NEG_INFINITY;
        for field in 0..2 {
            for row in (field..s.height()).step_by(2) {
                let line = s.active_line(row);
                let mut expected = origin + line * line_period;
                if wrap {
                    expected %= count as f64;
                    if expected < 0. {
                        expected += count as f64;
                    }
                    if expected < prior {
                        edge_cursor = 0;
                    }
                }
                prior = expected;
                while edge_cursor + 1 < edges.len()
                    && (edges[edge_cursor + 1] as f64 - expected).abs()
                        < (edges[edge_cursor] as f64 - expected).abs()
                {
                    edge_cursor += 1;
                }
                let edge = edges[edge_cursor];
                if (edge as f64 - expected).abs() < line_period * if wrap { 0.55 } else { 0.12 } {
                    lines[row] = Some((line, edge));
                }
            }
        }
        let recovered = lines.iter().filter(|x| x.is_some()).count();
        if timing.is_none() && recovered <= s.height() / 2 {
            return Err(Error::SyncLost);
        }
        let kernels = &self.dec[usize::from(!pal)];
        let length = (s.active_duration() * s.sample_rate()).round() as usize;
        let comb_delay = (s.line_samples() * if pal { 2. } else { 1. }).round() as usize;
        let carrier_phase = |i: usize| carrier(offset + i as u64);
        struct Line {
            at: f64,
            y: Vec<f32>,
            u: Vec<f32>,
            v: Vec<f32>,
            magnitude: f32,
            locked: bool,
        }
        let demod = |q: &mut Scratch, (row, item): (usize, &Option<(f64, i64)>)| -> Option<Line> {
            let (line, edge) = (*item)?;
            let sign = if pal { s.sign(line, frame) } else { 1. };
            let ba = edge + ((BURST + 0.25e-6) * s.sample_rate()) as i64;
            let bb = edge + ((BURST + s.burst_duration() - 0.25e-6) * s.sample_rate()) as i64;
            if ba < 0 || bb >= count as i64 {
                return None;
            }
            let (mut bx, mut by, mut ex, mut ey) = (0., 0., 0., 0.);
            for (i, &v) in samples
                .iter()
                .enumerate()
                .take(bb as usize)
                .skip(ba as usize)
            {
                let (x, y) = carrier_phase(i);
                bx += x * v;
                by += y * v;
                ex += x * x;
                ey += y * y;
            }
            bx /= ex;
            by /= ey;
            let magnitude = (bx * bx + by * by).sqrt();
            let locked = magnitude > 0.025;
            let pi = std::f32::consts::PI;
            let target = if pal { sign * 3. * pi / 4. } else { pi };
            let phase = by.atan2(bx) - target;
            let (cp, sp) = (phase.cos(), phase.sin());
            let gain = if locked {
                (0.15 / magnitude).min(3.)
            } else {
                0.
            };
            let a = edge + (s.active_start() * s.sample_rate()).round() as i64;
            if a < 3 || a + length as i64 + 3 >= count as i64 {
                return Some(Line {
                    at: line,
                    y: Vec::new(),
                    u: Vec::new(),
                    v: Vec::new(),
                    magnitude,
                    locked,
                });
            }
            let a = a as usize;
            q.resize(length);
            for x in 0..length {
                let i = a + x;
                let notch = 0.25 * samples[i - 2] + 0.5 * samples[i] + 0.25 * samples[i + 2];
                let luma =
                    if settings.comb && row / 2 >= (if pal { 2 } else { 1 }) && i >= comb_delay {
                        let prior = samples[i - comb_delay];
                        let comb = (samples[i] + prior) * 0.5;
                        let fail =
                            settings.comb_failure * ((samples[i] - prior).abs() / 0.3).min(1.);
                        comb * (1. - fail) + notch * fail
                    } else {
                        notch
                    };
                let separated =
                    luma * (1. - settings.chroma_leakage) + samples[i] * settings.chroma_leakage;
                let (cx, cy) = carrier_phase(i);
                let chroma = (samples[i] - separated) * 2. / 0.7;
                q.y[x] = separated / 0.7;
                q.u[x] = chroma * (cx * cp + cy * sp) * gain;
                q.v[x] = chroma * (-cx * sp + cy * cp) * sign * gain;
            }
            let (mut y, mut u, mut v) = (Vec::new(), Vec::new(), Vec::new());
            filter(&q.y, &kernels.y, &mut y);
            filter(&q.u, &kernels.u, &mut u);
            filter(&q.v, &kernels.v, &mut v);
            Some(Line {
                at: line,
                y,
                u,
                v,
                magnitude,
                locked,
            })
        };

        let decoded: Vec<_> = if let Some(pool) = &self.pool {
            pool.install(|| {
                lines
                    .par_iter()
                    .enumerate()
                    .map_init(Scratch::default, demod)
                    .collect()
            })
        } else {
            let mut q = Scratch::default();
            lines.iter().enumerate().map(|x| demod(&mut q, x)).collect()
        };
        let mut rgb = vec![[0.; 3]; WIDTH * s.height()];
        let interpolation = &self.decode_interp[usize::from(!pal)];
        let render = |(row, dst): (usize, &mut [Pixel])| {
            let Some(cur) = &decoded[row] else {
                return;
            };
            if cur.y.is_empty() {
                return;
            }
            let prev = if pal && settings.pal_delay_line && row >= 2 {
                decoded[row - 2]
                    .as_ref()
                    .filter(|p| p.at == cur.at - 1. && p.u.len() == cur.u.len())
            } else {
                None
            };
            for (px, &(j, k, f)) in dst.iter_mut().zip(interpolation) {
                let yy = cur.y[j] * (1. - f) + cur.y[k] * f;
                let u = |i| prev.map_or(cur.u[i], |p| (cur.u[i] + p.u[i]) * 0.5);
                let v = |i| prev.map_or(cur.v[i], |p| (cur.v[i] + p.v[i]) * 0.5);
                let (uu, vv) = (u(j) * (1. - f) + u(k) * f, v(j) * (1. - f) + v(k) * f);
                *px = if pal {
                    [
                        yy + 1.14025 * vv,
                        yy - 0.39473 * uu - 0.58081 * vv,
                        yy + 2.03252 * uu,
                    ]
                } else {
                    [
                        yy + 0.956 * uu + 0.621 * vv,
                        yy - 0.272 * uu - 0.647 * vv,
                        yy - 1.106 * uu + 1.703 * vv,
                    ]
                };
                *px = px.map(|x| x.clamp(0., 1.));
            }
        };
        if let Some(pool) = &self.pool {
            pool.install(|| rgb.par_chunks_mut(WIDTH).enumerate().for_each(render));
        } else {
            rgb.chunks_mut(WIDTH).enumerate().for_each(render);
        }
        if !rgb.iter().all(|p| finite(p)) {
            return Err(Error::InvalidFrame);
        }
        let color_locked_lines = decoded.iter().flatten().filter(|x| x.locked).count();
        let amplitude: f32 = decoded.iter().flatten().map(|x| x.magnitude).sum();
        Ok(Decoded {
            rgb,
            recovered_lines: recovered,
            color_locked_lines,
            mean_burst_amplitude: amplitude / recovered.max(1) as f32,
        })
    }
}

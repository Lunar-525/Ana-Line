// SPDX-License-Identifier: AGPL-3.0-only
//! Stateful vision VSB, mono FM companion and unified-IQ transmit stages.
//! Adapted from the corresponding Ana-Line AnalogCore sources at 28ba89a;
//! Rust port added 2026-12-03. This is a software signal simulation.
use super::{filter_inner, finite, kernel, Engine, Error, Standard};
use rayon::prelude::*;
use std::f64::consts::{PI, TAU};
use std::sync::Arc;

mod pa;
pub mod receiver;
pub mod scene;
mod sound;
pub mod unified;
pub use sound::{
    ComplexResampler, FmDemodulator, FmModulator, SoundExtractor, SoundOutput, SoundRxSettings,
    PCM_RATE, SOUND_RATE,
};

const LIMIT: u64 = 1_000_000_000;
const STEP: u64 = 0x9e3779b97f4a7c15;

pub type Iq = (Vec<f32>, Vec<f32>);

/// Integer audio clock, distinct from the visual frame's floating 4fsc boundary.
pub fn audio_offset(s: Standard, frame: u64, rate: u32) -> Option<u64> {
    if frame > LIMIT || rate == 0 || rate > 1_000_000_000 {
        return None;
    }
    let n = u128::from(frame) * u128::from(rate);
    Some(if s == Standard::Pal {
        n / 25
    } else {
        n * 1001 / 30_000
    } as u64)
}
pub fn audio_count(s: Standard, frame: u64, rate: u32) -> Option<usize> {
    Some((audio_offset(s, frame.checked_add(1)?, rate)? - audio_offset(s, frame, rate)?) as usize)
}
fn deviation(s: Standard) -> f64 {
    if s == Standard::Pal {
        50_000.
    } else {
        25_000.
    }
}
fn emphasis(s: Standard) -> f64 {
    if s == Standard::Pal {
        50e-6
    } else {
        75e-6
    }
}
pub fn sound_carrier(s: Standard) -> f64 {
    if s == Standard::Pal {
        6_500_000.
    } else {
        4_500_000.
    }
}
fn video_bw(s: Standard) -> f64 {
    if s == Standard::Pal {
        6e6
    } else {
        4.2e6
    }
}
fn in_range(x: f32, lo: f32, hi: f32) -> bool {
    (lo..=hi).contains(&x)
}
fn iq_valid(i: &[f32], q: &[f32]) -> bool {
    i.len() == q.len() && finite(i) && finite(q)
}
fn db_gain(db: f32) -> f32 {
    10_f32.powf(db / 20.)
}

/// Extent and sample boundaries mirror the Swift rate/clock convention.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Identity {
    pub frame: u64,
    pub first_sample: u64,
    pub count: usize,
}
impl Identity {
    pub fn vision(s: Standard, frame: u64) -> Option<Self> {
        Some(Self {
            frame,
            first_sample: s.sample_offset(frame)?,
            count: s.sample_count(frame)?,
        })
    }
    pub fn end(self) -> u64 {
        self.first_sample + self.count as u64
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Continuity {
    First,
    Continuous,
    ForwardGap {
        skipped_frames: u64,
        skipped_samples: u64,
    },
    RepeatOrRewind,
}
fn continuity(prior: Option<Identity>, now: Identity) -> Continuity {
    if let Some(p) = prior {
        if now.first_sample < p.end() {
            Continuity::RepeatOrRewind
        } else if now.first_sample == p.end() {
            Continuity::Continuous
        } else {
            Continuity::ForwardGap {
                skipped_frames: now.frame.saturating_sub(p.frame + 1),
                skipped_samples: now.first_sample - p.end(),
            }
        }
    } else {
        Continuity::First
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct VsbSettings {
    pub enabled: bool,
    pub transition_mhz: f32,
    pub group_delay_ns: f32,
    pub peaking_db: f32,
}
impl Default for VsbSettings {
    fn default() -> Self {
        Self {
            enabled: false,
            transition_mhz: 0.2,
            group_delay_ns: 0.,
            peaking_db: 0.,
        }
    }
}
impl VsbSettings {
    fn valid(self) -> bool {
        in_range(self.transition_mhz, 0.03, 1.5)
            && in_range(self.group_delay_ns, -500., 500.)
            && in_range(self.peaking_db, 0., 12.)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Profile {
    Full,
    Mobile,
    Hot,
}
impl Profile {
    fn points(self) -> usize {
        match self {
            Self::Full => 8192,
            Self::Mobile => 2048,
            Self::Hot => 1024,
        }
    }
    fn coupling_stride(self) -> usize {
        match self {
            Self::Full => 1,
            Self::Mobile => 4,
            Self::Hot => 8,
        }
    }
    fn reduced(self) -> bool {
        self != Self::Full
    }
}

#[derive(Debug, Clone, Copy)]
pub struct TxSettings {
    pub vsb: VsbSettings,
    pub power_db: f32,
    pub pa_enabled: bool,
    pub backoff_db: f32,
    pub hardness: f32,
    pub phase_degrees: f32,
    pub shared_coupling: f32,
    pub audio_drive_db: f32,
    pub load_vswr: f32,
    pub profile: Profile,
}
impl Default for TxSettings {
    fn default() -> Self {
        Self {
            vsb: VsbSettings::default(),
            power_db: 0.,
            pa_enabled: false,
            backoff_db: 6.,
            hardness: 0.5,
            phase_degrees: 0.,
            shared_coupling: 0.,
            audio_drive_db: 0.,
            load_vswr: 1.,
            profile: Profile::Full,
        }
    }
}
impl TxSettings {
    fn valid(self) -> bool {
        self.vsb.valid()
            && [
                (self.power_db, -60., 12.),
                (self.backoff_db, -6., 24.),
                (self.hardness, 0., 1.),
                (self.phase_degrees, -45., 45.),
                (self.shared_coupling, 0., 1.),
                (self.audio_drive_db, 0., 24.),
                (self.load_vswr, 1., 5.),
            ]
            .into_iter()
            .all(|(x, l, h)| in_range(x, l, h))
    }
    fn reflected_fraction(self) -> f32 {
        let x = (self.load_vswr - 1.) / (self.load_vswr + 1.);
        x * x
    }
}

#[derive(Clone)]
struct Fir {
    // Keep filter data shared when starting a candidate frame. History stays private.
    reversed: Arc<[f32]>,
    history: Vec<f32>,
}
impl Fir {
    fn new(mut kernel: Vec<f32>) -> Self {
        let history = vec![0.; kernel.len() - 1];
        kernel.reverse();
        Self {
            reversed: kernel.into(),
            history,
        }
    }
    fn replace(&mut self, mut kernel: Vec<f32>) {
        debug_assert_eq!(kernel.len(), self.reversed.len());
        kernel.reverse();
        self.reversed = kernel.into();
    }
    fn join(&mut self, input: &[f32]) -> Vec<f32> {
        let mut joined = Vec::with_capacity(input.len() + self.history.len());
        joined.extend_from_slice(&self.history);
        joined.extend_from_slice(input);
        let n = self.history.len();
        self.history.copy_from_slice(&joined[joined.len() - n..]);
        joined
    }
    fn run(&mut self, input: &[f32], engine: Option<&Engine>) -> Vec<f32> {
        let joined = self.join(input);
        let mut y = vec![0.; input.len()];
        let k = &self.reversed;
        const CHUNK: usize = 16_384;
        match engine
            .and_then(|e| e.pool.as_ref())
            .filter(|_| y.len() >= CHUNK * 2)
        {
            Some(pool) => pool.install(|| {
                y.par_chunks_mut(CHUNK).enumerate().for_each(|(idx, dst)| {
                    let n = idx * CHUNK;
                    filter_inner(&joined[n..n + dst.len() + k.len() - 1], k, dst)
                })
            }),
            None => filter_inner(&joined, k, &mut y),
        }
        y
    }
    fn decimate2(&mut self, input: &[f32], engine: &Engine) -> Vec<f32> {
        self.decimate(input, 2, 1, engine)
    }
    fn decimate(
        &mut self,
        input: &[f32],
        factor: usize,
        phase: usize,
        engine: &Engine,
    ) -> Vec<f32> {
        let joined = self.join(input);
        let k = &self.reversed;
        let item = |i: usize| {
            let start = factor * i + phase;
            joined[start..start + k.len()]
                .iter()
                .zip(k.iter())
                .fold(0., |s, (&x, &w)| s + x * w)
        };
        map_indices(
            engine,
            input.len().saturating_sub(phase).div_ceil(factor),
            item,
        )
    }
}

fn map_indices<T: Send>(e: &Engine, n: usize, f: impl Fn(usize) -> T + Sync + Send) -> Vec<T> {
    if let Some(pool) = &e.pool {
        pool.install(|| (0..n).into_par_iter().with_min_len(4096).map(f).collect())
    } else {
        (0..n).map(f).collect()
    }
}
fn taper(f: f64, cutoff: f64, transition: f64) -> f64 {
    let t = (f.abs() - cutoff + transition / 2.) / transition;
    if t <= 0. {
        1.
    } else if t >= 1. {
        0.
    } else {
        (1. + (PI * t).cos()) / 2.
    }
}
fn complex_kernel(
    rate: f64,
    radius: i32,
    normalize: bool,
    phase: impl Fn(f64) -> f64,
    response: impl Fn(f64) -> f64,
) -> Iq {
    complex_kernel_at(rate, radius, normalize.then_some(0.), phase, response)
}

fn complex_kernel_at(
    rate: f64,
    radius: i32,
    normalization_hz: Option<f64>,
    phase: impl Fn(f64) -> f64,
    response: impl Fn(f64) -> f64,
) -> Iq {
    let bins: Vec<_> = (0..1024)
        .map(|k| {
            let f = f64::from(k - 512) * rate / 1024.;
            (f, response(f), phase(f))
        })
        .collect();
    let (mut i, mut q) = ((-radius..=radius).map(|n| {
        let (mut i, mut q) = (0., 0.);
        for &(f, h, p) in &bins {
            let angle = TAU * f * f64::from(n) / rate + p;
            i += h * angle.cos();
            q += h * angle.sin();
        }
        let w = 0.54 + 0.46 * (PI * f64::from(n) / f64::from(radius)).cos();
        ((i * w / 1024.) as f32, (q * w / 1024.) as f32)
    }))
    .unzip::<_, _, Vec<f32>, Vec<f32>>();
    if let Some(hz) = normalization_hz {
        let mut x = 0.;
        let mut y = 0.;
        for (n, (&i, &q)) in i.iter().zip(&q).enumerate() {
            let phase = TAU * hz * (n as f64 - f64::from(radius)) / rate;
            x += f64::from(i) * phase.cos() + f64::from(q) * phase.sin();
            y += f64::from(q) * phase.cos() - f64::from(i) * phase.sin();
        }
        let dc = x.hypot(y).max(1e-8) as f32;
        i.iter_mut().chain(&mut q).for_each(|x| *x /= dc);
    }
    (i, q)
}

#[derive(Clone)]
pub struct VsbModulator {
    standard: Standard,
    config: VsbSettings,
    i: Fir,
    q: Fir,
}
impl VsbModulator {
    pub fn new(s: Standard) -> Self {
        let config = VsbSettings::default();
        let (i, q) = Self::coefficients(s, config);
        Self {
            standard: s,
            config,
            i: Fir::new(i),
            q: Fir::new(q),
        }
    }
    fn coefficients(s: Standard, p: VsbSettings) -> Iq {
        let group = if p.enabled {
            f64::from(p.group_delay_ns) * 1e-9
        } else {
            0.
        };
        let transition = if p.enabled {
            f64::from(p.transition_mhz) * 1e6
        } else {
            200_000.
        };
        let peak = if p.enabled {
            10_f64.powf(f64::from(p.peaking_db) / 20.) - 1.
        } else {
            0.
        };
        let fsc = s.fsc();
        complex_kernel(
            s.sample_rate(),
            48,
            true,
            |f| -TAU * group * f * f * f / (3. * fsc * fsc),
            |f| {
                let vestige = 750_000.;
                let side = if f.abs() < vestige {
                    1. + (PI * f / (2. * vestige)).sin()
                } else if f > 0. {
                    2.
                } else {
                    0.
                };
                side * taper(f, video_bw(s), transition)
                    * (1. + peak * (-((f.abs() - 3.5e6) / 0.6e6).powi(2)).exp())
            },
        )
    }
    pub fn modulate(
        &mut self,
        engine: &Engine,
        frame: u64,
        input: &[f32],
        settings: VsbSettings,
    ) -> Result<(Iq, bool), Error> {
        let s = self.standard;
        let identity = Identity::vision(s, frame).ok_or(Error::InvalidSignal)?;
        if input.len() != identity.count || !finite(input) {
            return Err(Error::InvalidSignal);
        }
        if !settings.valid() {
            return Err(Error::InvalidSettings);
        }
        if self.config != settings {
            let (i, q) = Self::coefficients(s, settings);
            self.i.replace(i);
            self.q.replace(q);
            self.config = settings;
        }
        let mut voltage = input.to_vec();
        if s == Standard::Ntsc {
            for row in 0..s.height() {
                let a = (((frame as f64 * s.frame_duration()
                    + s.active_line(row) * s.line_duration()
                    + s.active_start())
                    * s.sample_rate()
                    - identity.first_sample as f64)
                    .ceil() as usize)
                    .min(voltage.len());
                let b = (a + (s.active_duration() * s.sample_rate()) as usize).min(voltage.len());
                for x in &mut voltage[a..b] {
                    *x = 0.0525 + *x * 0.925;
                }
            }
        }
        voltage.iter_mut().for_each(|x| *x = *x * (-0.875) + 0.7375);
        let over = voltage.iter().any(|&x| x < 0.);
        let i = self.i.run(&voltage, Some(engine));
        let q = self.q.run(&voltage, Some(engine));
        Ok(((i, q), over))
    }
}

#[derive(Debug, Clone, Copy)]
pub struct RfPathSettings {
    pub signal_db: f32,
    pub carrier_to_noise_db: f32,
    pub echo_gain: f32,
    pub echo_delay_us: f32,
    pub echo_phase_degrees: f32,
    /// Reference wins over the reduced profile's independent noise realization.
    pub reference_noise: bool,
}
impl Default for RfPathSettings {
    fn default() -> Self {
        Self {
            signal_db: 0.,
            carrier_to_noise_db: 45.,
            echo_gain: 0.,
            echo_delay_us: 2.,
            echo_phase_degrees: 0.,
            reference_noise: false,
        }
    }
}
impl RfPathSettings {
    fn valid(self) -> bool {
        [
            (self.signal_db, -80., 20.),
            (self.carrier_to_noise_db, 0., 120.),
            (self.echo_gain, 0., 1.),
            (self.echo_delay_us, 0., 40.),
            (self.echo_phase_degrees, -180., 180.),
        ]
        .into_iter()
        .all(|(x, l, h)| in_range(x, l, h))
    }
}
#[derive(Clone)]
struct RfPath {
    seed: u64,
    tail: Iq,
    scene: scene::SceneChannel,
}
fn uniform(mut z: u64) -> f32 {
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    ((z ^ (z >> 31)) >> 40) as f32 / 16_777_216.
}
fn unpack<T: Send, U: Send>(f: &Engine, x: Vec<(T, U)>) -> (Vec<T>, Vec<U>) {
    if let Some(pool) = &f.pool {
        pool.install(|| x.into_par_iter().unzip())
    } else {
        x.into_iter().unzip()
    }
}
impl RfPath {
    fn run(
        &mut self,
        e: &Engine,
        s: Standard,
        src: &Iq,
        p: RfPathSettings,
        profile: Profile,
        config: scene::SceneSettings,
        at: f64,
        event_seed: u64,
    ) -> Iq {
        let rate = s.sample_rate();
        let scene_input = self.scene.propagate(src, rate, at, config);
        let src = &scene_input;
        let keep = (40e-6 * rate).ceil() as usize + 2;
        let (mut xi, mut xq) = std::mem::take(&mut self.tail);
        let prefix = xi.len();
        let (i, q) = src;
        xi.extend_from_slice(i);
        xq.extend_from_slice(q);
        let delay = f64::from(p.echo_delay_us) * 1e-6 * rate;
        let gain = db_gain(p.signal_db);
        let phase = f64::from(p.echo_phase_degrees) * PI / 180.;
        let (cp, sp) = (phase.cos() as f32, phase.sin() as f32);
        let sigma = (0.7375 / 2_f64.sqrt()) as f32
            * db_gain(-p.carrier_to_noise_db)
            * scene::SceneChannel::noise_scale(config);
        let seed = self.seed;
        let parallel = !p.reference_noise && profile.reduced();
        let noise_step = |n: usize| {
            let n = n as u64;
            let (a, b) = if parallel {
                (
                    seed.wrapping_add(n.wrapping_mul(STEP)),
                    seed.wrapping_add(n.wrapping_mul(0xd1b54a32d192ed03)),
                )
            } else {
                (
                    seed.wrapping_add((2 * n + 1).wrapping_mul(STEP)),
                    seed.wrapping_add((2 * n + 2).wrapping_mul(STEP)),
                )
            };
            let r = (-2. * uniform(a).max(1e-7).ln()).sqrt() * sigma;
            let t = 2. * std::f32::consts::PI * uniform(b);
            (r * t.cos(), r * t.sin())
        };
        let out = map_indices(e, i.len(), |n| {
            let pos = (prefix + n) as f64 - delay;
            let j = pos.floor() as isize;
            let f = (pos - pos.floor()) as f32;
            let (ar, aq) = if p.echo_gain != 0. && j >= 0 {
                let j = j as usize;
                if j + 1 < xi.len() {
                    (
                        xi[j] * (1. - f) + xi[j + 1] * f,
                        xq[j] * (1. - f) + xq[j + 1] * f,
                    )
                } else if j == xi.len() - 1 {
                    (xi[j], xq[j])
                } else {
                    (0., 0.)
                }
            } else {
                (0., 0.)
            };
            let (ni, nq) = noise_step(n);
            (
                gain * (i[n] + p.echo_gain * (ar * cp - aq * sp)) + ni,
                gain * (q[n] + p.echo_gain * (ar * sp + aq * cp)) + nq,
            )
        });
        self.seed = seed.wrapping_add((i.len() as u64 * 2).wrapping_mul(STEP));
        self.tail = (
            xi[xi.len().saturating_sub(keep)..].to_vec(),
            xq[xq.len().saturating_sub(keep)..].to_vec(),
        );
        let mut out = unpack(e, out);
        scene::SceneChannel::interference(&mut out, rate, at, event_seed, config);
        out
    }
}

#[derive(Debug, Clone, Copy)]
pub struct TxTelemetry {
    pub forward_power: f32,
    pub reflected_power: f32,
    pub reference_power: f32,
    pub saturated: bool,
    pub overmodulated: bool,
}
#[derive(Debug)]
pub struct Transmission {
    pub identity: Identity,
    pub continuity: Continuity,
    pub sample_rate: f64,
    pub sound_present: bool,
    pub telemetry: TxTelemetry,
    pub iq: Iq,
}
#[derive(Clone)]
pub struct TransmitChain {
    standard: Standard,
    vision: VsbModulator,
    fm: FmModulator,
    vision_pa: pa::Amplifier,
    sound_pa: pa::Amplifier,
    sound_resampler: Option<(Profile, ComplexResampler)>,
    nco_phase: f64,
    path: RfPath,
    committed: Option<Identity>,
    strict: bool,
}
impl TransmitChain {
    pub fn new(s: Standard, seed: u64) -> Self {
        Self {
            standard: s,
            vision: VsbModulator::new(s),
            fm: FmModulator::new(s),
            vision_pa: pa::Amplifier::default(),
            sound_pa: pa::Amplifier::default(),
            sound_resampler: None,
            nco_phase: 0.,
            path: RfPath {
                seed,
                tail: (Vec::new(), Vec::new()),
                scene: scene::SceneChannel::default(),
            },
            committed: None,
            strict: false,
        }
    }
    pub fn set_strict_frame_order(&mut self, value: bool) {
        self.strict = value;
    }
    pub fn committed_identity(&self) -> Option<Identity> {
        self.committed
    }

    /// Emit one shared IQ frame with optional fixed RF path gain, echo and noise.
    /// With path=None the result is the post-load transmit output before propagation.
    /// All state changes commit together; a malformed block leaves histories untouched.
    pub fn transmit(
        &mut self,
        engine: &Engine,
        frame: u64,
        cvbs: &[f32],
        audio: Option<&[f32]>,
        tx: TxSettings,
        path: Option<RfPathSettings>,
    ) -> Result<Transmission, Error> {
        self.transmit_scene(
            engine,
            frame,
            cvbs,
            audio,
            tx,
            path,
            scene::SceneSettings::default(),
            42,
        )
    }

    #[allow(clippy::too_many_arguments)]
    pub fn transmit_scene(
        &mut self,
        engine: &Engine,
        frame: u64,
        cvbs: &[f32],
        audio: Option<&[f32]>,
        tx: TxSettings,
        path: Option<RfPathSettings>,
        scene: scene::SceneSettings,
        event_seed: u64,
    ) -> Result<Transmission, Error> {
        scene.validate()?;
        let s = self.standard;
        let id = Identity::vision(s, frame).ok_or(Error::InvalidSignal)?;
        if cvbs.len() != id.count
            || !finite(cvbs)
            || audio.is_some_and(|a| audio_count(s, frame, PCM_RATE) != Some(a.len()) || !finite(a))
        {
            return Err(Error::InvalidSignal);
        }
        if !tx.valid() || path.is_some_and(|p| !p.valid()) {
            return Err(Error::InvalidSettings);
        }
        let relation = continuity(self.committed, id);
        if self.strict && relation == Continuity::RepeatOrRewind {
            return Err(Error::OutOfOrderFrame);
        }
        let mut candidate = self.clone();
        let result = candidate.run(
            engine, id, relation, cvbs, audio, tx, path, scene, event_seed,
        )?;
        candidate.committed = Some(id);
        *self = candidate;
        Ok(result)
    }
    #[allow(clippy::too_many_arguments)]
    fn run(
        &mut self,
        e: &Engine,
        id: Identity,
        relation: Continuity,
        cvbs: &[f32],
        audio: Option<&[f32]>,
        tx: TxSettings,
        path: Option<RfPathSettings>,
        scene: scene::SceneSettings,
        event_seed: u64,
    ) -> Result<Transmission, Error> {
        let s = self.standard;
        let (mut vision, mut over) = self.vision.modulate(e, id.frame, cvbs, tx.vsb)?;
        if tx.power_db != 0. {
            let drive = db_gain(tx.power_db);
            vision
                .0
                .iter_mut()
                .chain(&mut vision.1)
                .for_each(|x| *x *= drive);
        }
        let coupled = audio.is_some() && tx.pa_enabled && tx.shared_coupling > 0.;
        let vision_power = if coupled {
            let cells = audio_count(s, id.frame, SOUND_RATE).ok_or(Error::InvalidSignal)?;
            let step = tx.profile.coupling_stride();
            let n = vision.0.len();
            (0..cells)
                .map(|cell| {
                    let a = cell * n / cells;
                    let b = (cell + 1) * n / cells;
                    let (mut power, mut count) = (0., 0);
                    for i in (a..b).step_by(step) {
                        power += vision.0[i] * vision.0[i] + vision.1[i] * vision.1[i];
                        count += 1;
                    }
                    power / count.max(1) as f32
                })
                .collect::<Vec<_>>()
        } else {
            Vec::new()
        };
        let sound_constant = [0.1 * 10_f32.powf(tx.power_db / 10.)];
        let v_other = if coupled {
            &sound_constant[..]
        } else {
            &[][..]
        };
        vision = self.vision_pa.apply(e, vision, tx, v_other);
        let mut forward = self.vision_pa.mean;
        let rate = s.sample_rate();
        if let Some(pcm) = audio {
            let (mut fm, limited) = self.fm.modulate(id.frame, pcm, SOUND_RATE, tx)?;
            over |= limited;
            fm = self.sound_pa.apply(e, fm, tx, &vision_power);
            forward += self.sound_pa.mean;
            if self
                .sound_resampler
                .as_ref()
                .is_none_or(|x| x.0 != tx.profile)
            {
                self.sound_resampler = Some((
                    tx.profile,
                    ComplexResampler::new(
                        f64::from(SOUND_RATE),
                        rate,
                        6,
                        512,
                        tx.profile.reduced(),
                    )?,
                ));
                self.nco_phase = 0.;
            }
            let start = audio_offset(s, id.frame, SOUND_RATE).ok_or(Error::InvalidSignal)?;
            let (i, q) = self.sound_resampler.as_mut().unwrap().1.process(
                e,
                &fm,
                start,
                id.first_sample,
                id.count,
            )?;
            let step = TAU * sound_carrier(s) / rate;
            let (cs, sn) = (step.cos(), step.sin());
            let (mut x, mut y) = (self.nco_phase.cos(), self.nco_phase.sin());
            for n in 0..id.count {
                let a = f64::from(i[n]);
                let b = f64::from(q[n]);
                vision.0[n] += (a * x - b * y) as f32;
                vision.1[n] += (a * y + b * x) as f32;
                (x, y) = (x * cs - y * sn, x * sn + y * cs);
                if n & 1023 == 0 {
                    let norm = x.hypot(y);
                    x /= norm;
                    y /= norm;
                }
            }
            self.nco_phase = (self.nco_phase + step * id.count as f64) % TAU;
        }
        let reflected = tx.reflected_fraction();
        if tx.load_vswr != 1. {
            let load = (1. - reflected).sqrt();
            vision
                .0
                .iter_mut()
                .chain(&mut vision.1)
                .for_each(|x| *x *= load);
        }
        if let Some(path) = path {
            vision = self.path.run(
                e,
                s,
                &vision,
                path,
                tx.profile,
                scene,
                id.first_sample as f64 / rate,
                event_seed,
            );
        }
        if !iq_valid(&vision.0, &vision.1) {
            return Err(Error::InvalidSignal);
        }
        let threshold = 10_f32.powf(tx.backoff_db / 10.);
        let saturated = tx.pa_enabled
            && (self.vision_pa.peak >= threshold
                || audio.is_some() && self.sound_pa.peak >= threshold);
        Ok(Transmission {
            identity: id,
            continuity: relation,
            sample_rate: rate,
            sound_present: audio.is_some(),
            telemetry: TxTelemetry {
                forward_power: forward,
                reflected_power: forward * reflected,
                reference_power: if audio.is_some() { 1.1 } else { 1. },
                saturated,
                overmodulated: over,
            },
            iq: vision,
        })
    }
}

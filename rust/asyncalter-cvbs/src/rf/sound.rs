// SPDX-License-Identifier: AGPL-3.0-only
//! Swift TVSoundModulator, TVComplexResampler and TVSoundDemodulator behavior.
use super::*;

pub const PCM_RATE: u32 = 48_000;
pub const SOUND_RATE: u32 = 384_000;

fn lowpass(cutoff: f64, rate: f64, radius: i32) -> Vec<f32> {
    let fc = cutoff / rate;
    let mut taps: Vec<f32> = (-radius..=radius)
        .map(|n| {
            let t = f64::from(n);
            let s = if n == 0 {
                2. * fc
            } else {
                (TAU * fc * t).sin() / (PI * t)
            };
            (s * (0.54 + 0.46 * (PI * t / f64::from(radius)).cos())) as f32
        })
        .collect();
    let sum: f32 = taps.iter().sum();
    for x in &mut taps {
        *x /= sum;
    }
    taps
}

#[derive(Clone)]
pub struct FmModulator {
    standard: Standard,
    source: Fir,
    previous: f32,
    emphasized: f32,
    phase: f64,
}
impl FmModulator {
    pub fn new(s: Standard) -> Self {
        Self {
            standard: s,
            source: Fir::new(lowpass(15_000., 48_000., 16)),
            previous: 0.,
            emphasized: 0.,
            phase: 0.,
        }
    }
    /// Exactly one frame of 48 kHz mono input. None is handled by the caller;
    /// an all-zero PCM frame still produces a companion carrier.
    pub fn modulate(
        &mut self,
        frame: u64,
        pcm: &[f32],
        rate: u32,
        p: TxSettings,
    ) -> Result<(Iq, bool), Error> {
        let s = self.standard;
        let count = audio_count(s, frame, rate).ok_or(Error::InvalidSignal)?;
        if rate < PCM_RATE || audio_count(s, frame, PCM_RATE) != Some(pcm.len()) || !finite(pcm) {
            return Err(Error::InvalidSignal);
        }
        if !p.valid() {
            return Err(Error::InvalidSettings);
        }
        let a0 = audio_offset(s, frame, PCM_RATE).ok_or(Error::InvalidSignal)? as i64;
        let rf0 = audio_offset(s, frame, rate).ok_or(Error::InvalidSignal)? as i64;
        let ratio = f64::from(rate) / f64::from(PCM_RATE);
        let ratio_int = i64::from(rate / PCM_RATE);
        let int = p.profile.reduced() && rate % PCM_RATE == 0 && (1..=4096).contains(&ratio_int);
        let source = self.source.run(pcm, None);
        let tau = (emphasis(s) * f64::from(PCM_RATE)) as f32;
        let drive = db_gain(p.audio_drive_db);
        let mut limited = false;
        let values: Vec<_> = source
            .iter()
            .map(|&x| {
                let input = (x + tau * (x - self.previous)) * drive;
                self.previous = x;
                limited |= input.abs() > 1.;
                input.clamp(-1., 1.)
            })
            .collect();
        let max = values.len() - 1;
        let step = TAU * deviation(s) / f64::from(rate);
        let gain = (1. / 10_f64.sqrt()) as f32 * db_gain(p.power_db);
        let mut i = Vec::with_capacity(count);
        let mut q = Vec::with_capacity(count);
        for n in 0..count {
            let (j, f) = if int {
                let k = rf0 - ratio_int * a0 + n as i64;
                (
                    k.div_euclid(ratio_int),
                    k.rem_euclid(ratio_int) as f32 / ratio_int as f32,
                )
            } else {
                let p = (rf0 as f64 + n as f64) / ratio - a0 as f64;
                (p.floor() as i64, (p - p.floor()) as f32)
            };
            let a = if j <= 0 {
                self.emphasized
            } else {
                values[((j - 1) as usize).min(max)]
            };
            let b = if j < 0 {
                self.emphasized
            } else {
                values[(j as usize).min(max)]
            };
            self.phase += step * f64::from(a + (b - a) * f);
            let phase = self.phase as f32;
            if n & 1023 == 0 {
                self.phase -= (self.phase / TAU).round_ties_even() * TAU;
            }
            i.push(phase.cos() * gain);
            q.push(phase.sin() * gain);
        }
        self.emphasized = values[max];
        Ok(((i, q), limited))
    }
}

#[derive(Clone)]
pub struct ComplexResampler {
    ratio: f64,
    radius: usize,
    phases: usize,
    coarse: bool,
    table: Arc<[f32]>,
    history: Iq,
    input_rate: f64,
}
impl ComplexResampler {
    pub fn new(
        input_rate: f64,
        output_rate: f64,
        radius: usize,
        phases: usize,
        coarse: bool,
    ) -> Result<Self, Error> {
        if !input_rate.is_finite()
            || input_rate <= 0.
            || !output_rate.is_finite()
            || output_rate <= 0.
            || !(1..=48).contains(&radius)
            || !(2..=4096).contains(&phases)
        {
            return Err(Error::InvalidSettings);
        }
        let norm = (output_rate / input_rate).min(1.);
        let taps = 2 * radius + 1;
        let mut table = vec![0.; taps * phases];
        for p in 0..phases {
            let frac = p as f64 / phases as f64;
            let block = &mut table[p * taps..(p + 1) * taps];
            let mut sum = 0.;
            for (k, w) in block.iter_mut().enumerate() {
                let tau = frac - (k as f64 - radius as f64);
                let x = norm * tau;
                let sinc = if x == 0. {
                    1.
                } else {
                    (PI * x).sin() / (PI * x)
                };
                let window = 0.54 + 0.46 * (PI * tau / radius as f64).cos();
                let value = norm * sinc * window;
                *w = value as f32;
                sum += value;
            }
            if sum.abs() > 1e-12 {
                for w in block {
                    *w /= sum as f32;
                }
            }
        }
        let h = 2 * radius + 2;
        Ok(Self {
            ratio: input_rate / output_rate,
            radius,
            phases,
            coarse,
            table: table.into(),
            history: (vec![0.; h], vec![0.; h]),
            input_rate,
        })
    }
    pub fn latency_seconds(&self) -> f64 {
        self.radius as f64 / self.input_rate
    }
    pub fn process(
        &mut self,
        e: &Engine,
        input: &Iq,
        in_start: u64,
        out_start: u64,
        count: usize,
    ) -> Result<Iq, Error> {
        let (i, q) = input;
        if !iq_valid(i, q)
            || in_start > i64::MAX as u64
            || out_start > i64::MAX as u64
            || out_start
                .checked_add(count as u64)
                .is_none_or(|n| n > i64::MAX as u64)
        {
            return Err(Error::InvalidSignal);
        }
        if count == 0 {
            return Ok((Vec::new(), Vec::new()));
        }
        if i.is_empty() {
            return Ok((vec![0.; count], vec![0.; count]));
        }
        let (mut a, mut b) = self.history.clone();
        let h = a.len();
        let start = in_start as i64 - h as i64;
        a.extend_from_slice(i);
        b.extend_from_slice(q);
        let taps = 2 * self.radius + 1;
        let sample = |m: usize| {
            let center = (out_start + m as u64) as f64 * self.ratio - self.radius as f64;
            let base = center.floor();
            let phase = (((center - base) * self.phases as f64) as usize).min(self.phases - 1);
            let w = &self.table[phase * taps..(phase + 1) * taps];
            let first = (base as i64)
                .saturating_sub(self.radius as i64)
                .saturating_sub(start);
            let full =
                first >= 0 && (first as usize) <= a.len().saturating_sub(taps) && taps <= a.len();
            if self.coarse {
                if full {
                    let j = first as usize;
                    let (mut ri, mut rq) = ([0.; 4], [0.; 4]);
                    let end = taps / 4 * 4;
                    for k in 0..taps {
                        let lane = if k < end { k & 3 } else { 0 };
                        ri[lane] += w[k] * a[j + k];
                        rq[lane] += w[k] * b[j + k];
                    }
                    (
                        (ri[0] + ri[1]) + (ri[2] + ri[3]),
                        (rq[0] + rq[1]) + (rq[2] + rq[3]),
                    )
                } else {
                    let (mut x, mut y) = (0., 0.);
                    for (k, &v) in w.iter().enumerate() {
                        if let Some((i, q)) = a
                            .get(first.saturating_add(k as i64) as usize)
                            .zip(b.get(first.saturating_add(k as i64) as usize))
                        {
                            x += v * i;
                            y += v * q;
                        }
                    }
                    (x, y)
                }
            } else {
                let (mut x, mut y) = (0., 0.);
                if full {
                    let j = first as usize;
                    for k in 0..taps {
                        x += f64::from(w[k]) * f64::from(a[j + k]);
                        y += f64::from(w[k]) * f64::from(b[j + k]);
                    }
                } else {
                    for (k, &v) in w.iter().enumerate() {
                        let j = first.saturating_add(k as i64) as usize;
                        if let Some((&i, &q)) = a.get(j).zip(b.get(j)) {
                            x += f64::from(v) * f64::from(i);
                            y += f64::from(v) * f64::from(q);
                        }
                    }
                }
                (x as f32, y as f32)
            }
        };
        let out = unpack(e, map_indices(e, count, sample));
        let n = a.len();
        self.history = (a[n - h..].to_vec(), b[n - h..].to_vec());
        Ok(out)
    }
}

#[derive(Debug, Clone, Copy)]
pub struct SoundRxSettings {
    pub rf_bandwidth_mhz: f32,
    pub tuning_offset_khz: f32,
    pub vision_correction_hz: f64,
    pub agc_enabled: bool,
    pub automatic_gain: bool,
    pub receiver_gain: f32,
    pub seed: u64,
}
impl Default for SoundRxSettings {
    fn default() -> Self {
        Self {
            rf_bandwidth_mhz: 8.,
            tuning_offset_khz: 0.,
            vision_correction_hz: 0.,
            agc_enabled: false,
            automatic_gain: true,
            receiver_gain: 1.,
            seed: 42,
        }
    }
}
#[derive(Debug)]
pub struct SoundOutput {
    pub samples: Vec<f32>,
    pub carrier_db: f32,
}

/// Companion only: use with extracted narrowband sound, not combined 4fsc IQ.
#[derive(Clone)]
pub struct FmDemodulator {
    standard: Standard,
    project: bool,
    rate: u32,
    filters: Option<(Fir, Fir, Fir)>,
    front: Option<([f32; 2], [Fir; 4])>,
    phase: f64,
    previous: [f32; 2],
    de: f32,
    dc: [f32; 2],
    tail: [f32; 16],
}
impl FmDemodulator {
    pub fn new(s: Standard, project_front_end: bool) -> Self {
        Self {
            standard: s,
            project: project_front_end,
            rate: 0,
            filters: None,
            front: None,
            phase: 0.,
            previous: [0.; 2],
            de: 0.,
            dc: [0.; 2],
            tail: [0.; 16],
        }
    }
    pub fn demodulate(
        &mut self,
        frame: u64,
        rate: u32,
        iq: &Iq,
        p: SoundRxSettings,
    ) -> Result<SoundOutput, Error> {
        let s = self.standard;
        if rate < PCM_RATE
            || audio_count(s, frame, rate) != Some(iq.0.len())
            || !iq_valid(&iq.0, &iq.1)
        {
            return Err(Error::InvalidSignal);
        }
        if !in_range(p.rf_bandwidth_mhz, 0.5, 10.)
            || !in_range(p.tuning_offset_khz, -2000., 2000.)
            || !p.vision_correction_hz.is_finite()
            || !p.receiver_gain.is_finite()
            || p.receiver_gain <= 0.
        {
            return Err(Error::InvalidSettings);
        }
        let pc = audio_count(s, frame, PCM_RATE).ok_or(Error::InvalidSignal)?;
        let pcm0 = audio_offset(s, frame, PCM_RATE).unwrap();
        let rf0 = audio_offset(s, frame, rate).unwrap();
        let rate_f = f64::from(rate);
        let ratio = rate_f / f64::from(PCM_RATE);
        if rate != self.rate {
            let k = lowpass(100_000., rate_f, 24);
            self.filters = Some((
                Fir::new(k.clone()),
                Fir::new(k),
                Fir::new(lowpass(15_000., rate_f, 48)),
            ));
            self.rate = rate;
            self.front = None;
        }
        let (mut i, mut q) = iq.clone();
        if self.project {
            let key = [p.rf_bandwidth_mhz, p.tuning_offset_khz];
            if self.front.as_ref().is_none_or(|x| x.0 != key) {
                let low = -1.25e6;
                let high = f64::from(p.rf_bandwidth_mhz) * 1e6 - 1.25e6;
                let center = (low + high) / 2.;
                let half = (high - low) / 2.;
                let offset = sound_carrier(s) - f64::from(p.tuning_offset_khz) * 1000.;
                let (a, b) = complex_kernel(
                    rate_f,
                    32,
                    false,
                    |_| 0.,
                    |f| taper(f + offset - center, half, 200_000.),
                );
                self.front = Some((
                    key,
                    [
                        Fir::new(a.clone()),
                        Fir::new(b.clone()),
                        Fir::new(a),
                        Fir::new(b),
                    ],
                ));
            }
            let front = &mut self.front.as_mut().unwrap().1;
            let ai = front[0].run(&i, None);
            let bi = front[1].run(&i, None);
            let aq = front[2].run(&q, None);
            let bq = front[3].run(&q, None);
            for n in 0..i.len() {
                i[n] = ai[n] - bq[n];
                q[n] = bi[n] + aq[n];
            }
        }
        if p.agc_enabled && p.automatic_gain {
            for n in 0..i.len() {
                let index = rf0 + n as u64;
                let z = index.wrapping_mul(6364136223846793005).wrapping_add(p.seed) ^ (index >> 7);
                let zq = z.wrapping_mul(2862933555777941757).wrapping_add(3037000493);
                let noise = |a: u64| ((((a >> 40) & 0xffff) as f32) / 32768. - 1.) * 0.001;
                i[n] = (i[n] * p.receiver_gain + noise(z)).clamp(-0.8, 0.8);
                q[n] = (q[n] * p.receiver_gain + noise(zq)).clamp(-0.8, 0.8);
            }
        }
        let residual = if self.project {
            -f64::from(p.tuning_offset_khz) * 1000. - p.vision_correction_hz
        } else {
            0.
        };
        let angle = TAU * residual / rate_f;
        let step = (angle.cos(), angle.sin());
        let (mut x, mut y) = (self.phase.cos(), self.phase.sin());
        let capture = residual.abs() < rate_f / 2. - 100_000.;
        for n in 0..i.len() {
            let (a, b) = (i[n], q[n]);
            i[n] = if capture {
                a * x as f32 - b * y as f32
            } else {
                0.
            };
            q[n] = if capture {
                a * y as f32 + b * x as f32
            } else {
                0.
            };
            (x, y) = (x * step.0 - y * step.1, x * step.1 + y * step.0);
            if n & 1023 == 0 {
                let norm = x.hypot(y);
                x /= norm;
                y /= norm;
            }
        }
        self.phase = y.atan2(x);
        let filters = self.filters.as_mut().unwrap();
        i = filters.0.run(&i, None);
        q = filters.1.run(&q, None);
        let power = i
            .iter()
            .zip(&q)
            .fold(0., |sum, (&a, &b)| sum + a * a + b * b)
            / i.len() as f32;
        let mod_step = TAU * deviation(s) / rate_f;
        let de_gain = (1. / (1. + emphasis(s) * rate_f)) as f32;
        for (a, &b) in i.iter_mut().zip(&q) {
            let cross = b * self.previous[0] - *a * self.previous[1];
            let dot = *a * self.previous[0] + b * self.previous[1];
            let sample = (f64::from(cross).atan2(f64::from(dot)) / mod_step) as f32;
            self.previous = [*a, b];
            self.de += de_gain * (sample - self.de);
            *a = self.de;
        }
        let mut joined = self.tail.to_vec();
        joined.extend(filters.2.run(&i, None));
        let mut samples = Vec::with_capacity(pc);
        let dc = (-TAU * 20. / f64::from(PCM_RATE)).exp() as f32;
        for n in 0..pc {
            let pos = (pcm0 + n as u64) as f64 * ratio - rf0 as f64 + 16.;
            let j = (pos.floor() as usize).min(joined.len() - 2);
            let f = (pos - pos.floor()) as f32;
            let sample = joined[j] + (joined[j + 1] - joined[j]) * f;
            let y = sample - self.dc[0] + dc * self.dc[1];
            self.dc = [sample, y];
            samples.push(y.clamp(-1., 1.));
        }
        self.tail.copy_from_slice(&joined[joined.len() - 16..]);
        Ok(SoundOutput {
            samples,
            carrier_db: 10. * power.max(1e-12).log10(),
        })
    }
}

/// Caller supplies the shared IF (split sound) or detected video (intercarrier).
/// Reset on a source/mode change, as the Swift receive chain does.
#[derive(Clone)]
pub struct SoundExtractor {
    standard: Standard,
    out_rate: u32,
    radius: usize,
    config: Option<(f64, Profile, ComplexResampler)>,
    phase: f64,
}
impl SoundExtractor {
    pub fn new(s: Standard, output_rate: u32, radius: usize) -> Result<Self, Error> {
        if !(PCM_RATE..=1_000_000_000).contains(&output_rate) || !(1..=48).contains(&radius) {
            return Err(Error::InvalidSettings);
        }
        Ok(Self {
            standard: s,
            out_rate: output_rate,
            radius,
            config: None,
            phase: 0.,
        })
    }
    pub fn reset(&mut self) {
        self.config = None;
        self.phase = 0.;
    }
    /// Split sound: shift the supplied carrier offset down to zero.
    pub fn split(
        &mut self,
        e: &Engine,
        id: Identity,
        rate: f64,
        input: &Iq,
        shift: f64,
        p: Profile,
    ) -> Result<Iq, Error> {
        if !iq_valid(&input.0, &input.1) || id.count != input.0.len() {
            return Err(Error::InvalidSignal);
        }
        self.extract(e, id, rate, &input.0, Some(&input.1), shift, p)
    }
    /// Intercarrier: use the audio beat in the coherently detected real signal.
    pub fn intercarrier(
        &mut self,
        e: &Engine,
        id: Identity,
        rate: f64,
        video: &[f32],
        shift: f64,
        p: Profile,
    ) -> Result<Iq, Error> {
        if !finite(video) || id.count != video.len() {
            return Err(Error::InvalidSignal);
        }
        self.extract(e, id, rate, video, None, shift, p)
    }
    #[allow(clippy::too_many_arguments)]
    fn extract(
        &mut self,
        e: &Engine,
        id: Identity,
        rate: f64,
        i: &[f32],
        q: Option<&[f32]>,
        shift: f64,
        p: Profile,
    ) -> Result<Iq, Error> {
        if !rate.is_finite()
            || !(1. ..=1e9).contains(&rate)
            || !shift.is_finite()
            || shift.abs() > 1e9
        {
            return Err(Error::InvalidSettings);
        }
        let out_start =
            audio_offset(self.standard, id.frame, self.out_rate).ok_or(Error::InvalidSignal)?;
        let n = audio_count(self.standard, id.frame, self.out_rate).ok_or(Error::InvalidSignal)?;
        if id.first_sample > i64::MAX as u64 {
            return Err(Error::InvalidSignal);
        }
        if self.config.as_ref().is_none_or(|x| x.0 != rate || x.1 != p) {
            let radius = if p.reduced() { 12 } else { self.radius };
            let r =
                ComplexResampler::new(rate, f64::from(self.out_rate), radius, 512, p.reduced())?;
            self.config = Some((rate, p, r));
            self.phase = 0.;
        }
        let step = -TAU * shift / rate;
        let (dc, ds) = (step.cos(), step.sin());
        let (mut c, mut s) = (self.phase.cos(), self.phase.sin());
        let mut re = Vec::with_capacity(i.len());
        let mut im = Vec::with_capacity(i.len());
        for (k, &a) in i.iter().enumerate() {
            let a = f64::from(a);
            if let Some(q) = q {
                let b = f64::from(q[k]);
                re.push((a * c - b * s) as f32);
                im.push((a * s + b * c) as f32);
            } else {
                re.push((a * c) as f32);
                im.push((-a * s) as f32);
            }
            (c, s) = (c * dc - s * ds, c * ds + s * dc);
            if k & 1023 == 0 {
                let norm = c.hypot(s);
                c /= norm;
                s /= norm;
            }
        }
        let out =
            self.config
                .as_mut()
                .unwrap()
                .2
                .process(e, &(re, im), id.first_sample, out_start, n)?;
        self.phase = (self.phase + step * i.len() as f64) % TAU;
        Ok(out)
    }
}

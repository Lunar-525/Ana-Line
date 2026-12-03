// SPDX-License-Identifier: AGPL-3.0-only
//! Shared receiver front-end signal path (spectrum display is not included).
use super::*;

#[derive(Debug, Clone, Copy)]
pub struct FrontSettings {
    pub enabled: bool,
    pub gain_db: f32,
    pub rf_bandwidth_mhz: f32,
    pub tuning_offset_khz: f32,
    pub input_saturation_db: f32,
    pub input_hardness: f32,
    pub input_ampm_degrees: f32,
    pub if_saturation_db: f32,
    pub if_hardness: f32,
    pub if_ampm_degrees: f32,
}
impl FrontSettings {
    pub fn for_standard(s: Standard) -> Self {
        Self {
            enabled: false,
            gain_db: 0.,
            rf_bandwidth_mhz: if s == Standard::Pal { 8. } else { 6. },
            tuning_offset_khz: 0.,
            input_saturation_db: 12.,
            input_hardness: 0.5,
            input_ampm_degrees: 0.,
            if_saturation_db: 12.,
            if_hardness: 0.5,
            if_ampm_degrees: 0.,
        }
    }
    pub(crate) fn valid(self) -> bool {
        [
            (self.gain_db, -20., 80.),
            (self.rf_bandwidth_mhz, 0.5, 10.),
            (self.tuning_offset_khz, -2000., 2000.),
            (self.input_saturation_db, -40., 60.),
            (self.input_hardness, 0., 1.),
            (self.input_ampm_degrees, -90., 90.),
            (self.if_saturation_db, -40., 60.),
            (self.if_hardness, 0., 1.),
            (self.if_ampm_degrees, -90., 90.),
        ]
        .into_iter()
        .all(|(x, l, h)| in_range(x, l, h))
    }
}

#[derive(Clone)]
struct AmpCurve {
    hard: f32,
    angle: f32,
    low: Arc<[[f32; 2]]>,
    high: Arc<[[f32; 2]]>,
}
impl AmpCurve {
    fn new(hard: f32, angle: f32) -> Self {
        let p = 1. + 3. * f64::from(hard);
        let ampm = f64::from(angle) * PI / 180.;
        let low: Vec<_> = (0..=1024)
            .map(|n| {
                let r = f64::from(n) / 256.;
                let a = (1. + r.powf(p)).powf(-1. / (2. * p));
                let ph = ampm * r / (1. + r);
                [(a * ph.cos()) as f32, (a * ph.sin()) as f32]
            })
            .collect();
        let high: Vec<_> = (0..=1024)
            .map(|n| {
                let inv = f64::from(n) / 4096.;
                let a = (1. + inv.powf(p)).powf(-1. / (2. * p));
                let ph = ampm / (1. + inv);
                [(a * ph.cos()) as f32, (a * ph.sin()) as f32]
            })
            .collect();
        Self {
            hard,
            angle,
            low: low.into(),
            high: high.into(),
        }
    }
    fn apply(&self, e: &Engine, iq: &mut Iq, sat_db: f32) -> bool {
        let sat = f64::from(10_f32.powf(sat_db / 10.));
        let f = |(a, b): (&mut f32, &mut f32)| {
            let (x, y) = (*a, *b);
            let r = (f64::from(x) * f64::from(x) + f64::from(y) * f64::from(y)) / sat;
            let (table, position, scale) = if r > 4. {
                (&self.high, 4096. / r, (1. / r.sqrt()) as f32)
            } else {
                (&self.low, r * 256., 1.)
            };
            let n = (position as usize).min(1023);
            let t = (position - n as f64) as f32;
            let i = (table[n][0] + (table[n + 1][0] - table[n][0]) * t) * scale;
            let q = (table[n][1] + (table[n + 1][1] - table[n][1]) * t) * scale;
            *a = x * i - y * q;
            *b = x * q + y * i;
            i.hypot(q)
        };
        let peak = if let Some(pool) = &e.pool {
            pool.install(|| {
                iq.0.par_iter_mut()
                    .zip(&mut iq.1)
                    .with_min_len(8192)
                    .map(f)
                    .reduce(|| 1., f32::min)
            })
        } else {
            iq.0.iter_mut().zip(&mut iq.1).map(f).fold(1., f32::min)
        };
        peak < 0.9
    }
}
#[derive(Clone)]
pub struct FrontEnd {
    standard: Standard,
    if_bank: Option<(f32, [Fir; 4])>,
    phase: f64,
    input_curve: Option<AmpCurve>,
    if_curve: Option<AmpCurve>,
}
#[derive(Debug)]
pub struct FrontOutput {
    pub iq: Iq,
    pub identity: Identity,
    pub sample_rate: f64,
    pub gain_db: f32,
    pub input_power_db: f32,
    pub overloaded: bool,
    pub passband_lower_hz: f64,
    pub passband_upper_hz: f64,
}
fn nonlinear(
    curve: &mut Option<AmpCurve>,
    e: &Engine,
    iq: &mut Iq,
    sat: f32,
    h: f32,
    ph: f32,
) -> bool {
    if curve.as_ref().is_none_or(|c| c.hard != h || c.angle != ph) {
        *curve = Some(AmpCurve::new(h, ph));
    }
    curve.as_ref().unwrap().apply(e, iq, sat)
}
impl FrontEnd {
    pub fn new(s: Standard) -> Self {
        Self {
            standard: s,
            if_bank: None,
            phase: 0.,
            input_curve: None,
            if_curve: None,
        }
    }
    pub fn process(
        &mut self,
        e: &Engine,
        frame: &Transmission,
        p: FrontSettings,
    ) -> Result<FrontOutput, Error> {
        if !p.valid() {
            return Err(Error::InvalidSettings);
        }
        if frame.sample_rate != self.standard.sample_rate()
            || Identity::vision(self.standard, frame.identity.frame) != Some(frame.identity)
            || !iq_valid(&frame.iq.0, &frame.iq.1)
            || frame.iq.0.len() != frame.identity.count
        {
            return Err(Error::InvalidSignal);
        }
        let mut candidate = self.clone();
        let out = candidate.run(e, frame, p)?;
        *self = candidate;
        Ok(out)
    }
    fn run(
        &mut self,
        e: &Engine,
        frame: &Transmission,
        p: FrontSettings,
    ) -> Result<FrontOutput, Error> {
        let rate = frame.sample_rate;
        let mut iq = frame.iq.clone();
        if p.gain_db != 0. {
            let gain = db_gain(p.gain_db);
            iq.0.iter_mut().chain(&mut iq.1).for_each(|x| *x *= gain);
        }
        let real: f32 = iq.0.iter().map(|&x| x * x).sum();
        let imag: f32 = iq.1.iter().map(|&x| x * x).sum();
        let power = 10.
            * ((real + imag) / iq.0.len().max(1) as f32)
                .max(1e-12)
                .log10();
        let mut over = p.enabled
            && nonlinear(
                &mut self.input_curve,
                e,
                &mut iq,
                p.input_saturation_db,
                p.input_hardness,
                p.input_ampm_degrees,
            );
        let step = -TAU * f64::from(p.tuning_offset_khz) * 1000. / rate;
        if step != 0. || self.phase != 0. {
            let (dc, ds) = (step.cos(), step.sin());
            let (mut c, mut s) = (self.phase.cos(), self.phase.sin());
            for (n, (i, q)) in iq.0.iter_mut().zip(&mut iq.1).enumerate() {
                let (x, y) = (*i, *q);
                let (a, b) = (c as f32, s as f32);
                *i = x * a - y * b;
                *q = x * b + y * a;
                (c, s) = (c * dc - s * ds, c * ds + s * dc);
                if n & 1023 == 0 {
                    let norm = c.hypot(s);
                    c /= norm;
                    s /= norm;
                }
            }
            // Reference tuner phase. The accelerated Swift loop computes the
            // same phase analytically instead of using the final recurrence.
            self.phase = s.atan2(c);
        }
        let low = -1.25e6;
        let high = f64::from(p.rf_bandwidth_mhz) * 1e6 - 1.25e6;
        if self
            .if_bank
            .as_ref()
            .is_none_or(|x| x.0 != p.rf_bandwidth_mhz)
        {
            let center = (low + high) / 2.;
            let half = (high - low) / 2.;
            let (a, b) = complex_kernel_at(
                rate,
                48,
                Some(center),
                |_| 0.,
                |f| taper(f - center, half, 200_000.),
            );
            self.if_bank = Some((
                p.rf_bandwidth_mhz,
                [
                    Fir::new(a.clone()),
                    Fir::new(b.clone()),
                    Fir::new(a),
                    Fir::new(b),
                ],
            ));
        }
        let bank = &mut self.if_bank.as_mut().unwrap().1;
        let (ai, bi) = (bank[0].run(&iq.0, Some(e)), bank[1].run(&iq.0, Some(e)));
        let (aq, bq) = (bank[2].run(&iq.1, Some(e)), bank[3].run(&iq.1, Some(e)));
        for n in 0..iq.0.len() {
            iq.0[n] = ai[n] - bq[n];
            iq.1[n] = bi[n] + aq[n];
        }
        if p.enabled {
            over = nonlinear(
                &mut self.if_curve,
                e,
                &mut iq,
                p.if_saturation_db,
                p.if_hardness,
                p.if_ampm_degrees,
            ) || over;
        }
        if !iq_valid(&iq.0, &iq.1) || !power.is_finite() {
            return Err(Error::InvalidSignal);
        }
        Ok(FrontOutput {
            iq,
            identity: frame.identity,
            sample_rate: rate,
            gain_db: p.gain_db,
            input_power_db: power,
            overloaded: over,
            passband_lower_hz: low,
            passband_upper_hz: high,
        })
    }
}

/// Unity-DC companion notch. Bypassing it is a caller policy, not state reset.
#[derive(Clone)]
pub struct SoundNotch {
    coeff: [f32; 5],
    history: [f32; 4],
}
impl SoundNotch {
    pub fn new(frequency: f64, rate: f64) -> Result<Self, Error> {
        if !rate.is_finite() || !frequency.is_finite() || frequency <= 0. || frequency >= rate / 2.
        {
            return Err(Error::InvalidSettings);
        }
        let c = (TAU * frequency / rate).cos();
        let r = 0.98;
        let denom = 2. - 2. * c;
        if denom <= 0. {
            return Err(Error::InvalidSettings);
        }
        let gain = (1. - 2. * r * c + r * r) / denom;
        Ok(Self {
            coeff: [
                gain as f32,
                (-2. * c * gain) as f32,
                gain as f32,
                (-2. * r * c) as f32,
                (r * r) as f32,
            ],
            history: [0.; 4],
        })
    }
    pub fn process(&mut self, input: &[f32]) -> Vec<f32> {
        let [b0, b1, b2, a1, a2] = self.coeff;
        input
            .iter()
            .map(|&x| {
                let [x1, x2, y1, y2] = self.history;
                let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
                self.history = [x, x1, y, y1];
                y
            })
            .collect()
    }
}

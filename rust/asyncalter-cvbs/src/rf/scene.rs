// SPDX-License-Identifier: AGPL-3.0-only
//! Ana-Line TVPropagation and TVLightning models (creative, not calibrated).
use super::*;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Antenna {
    Dipole,
    Yagi,
    LogPeriodic,
    BowTie,
}
impl Antenna {
    pub fn loss_db(self, degrees: f64) -> f64 {
        let beam = match self {
            Self::Dipole => 100.,
            Self::Yagi => 38.,
            Self::LogPeriodic => 65.,
            Self::BowTie => 50.,
        };
        let mut a = (degrees - (degrees / 360.).round_ties_even() * 360.).abs();
        if self == Self::Dipole {
            a = a.min((180. - a).abs());
        }
        (12. * (a / beam).powi(2)).min(if self == Self::Dipole { 24. } else { 30. })
    }
}
#[derive(Debug, Clone, Copy)]
pub struct Weather {
    pub enabled: bool,
    pub rain_mm_hour: f32,
    pub snow_mm_hour: f32,
    pub fog_g_m3: f32,
    pub humidity_percent: f32,
    pub temperature_c: f32,
    pub sunlight: f32,
    pub clutter: f32,
    pub lightning: f32,
    pub strikes_per_min: f32,
    pub ionization: f32,
}
impl Default for Weather {
    fn default() -> Self {
        Self {
            enabled: false,
            rain_mm_hour: 0.,
            snow_mm_hour: 0.,
            fog_g_m3: 0.,
            humidity_percent: 50.,
            temperature_c: 20.,
            sunlight: 0.5,
            clutter: 0.5,
            lightning: 0.,
            strikes_per_min: 30.,
            ionization: 0.,
        }
    }
}
#[derive(Debug, Clone, Copy)]
pub struct SceneSettings {
    pub enabled: bool,
    pub frequency_mhz: f32,
    pub distance_km: f32,
    pub tx_height_m: f32,
    pub rx_height_m: f32,
    pub antenna: Antenna,
    pub antenna_elevation_degrees: f32,
    pub antenna_gain_db: f32,
    pub ridge_enabled: bool,
    pub ridge_height_m: f32,
    pub ridge_position: f32,
    pub refraction_k: f32,
    pub ground_reflection: f32,
    pub weather: Weather,
}
impl Default for SceneSettings {
    fn default() -> Self {
        Self {
            enabled: false,
            frequency_mhz: 600.,
            distance_km: 10.,
            tx_height_m: 120.,
            rx_height_m: 20.,
            antenna: Antenna::Yagi,
            antenna_elevation_degrees: 0.,
            antenna_gain_db: 12.,
            ridge_enabled: false,
            ridge_height_m: 65.,
            ridge_position: 0.5,
            refraction_k: 4. / 3.,
            ground_reflection: 0.,
            weather: Weather::default(),
        }
    }
}
impl SceneSettings {
    pub fn validate(self) -> Result<(), Error> {
        let w = self.weather;
        if [
            (self.frequency_mhz, 50., 860.),
            (self.distance_km, 3., 50.),
            (self.tx_height_m, 20., 300.),
            (self.rx_height_m, 2., 150.),
            (self.antenna_elevation_degrees, -90., 90.),
            (self.antenna_gain_db, -5., 25.),
            (self.ridge_height_m, 0., 500.),
            (self.ridge_position, 0.1, 0.9),
            (self.refraction_k, 0.65, 4.),
            (self.ground_reflection, 0., 0.8),
            (w.rain_mm_hour, 0., 120.),
            (w.snow_mm_hour, 0., 20.),
            (w.fog_g_m3, 0., 0.5),
            (w.humidity_percent, 0., 100.),
            (w.temperature_c, -30., 50.),
            (w.sunlight, 0., 1.),
            (w.clutter, 0., 1.),
            (w.lightning, 0., 1.),
            (w.strikes_per_min, 0., 120.),
            (w.ionization, 0., 1.),
        ]
        .into_iter()
        .all(|(x, l, h)| in_range(x, l, h))
        {
            Ok(())
        } else {
            Err(Error::InvalidSettings)
        }
    }
}
#[derive(Debug, Clone, Copy)]
pub struct SceneReport {
    pub space_loss_db: f64,
    pub diffraction_loss_db: f64,
    pub antenna_loss_db: f64,
    pub weather_loss_db: f64,
    pub relative_gain_db: f64,
    pub refraction_k: f64,
    pub ridge_clearance_m: f64,
    pub diffraction_point_m: f64,
    pub obstruction_height_m: f64,
    pub fresnel_radius_m: f64,
    pub arrival_degrees: f64,
    pub ground_delay_seconds: f64,
    pub ground_amplitude: f64,
    pub ground_arrival_degrees: f64,
    pub clutter_amplitude: f64,
    pub thermal_noise_scale: f32,
}
pub fn evaluate(s: SceneSettings, carrier_offset_hz: f64) -> Result<SceneReport, Error> {
    s.validate()?;
    if !carrier_offset_hz.is_finite() || f64::from(s.frequency_mhz) * 1e6 + carrier_offset_hz <= 0.
    {
        return Err(Error::InvalidSettings);
    }
    Ok(report(s, carrier_offset_hz))
}
fn report(s: SceneSettings, offset: f64) -> SceneReport {
    const R: f64 = 6_371_000.;
    const C: f64 = 299_792_458.;
    let f = f64::from(s.frequency_mhz) * 1e6 + offset;
    let wavelength = C / f;
    let d = 1000. * f64::from(s.distance_km);
    let (tx, rx) = (f64::from(s.tx_height_m), f64::from(s.rx_height_m));
    let w = s.weather;
    let gradient = if w.enabled {
        24. * (f64::from(w.sunlight) - 0.5) - 0.12 * (f64::from(w.humidity_percent) - 50.)
            + 0.15 * (f64::from(w.temperature_c) - 20.)
    } else {
        0.
    };
    let inverse_k = 1. / f64::from(s.refraction_k) + R * 1e-9 * gradient;
    let k = (1. / inverse_k.max(0.25)).clamp(0.65, 4.);
    let earth = (d / 2. + k * R * (tx - rx) / d).clamp(d * 0.1, d * 0.9);
    let obstruction_at = |x: f64, h: f64| {
        let bulge = x * (d - x) / (2. * k * R);
        let line = tx + (rx - tx) * x / d;
        (h + bulge - line) * (2. * d / (wavelength * x * (d - x))).sqrt()
    };
    let ridge = d * f64::from(s.ridge_position);
    let ridge_dominant = s.ridge_enabled
        && obstruction_at(ridge, f64::from(s.ridge_height_m)) >= obstruction_at(earth, 0.);
    let a = if ridge_dominant { ridge } else { earth };
    let b = d - a;
    let bulge = a * b / (2. * k * R);
    let line = tx + (rx - tx) * a / d;
    let obstruction = if ridge_dominant {
        f64::from(s.ridge_height_m)
    } else {
        0.
    } + bulge;
    let clearance = line - obstruction;
    let fresnel = (wavelength * a * b / d).sqrt();
    let v = -clearance * (2. * d / (wavelength * a * b)).sqrt();
    let diffraction = |v: f64| {
        if v > -0.78 {
            6.9 + 20. * (((v - 0.1).powi(2) + 1.).sqrt() + v - 0.1).log10()
        } else {
            0.
        }
    };
    let loss = diffraction(v);
    let arrival = (if clearance < 0. {
        obstruction - rx
    } else {
        tx - rx
    })
    .atan2(if clearance < 0. { b } else { d })
        * 180.
        / PI;
    let elevation = f64::from(s.antenna_elevation_degrees);
    let ant = s.antenna.loss_db(elevation - arrival);
    let space = 20. * (4. * PI * d / wavelength).log10();
    let reference = 20. * (4. * PI * 10_000. / (C / 600e6)).log10();
    let (rain, snow, fog) = (
        f64::from(w.rain_mm_hour),
        f64::from(w.snow_mm_hour),
        f64::from(w.fog_g_m3),
    );
    let bulk = if w.enabled {
        f64::from(s.distance_km)
            * (f / 1e9).powi(2)
            * (0.00012 * rain + 0.00006 * snow + 0.002 * fog)
    } else {
        0.
    };
    let surface = if w.enabled {
        0.7 * (rain / 120.)
            + 0.6 * (snow / 20.)
            + 0.15 * ((f64::from(w.humidity_percent) - 70.) / 30.).max(0.)
    } else {
        0.
    };
    let direct_length = d.hypot(tx - rx);
    let ground_length = d.hypot(tx + rx);
    let ground_arrival = -(tx + rx).atan2(d) * 180. / PI;
    let gv =
        (obstruction - (tx - (tx + rx) * a / d).abs()) * (2. * d / (wavelength * a * b)).sqrt();
    let gain = f64::from(s.antenna_gain_db) - 12.;
    let ground = f64::from(s.ground_reflection)
        * (if w.enabled {
            1. + 0.4 * rain / 120.
        } else {
            1.
        })
        * 10_f64
            .powf((gain - diffraction(gv) - s.antenna.loss_db(elevation - ground_arrival)) / 20.);
    let clutter = if w.enabled {
        f64::from(w.clutter)
            * (0.001 * rain + 0.002 * snow + 0.04 * fog).min(0.12)
            * 10_f64.powf((gain - loss - s.antenna.loss_db(elevation + 18.)) / 20.)
    } else {
        0.
    };
    SceneReport {
        space_loss_db: space,
        diffraction_loss_db: loss,
        antenna_loss_db: ant,
        weather_loss_db: bulk + surface,
        relative_gain_db: reference - space + gain - ant - loss - bulk - surface,
        refraction_k: k,
        ridge_clearance_m: clearance,
        diffraction_point_m: a,
        obstruction_height_m: obstruction,
        fresnel_radius_m: fresnel,
        arrival_degrees: arrival,
        ground_delay_seconds: (ground_length - direct_length) / C,
        ground_amplitude: ground,
        ground_arrival_degrees: ground_arrival,
        clutter_amplitude: clutter,
        thermal_noise_scale: if w.enabled {
            ((f64::from(w.temperature_c) + 273.15) / 293.15).sqrt() as f32
        } else {
            1.
        },
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LightningEvent {
    pub token: u64,
    pub time: f64,
    pub intensity: f32,
}
fn hash(input: u64) -> u64 {
    let mut z = input.wrapping_add(STEP);
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}
pub fn lightning_events(
    time: f64,
    duration: f64,
    seed: u64,
    s: SceneSettings,
) -> Vec<LightningEvent> {
    let w = s.weather;
    let end = time + duration;
    if !s.enabled
        || !w.enabled
        || !w.lightning.is_finite()
        || w.lightning <= 0.
        || !w.strikes_per_min.is_finite()
        || w.strikes_per_min <= 0.
        || !time.is_finite()
        || time < 0.
        || !duration.is_finite()
        || duration <= 0.
        || !end.is_finite()
        || end * 4. >= u64::MAX as f64
    {
        return Vec::new();
    }
    let first = ((time * 4.).floor() as u64).saturating_sub(1);
    let last = (end * 4.).floor() as u64;
    (first..=last)
        .filter_map(|cell| {
            let token = hash(seed.wrapping_add(cell.wrapping_mul(0x9e3779b9)));
            if f64::from((token & 0xffff) as u16) / 65536.
                >= f64::from(w.strikes_per_min.min(120.)) / 240.
            {
                return None;
            }
            let t = cell as f64 * 0.25
                + 0.02
                + f64::from(((token >> 16) & 0xffff) as u16) / 65535. * 0.20;
            (t < end && t + 0.003 > time).then_some(LightningEvent {
                token,
                time: t,
                intensity: w.lightning,
            })
        })
        .collect()
}

#[derive(Clone, Default)]
pub(super) struct SceneChannel {
    tail: Iq,
}
impl SceneChannel {
    pub(super) fn propagate(&mut self, input: &Iq, rate: f64, time: f64, s: SceneSettings) -> Iq {
        if !s.enabled {
            self.tail.0.clear();
            self.tail.1.clear();
            return input.clone();
        }
        let p = report(s, 0.);
        let f = f64::from(s.frequency_mhz) * 1e6;
        let direct = 10_f64.powf(p.relative_gain_db / 20.) as f32;
        let scale = 10_f64.powf(
            (20. * (600e6 / f).log10()
                - 20. * (f64::from(s.distance_km) / 10.).log10()
                - p.weather_loss_db)
                / 20.,
        );
        let mut rays = Vec::with_capacity(2);
        if p.ground_amplitude > 0. {
            rays.push((
                p.ground_delay_seconds * rate,
                (p.ground_amplitude * scale) as f32,
                PI - TAU * f * p.ground_delay_seconds,
                0.,
            ));
        }
        if p.clutter_amplitude > 0. {
            let delay = (0.8 + f64::from(s.distance_km) * 0.04) * 1e-6;
            rays.push((
                delay * rate,
                (p.clutter_amplitude * scale) as f32,
                -TAU * f * delay + TAU * 0.07 * time,
                0.07,
            ));
        }
        let (mut x, mut y) = self.tail.clone();
        let prefix = x.len();
        x.extend_from_slice(&input.0);
        y.extend_from_slice(&input.1);
        let mut out = (
            input.0.iter().map(|&v| v * direct).collect::<Vec<_>>(),
            input.1.iter().map(|&v| v * direct).collect::<Vec<_>>(),
        );
        for (delay, amp, phase, doppler) in rays {
            let whole = delay.ceil() as usize;
            let frac = (whole as f64 - delay) as f32;
            let (mut c, mut s) = (phase.cos(), phase.sin());
            let step = TAU * doppler / rate;
            let (dc, ds) = (step.cos(), step.sin());
            for n in 0..out.0.len() {
                if let Some(j) = (prefix + n).checked_sub(whole) {
                    if j < x.len() {
                        let (a, b) = if j + 1 < x.len() {
                            (
                                x[j] + (x[j + 1] - x[j]) * frac,
                                y[j] + (y[j + 1] - y[j]) * frac,
                            )
                        } else {
                            (x[j], y[j])
                        };
                        out.0[n] += amp * (a * c as f32 - b * s as f32);
                        out.1[n] += amp * (a * s as f32 + b * c as f32);
                    }
                }
                if doppler != 0. {
                    (c, s) = (c * dc - s * ds, c * ds + s * dc);
                }
            }
        }
        let n = x.len();
        let keep = (5e-6 * rate).ceil() as usize + 2;
        self.tail = (
            x[n.saturating_sub(keep)..].to_vec(),
            y[n.saturating_sub(keep)..].to_vec(),
        );
        out
    }
    pub(super) fn noise_scale(s: SceneSettings) -> f32 {
        if s.enabled {
            report(s, 0.).thermal_noise_scale
        } else {
            1.
        }
    }
    pub(super) fn interference(iq: &mut Iq, rate: f64, time: f64, seed: u64, s: SceneSettings) {
        if !s.enabled || !s.weather.enabled {
            return;
        }
        let w = s.weather;
        let f = f64::from(s.frequency_mhz) * 1e6;
        let ion = f64::from(w.ionization)
            * (100e6 / f).powf(3.5).min(1.)
            * (0.6 + 0.4 * f64::from(w.sunlight))
            * 10_f64.powf(
                (f64::from(s.antenna_gain_db)
                    - 12.
                    - s.antenna
                        .loss_db(f64::from(s.antenna_elevation_degrees) - 10.))
                    / 20.,
            );
        if ion > 0. {
            let step = TAU * 26_000. / rate;
            let prog = TAU * 173. / rate;
            let angle = TAU * 26_000. * time;
            let program = TAU * 173. * time;
            let (mut x, mut y, mut px, mut py) =
                (angle.cos(), angle.sin(), program.cos(), program.sin());
            let (c, s, pc, ps) = (step.cos(), step.sin(), prog.cos(), prog.sin());
            let amp = (0.7 * ion) as f32;
            for (a, b) in iq.0.iter_mut().zip(&mut iq.1) {
                let env = (0.65 + 0.25 * py) as f32;
                *a += amp * env * x as f32;
                *b += amp * env * y as f32;
                (x, y) = (x * c - y * s, x * s + y * c);
                (px, py) = (px * pc - py * ps, px * ps + py * pc);
            }
        }
        let count = iq.0.len();
        for e in lightning_events(time, count as f64 / rate, seed, s) {
            let begin = ((e.time - time) * rate).floor() as usize;
            let end = (((e.time + 0.003 - time) * rate).ceil() as usize).min(count);
            let amp = 8. * e.intensity * (100e6 / f).min(1.).sqrt() as f32;
            for n in begin..end {
                let age = time + n as f64 / rate - e.time;
                if age < 0. {
                    continue;
                }
                let decay = (-age / 0.0006).exp() as f32;
                let key = (time * rate).round() as u64 + n as u64;
                let h = hash(e.token ^ key);
                iq.0[n] += amp * decay * ((h & 0xffff) as f32 / 32767.5 - 1.);
                iq.1[n] += amp * decay * (((h >> 16) & 0xffff) as f32 / 32767.5 - 1.);
            }
        }
    }
}

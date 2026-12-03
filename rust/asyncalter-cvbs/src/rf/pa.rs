// SPDX-License-Identifier: AGPL-3.0-only
//! TVTransmitter's separate vision/sound PA with a 2× causal envelope.
use super::*;

#[derive(Clone, Default)]
pub(super) struct Amplifier {
    pub peak: f32,
    pub mean: f32,
    cache: Option<([f32; 3], usize, Arc<[[f32; 2]]>)>,
    previous: [f32; 2],
    fir: Option<(Fir, Fir)>,
}
fn power(i: &[f32], q: &[f32]) -> f32 {
    if i.is_empty() {
        return 0.;
    }
    let a: f32 = i.iter().map(|&x| x * x).sum();
    let b: f32 = q.iter().map(|&x| x * x).sum();
    (a + b) / i.len() as f32
}
impl Amplifier {
    pub fn apply(&mut self, e: &Engine, iq: Iq, settings: TxSettings, other: &[f32]) -> Iq {
        let (i, q) = iq;
        let n = i.len();
        if !settings.pa_enabled || n == 0 {
            self.peak = 0.;
            self.mean = power(&i, &q);
            self.previous = [
                i.last().copied().unwrap_or(0.),
                q.last().copied().unwrap_or(0.),
            ];
            self.fir = None;
            return (i, q);
        }
        let curve = [
            settings.backoff_db,
            settings.hardness,
            settings.phase_degrees,
        ];
        let points = settings.profile.points();
        if self
            .cache
            .as_ref()
            .is_none_or(|x| x.0 != curve || x.1 != points)
        {
            let saturation = 10_f64.powf(f64::from(settings.backoff_db) / 10.);
            let p = 1. + 3. * f64::from(settings.hardness);
            let table: Vec<_> = (0..=points)
                .map(|point| {
                    let ratio = (point as f64 * 16. / points as f64) / saturation;
                    let compression = (1. + ratio.powf(p)).powf(-1. / (2. * p));
                    let phase =
                        f64::from(settings.phase_degrees) * PI / 180. * ratio / (1. + ratio);
                    [
                        (compression * phase.cos()) as f32,
                        (compression * phase.sin()) as f32,
                    ]
                })
                .collect();
            self.cache = Some((curve, points, table.into()));
        }
        let fir = self.fir.get_or_insert_with(|| {
            let taps = kernel(0.225, 1., 12);
            (Fir::new(taps.clone()), Fir::new(taps))
        });
        let table = &self.cache.as_ref().unwrap().2;
        let coupling = 2. * settings.shared_coupling;
        let scale = other.len() as f64 / n as f64;
        let ext_fixed = if other.len() == 1 {
            coupling * other[0]
        } else {
            0.
        };
        let initial = self.previous;
        let mut re = vec![0.; n * 2];
        let mut im = vec![0.; n * 2];
        let transform = |(idx, (re, im)): (usize, (&mut [f32], &mut [f32]))| {
            let prior = if idx == 0 {
                initial
            } else {
                [i[idx - 1], q[idx - 1]]
            };
            let current = [i[idx], q[idx]];
            let ext = if other.len() > 1 {
                coupling * other[((idx as f64 * scale) as usize).min(other.len() - 1)]
            } else {
                ext_fixed
            };
            let mut peak = 0_f32;
            for (half, [x, y]) in [
                [(prior[0] + current[0]) * 0.5, (prior[1] + current[1]) * 0.5],
                current,
            ]
            .into_iter()
            .enumerate()
            {
                let power = x * x + y * y + ext;
                peak = peak.max(power);
                let (j, t) = if settings.profile.reduced() {
                    let pos = (power * (points as f32 / 16.)).clamp(0., points as f32);
                    let j = (pos as usize).min(points - 1);
                    (j, pos - j as f32)
                } else {
                    let pos = (f64::from(power) * (points as f64 / 16.)).clamp(0., points as f64);
                    let j = (pos as usize).min(points - 1);
                    (j, (pos - j as f64) as f32)
                };
                let a = table[j][0] + (table[j + 1][0] - table[j][0]) * t;
                let b = table[j][1] + (table[j + 1][1] - table[j][1]) * t;
                re[half] = x * a - y * b;
                im[half] = x * b + y * a;
            }
            peak
        };
        self.peak = if let Some(pool) = &e.pool {
            pool.install(|| {
                re.par_chunks_mut(2)
                    .zip(im.par_chunks_mut(2))
                    .enumerate()
                    .with_min_len(4096)
                    .map(transform)
                    .reduce(|| 0., f32::max)
            })
        } else {
            re.chunks_mut(2)
                .zip(im.chunks_mut(2))
                .enumerate()
                .map(transform)
                .fold(0., f32::max)
        };
        self.previous = [i[n - 1], q[n - 1]];
        let out = (fir.0.decimate2(&re, e), fir.1.decimate2(&im, e));
        self.mean = power(&out.0, &out.1);
        out
    }
}

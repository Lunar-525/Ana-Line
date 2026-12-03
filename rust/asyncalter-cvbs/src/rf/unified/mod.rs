// SPDX-License-Identifier: AGPL-3.0-only
//! Synchronous unified PAL/NTSC backend. All recursive state is committed atomically.
use super::{audio_count, continuity, receiver::*, scene::*, *};
use crate::{DecoderSettings, EncoderDamage, Pixel};

mod detect;
use detect::Detector;
pub use detect::{Lock, ReceiverDamage, Synchronization, VisionResult};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SoundMode {
    Split,
    Intercarrier,
}
#[derive(Debug, Clone, Copy)]
pub struct Settings {
    pub tx: TxSettings,
    pub front: FrontSettings,
    pub scene: SceneSettings,
    pub rf: RfPathSettings,
    pub damage: ReceiverDamage,
    pub decoder: DecoderSettings,
    pub encoder: EncoderDamage,
    pub seed: u64,
    pub automatic_gain: bool,
    pub manual_gain_db: f32,
    pub automatic_fine_tuning: bool,
    pub shared_agc: bool,
    pub sound_notch: bool,
    pub video_lowpass: bool,
    pub sound_mode: SoundMode,
    /// Selects the Swift accelerated-equivalent feedback and reconstruction
    /// arithmetic, not the number of Rust workers.
    pub accelerated: bool,
}
impl Settings {
    pub fn for_standard(s: Standard) -> Self {
        Self {
            tx: TxSettings::default(),
            front: FrontSettings::for_standard(s),
            scene: SceneSettings::default(),
            rf: RfPathSettings::default(),
            damage: ReceiverDamage::default(),
            decoder: DecoderSettings::default(),
            encoder: EncoderDamage::default(),
            seed: 42,
            automatic_gain: true,
            manual_gain_db: 0.,
            automatic_fine_tuning: true,
            shared_agc: false,
            sound_notch: true,
            video_lowpass: false,
            sound_mode: SoundMode::Split,
            accelerated: true,
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(usize)]
pub enum Stage {
    Modulation,
    Combination,
    Channel,
    FrontEnd,
    CarrierEstimation,
    CarrierPll,
    Detection,
    Decode,
    Sound,
}
#[derive(Debug, Clone, Copy)]
pub struct Progress {
    pub last: Option<Identity>,
    pub continuity: Continuity,
    pub commits: u64,
    pub discontinuities: u64,
    pub repeats: u64,
}
impl Default for Progress {
    fn default() -> Self {
        Self {
            last: None,
            continuity: Continuity::First,
            commits: 0,
            discontinuities: 0,
            repeats: 0,
        }
    }
}
impl Progress {
    fn advance(&mut self, id: Identity) -> Continuity {
        let c = continuity(self.last, id);
        if matches!(c, Continuity::ForwardGap { .. }) {
            self.discontinuities += 1;
        }
        if c == Continuity::RepeatOrRewind {
            self.repeats += 1;
        }
        self.last = Some(id);
        self.continuity = c;
        self.commits += 1;
        c
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fault {
    AfterModulation,
    AfterChannel,
    AfterFrontEnd,
    AfterSound,
    BeforeCommit,
}
#[derive(Debug)]
pub struct Reception {
    pub identity: Identity,
    pub continuity: Continuity,
    pub vision: VisionResult,
    pub audio: Option<SoundOutput>,
    pub transmitter: TxTelemetry,
    pub lightning: Vec<LightningEvent>,
    pub front_gain_db: f32,
    pub front_overloaded: bool,
    pub input_power_db: f32,
}

#[derive(Clone)]
pub struct Unified {
    standard: Standard,
    tx: TransmitChain,
    front: FrontEnd,
    detector: Detector,
    extractor: SoundExtractor,
    extractor_mode: SoundMode,
    sound: FmDemodulator,
    common_gain: f32,
    progress: [Progress; 9],
    strict: bool,
}
impl Unified {
    pub fn new(s: Standard, seed: u64) -> Self {
        Self {
            standard: s,
            tx: TransmitChain::new(s, seed),
            front: FrontEnd::new(s),
            detector: Detector::new(s),
            extractor: SoundExtractor::new(s, SOUND_RATE, 12).expect("valid sound rate"),
            extractor_mode: SoundMode::Split,
            sound: FmDemodulator::new(s, false),
            common_gain: 1.,
            progress: [Progress::default(); 9],
            strict: false,
        }
    }
    pub fn set_strict_frame_order(&mut self, value: bool) {
        self.strict = value;
    }
    pub fn progress(&self, stage: Stage) -> Progress {
        self.progress[stage as usize]
    }
    pub fn process_rgb(
        &mut self,
        e: &Engine,
        frame: u64,
        rgb: &[Pixel],
        audio: Option<&[f32]>,
        p: Settings,
    ) -> Result<Reception, Error> {
        let cvbs = e.encode(self.standard, frame, rgb, p.encoder)?;
        self.process(e, frame, &cvbs, audio, p)
    }
    pub fn process(
        &mut self,
        e: &Engine,
        frame: u64,
        cvbs: &[f32],
        audio: Option<&[f32]>,
        p: Settings,
    ) -> Result<Reception, Error> {
        self.process_with_fault(e, frame, cvbs, audio, p, None)
    }
    /// Fault injection makes state rollback testable after a late recursive stage.
    pub fn process_with_fault(
        &mut self,
        e: &Engine,
        frame: u64,
        cvbs: &[f32],
        audio: Option<&[f32]>,
        p: Settings,
        fault: Option<Fault>,
    ) -> Result<Reception, Error> {
        let mut next = self.clone();
        let out = next.run(e, frame, cvbs, audio, p, fault)?;
        *self = next;
        Ok(out)
    }
    fn run(
        &mut self,
        e: &Engine,
        frame: u64,
        cvbs: &[f32],
        audio: Option<&[f32]>,
        mut p: Settings,
        fault: Option<Fault>,
    ) -> Result<Reception, Error> {
        let s = self.standard;
        let id = Identity::vision(s, frame).ok_or(Error::InvalidSignal)?;
        if cvbs.len() != id.count
            || !finite(cvbs)
            || audio.is_some_and(|a| audio_count(s, frame, PCM_RATE) != Some(a.len()) || !finite(a))
        {
            return Err(Error::InvalidSignal);
        }
        if !p.damage.valid()
            || !in_range(p.manual_gain_db, -20., 80.)
            || !p.front.valid()
            || !in_range(p.decoder.chroma_leakage, 0., 1.)
            || !in_range(p.decoder.comb_failure, 0., 1.)
        {
            return Err(Error::InvalidSettings);
        }
        let relation = continuity(self.progress[Stage::Modulation as usize].last, id);
        if self.strict && relation == Continuity::RepeatOrRewind {
            return Err(Error::OutOfOrderFrame);
        }
        if p.shared_agc {
            p.front.gain_db = if p.automatic_gain {
                20. * self.common_gain.clamp(0.1, 10_000.).log10()
            } else {
                p.manual_gain_db
            };
        }
        let check = |at| {
            if fault == Some(at) {
                Err(Error::InjectedFault)
            } else {
                Ok(())
            }
        };
        if !p.accelerated {
            p.rf.reference_noise = true;
        }
        let tx =
            self.tx
                .transmit_scene(e, frame, cvbs, audio, p.tx, Some(p.rf), p.scene, p.seed)?;
        for stage in [Stage::Modulation, Stage::Combination] {
            self.progress[stage as usize].advance(id);
        }
        check(Fault::AfterModulation)?;
        self.progress[Stage::Channel as usize].advance(id);
        check(Fault::AfterChannel)?;
        let front = self.front.process(e, &tx, p.front)?;
        let (vision, pre_notch) = self.detector.detect(e, &front, p)?;
        for stage in [
            Stage::FrontEnd,
            Stage::CarrierEstimation,
            Stage::CarrierPll,
            Stage::Detection,
            Stage::Decode,
        ] {
            self.progress[stage as usize].advance(id);
        }
        check(Fault::AfterFrontEnd)?;
        let audio = if audio.is_some() {
            if self.extractor_mode != p.sound_mode {
                self.extractor.reset();
                self.extractor_mode = p.sound_mode;
            }
            let extracted = match p.sound_mode {
                SoundMode::Split => self.extractor.split(
                    e,
                    front.identity,
                    front.sample_rate,
                    &front.iq,
                    sound_carrier(s) - f64::from(p.front.tuning_offset_khz) * 1000.,
                    p.tx.profile,
                )?,
                SoundMode::Intercarrier => self.extractor.intercarrier(
                    e,
                    front.identity,
                    front.sample_rate,
                    pre_notch.as_deref().ok_or(Error::InvalidSignal)?,
                    sound_carrier(s),
                    p.tx.profile,
                )?,
            };
            let rx = SoundRxSettings {
                rf_bandwidth_mhz: p.front.rf_bandwidth_mhz,
                tuning_offset_khz: p.front.tuning_offset_khz,
                agc_enabled: p.damage.agc_enabled,
                automatic_gain: p.automatic_gain,
                receiver_gain: if p.shared_agc {
                    1.
                } else {
                    self.detector.gain()
                },
                seed: p.seed,
                ..SoundRxSettings::default()
            };
            let a = self.sound.demodulate(frame, SOUND_RATE, &extracted, rx)?;
            self.progress[Stage::Sound as usize].advance(id);
            check(Fault::AfterSound)?;
            Some(a)
        } else {
            None
        };
        if p.shared_agc {
            self.common_gain = if p.automatic_gain {
                (self.common_gain * db_gain(vision.agc_target_db)).clamp(0.1, 10_000.)
            } else {
                db_gain(p.manual_gain_db)
            };
        }
        let lightning = lightning_events(
            frame as f64 * s.frame_duration(),
            id.count as f64 / s.sample_rate(),
            p.seed,
            p.scene,
        );
        check(Fault::BeforeCommit)?;
        Ok(Reception {
            identity: id,
            continuity: relation,
            vision,
            audio,
            transmitter: tx.telemetry,
            lightning,
            front_gain_db: front.gain_db,
            front_overloaded: front.overloaded,
            input_power_db: front.input_power_db,
        })
    }
}

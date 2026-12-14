(() => {
  const AUDIO_SRC = "assets/media/radio-01-demo.mp3";
  const BASE_FREQ_FM = 104.5; // MHz
  const BASE_FREQ_AM = 1044;  // kHz

  // Single shared Audio + AudioContext bus across 01-A / 01-B / 01-C
  // Switching cards ONLY crossfades parallel Worklet output gains -> 0ms gap, 0-sample drift!
  if (!window.ANALINE_RADIO_BUS) {
    const timeListeners = new Set();
    const stateListeners = new Set();
    const channels = {}; // id -> { init(ctx, src, master), setGain(v, now), setActive(playing) }
    let sharedAudio = null;
    let sharedCtx = null;
    let sharedSrc = null;
    let sharedMaster = null;
    let sharedDuration = 44.0;
    let activeChannelId = null;
    let isPlaying = false;
    let stopTimer = null;
    let initPromise = null;

    async function ensureBus() {
      if (sharedCtx && sharedSrc) return;
      if (initPromise) return initPromise;

      initPromise = (async () => {
        sharedAudio = new Audio(AUDIO_SRC);
        sharedAudio.loop = true;
        sharedAudio.preload = "auto";

        const AudioCtx = window.AudioContext || window.webkitAudioContext;
        sharedCtx = new AudioCtx();
        sharedSrc = sharedCtx.createMediaElementSource(sharedAudio);
        sharedMaster = sharedCtx.createGain();
        sharedMaster.gain.value = 1;
        sharedMaster.connect(sharedCtx.destination);

        sharedAudio.addEventListener("loadedmetadata", () => {
          if (Number.isFinite(sharedAudio.duration) && sharedAudio.duration > 0) {
            sharedDuration = sharedAudio.duration;
          }
          notifyTime();
        });

        sharedAudio.addEventListener("timeupdate", notifyTime);

        // Pre-initialize all registered Worklet channels in parallel so switching is instant
        await Promise.all(
          Object.values(channels).map((ch) => ch.init(sharedCtx, sharedSrc, sharedMaster))
        );
      })();

      return initPromise;
    }

    function notifyTime() {
      const t = sharedAudio ? sharedAudio.currentTime || 0 : 0;
      timeListeners.forEach((fn) => fn(t, sharedDuration));
    }

    function notifyState() {
      stateListeners.forEach((fn) => fn(isPlaying, activeChannelId));
    }

    window.ANALINE_RADIO_BUS = {
      registerChannel(id, def) {
        channels[id] = def;
        if (sharedCtx && sharedSrc && sharedMaster) {
          def.init(sharedCtx, sharedSrc, sharedMaster);
        }
      },
      onTime(fn) { timeListeners.add(fn); },
      onState(fn) { stateListeners.add(fn); },
      getTime: () => (sharedAudio ? sharedAudio.currentTime || 0 : 0),
      getDuration: () => sharedDuration,
      isPlaying: (id) => (id ? isPlaying && activeChannelId === id : isPlaying),
      seek(ratio) {
        const nextT = Math.max(0, Math.min(1, ratio)) * sharedDuration;
        if (sharedAudio) sharedAudio.currentTime = nextT;
        notifyTime();
      },
      async playChannel(id) {
        await ensureBus();
        if (sharedCtx.state === "suspended") {
          await sharedCtx.resume();
        }
        if (stopTimer) {
          clearTimeout(stopTimer);
          stopTimer = null;
        }
        activeChannelId = id;
        const now = sharedCtx.currentTime;
        // Sample-accurate zero-gap crossfade between parallel DSP channels
        Object.entries(channels).forEach(([cid, ch]) => {
          ch.setActive(true);
          ch.setGain(cid === id ? 1 : 0, now);
        });
        if (!isPlaying) {
          try {
            await sharedAudio.play();
            isPlaying = true;
          } catch (_) {
            isPlaying = false;
          }
        }
        notifyState();
      },
      stopAll() {
        if (!isPlaying) return;
        isPlaying = false;
        activeChannelId = null;
        if (sharedCtx) {
          const now = sharedCtx.currentTime;
          Object.values(channels).forEach((ch) => ch.setGain(0, now));
        }
        if (stopTimer) clearTimeout(stopTimer);
        stopTimer = setTimeout(() => {
          if (!isPlaying && sharedAudio) {
            sharedAudio.pause();
            Object.values(channels).forEach((ch) => ch.setActive(false));
          }
          stopTimer = null;
        }, 120);
        notifyState();
      }
    };
  }
  const BUS = window.ANALINE_RADIO_BUS;

  const state = {
    mode: "fm",        // 'fm' | 'am' | 'bypass'
    playing: false,
    jammer: false,     // Real complex I/Q sweep + 10Hz pulse radar jammer
    detune: 0,         // -1.0 .. +1.0
    noise: 0.12,       // 0 .. 1
    currentTime: BUS.getTime(),
    duration: BUS.getDuration(),
    peakL: -60,
    peakR: -60,
    holdL: -60,
    holdR: -60,
    holdTimerL: 0,
    holdTimerR: 0
  };

  let ctx = null;
  let nodes = null;
  let channelReady = null;
  let meterRaf = null;
  let activeContainer = null;
  let currentLang = "zh";

  BUS.onTime((t, dur) => {
    state.currentTime = t;
    state.duration = dur;
    updateTimeUI();
  });

  BUS.onState((playing, activeId) => {
    state.playing = playing && activeId === "A";
    updateUI();
    if (state.playing) ensureMeterLoop();
  });

  const TEXT = {
    zh: {
      liveTag: "01-A · 实时 I/Q 基带 TX / RX",
      txLabel: "TX 发射机",
      rxLabel: "RX 接收机",
      tuning: "RX 调谐偏移",
      rfNoise: "信道 AWGN 底噪",
      meterTitle: "RX 输出电平 · L / R",
      play: "播放",
      pause: "暂停",
      locked: "已锁定",
      detuned: "失谐",
      jammed: "强干扰",
      bypass: "直通",
      jammer: "扫频脉冲干扰",
      tip: "// 点击播放，然后试着把电台搞乱（真实复数 I/Q 调制解调）",
      clickReset: "双击归零"
    },
    en: {
      liveTag: "01-A · LIVE I/Q BASEBAND TX / RX",
      txLabel: "TX TRANSMITTER",
      rxLabel: "RX RECEIVER",
      tuning: "RX TUNING",
      rfNoise: "AWGN NOISE",
      meterTitle: "RX OUTPUT LEVEL · L / R",
      play: "PLAY",
      pause: "PAUSE",
      locked: "LOCKED",
      detuned: "DETUNED",
      jammed: "JAMMED",
      bypass: "BYPASS",
      jammer: "SWEEP JAMMER",
      tip: "// Press PLAY, then try messing up the signal (real complex I/Q DSP)",
      clickReset: "DBL-CLICK ZERO"
    }
  };

  // Lightweight 1x-rate Real Complex I/Q Radio DSP running on the dedicated audio thread
  const WORKLET_CODE = `
    class AnaLineIQRadioProcessor extends AudioWorkletProcessor {
      static get parameterDescriptors() {
        return [
          { name: 'mode', defaultValue: 0, minValue: 0, maxValue: 2, automationRate: 'k-rate' },
          { name: 'detuneHz', defaultValue: 0, minValue: -15000, maxValue: 15000, automationRate: 'k-rate' },
          { name: 'noise', defaultValue: 0.12, minValue: 0, maxValue: 1, automationRate: 'k-rate' },
          { name: 'jammer', defaultValue: 0, minValue: 0, maxValue: 1, automationRate: 'k-rate' },
          { name: 'active', defaultValue: 0, minValue: 0, maxValue: 1, automationRate: 'k-rate' }
        ];
      }

      constructor() {
        super();
        // TX states
        this.fmPhase = 0;
        this.prePrevX = 0;
        this.amTxLp1 = 0;
        this.amTxLp2 = 0;

        // Channel LO & Jammer oscillators (complex baseband)
        this.loPhase = 0;
        this.jamSweepPhase = 0;
        this.jamLfoPhase = 0;
        this.radarPhase = 0;
        this.arcPhase = 0;
        this.rng = 0x12345678;

        // RX 2-pole IF filter states (I and Q)
        this.ifI1 = 0; this.ifI2 = 0;
        this.ifQ1 = 0; this.ifQ2 = 0;

        // RX demodulator states
        this.prevI = 1;
        this.prevQ = 0;
        this.deEmph = 0;
        this.dcX = 0;
        this.dcY = 0;
        this.audioLp = 0;

        // Smooth crossfade gains
        this.bypassMix = 0;
        this.jamMix = 0;
      }

      // Fast Xorshift32 PRNG (zero GC, ultra-low CPU)
      nextRand() {
        let x = this.rng;
        x ^= x << 13;
        x ^= x >>> 17;
        x ^= x << 5;
        this.rng = x >>> 0;
        return (this.rng / 4294967296) * 2 - 1;
      }

      process(inputs, outputs, parameters) {
        const input = inputs[0];
        const output = outputs[0];
        if (!output || output.length === 0) return true;

        const outL = output[0];
        const outR = output[1] || output[0];
        const inL = input && input[0] ? input[0] : null;
        const inR = input && input[1] ? input[1] : inL;

        const mode = Math.round(parameters.mode[0]); // 0=FM, 1=AM, 2=BYPASS
        const detuneHz = parameters.detuneHz[0];
        const noiseParam = parameters.noise[0];
        const jamTarget = parameters.jammer[0];
        const isActive = parameters.active[0] > 0.5;

        const fs = sampleRate;
        const twoPi = 6.283185307179586;
        const invFs = 1 / fs;

        // Filter coefficients (lightweight 1-pole cascaded)
        const alphaAmTx = 1 - Math.exp(-twoPi * 4100 * invFs);
        const alphaIf = mode === 0
          ? (1 - Math.exp(-twoPi * 10800 * invFs)) // FM IF half-bandwidth
          : (1 - Math.exp(-twoPi * 4400 * invFs)); // AM IF half-bandwidth
        const alphaDe = 1 - Math.exp(-twoPi * 3000 * invFs);
        const alphaAudioLp = mode === 0
          ? (1 - Math.exp(-twoPi * 12500 * invFs))
          : (1 - Math.exp(-twoPi * 4000 * invFs));

        // FM deviation: +-7.2 kHz (cleanly fits 48 kHz complex baseband)
        const fmDevRad = twoPi * 7200 * invFs;
        const fmInvDev = 1 / fmDevRad;
        const loStep = twoPi * detuneHz * invFs;

        // Exponential noise curve for natural threshold feel
        const awgnAmp = isActive ? (0.008 + noiseParam * noiseParam * 0.92) : 0;

        const targetBypass = mode === 2 ? 1 : 0;
        const n = outL.length;

        for (let i = 0; i < n; i++) {
          const dryL = inL ? inL[i] : 0;
          const dryR = inR ? inR[i] : 0;
          const mono = 0.5 * (dryL + dryR);

          this.bypassMix += (targetBypass - this.bypassMix) * 0.004;
          this.jamMix += ((isActive && mode !== 2 ? jamTarget : 0) - this.jamMix) * 0.003;

          // --- 1. TX COMPLEX BASEBAND MODULATION ---
          let txI = 0;
          let txQ = 0;

          if (mode === 0) {
            // FM: mild pre-emphasis + soft deviation clamp + real phase integration
            const pre = mono + 0.45 * (mono - this.prePrevX);
            this.prePrevX = mono;
            const mod = Math.tanh(pre * 1.15);
            this.fmPhase += mod * fmDevRad;
            if (this.fmPhase > 3.14159265) this.fmPhase -= twoPi;
            else if (this.fmPhase < -3.14159265) this.fmPhase += twoPi;
            txI = Math.cos(this.fmPhase);
            txQ = Math.sin(this.fmPhase);
          } else {
            // AM: 2-pole 4.1 kHz band-limit + real carrier + double sideband (m = 0.85)
            this.amTxLp1 += alphaAmTx * (mono - this.amTxLp1);
            this.amTxLp2 += alphaAmTx * (this.amTxLp1 - this.amTxLp2);
            const env = 1.0 + 0.85 * Math.tanh(this.amTxLp2 * 1.25);
            txI = env;
            txQ = 0;
          }

          // --- 2. RF CHANNEL: REAL FREQUENCY OFFSET (LO MIXING) ---
          this.loPhase += loStep;
          if (this.loPhase > 3.14159265) this.loPhase -= twoPi;
          else if (this.loPhase < -3.14159265) this.loPhase += twoPi;
          const cLo = Math.cos(this.loPhase);
          const sLo = Math.sin(this.loPhase);
          let rxI = txI * cLo - txQ * sLo;
          let rxQ = txI * sLo + txQ * cLo;

          // --- 3. RF CHANNEL: REAL COMPLEX AWGN ---
          if (awgnAmp > 0) {
            // 2-sample sum gives lightweight bell-shaped noise
            rxI += (this.nextRand() + this.nextRand()) * 0.5 * awgnAmp;
            rxQ += (this.nextRand() + this.nextRand()) * 0.5 * awgnAmp;
          }

          // --- 4. RF CHANNEL: REAL COMPLEX SWEEP + 10Hz PULSE RADAR JAMMER ---
          if (this.jamMix > 0.001) {
            // Sweeping complex RF carrier across [-9.5 kHz, +9.5 kHz] every ~1.65s
            this.jamLfoPhase += 0.61 * invFs;
            if (this.jamLfoPhase >= 1) this.jamLfoPhase -= 1;
            const sweepFreqHz = (this.jamLfoPhase * 2 - 1) * 9500;
            this.jamSweepPhase += twoPi * sweepFreqHz * invFs;
            if (this.jamSweepPhase > 3.14159265) this.jamSweepPhase -= twoPi;
            else if (this.jamSweepPhase < -3.14159265) this.jamSweepPhase += twoPi;

            // Strong carrier triggers real FM capture effect & AM zero-beat heterodyne
            const sweepAmp = 1.18 * this.jamMix;
            rxI += Math.cos(this.jamSweepPhase) * sweepAmp;
            rxQ += Math.sin(this.jamSweepPhase) * sweepAmp;

            // 10 Hz Over-the-Horizon Pulse Radar burst (22% duty cycle complex burst)
            this.radarPhase += 10.0 * invFs;
            if (this.radarPhase >= 1) this.radarPhase -= 1;
            if (this.radarPhase < 0.22) {
              this.arcPhase += twoPi * 1450 * invFs;
              if (this.arcPhase > 3.14159265) this.arcPhase -= twoPi;
              const burstAmp = 0.82 * this.jamMix;
              rxI += (Math.cos(this.arcPhase) + this.nextRand() * 0.6) * burstAmp;
              rxQ += (Math.sin(this.arcPhase) + this.nextRand() * 0.6) * burstAmp;
            }
          }

          // --- 5. RX IF BANDPASS FILTER (COMPLEX LOWPASS ON I & Q) ---
          this.ifI1 += alphaIf * (rxI - this.ifI1);
          this.ifI2 += alphaIf * (this.ifI1 - this.ifI2);
          this.ifQ1 += alphaIf * (rxQ - this.ifQ1);
          this.ifQ2 += alphaIf * (this.ifQ1 - this.ifQ2);

          // --- 6. RX REAL DEMODULATION ---
          let demod = 0;
          if (mode === 0) {
            // FM Quadrature Phase-Difference Discriminator: arg(z[n] * conj(z[n-1]))
            const re = this.ifI2 * this.prevI + this.ifQ2 * this.prevQ;
            const im = this.ifQ2 * this.prevI - this.ifI2 * this.prevQ;
            this.prevI = this.ifI2;
            this.prevQ = this.ifQ2;
            const dPhi = Math.atan2(im, re);
            let fmOut = dPhi * fmInvDev;
            // De-emphasis + DC blocker (removes static tuning DC offset cleanly)
            this.deEmph += alphaDe * (fmOut - this.deEmph);
            const hp = this.deEmph - this.dcX + 0.996 * this.dcY;
            this.dcX = this.deEmph;
            this.dcY = hp;
            this.audioLp += alphaAudioLp * (hp - this.audioLp);
            demod = Math.tanh(this.audioLp * 0.85) * 0.92;
          } else {
            // AM True Envelope Detector: |z[n]| = sqrt(I^2 + Q^2)
            const env = Math.sqrt(this.ifI2 * this.ifI2 + this.ifQ2 * this.ifQ2);
            // DC blocker removes carrier DC component -> pure demodulated audio + real beat tones
            const hp = env - this.dcX + 0.994 * this.dcY;
            this.dcX = env;
            this.dcY = hp;
            this.audioLp += alphaAudioLp * (hp - this.audioLp);
            demod = Math.tanh(this.audioLp * 1.15) * 0.95;
          }

          const wet = isActive ? demod : 0;
          const m = this.bypassMix;
          outL[i] = dryL * m + wet * (1 - m);
          outR[i] = dryR * m + wet * (1 - m);
        }

        return true;
      }
    }
    registerProcessor('analine-iq-radio', AnaLineIQRadioProcessor);
  `;

  function tr(key) {
    return (TEXT[currentLang] && TEXT[currentLang][key]) || key;
  }

  function formatTime(sec) {
    const s = Math.max(0, Math.floor(sec || 0));
    const m = Math.floor(s / 60);
    const r = s % 60;
    return `${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
  }

  function initChannel(sharedCtx, sharedSrc, sharedMaster) {
    if (channelReady) return channelReady;
    ctx = sharedCtx;
    channelReady = (async () => {
      const blob = new Blob([WORKLET_CODE], { type: "application/javascript" });
      const workletUrl = URL.createObjectURL(blob);
      await ctx.audioWorklet.addModule(workletUrl);
      URL.revokeObjectURL(workletUrl);

      const iqNode = new AudioWorkletNode(ctx, "analine-iq-radio", {
        numberOfInputs: 1,
        numberOfOutputs: 1,
        outputChannelCount: [2]
      });

      const fadeGain = ctx.createGain();
      fadeGain.gain.value = 0;

      const splitter = ctx.createChannelSplitter(2);
      const analyserL = ctx.createAnalyser();
      const analyserR = ctx.createAnalyser();
      analyserL.fftSize = 1024;
      analyserR.fftSize = 1024;
      analyserL.smoothingTimeConstant = 0.65;
      analyserR.smoothingTimeConstant = 0.65;

      sharedSrc.connect(iqNode);
      iqNode.connect(fadeGain);
      fadeGain.connect(splitter);
      splitter.connect(analyserL, 0);
      splitter.connect(analyserR, 1);
      fadeGain.connect(sharedMaster);

      nodes = {
        iqNode,
        fadeGain,
        analyserL,
        analyserR,
        bufL: new Float32Array(analyserL.fftSize),
        bufR: new Float32Array(analyserR.fftSize)
      };

      applyAudioParams();
    })();
    return channelReady;
  }

  BUS.registerChannel("A", {
    init: initChannel,
    setGain(v, now) {
      if (nodes) nodes.fadeGain.gain.setTargetAtTime(v, now, 0.025);
    },
    setActive(playing) {
      if (nodes && ctx) {
        nodes.iqNode.parameters.get("active").setValueAtTime(playing ? 1 : 0, ctx.currentTime);
      }
    }
  });

  function applyAudioParams() {
    if (!ctx || !nodes) return;
    const now = ctx.currentTime;
    const params = nodes.iqNode.parameters;
    const modeVal = state.mode === "fm" ? 0 : state.mode === "am" ? 1 : 2;
    const detuneHz = state.mode === "am" ? state.detune * 4500 : state.detune * 12000;

    params.get("mode").setValueAtTime(modeVal, now);
    params.get("detuneHz").setValueAtTime(detuneHz, now);
    params.get("noise").setValueAtTime(state.noise, now);
    params.get("jammer").setValueAtTime(state.jammer ? 1 : 0, now);
    params.get("active").setValueAtTime(BUS.isPlaying() ? 1 : 0, now);
  }

  async function start() {
    await BUS.playChannel("A");
    applyAudioParams();
  }

  async function togglePlay() {
    if (BUS.isPlaying("A")) {
      BUS.stopAll();
    } else {
      await start();
    }
  }

  function setMode(mode) {
    if (state.mode === mode) return;
    state.mode = mode;
    if (nodes) applyAudioParams();
    updateUI();
  }

  function toggleJammer() {
    state.jammer = !state.jammer;
    if (nodes) applyAudioParams();
    updateUI();
  }

  function stop() {
    if (BUS.isPlaying("A")) {
      BUS.stopAll();
    }
  }

  function calcChannelDb(analyser, buf) {
    analyser.getFloatTimeDomainData(buf);
    let sumSq = 0;
    let peak = 0;
    for (let i = 0; i < buf.length; i++) {
      const v = Math.abs(buf[i]);
      sumSq += v * v;
      if (v > peak) peak = v;
    }
    const rms = Math.sqrt(sumSq / buf.length);
    const blended = peak * 0.55 + rms * 0.85;
    if (blended <= 0.0001) return -60;
    return Math.max(-60, Math.min(0, 20 * Math.log10(blended)));
  }

  function dbToNorm(db) {
    return Math.max(0, Math.min(1, (db + 54) / 54));
  }

  function drawMeterCanvas() {
    if (!activeContainer) return;
    const canvas = activeContainer.querySelector(".rd-meter-canvas");
    if (!canvas) return;

    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(1, Math.round(canvas.clientWidth));
    const h = Math.max(1, Math.round(canvas.clientHeight));
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }

    const g = canvas.getContext("2d");
    if (!g) return;
    g.save();
    g.scale(dpr, dpr);
    g.clearRect(0, 0, w, h);

    let targetL = -60;
    let targetR = -60;
    if (nodes && state.playing) {
      targetL = calcChannelDb(nodes.analyserL, nodes.bufL);
      targetR = calcChannelDb(nodes.analyserR, nodes.bufR);
    }

    state.peakL = targetL > state.peakL ? state.peakL + (targetL - state.peakL) * 0.62 : Math.max(-60, state.peakL - 1.45);
    state.peakR = targetR > state.peakR ? state.peakR + (targetR - state.peakR) * 0.62 : Math.max(-60, state.peakR - 1.45);

    if (state.peakL >= state.holdL) {
      state.holdL = state.peakL;
      state.holdTimerL = 32;
    } else if (state.holdTimerL > 0) {
      state.holdTimerL--;
    } else {
      state.holdL = Math.max(-60, state.holdL - 0.65);
    }

    if (state.peakR >= state.holdR) {
      state.holdR = state.peakR;
      state.holdTimerR = 32;
    } else if (state.holdTimerR > 0) {
      state.holdTimerR--;
    } else {
      state.holdR = Math.max(-60, state.holdR - 0.65);
    }

    const labelW = 18;
    const readoutW = 44;
    const barX = labelW + 4;
    const barW = Math.max(40, w - labelW - readoutW - 8);
    const segs = 32;
    const segGap = 2;
    const segW = (barW - segGap * (segs - 1)) / segs;
    const rowH = 11;
    const rows = [
      { label: "L", db: state.peakL, hold: state.holdL, y: 4 },
      { label: "R", db: state.peakR, hold: state.holdR, y: 21 }
    ];

    g.font = '600 10px "JetBrains Mono", monospace';
    g.textBaseline = "middle";

    rows.forEach((row) => {
      g.fillStyle = "rgba(241, 238, 228, 0.56)";
      g.textAlign = "left";
      g.fillText(row.label, 0, row.y + rowH * 0.5);

      const norm = dbToNorm(row.db);
      const litCount = Math.round(norm * segs);
      const holdIdx = Math.min(segs - 1, Math.floor(dbToNorm(row.hold) * segs));

      for (let i = 0; i < segs; i++) {
        const x = barX + i * (segW + segGap);
        const frac = i / (segs - 1);
        const isLit = i < litCount;
        const isHold = row.hold > -52 && i === holdIdx;

        let color;
        if (frac >= 0.89) {
          color = isLit || isHold ? "#f2878b" : "rgba(242, 135, 139, 0.14)";
        } else if (frac >= 0.68) {
          color = isLit || isHold ? "#d5ed79" : "rgba(213, 237, 121, 0.14)";
        } else {
          color = isLit || isHold ? "#b8a1f2" : "rgba(184, 161, 242, 0.13)";
        }

        g.fillStyle = color;
        g.fillRect(x, row.y, segW, rowH);
      }

      g.textAlign = "right";
      g.fillStyle = row.db > -6 ? "#f2878b" : row.db > -18 ? "#d5ed79" : "rgba(241, 238, 228, 0.68)";
      const dbText = row.db <= -58 ? "-∞" : `${row.db.toFixed(0)}dB`;
      g.fillText(dbText, w, row.y + rowH * 0.5);
    });

    const ticks = [-48, -36, -24, -12, -6, 0];
    g.font = '500 9px "JetBrains Mono", monospace';
    g.fillStyle = "rgba(241, 238, 228, 0.36)";
    g.textAlign = "center";
    ticks.forEach((db) => {
      const tx = barX + dbToNorm(db) * barW;
      g.fillRect(Math.round(tx), 36, 1, 3);
      g.fillText(String(db), tx, 45);
    });

    g.restore();

    if (state.playing || state.peakL > -59.5 || state.peakR > -59.5 || state.holdL > -59.5 || state.holdR > -59.5) {
      meterRaf = requestAnimationFrame(drawMeterCanvas);
    } else {
      meterRaf = null;
    }
  }

  function ensureMeterLoop() {
    if (!meterRaf) {
      meterRaf = requestAnimationFrame(drawMeterCanvas);
    }
  }

  function updateTimeUI() {
    if (!activeContainer) return;
    const timeEl = activeContainer.querySelector(".rd-time");
    const progEl = activeContainer.querySelector(".rd-progress-fill");
    if (timeEl) {
      timeEl.textContent = `${formatTime(state.currentTime)} / ${formatTime(state.duration)}`;
    }
    if (progEl && state.duration > 0) {
      progEl.style.width = `${Math.min(100, (state.currentTime / state.duration) * 100).toFixed(2)}%`;
    }
  }

  function updateUI() {
    if (!activeContainer) return;
    const isAM = state.mode === "am";
    const isBypass = state.mode === "bypass";
    const absDetune = Math.abs(state.detune);

    const txFreq = isAM ? `${BASE_FREQ_AM} kHz` : `${BASE_FREQ_FM.toFixed(2)} MHz`;
    const offsetVal = isAM ? state.detune * 4.5 : state.detune * 12.0; // kHz
    const rxFreq = isAM
      ? `${(BASE_FREQ_AM + offsetVal).toFixed(1)} kHz`
      : `${(BASE_FREQ_FM + offsetVal / 1000).toFixed(3)} MHz`;

    const txFreqEl = activeContainer.querySelector(".rd-tx-freq");
    const rxFreqEl = activeContainer.querySelector(".rd-rx-freq");
    const badgeEl = activeContainer.querySelector(".rd-lock-badge");
    const playBtn = activeContainer.querySelector(".rd-play-btn");
    const jamBtn = activeContainer.querySelector(".rd-jam-btn");
    const detuneValEl = activeContainer.querySelector(".rd-detune-val");
    const noiseValEl = activeContainer.querySelector(".rd-noise-val");
    const slidersWrap = activeContainer.querySelector(".rd-sliders");

    if (txFreqEl) txFreqEl.textContent = txFreq;
    if (rxFreqEl) rxFreqEl.textContent = isBypass ? "DIRECT" : rxFreq;

    if (badgeEl) {
      badgeEl.classList.remove("is-locked", "is-detuned", "is-bypass", "is-jammed");
      if (isBypass) {
        badgeEl.textContent = tr("bypass");
        badgeEl.classList.add("is-bypass");
      } else if (state.jammer) {
        badgeEl.textContent = tr("jammed");
        badgeEl.classList.add("is-jammed");
      } else if (absDetune > 0.14) {
        badgeEl.textContent = tr("detuned");
        badgeEl.classList.add("is-detuned");
      } else {
        badgeEl.textContent = tr("locked");
        badgeEl.classList.add("is-locked");
      }
    }

    if (playBtn) {
      playBtn.classList.toggle("is-playing", state.playing);
      playBtn.innerHTML = state.playing
        ? `<span class="rd-icon">❚❚</span><span>${tr("pause")}</span>`
        : `<span class="rd-icon">▶</span><span>${tr("play")}</span>`;
    }

    if (jamBtn) {
      jamBtn.classList.toggle("is-on", state.jammer);
      jamBtn.disabled = isBypass;
      jamBtn.innerHTML = `<span class="rd-jam-led"></span><span>${tr("jammer")}</span>`;
    }

    activeContainer.querySelectorAll(".rd-mode-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.mode === state.mode);
    });

    if (detuneValEl) {
      const sign = offsetVal > 0.05 ? "+" : "";
      detuneValEl.textContent = `${sign}${offsetVal.toFixed(1)} kHz`;
    }
    if (noiseValEl) {
      noiseValEl.textContent = `${Math.round(state.noise * 100)}%`;
    }
    if (slidersWrap) {
      slidersWrap.classList.toggle("is-disabled", isBypass);
    }

    const linkEl = activeContainer.querySelector(".rd-link-line");
    if (linkEl) {
      linkEl.classList.toggle("is-active", state.playing);
      linkEl.classList.toggle("is-bypass", isBypass);
      linkEl.classList.toggle("is-jammed", state.playing && state.jammer && !isBypass);
    }

    updateTimeUI();
    ensureMeterLoop();
  }

  function mount(container, lang) {
    if (!container) return;
    currentLang = lang || "zh";
    activeContainer = container;

    container.innerHTML = `
      <div class="radio-demo">
        <div class="rd-top">
          <span class="rd-tag">${tr("liveTag")}</span>
          <span class="rd-lock-badge is-locked">${tr("locked")}</span>
        </div>

        <div class="rd-tip">${tr("tip")}</div>

        <div class="rd-link-grid">
          <div class="rd-node">
            <span class="rd-node-label">${tr("txLabel")}</span>
            <strong class="rd-tx-freq">104.50 MHz</strong>
          </div>
          <div class="rd-link-line" aria-hidden="true">
            <span class="rd-link-pulse"></span>
            <span class="rd-jam-pulse"></span>
          </div>
          <div class="rd-node rd-node-right">
            <span class="rd-node-label">${tr("rxLabel")}</span>
            <strong class="rd-rx-freq">104.500 MHz</strong>
          </div>
        </div>

        <div class="rd-sliders">
          <label class="rd-slider-row" title="${tr("clickReset")}">
            <div class="rd-slider-head">
              <span>${tr("tuning")}</span>
              <span class="rd-detune-val">0.0 kHz</span>
            </div>
            <input type="range" class="rd-range rd-detune" min="-1" max="1" step="0.01" value="${state.detune}" />
          </label>

          <label class="rd-slider-row">
            <div class="rd-slider-head">
              <span>${tr("rfNoise")}</span>
              <span class="rd-noise-val">${Math.round(state.noise * 100)}%</span>
            </div>
            <input type="range" class="rd-range rd-noise" min="0" max="1" step="0.01" value="${state.noise}" />
          </label>
        </div>

        <div class="rd-meter-box">
          <div class="rd-meter-head">
            <span>${tr("meterTitle")}</span>
            <span class="rd-time">00:00 / 00:44</span>
          </div>
          <canvas class="rd-meter-canvas"></canvas>
          <div class="rd-progress-track">
            <div class="rd-progress-fill"></div>
          </div>
        </div>

        <div class="rd-controls">
          <div class="rd-controls-left">
            <button type="button" class="rd-play-btn">
              <span class="rd-icon">▶</span><span>${tr("play")}</span>
            </button>
            <button type="button" class="rd-jam-btn">
              <span class="rd-jam-led"></span><span>${tr("jammer")}</span>
            </button>
          </div>

          <div class="rd-mode-group" role="group" aria-label="Modulation mode">
            <button type="button" class="rd-mode-btn" data-mode="fm">FM</button>
            <button type="button" class="rd-mode-btn" data-mode="am">AM</button>
            <button type="button" class="rd-mode-btn" data-mode="bypass">BYPASS</button>
          </div>
        </div>
      </div>
    `;

    const playBtn = container.querySelector(".rd-play-btn");
    const jamBtn = container.querySelector(".rd-jam-btn");
    const detuneInput = container.querySelector(".rd-detune");
    const noiseInput = container.querySelector(".rd-noise");
    const progressTrack = container.querySelector(".rd-progress-track");

    playBtn.addEventListener("click", togglePlay);
    jamBtn.addEventListener("click", toggleJammer);

    container.querySelectorAll(".rd-mode-btn").forEach((btn) => {
      btn.addEventListener("click", () => setMode(btn.dataset.mode));
    });

    detuneInput.addEventListener("input", (e) => {
      state.detune = parseFloat(e.target.value);
      applyAudioParams();
      updateUI();
    });

    detuneInput.addEventListener("dblclick", () => {
      state.detune = 0;
      detuneInput.value = "0";
      applyAudioParams();
      updateUI();
    });

    noiseInput.addEventListener("input", (e) => {
      state.noise = parseFloat(e.target.value);
      applyAudioParams();
      updateUI();
    });

    progressTrack.addEventListener("click", (e) => {
      const rect = progressTrack.getBoundingClientRect();
      const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      BUS.seek(ratio);
    });

    updateUI();
    drawMeterCanvas();
  }

  window.ANALINE_RADIO_DEMO = { mount, start, stop, isPlaying: () => state.playing };
})();

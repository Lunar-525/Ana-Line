(() => {
  const AUDIO_SRC = "assets/media/radio-01-demo.mp3";
  const MIN_FREQ_MHZ = 1.8;
  const MAX_FREQ_MHZ = 3000.0;
  const LOG_MIN = Math.log10(MIN_FREQ_MHZ);
  const LOG_MAX = Math.log10(MAX_FREQ_MHZ);
  const LINK_DIST_M = 12000; // 12 km TX-RX distance
  const TOWER_H_M = 120;     // TX/RX antenna elevation 120m

  const CLOCK = window.ANALINE_RADIO_CLOCK;

  const state = {
    mode: "fm",        // 'fm' | 'am' | 'bypass'
    freqMHz: 433.0,    // 1.8 .. 3000 MHz
    hillHeight: 280,   // 0 .. 600 m (starts blocking LOS so frequency differences are immediately audible!)
    playing: false,
    currentTime: CLOCK ? CLOCK.getTime() : 0,
    duration: CLOCK ? CLOCK.getDuration() : 44.0,
    peakL: -60,
    peakR: -60,
    holdL: -60,
    holdR: -60,
    holdTimerL: 0,
    holdTimerR: 0
  };

  let audioEl = null;
  let ctx = null;
  let nodes = null;
  let audioInitPromise = null;
  let stopTimer = null;
  let rafId = null;
  let activeContainer = null;
  let currentLang = "zh";

  if (CLOCK) {
    CLOCK.subscribe((t, dur, sourceId) => {
      if (sourceId === "C") return;
      state.currentTime = t;
      state.duration = dur;
      if (audioEl && !state.playing && Math.abs((audioEl.currentTime || 0) - t) > 0.25) {
        try { audioEl.currentTime = t; } catch (_) {}
      }
      updateTimeUI();
    });
  }

  const TEXT = {
    zh: {
      liveTag: "01-C · 1.8–3000 MHz 山体绕射传播",
      tip: "// 上下拖动山峰改变遮挡高度，再滑动频率对比 HF 绕射/天波与 UHF/SHF 视距遮蔽",
      freqLabel: "TX / RX 载频",
      hillLabel: "山体高度",
      lossLabel: "山体损耗",
      meterTitle: "RX 输出电平 · L / R",
      play: "播放",
      pause: "暂停",
      los: "视距通畅",
      diffract: "绕射 / 天波",
      blocked: "视距遮蔽"
    },
    en: {
      liveTag: "01-C · 1.8–3000 MHz TERRAIN DIFFRACTION",
      tip: "// Drag the mountain peak up/down and sweep frequency: HF skywave/diffraction vs SHF LOS block",
      freqLabel: "TX / RX FREQ",
      hillLabel: "HILL HEIGHT",
      lossLabel: "PATH LOSS",
      meterTitle: "RX OUTPUT LEVEL · L / R",
      play: "PLAY",
      pause: "PAUSE",
      los: "CLEAR LOS",
      diffract: "DIFFRACT / SKYWAVE",
      blocked: "LOS BLOCKED"
    }
  };

  // Real Complex I/Q Terrain & Band Propagation AudioWorklet Processor
  const WORKLET_CODE = `
    class AnaLineIQTerrainProcessor extends AudioWorkletProcessor {
      static get parameterDescriptors() {
        return [
          { name: 'mode', defaultValue: 0, minValue: 0, maxValue: 2, automationRate: 'k-rate' },
          { name: 'signalGain', defaultValue: 1.0, minValue: 0.01, maxValue: 2.0, automationRate: 'k-rate' },
          { name: 'noiseAmp', defaultValue: 0.06, minValue: 0, maxValue: 1.2, automationRate: 'k-rate' },
          { name: 'qsbDepth', defaultValue: 0, minValue: 0, maxValue: 0.8, automationRate: 'k-rate' },
          { name: 'active', defaultValue: 0, minValue: 0, maxValue: 1, automationRate: 'k-rate' }
        ];
      }

      constructor() {
        super();
        this.fmPhase = 0;
        this.prePrevX = 0;
        this.amTxLp1 = 0;
        this.amTxLp2 = 0;

        this.qsbPhase1 = 0;
        this.qsbPhase2 = 1.7;
        this.rng = 0x517CC1B7;

        this.ifI1 = 0; this.ifI2 = 0;
        this.ifQ1 = 0; this.ifQ2 = 0;
        this.prevI = 1;
        this.prevQ = 0;
        this.deEmph = 0;
        this.dcX = 0;
        this.dcY = 0;
        this.audioLp = 0;

        this.bypassMix = 0;
        this.smoothGain = 1.0;
        this.smoothNoise = 0.06;
      }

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
        const targetGain = parameters.signalGain[0];
        const targetNoise = parameters.noiseAmp[0];
        const qsbDepth = parameters.qsbDepth[0];
        const isActive = parameters.active[0] > 0.5;

        const fs = sampleRate;
        const twoPi = 6.283185307179586;
        const invFs = 1 / fs;

        const alphaAmTx = 1 - Math.exp(-twoPi * 4100 * invFs);
        const alphaIf = mode === 0
          ? (1 - Math.exp(-twoPi * 10800 * invFs))
          : (1 - Math.exp(-twoPi * 4400 * invFs));
        const alphaDe = 1 - Math.exp(-twoPi * 3000 * invFs);
        const alphaAudioLp = mode === 0
          ? (1 - Math.exp(-twoPi * 12500 * invFs))
          : (1 - Math.exp(-twoPi * 4000 * invFs));

        const fmDevRad = twoPi * 7200 * invFs;
        const fmInvDev = 1 / fmDevRad;
        const targetBypass = mode === 2 ? 1 : 0;

        const n = outL.length;

        for (let i = 0; i < n; i++) {
          const dryL = inL ? inL[i] : 0;
          const dryR = inR ? inR[i] : 0;
          const mono = 0.5 * (dryL + dryR);

          this.bypassMix += (targetBypass - this.bypassMix) * 0.004;
          this.smoothGain += (targetGain - this.smoothGain) * 0.004;
          this.smoothNoise += ((isActive ? targetNoise : 0) - this.smoothNoise) * 0.004;

          // --- 1. TX COMPLEX MODULATION ---
          let txI = 0;
          let txQ = 0;
          if (mode === 0) {
            const pre = mono + 0.45 * (mono - this.prePrevX);
            this.prePrevX = mono;
            const mod = Math.tanh(pre * 1.15);
            this.fmPhase += mod * fmDevRad;
            if (this.fmPhase > 3.14159265) this.fmPhase -= twoPi;
            else if (this.fmPhase < -3.14159265) this.fmPhase += twoPi;
            txI = Math.cos(this.fmPhase);
            txQ = Math.sin(this.fmPhase);
          } else {
            this.amTxLp1 += alphaAmTx * (mono - this.amTxLp1);
            this.amTxLp2 += alphaAmTx * (this.amTxLp1 - this.amTxLp2);
            txI = 1.0 + 0.85 * Math.tanh(this.amTxLp2 * 1.25);
            txQ = 0;
          }

          // --- 2. TERRAIN ATTENUATION + HF IONOSPHERIC QSB FADING ---
          this.qsbPhase1 += twoPi * 0.31 * invFs;
          this.qsbPhase2 += twoPi * 0.53 * invFs;
          if (this.qsbPhase1 > twoPi) this.qsbPhase1 -= twoPi;
          if (this.qsbPhase2 > twoPi) this.qsbPhase2 -= twoPi;
          const qsbWave = 0.5 + 0.5 * (0.65 * Math.sin(this.qsbPhase1) + 0.35 * Math.sin(this.qsbPhase2));
          const effGain = this.smoothGain * (1.0 - qsbDepth * qsbWave);

          let rxI = txI * effGain;
          let rxQ = txQ * effGain;

          // --- 3. BAND-DEPENDENT CHANNEL NOISE ---
          if (this.smoothNoise > 0) {
            rxI += (this.nextRand() + this.nextRand()) * 0.5 * this.smoothNoise;
            rxQ += (this.nextRand() + this.nextRand()) * 0.5 * this.smoothNoise;
          }

          // --- 4. RX IF FILTER ---
          this.ifI1 += alphaIf * (rxI - this.ifI1);
          this.ifI2 += alphaIf * (this.ifI1 - this.ifI2);
          this.ifQ1 += alphaIf * (rxQ - this.ifQ1);
          this.ifQ2 += alphaIf * (this.ifQ1 - this.ifQ2);

          // --- 5. RX REAL DEMODULATION ---
          let demod = 0;
          if (mode === 0) {
            const re = this.ifI2 * this.prevI + this.ifQ2 * this.prevQ;
            const im = this.ifQ2 * this.prevI - this.ifI2 * this.prevQ;
            this.prevI = this.ifI2;
            this.prevQ = this.ifQ2;
            const dPhi = Math.atan2(im, re);
            const fmOut = dPhi * fmInvDev;
            this.deEmph += alphaDe * (fmOut - this.deEmph);
            const hp = this.deEmph - this.dcX + 0.996 * this.dcY;
            this.dcX = this.deEmph;
            this.dcY = hp;
            this.audioLp += alphaAudioLp * (hp - this.audioLp);
            demod = Math.tanh(this.audioLp * 0.85) * 0.92;
          } else {
            const env = Math.sqrt(this.ifI2 * this.ifI2 + this.ifQ2 * this.ifQ2);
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
    registerProcessor('analine-iq-terrain', AnaLineIQTerrainProcessor);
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

  function freqToSlider(f) {
    return (Math.log10(Math.max(MIN_FREQ_MHZ, Math.min(MAX_FREQ_MHZ, f))) - LOG_MIN) / (LOG_MAX - LOG_MIN);
  }

  function sliderToFreq(t) {
    return Math.pow(10, LOG_MIN + Math.max(0, Math.min(1, t)) * (LOG_MAX - LOG_MIN));
  }

  function formatFreq(f) {
    if (f >= 1000) return `${(f / 1000).toFixed(2)} GHz`;
    if (f >= 100) return `${f.toFixed(1)} MHz`;
    return `${f.toFixed(2)} MHz`;
  }

  function getBandName(f) {
    if (f < 30) return "HF";
    if (f < 300) return "VHF";
    if (f < 1000) return "UHF";
    return "SHF";
  }

  // ITU-R P.526 knife-edge diffraction + HF groundwave/skywave & band noise physics
  function computePropagation() {
    const f = state.freqMHz;
    const lambda = 299.792458 / f; // meters
    const d1 = LINK_DIST_M * 0.5;
    const d2 = LINK_DIST_M * 0.5;
    const hObs = state.hillHeight - TOWER_H_M; // positive = obstructs LOS line

    // First Fresnel zone radius at midpoint: R1 = sqrt(lambda * d1 * d2 / (d1 + d2))
    const fresnelR1 = Math.sqrt((lambda * d1 * d2) / (d1 + d2));
    // Fresnel-Kirchhoff diffraction parameter v = h * sqrt(2)/R1
    const v = (hObs * Math.SQRT2) / Math.max(0.01, fresnelR1);

    // Knife-edge diffraction loss (dB)
    let diffLossDb = 0;
    if (v > -0.78) {
      const inner = Math.sqrt((v - 0.1) * (v - 0.1) + 1) + v - 0.1;
      diffLossDb = Math.max(0, 6.9 + 20 * Math.log10(Math.max(1e-6, inner)));
    }

    // HF (< 30 MHz) benefits from ground-wave diffraction & ionospheric skywave bounce,
    // preventing total mountain blackout while adding atmospheric noise & QSB fading
    let skywaveWeight = 0;
    if (f < 30) {
      skywaveWeight = Math.max(0, Math.min(1, (30 - f) / 28.2));
    }

    // Combine direct/diffracted path with HF skywave floor
    const directLinear = Math.pow(10, -diffLossDb / 20);
    const skywaveLinear = skywaveWeight * 0.52;
    const combinedLinear = Math.min(1.15, Math.sqrt(directLinear * directLinear + skywaveLinear * skywaveLinear));
    const totalLossDb = -20 * Math.log10(Math.max(0.005, combinedLinear));

    // Band noise floor: HF has higher atmospheric QRN; VHF/UHF is cleaner; SHF has slight thermal rise
    const bandNoise =
      skywaveWeight * 0.17 +
      (f > 1000 ? 0.055 * ((f - 1000) / 2000) : 0) +
      0.065;

    const qsbDepth = skywaveWeight * 0.42;

    let statusKey = "los";
    if (hObs > 10) {
      statusKey = f < 30 ? "diffract" : totalLossDb > 14 ? "blocked" : "diffract";
    }

    return {
      lambda,
      fresnelR1,
      v,
      diffLossDb,
      totalLossDb: Math.max(0, totalLossDb),
      signalGain: Math.max(0.015, Math.min(1.4, combinedLinear)),
      noiseAmp: bandNoise,
      qsbDepth,
      skywaveWeight,
      statusKey,
      band: getBandName(f)
    };
  }

  async function ensureAudioGraph() {
    if (ctx && nodes) return;
    if (audioInitPromise) return audioInitPromise;

    audioInitPromise = (async () => {
      audioEl = new Audio(AUDIO_SRC);
      audioEl.loop = true;
      audioEl.preload = "auto";

      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      ctx = new AudioCtx();

      const blob = new Blob([WORKLET_CODE], { type: "application/javascript" });
      const workletUrl = URL.createObjectURL(blob);
      await ctx.audioWorklet.addModule(workletUrl);
      URL.revokeObjectURL(workletUrl);

      const src = ctx.createMediaElementSource(audioEl);
      const terrainNode = new AudioWorkletNode(ctx, "analine-iq-terrain", {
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

      src.connect(terrainNode);
      terrainNode.connect(fadeGain);
      fadeGain.connect(splitter);
      splitter.connect(analyserL, 0);
      splitter.connect(analyserR, 1);
      fadeGain.connect(ctx.destination);

      nodes = {
        terrainNode,
        fadeGain,
        analyserL,
        analyserR,
        bufL: new Float32Array(analyserL.fftSize),
        bufR: new Float32Array(analyserR.fftSize)
      };

      audioEl.addEventListener("loadedmetadata", () => {
        if (Number.isFinite(audioEl.duration) && audioEl.duration > 0) {
          state.duration = audioEl.duration;
          if (CLOCK) CLOCK.setDuration(audioEl.duration);
        }
        updateUI();
      });

      audioEl.addEventListener("timeupdate", () => {
        if (!state.playing) return;
        state.currentTime = audioEl.currentTime || 0;
        if (CLOCK) CLOCK.update(state.currentTime, "C");
        updateTimeUI();
      });

      applyAudioParams();
    })();

    return audioInitPromise;
  }

  function applyAudioParams() {
    if (!ctx || !nodes) return;
    const now = ctx.currentTime;
    const params = nodes.terrainNode.parameters;
    const modeVal = state.mode === "fm" ? 0 : state.mode === "am" ? 1 : 2;
    const prop = computePropagation();

    params.get("mode").setValueAtTime(modeVal, now);
    params.get("signalGain").setValueAtTime(prop.signalGain, now);
    params.get("noiseAmp").setValueAtTime(prop.noiseAmp, now);
    params.get("qsbDepth").setValueAtTime(prop.qsbDepth, now);
    params.get("active").setValueAtTime(state.playing ? 1 : 0, now);
  }

  async function start() {
    if (state.playing) return;
    if (window.ANALINE_RADIO_DEMO && window.ANALINE_RADIO_DEMO.stop) {
      window.ANALINE_RADIO_DEMO.stop();
    }
    if (window.ANALINE_RADIO_DEMO_B && window.ANALINE_RADIO_DEMO_B.stop) {
      window.ANALINE_RADIO_DEMO_B.stop();
    }
    await ensureAudioGraph();
    if (ctx.state === "suspended") {
      await ctx.resume();
    }
    if (stopTimer) {
      clearTimeout(stopTimer);
      stopTimer = null;
    }
    try {
      if (CLOCK) {
        const sharedT = CLOCK.getTime();
        if (Math.abs((audioEl.currentTime || 0) - sharedT) > 0.12) {
          audioEl.currentTime = sharedT;
        }
      }
      await audioEl.play();
      state.playing = true;
      nodes.fadeGain.gain.setTargetAtTime(1, ctx.currentTime, 0.035);
    } catch (_) {
      state.playing = false;
    }
    applyAudioParams();
    updateUI();
    ensureAnimLoop();
  }

  async function togglePlay() {
    if (state.playing) {
      stop();
    } else {
      await start();
    }
  }

  function stop() {
    if (!state.playing) return;
    state.playing = false;
    if (ctx && nodes) {
      nodes.fadeGain.gain.setTargetAtTime(0, ctx.currentTime, 0.035);
    }
    if (stopTimer) clearTimeout(stopTimer);
    stopTimer = setTimeout(() => {
      if (!state.playing && audioEl) {
        audioEl.pause();
      }
      if (!state.playing && nodes) {
        applyAudioParams();
      }
      stopTimer = null;
    }, 140);
    updateUI();
  }

  function setMode(mode) {
    if (state.mode === mode) return;
    state.mode = mode;
    if (nodes) applyAudioParams();
    updateUI();
  }

  function setFreq(f) {
    state.freqMHz = Math.max(MIN_FREQ_MHZ, Math.min(MAX_FREQ_MHZ, f));
    if (nodes) applyAudioParams();
    updateUI();
    drawTerrainCanvas();
  }

  function setHillHeight(h) {
    state.hillHeight = Math.max(0, Math.min(600, h));
    if (nodes) applyAudioParams();
    updateUI();
    drawTerrainCanvas();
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

  function drawTerrainCanvas() {
    if (!activeContainer) return;
    const canvas = activeContainer.querySelector(".rdc-terrain-canvas");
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

    const prop = computePropagation();
    const groundY = h - 14;
    const maxElevPx = h - 38;
    const elevToY = (meters) => groundY - (meters / 600) * maxElevPx;

    const txX = 28;
    const rxX = w - 28;
    const midX = w * 0.5;
    const towerY = elevToY(TOWER_H_M);
    const peakY = elevToY(state.hillHeight);

    // Subtle elevation grid
    g.strokeStyle = "rgba(241, 238, 228, 0.06)";
    g.lineWidth = 1;
    [150, 300, 450].forEach((m) => {
      const gy = elevToY(m);
      g.beginPath();
      g.moveTo(0, gy);
      g.lineTo(w, gy);
      g.stroke();
    });

    // HF Ionosphere reflection layer & skywave ray when f < 30 MHz
    if (prop.skywaveWeight > 0.05) {
      const ionoY = 12;
      g.strokeStyle = `rgba(141, 220, 219, ${(0.22 + prop.skywaveWeight * 0.35).toFixed(2)})`;
      g.setLineDash([4, 4]);
      g.beginPath();
      g.moveTo(12, ionoY);
      g.lineTo(w - 12, ionoY);
      g.stroke();

      // Skywave bounce path TX -> Ionosphere -> RX
      g.strokeStyle = `rgba(141, 220, 219, ${(0.28 + prop.skywaveWeight * 0.45).toFixed(2)})`;
      g.lineWidth = 1.25;
      g.beginPath();
      g.moveTo(txX, towerY);
      g.lineTo(midX, ionoY);
      g.lineTo(rxX, towerY);
      g.stroke();
      g.setLineDash([]);
    }

    // Visual First Fresnel Zone ellipse (wider at low freq, razor thin at SHF)
    const fresnelHalfPx = Math.max(3, Math.min(maxElevPx * 0.52, (prop.fresnelR1 / 600) * maxElevPx * 0.95));
    g.save();
    g.beginPath();
    g.ellipse(midX, towerY, (rxX - txX) * 0.5, fresnelHalfPx, 0, 0, Math.PI * 2);
    g.fillStyle = "rgba(184, 161, 242, 0.08)";
    g.fill();
    g.strokeStyle = "rgba(184, 161, 242, 0.25)";
    g.setLineDash([2, 3]);
    g.stroke();
    g.restore();

    // Direct LOS / Diffracted ray
    const isBlocked = state.hillHeight > TOWER_H_M + 6;
    if (!isBlocked) {
      g.strokeStyle = "#d5ed79";
      g.lineWidth = 1.5;
      g.beginPath();
      g.moveTo(txX, towerY);
      g.lineTo(rxX, towerY);
      g.stroke();
    } else {
      // Blocked LOS dashed faint line
      g.strokeStyle = "rgba(242, 135, 139, 0.25)";
      g.setLineDash([3, 3]);
      g.beginPath();
      g.moveTo(txX, towerY);
      g.lineTo(rxX, towerY);
      g.stroke();
      g.setLineDash([]);

      // Knife-edge diffracted ray over the peak (brighter at low freq, faint/red at SHF)
      const diffAlpha = Math.max(0.22, Math.min(0.95, 1 - prop.diffLossDb / 38));
      g.strokeStyle = prop.diffLossDb > 16
        ? `rgba(242, 135, 139, ${diffAlpha.toFixed(2)})`
        : `rgba(184, 161, 242, ${diffAlpha.toFixed(2)})`;
      g.lineWidth = 1.5;
      g.beginPath();
      g.moveTo(txX, towerY);
      g.lineTo(midX, peakY - 2);
      g.lineTo(rxX, towerY);
      g.stroke();
    }

    // Mountain silhouette (smooth triangular ridge)
    g.beginPath();
    g.moveTo(0, groundY);
    g.lineTo(w * 0.20, groundY);
    g.lineTo(w * 0.36, groundY - (groundY - peakY) * 0.42);
    g.lineTo(midX, peakY);
    g.lineTo(w * 0.65, groundY - (groundY - peakY) * 0.46);
    g.lineTo(w * 0.80, groundY);
    g.lineTo(w, groundY);
    g.lineTo(w, h);
    g.lineTo(0, h);
    g.closePath();
    g.fillStyle = "rgba(38, 41, 36, 0.92)";
    g.fill();
    g.strokeStyle = "rgba(241, 238, 228, 0.34)";
    g.lineWidth = 1.25;
    g.stroke();

    // Draggable square handle at mountain peak
    g.fillStyle = "#b8a1f2";
    g.fillRect(midX - 4, peakY - 4, 8, 8);
    g.strokeStyle = "#0c0d0b";
    g.strokeRect(midX - 4, peakY - 4, 8, 8);

    // TX & RX Towers
    g.strokeStyle = "#f1eee4";
    g.lineWidth = 1.5;
    g.beginPath();
    g.moveTo(txX, groundY);
    g.lineTo(txX, towerY);
    g.moveTo(rxX, groundY);
    g.lineTo(rxX, towerY);
    g.stroke();

    g.fillStyle = "#d5ed79";
    g.fillRect(txX - 3, towerY - 3, 6, 6);
    g.fillStyle = "#b8a1f2";
    g.fillRect(rxX - 3, towerY - 3, 6, 6);

    // Labels
    g.font = '700 9px "JetBrains Mono", monospace';
    g.textBaseline = "bottom";
    g.fillStyle = "#d5ed79";
    g.textAlign = "center";
    g.fillText("TX", txX, towerY - 6);
    g.fillStyle = "#b8a1f2";
    g.fillText("RX", rxX, towerY - 6);

    // Top-left band & wavelength readout
    const lambdaStr = prop.lambda >= 1 ? `${prop.lambda.toFixed(1)} m` : `${(prop.lambda * 100).toFixed(1)} cm`;
    g.font = '600 9.5px "JetBrains Mono", monospace';
    g.textAlign = "left";
    g.textBaseline = "top";
    g.fillStyle = "rgba(241, 238, 228, 0.72)";
    g.fillText(`${prop.band} · λ ${lambdaStr}`, 8, 6);

    // Top-right propagation status
    g.textAlign = "right";
    g.fillStyle = prop.statusKey === "blocked" ? "#f2878b" : prop.statusKey === "diffract" ? "#b8a1f2" : "#d5ed79";
    g.fillText(tr(prop.statusKey), w - 8, 6);

    g.restore();
  }

  function drawMeterCanvas() {
    if (!activeContainer) return;
    const canvas = activeContainer.querySelector(".rdc-meter-canvas");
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
    const rowH = 10;
    const rows = [
      { label: "L", db: state.peakL, hold: state.holdL, y: 3 },
      { label: "R", db: state.peakR, hold: state.holdR, y: 18 }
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
      g.fillRect(Math.round(tx), 32, 1, 3);
      g.fillText(String(db), tx, 41);
    });

    g.restore();
  }

  function tickAnim() {
    drawMeterCanvas();
    const activeMeter =
      state.playing ||
      state.peakL > -59.5 ||
      state.peakR > -59.5 ||
      state.holdL > -59.5 ||
      state.holdR > -59.5;

    if (activeMeter) {
      rafId = requestAnimationFrame(tickAnim);
    } else {
      rafId = null;
    }
  }

  function ensureAnimLoop() {
    if (!rafId) {
      rafId = requestAnimationFrame(tickAnim);
    }
  }

  function updateTimeUI() {
    if (!activeContainer) return;
    const timeEl = activeContainer.querySelector(".rdc-time");
    const progEl = activeContainer.querySelector(".rdc-progress-fill");
    if (timeEl) {
      timeEl.textContent = `${formatTime(state.currentTime)} / ${formatTime(state.duration)}`;
    }
    if (progEl && state.duration > 0) {
      progEl.style.width = `${Math.min(100, (state.currentTime / state.duration) * 100).toFixed(2)}%`;
    }
  }

  function updateUI() {
    if (!activeContainer) return;
    const isBypass = state.mode === "bypass";
    const prop = computePropagation();

    const playBtn = activeContainer.querySelector(".rdc-play-btn");
    const lossEl = activeContainer.querySelector(".rdc-loss-val");
    const freqValEl = activeContainer.querySelector(".rdc-freq-val");
    const hillValEl = activeContainer.querySelector(".rdc-hill-val");
    const freqInput = activeContainer.querySelector(".rdc-freq-range");
    const hillInput = activeContainer.querySelector(".rdc-hill-range");
    const slidersWrap = activeContainer.querySelector(".rdc-body-wrap");

    if (playBtn) {
      playBtn.classList.toggle("is-playing", state.playing);
      playBtn.innerHTML = state.playing
        ? `<span class="rd-icon">❚❚</span><span>${tr("pause")}</span>`
        : `<span class="rd-icon">▶</span><span>${tr("play")}</span>`;
    }

    if (lossEl) {
      lossEl.textContent = isBypass ? "DIRECT" : `-${prop.totalLossDb.toFixed(1)} dB`;
      lossEl.classList.toggle("is-low", !isBypass && prop.totalLossDb > 14);
    }

    if (freqValEl) freqValEl.textContent = formatFreq(state.freqMHz);
    if (hillValEl) hillValEl.textContent = `${Math.round(state.hillHeight)} m`;
    if (freqInput) freqInput.value = freqToSlider(state.freqMHz).toFixed(4);
    if (hillInput) hillInput.value = String(Math.round(state.hillHeight));
    if (slidersWrap) slidersWrap.classList.toggle("is-disabled", isBypass);

    activeContainer.querySelectorAll(".rdc-mode-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.mode === state.mode);
    });
    activeContainer.querySelectorAll(".rdc-preset-btn").forEach((btn) => {
      const pf = parseFloat(btn.dataset.freq);
      btn.classList.toggle("active", Math.abs(Math.log10(state.freqMHz) - Math.log10(pf)) < 0.08);
    });

    updateTimeUI();
    ensureAnimLoop();
  }

  function mount(container, lang) {
    if (!container) return;
    currentLang = lang || "zh";
    activeContainer = container;

    container.innerHTML = `
      <div class="radio-demo radio-demo-c">
        <div class="rd-top">
          <span class="rd-tag">${tr("liveTag")}</span>
          <span class="rdb-gain-chip">
            <span>${tr("lossLabel")}</span>
            <strong class="rdb-gain-val rdc-loss-val">-0.0 dB</strong>
          </span>
        </div>

        <div class="rd-tip">${tr("tip")}</div>

        <div class="rdc-body-wrap">
          <div class="rdc-terrain-wrap">
            <canvas class="rdc-terrain-canvas"></canvas>
          </div>

          <div class="rdc-presets">
            <button type="button" class="rdc-preset-btn" data-freq="3.5">3.5M · HF</button>
            <button type="button" class="rdc-preset-btn" data-freq="100">100M · VHF</button>
            <button type="button" class="rdc-preset-btn" data-freq="433">433M · UHF</button>
            <button type="button" class="rdc-preset-btn" data-freq="2400">2.4G · SHF</button>
          </div>

          <div class="rd-sliders">
            <label class="rd-slider-row">
              <div class="rd-slider-head">
                <span>${tr("freqLabel")}</span>
                <span class="rd-detune-val rdc-freq-val">${formatFreq(state.freqMHz)}</span>
              </div>
              <input type="range" class="rd-range rdc-freq-range" min="0" max="1" step="0.002" value="${freqToSlider(state.freqMHz).toFixed(4)}" />
            </label>

            <label class="rd-slider-row">
              <div class="rd-slider-head">
                <span>${tr("hillLabel")}</span>
                <span class="rd-noise-val rdc-hill-val">${Math.round(state.hillHeight)} m</span>
              </div>
              <input type="range" class="rd-range rdc-hill-range" min="0" max="600" step="5" value="${Math.round(state.hillHeight)}" />
            </label>
          </div>
        </div>

        <div class="rd-meter-box">
          <div class="rd-meter-head">
            <span>${tr("meterTitle")}</span>
            <span class="rdc-time">00:00 / 00:44</span>
          </div>
          <canvas class="rdc-meter-canvas"></canvas>
          <div class="rd-progress-track rdc-progress-track">
            <div class="rd-progress-fill rdc-progress-fill"></div>
          </div>
        </div>

        <div class="rd-controls">
          <button type="button" class="rd-play-btn rdc-play-btn">
            <span class="rd-icon">▶</span><span>${tr("play")}</span>
          </button>

          <div class="rd-mode-group" role="group" aria-label="Modulation mode">
            <button type="button" class="rd-mode-btn rdc-mode-btn" data-mode="fm">FM</button>
            <button type="button" class="rd-mode-btn rdc-mode-btn" data-mode="am">AM</button>
            <button type="button" class="rd-mode-btn rdc-mode-btn" data-mode="bypass">BYPASS</button>
          </div>
        </div>
      </div>
    `;

    const playBtn = container.querySelector(".rdc-play-btn");
    const freqInput = container.querySelector(".rdc-freq-range");
    const hillInput = container.querySelector(".rdc-hill-range");
    const terrainCanvas = container.querySelector(".rdc-terrain-canvas");
    const progressTrack = container.querySelector(".rdc-progress-track");

    playBtn.addEventListener("click", togglePlay);

    container.querySelectorAll(".rdc-mode-btn").forEach((btn) => {
      btn.addEventListener("click", () => setMode(btn.dataset.mode));
    });

    container.querySelectorAll(".rdc-preset-btn").forEach((btn) => {
      btn.addEventListener("click", () => setFreq(parseFloat(btn.dataset.freq)));
    });

    freqInput.addEventListener("input", (e) => {
      setFreq(sliderToFreq(parseFloat(e.target.value)));
    });

    hillInput.addEventListener("input", (e) => {
      setHillHeight(parseFloat(e.target.value));
    });

    // Drag mountain peak vertically directly on the 2D terrain canvas
    let draggingHill = false;
    const hillFromPointer = (e) => {
      const rect = terrainCanvas.getBoundingClientRect();
      const groundY = rect.height - 14;
      const maxElevPx = rect.height - 38;
      const localY = e.clientY - rect.top;
      const meters = ((groundY - localY) / Math.max(1, maxElevPx)) * 600;
      setHillHeight(meters);
    };

    terrainCanvas.addEventListener("pointerdown", (e) => {
      draggingHill = true;
      terrainCanvas.setPointerCapture(e.pointerId);
      hillFromPointer(e);
    });
    terrainCanvas.addEventListener("pointermove", (e) => {
      if (!draggingHill) return;
      hillFromPointer(e);
    });
    terrainCanvas.addEventListener("pointerup", () => {
      draggingHill = false;
    });
    terrainCanvas.addEventListener("pointercancel", () => {
      draggingHill = false;
    });

    progressTrack.addEventListener("click", (e) => {
      const dur = (CLOCK && CLOCK.getDuration()) || state.duration;
      if (!dur) return;
      const rect = progressTrack.getBoundingClientRect();
      const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      const nextT = ratio * dur;
      if (audioEl) audioEl.currentTime = nextT;
      state.currentTime = nextT;
      if (CLOCK) CLOCK.update(nextT, "C");
      updateTimeUI();
    });

    updateUI();
    drawTerrainCanvas();
    drawMeterCanvas();
  }

  window.ANALINE_RADIO_DEMO_C = { mount, start, stop, isPlaying: () => state.playing };
})();

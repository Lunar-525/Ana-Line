(() => {
  const AUDIO_SRC = "assets/media/radio-01-demo.mp3";
  const TX_ANGLE_DEG = 0; // TX sits at 0 deg (right / East) on the 2D polar plot

  const CLOCK = window.ANALINE_RADIO_CLOCK;

  const state = {
    mode: "fm",        // 'fm' | 'am' | 'bypass'
    weather: "clear",  // 'clear' | 'rain' | 'storm'
    antenna: "yagi",   // 'omni' | 'dipole' | 'yagi'
    azimuth: 25,       // 0 .. 360 deg (start slightly off-axis so user sees gain jump when aiming!)
    playing: false,
    lightningFlash: 0, // 0..1 visual flash when storm QRN impulse hits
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
      if (sourceId === "B") return;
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
      liveTag: "01-B · 2D 天线方向图 & 天气传播",
      tip: "// 拖动 2D 雷达旋转天线对准 TX，切换降雨与雷暴听信噪比与天电脉冲变化",
      weatherLabel: "天气环境",
      clear: "晴朗",
      rain: "降雨",
      storm: "雷暴",
      antennaLabel: "天线类型",
      omni: "全向",
      dipole: "偶极",
      yagi: "八木",
      azimuth: "方位角",
      gain: "链路增益",
      meterTitle: "RX 输出电平 · L / R",
      play: "播放",
      pause: "暂停",
      qrn: "雷电脉冲"
    },
    en: {
      liveTag: "01-B · 2D ANTENNA PATTERN & WEATHER",
      tip: "// Drag the 2D polar plot to aim at TX, switch Rain / Storm for attenuation & QRN",
      weatherLabel: "WEATHER",
      clear: "CLEAR",
      rain: "RAIN",
      storm: "STORM",
      antennaLabel: "ANTENNA",
      omni: "OMNI",
      dipole: "DIPOLE",
      yagi: "YAGI",
      azimuth: "AZIMUTH",
      gain: "LINK GAIN",
      meterTitle: "RX OUTPUT LEVEL · L / R",
      play: "PLAY",
      pause: "PAUSE",
      qrn: "QRN BURST"
    }
  };

  // Real Complex I/Q Propagation & Weather AudioWorklet Processor
  const WORKLET_CODE = `
    class AnaLineIQPropProcessor extends AudioWorkletProcessor {
      static get parameterDescriptors() {
        return [
          { name: 'mode', defaultValue: 0, minValue: 0, maxValue: 2, automationRate: 'k-rate' },
          { name: 'signalGain', defaultValue: 1.0, minValue: 0.02, maxValue: 2.5, automationRate: 'k-rate' },
          { name: 'noiseAmp', defaultValue: 0.04, minValue: 0, maxValue: 1.2, automationRate: 'k-rate' },
          { name: 'rainFade', defaultValue: 0, minValue: 0, maxValue: 1, automationRate: 'k-rate' },
          { name: 'storm', defaultValue: 0, minValue: 0, maxValue: 1, automationRate: 'k-rate' },
          { name: 'active', defaultValue: 0, minValue: 0, maxValue: 1, automationRate: 'k-rate' }
        ];
      }

      constructor() {
        super();
        this.fmPhase = 0;
        this.prePrevX = 0;
        this.amTxLp1 = 0;
        this.amTxLp2 = 0;

        this.fadePhase = 0;
        this.qrnEnv = 0;
        this.qrnCountdown = 18000;
        this.rng = 0x9E3779B9;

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
        this.smoothNoise = 0.04;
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
        const rainFade = parameters.rainFade[0];
        const isStorm = parameters.storm[0] > 0.5;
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

        let flashTriggered = false;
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

          // --- 2. ANTENNA GAIN + RAIN SCATTER FADING ---
          this.fadePhase += twoPi * 0.55 * invFs;
          if (this.fadePhase > twoPi) this.fadePhase -= twoPi;
          const scatter = 1.0 - rainFade * (0.14 * (0.5 + 0.5 * Math.sin(this.fadePhase)));
          const effGain = this.smoothGain * scatter;

          let rxI = txI * effGain;
          let rxQ = txQ * effGain;

          // --- 3. CHANNEL AWGN ---
          if (this.smoothNoise > 0) {
            rxI += (this.nextRand() + this.nextRand()) * 0.5 * this.smoothNoise;
            rxQ += (this.nextRand() + this.nextRand()) * 0.5 * this.smoothNoise;
          }

          // --- 4. REAL LIGHTNING QRN IMPULSE IN COMPLEX I/Q (STORM) ---
          if (isStorm && isActive && mode !== 2) {
            this.qrnCountdown--;
            if (this.qrnCountdown <= 0) {
              // Random interval 0.35s .. 2.1s with occasional double-strike crackle
              const r = (this.nextRand() + 1) * 0.5;
              this.qrnCountdown = Math.floor((0.35 + r * r * 1.75) * fs);
              this.qrnEnv = 1.8 + Math.abs(this.nextRand()) * 2.4;
              flashTriggered = true;
            }
          }
          if (this.qrnEnv > 0.002) {
            // Broadband impulsive EMP spike injected into complex I/Q
            rxI += this.nextRand() * this.qrnEnv;
            rxQ += this.nextRand() * this.qrnEnv;
            this.qrnEnv *= 0.9968; // ~25-45ms crisp lightning crackle tail
          } else {
            this.qrnEnv = 0;
          }

          // --- 5. RX IF FILTER ---
          this.ifI1 += alphaIf * (rxI - this.ifI1);
          this.ifI2 += alphaIf * (this.ifI1 - this.ifI2);
          this.ifQ1 += alphaIf * (rxQ - this.ifQ1);
          this.ifQ2 += alphaIf * (this.ifQ1 - this.ifQ2);

          // --- 6. RX REAL DEMODULATION ---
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

        if (flashTriggered) {
          this.port.postMessage({ type: 'lightning' });
        }

        return true;
      }
    }
    registerProcessor('analine-iq-prop', AnaLineIQPropProcessor);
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

  // Normalized 2D polar pattern amplitude (0.04 .. 1.0+) at relative angle rad
  function patternGainLinear(type, relRad) {
    if (type === "omni") {
      return 0.82; // Uniform omnidirectional whip
    }
    if (type === "dipole") {
      // Classic figure-8 half-wave dipole with deep side nulls at ±90°
      const c = Math.abs(Math.cos(relRad));
      return 0.05 + 1.05 * Math.pow(c, 1.35);
    }
    // Yagi-Uda: high forward directivity + subtle rear lobe + deep off-axis attenuation
    const c = Math.cos(relRad);
    const forward = c > 0 ? Math.pow(c, 3.6) : 0;
    const backLobe = c < 0 ? 0.16 * Math.pow(-c, 4.0) : 0;
    return 0.04 + 1.48 * forward + backLobe;
  }

  function computeLinkMetrics() {
    const relRad = ((state.azimuth - TX_ANGLE_DEG) * Math.PI) / 180;
    const antLinear = patternGainLinear(state.antenna, relRad);

    let weatherAtten = 1.0;
    let noiseAmp = 0.09;
    let rainFade = 0;
    let storm = 0;

    if (state.weather === "rain") {
      weatherAtten = 0.62; // ~-4.1 dB rain attenuation
      noiseAmp = 0.22;
      rainFade = 0.65;
    } else if (state.weather === "storm") {
      weatherAtten = 0.44; // ~-7.1 dB storm attenuation
      noiseAmp = 0.34;
      rainFade = 1.0;
      storm = 1;
    }

    const totalLinear = antLinear * weatherAtten;
    const gainDb = 20 * Math.log10(Math.max(0.01, totalLinear));
    return { totalLinear, gainDb, noiseAmp, rainFade, storm };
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
      const propNode = new AudioWorkletNode(ctx, "analine-iq-prop", {
        numberOfInputs: 1,
        numberOfOutputs: 1,
        outputChannelCount: [2]
      });

      propNode.port.onmessage = (e) => {
        if (e.data && e.data.type === "lightning") {
          state.lightningFlash = 1.0;
          ensureAnimLoop();
        }
      };

      const fadeGain = ctx.createGain();
      fadeGain.gain.value = 0;

      const splitter = ctx.createChannelSplitter(2);
      const analyserL = ctx.createAnalyser();
      const analyserR = ctx.createAnalyser();
      analyserL.fftSize = 1024;
      analyserR.fftSize = 1024;
      analyserL.smoothingTimeConstant = 0.65;
      analyserR.smoothingTimeConstant = 0.65;

      src.connect(propNode);
      propNode.connect(fadeGain);
      fadeGain.connect(splitter);
      splitter.connect(analyserL, 0);
      splitter.connect(analyserR, 1);
      fadeGain.connect(ctx.destination);

      nodes = {
        propNode,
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
        if (CLOCK) CLOCK.update(state.currentTime, "B");
        updateTimeUI();
      });

      applyAudioParams();
    })();

    return audioInitPromise;
  }

  function applyAudioParams() {
    if (!ctx || !nodes) return;
    const now = ctx.currentTime;
    const params = nodes.propNode.parameters;
    const modeVal = state.mode === "fm" ? 0 : state.mode === "am" ? 1 : 2;
    const { totalLinear, noiseAmp, rainFade, storm } = computeLinkMetrics();

    params.get("mode").setValueAtTime(modeVal, now);
    params.get("signalGain").setValueAtTime(Math.max(0.02, Math.min(2.5, totalLinear)), now);
    params.get("noiseAmp").setValueAtTime(noiseAmp, now);
    params.get("rainFade").setValueAtTime(rainFade, now);
    params.get("storm").setValueAtTime(storm, now);
    params.get("active").setValueAtTime(state.playing ? 1 : 0, now);
  }

  async function start() {
    if (state.playing) return;
    if (window.ANALINE_RADIO_DEMO && window.ANALINE_RADIO_DEMO.stop) {
      window.ANALINE_RADIO_DEMO.stop();
    }
    if (window.ANALINE_RADIO_DEMO_C && window.ANALINE_RADIO_DEMO_C.stop) {
      window.ANALINE_RADIO_DEMO_C.stop();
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

  function setWeather(weather) {
    if (state.weather === weather) return;
    state.weather = weather;
    if (nodes) applyAudioParams();
    updateUI();
  }

  function setAntenna(antenna) {
    if (state.antenna === antenna) return;
    state.antenna = antenna;
    if (nodes) applyAudioParams();
    updateUI();
    drawPolarPlot();
  }

  function setAzimuth(deg) {
    state.azimuth = ((deg % 360) + 360) % 360;
    if (nodes) applyAudioParams();
    updateUI();
    drawPolarPlot();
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

  function drawPolarPlot() {
    if (!activeContainer) return;
    const canvas = activeContainer.querySelector(".rdb-polar-canvas");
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

    const cx = w * 0.5;
    const cy = h * 0.5;
    const maxR = Math.min(w, h) * 0.42;

    // Storm lightning flash background pulse
    if (state.lightningFlash > 0.01) {
      g.fillStyle = `rgba(242, 135, 139, ${(state.lightningFlash * 0.22).toFixed(3)})`;
      g.fillRect(0, 0, w, h);
    }

    // Concentric polar grid
    g.strokeStyle = "rgba(241, 238, 228, 0.09)";
    g.lineWidth = 1;
    [0.33, 0.66, 1.0].forEach((f) => {
      g.beginPath();
      g.arc(cx, cy, maxR * f, 0, Math.PI * 2);
      g.stroke();
    });

    // Crosshairs
    g.beginPath();
    g.moveTo(cx - maxR, cy);
    g.lineTo(cx + maxR, cy);
    g.moveTo(cx, cy - maxR);
    g.lineTo(cx, cy + maxR);
    g.stroke();

    // Subtle rain streak hints when weather is rain/storm
    if (state.weather !== "clear") {
      g.strokeStyle = state.weather === "storm" ? "rgba(242, 135, 139, 0.16)" : "rgba(130, 168, 245, 0.18)";
      g.beginPath();
      for (let i = 0; i < 12; i++) {
        const rx = ((i * 37 + 13) % w);
        const ry = ((i * 29 + 11) % h);
        g.moveTo(rx, ry);
        g.lineTo(rx - 5, ry + 11);
      }
      g.stroke();
    }

    // Antenna 2D Polar Gain Lobe
    const azRad = (state.azimuth * Math.PI) / 180;
    const steps = 120;
    g.beginPath();
    for (let i = 0; i <= steps; i++) {
      const a = (i / steps) * Math.PI * 2;
      const amp = patternGainLinear(state.antenna, a - azRad);
      const r = Math.min(1.0, amp / 1.52) * maxR;
      const px = cx + Math.cos(a) * r;
      const py = cy + Math.sin(a) * r;
      if (i === 0) g.moveTo(px, py);
      else g.lineTo(px, py);
    }
    g.closePath();
    g.fillStyle = "rgba(184, 161, 242, 0.20)";
    g.fill();
    g.strokeStyle = "#b8a1f2";
    g.lineWidth = 1.5;
    g.stroke();

    // Main beam aim vector
    const aimX = cx + Math.cos(azRad) * maxR;
    const aimY = cy + Math.sin(azRad) * maxR;
    g.strokeStyle = "rgba(184, 161, 242, 0.72)";
    g.setLineDash([3, 3]);
    g.beginPath();
    g.moveTo(cx, cy);
    g.lineTo(aimX, aimY);
    g.stroke();
    g.setLineDash([]);

    // Aim handle square (zero border-radius)
    g.fillStyle = "#b8a1f2";
    g.fillRect(aimX - 3.5, aimY - 3.5, 7, 7);

    // Fixed TX node at 0 deg (East)
    const txX = cx + maxR;
    const txY = cy;
    g.fillStyle = "#d5ed79";
    g.fillRect(txX - 4, txY - 4, 8, 8);
    g.font = '700 9px "JetBrains Mono", monospace';
    g.fillStyle = "#d5ed79";
    g.textAlign = "right";
    g.textBaseline = "bottom";
    g.fillText("TX", txX - 2, txY - 7);

    // Center RX node
    g.fillStyle = "#f1eee4";
    g.fillRect(cx - 3, cy - 3, 6, 6);

    // Azimuth readout corner
    g.fillStyle = "rgba(241, 238, 228, 0.58)";
    g.textAlign = "left";
    g.textBaseline = "top";
    g.fillText(`${Math.round(state.azimuth)}°`, 6, 6);

    g.restore();
  }

  function drawMeterCanvas() {
    if (!activeContainer) return;
    const canvas = activeContainer.querySelector(".rdb-meter-canvas");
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
    if (state.lightningFlash > 0.01) {
      state.lightningFlash *= 0.86;
      drawPolarPlot();
    } else if (state.lightningFlash > 0) {
      state.lightningFlash = 0;
      drawPolarPlot();
    }

    const activeMeter =
      state.playing ||
      state.peakL > -59.5 ||
      state.peakR > -59.5 ||
      state.holdL > -59.5 ||
      state.holdR > -59.5 ||
      state.lightningFlash > 0.01;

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
    const timeEl = activeContainer.querySelector(".rdb-time");
    const progEl = activeContainer.querySelector(".rdb-progress-fill");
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
    const { gainDb } = computeLinkMetrics();

    const playBtn = activeContainer.querySelector(".rdb-play-btn");
    const gainEl = activeContainer.querySelector(".rdb-gain-val");
    const azEl = activeContainer.querySelector(".rdb-az-val");
    const azInput = activeContainer.querySelector(".rdb-az-range");
    const bodyWrap = activeContainer.querySelector(".rdb-main-grid");

    if (playBtn) {
      playBtn.classList.toggle("is-playing", state.playing);
      playBtn.innerHTML = state.playing
        ? `<span class="rd-icon">❚❚</span><span>${tr("pause")}</span>`
        : `<span class="rd-icon">▶</span><span>${tr("play")}</span>`;
    }

    if (gainEl) {
      const sign = gainDb > 0 ? "+" : "";
      gainEl.textContent = isBypass ? "DIRECT" : `${sign}${gainDb.toFixed(1)} dB`;
      gainEl.classList.toggle("is-low", !isBypass && gainDb < -12);
    }

    if (azEl) azEl.textContent = `${Math.round(state.azimuth)}°`;
    if (azInput) azInput.value = String(Math.round(state.azimuth));
    if (bodyWrap) bodyWrap.classList.toggle("is-disabled", isBypass);

    activeContainer.querySelectorAll(".rdb-mode-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.mode === state.mode);
    });
    activeContainer.querySelectorAll(".rdb-weather-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.weather === state.weather);
    });
    activeContainer.querySelectorAll(".rdb-ant-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.ant === state.antenna);
    });

    updateTimeUI();
    ensureAnimLoop();
  }

  function mount(container, lang) {
    if (!container) return;
    currentLang = lang || "zh";
    activeContainer = container;

    container.innerHTML = `
      <div class="radio-demo radio-demo-b">
        <div class="rd-top">
          <span class="rd-tag">${tr("liveTag")}</span>
          <span class="rdb-gain-chip">
            <span>${tr("gain")}</span>
            <strong class="rdb-gain-val">+0.0 dB</strong>
          </span>
        </div>

        <div class="rd-tip">${tr("tip")}</div>

        <div class="rdb-main-grid">
          <div class="rdb-polar-wrap" title="${tr("azimuth")}">
            <canvas class="rdb-polar-canvas"></canvas>
          </div>

          <div class="rdb-side-panel">
            <div class="rdb-group">
              <span class="rdb-label">${tr("antennaLabel")}</span>
              <div class="rdb-seg-group">
                <button type="button" class="rdb-ant-btn" data-ant="omni">${tr("omni")}</button>
                <button type="button" class="rdb-ant-btn" data-ant="dipole">${tr("dipole")}</button>
                <button type="button" class="rdb-ant-btn" data-ant="yagi">${tr("yagi")}</button>
              </div>
            </div>

            <div class="rdb-group">
              <div class="rd-slider-head">
                <span>${tr("azimuth")}</span>
                <span class="rdb-az-val">${Math.round(state.azimuth)}°</span>
              </div>
              <input type="range" class="rd-range rdb-az-range" min="0" max="359" step="1" value="${Math.round(state.azimuth)}" />
            </div>

            <div class="rdb-group">
              <span class="rdb-label">${tr("weatherLabel")}</span>
              <div class="rdb-seg-group">
                <button type="button" class="rdb-weather-btn" data-weather="clear">${tr("clear")}</button>
                <button type="button" class="rdb-weather-btn" data-weather="rain">${tr("rain")}</button>
                <button type="button" class="rdb-weather-btn" data-weather="storm">${tr("storm")}</button>
              </div>
            </div>
          </div>
        </div>

        <div class="rd-meter-box">
          <div class="rd-meter-head">
            <span>${tr("meterTitle")}</span>
            <span class="rdb-time">00:00 / 00:44</span>
          </div>
          <canvas class="rdb-meter-canvas"></canvas>
          <div class="rd-progress-track rdb-progress-track">
            <div class="rd-progress-fill rdb-progress-fill"></div>
          </div>
        </div>

        <div class="rd-controls">
          <button type="button" class="rd-play-btn rdb-play-btn">
            <span class="rd-icon">▶</span><span>${tr("play")}</span>
          </button>

          <div class="rd-mode-group" role="group" aria-label="Modulation mode">
            <button type="button" class="rd-mode-btn rdb-mode-btn" data-mode="fm">FM</button>
            <button type="button" class="rd-mode-btn rdb-mode-btn" data-mode="am">AM</button>
            <button type="button" class="rd-mode-btn rdb-mode-btn" data-mode="bypass">BYPASS</button>
          </div>
        </div>
      </div>
    `;

    const playBtn = container.querySelector(".rdb-play-btn");
    const azInput = container.querySelector(".rdb-az-range");
    const polarCanvas = container.querySelector(".rdb-polar-canvas");
    const progressTrack = container.querySelector(".rdb-progress-track");

    playBtn.addEventListener("click", togglePlay);

    container.querySelectorAll(".rdb-mode-btn").forEach((btn) => {
      btn.addEventListener("click", () => setMode(btn.dataset.mode));
    });
    container.querySelectorAll(".rdb-weather-btn").forEach((btn) => {
      btn.addEventListener("click", () => setWeather(btn.dataset.weather));
    });
    container.querySelectorAll(".rdb-ant-btn").forEach((btn) => {
      btn.addEventListener("click", () => setAntenna(btn.dataset.ant));
    });

    azInput.addEventListener("input", (e) => {
      setAzimuth(parseFloat(e.target.value));
    });

    // Interactive 2D drag/click aiming on the polar plot
    let draggingPolar = false;
    const aimFromPointer = (e) => {
      const rect = polarCanvas.getBoundingClientRect();
      const dx = e.clientX - (rect.left + rect.width * 0.5);
      const dy = e.clientY - (rect.top + rect.height * 0.5);
      const deg = (Math.atan2(dy, dx) * 180) / Math.PI;
      setAzimuth(deg);
    };

    polarCanvas.addEventListener("pointerdown", (e) => {
      draggingPolar = true;
      polarCanvas.setPointerCapture(e.pointerId);
      aimFromPointer(e);
    });
    polarCanvas.addEventListener("pointermove", (e) => {
      if (!draggingPolar) return;
      aimFromPointer(e);
    });
    polarCanvas.addEventListener("pointerup", () => {
      draggingPolar = false;
    });
    polarCanvas.addEventListener("pointercancel", () => {
      draggingPolar = false;
    });

    progressTrack.addEventListener("click", (e) => {
      const dur = (CLOCK && CLOCK.getDuration()) || state.duration;
      if (!dur) return;
      const rect = progressTrack.getBoundingClientRect();
      const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      const nextT = ratio * dur;
      if (audioEl) audioEl.currentTime = nextT;
      state.currentTime = nextT;
      if (CLOCK) CLOCK.update(nextT, "B");
      updateTimeUI();
    });

    updateUI();
    drawPolarPlot();
    drawMeterCanvas();
  }

  window.ANALINE_RADIO_DEMO_B = { mount, start, stop, isPlaying: () => state.playing };
})();

(() => {
  const TOKENS = [
    { text: "TVUnifiedChannelEngine.process(4fsc)", tone: "base" },
    { text: "vDSP_fft_zip(&iq,log2N)", tone: "lime" },
    { text: "INSIDER::001", tone: "purple" },
    { text: "PLL.lock(omega:0.0042)", tone: "base" },
    { text: "RadioScene.mix(16TX/4RX/8JAM)", tone: "purple" },
    { text: "VSB.shape(-3.2dB)", tone: "base" },
    { text: "SHM:/analine_radio_daw_v1", tone: "lime" },
    { text: "FilmLab.replay(Ag:0.742)", tone: "base" },
    { text: "CHOW.hysteresis(4x)", tone: "lime" },
    { text: "CRT.renderHDR(edr:2.8)", tone: "purple" },
    { text: "PAL-DK[625/50]", tone: "base" },
    { text: "NTSC-M[525/59.94]", tone: "base" },
    { text: "FM.deemph(50us)", tone: "base" },
    { text: "TVCable.metalCVBS(75ohm)", tone: "base" },
    { text: "ALMP[40B]::AOI", tone: "purple" },
    { text: "SSTV.decode(MartinM1)", tone: "base" },
    { text: "0x743DF5", tone: "purple" },
    { text: "SYNC[H:1,V:1]", tone: "lime" },
    { text: "LUT3D.sample(sRGB)", tone: "base" },
    { text: "Metal.dispatch(256)", tone: "base" }
  ];

  const MUTATE_CHARS = "0123456789ABCDEF/:._*#@+-=<>[]";

  // Subtle, restrained opacity so foreground typography stays effortlessly readable
  const COLORS = {
    base: "rgba(241, 238, 228, 0.11)",
    lime: "rgba(213, 237, 121, 0.17)",
    purple: "rgba(169, 139, 255, 0.20)",
    glitchLime: "rgba(213, 237, 121, 0.36)",
    glitchPurple: "rgba(186, 158, 255, 0.40)"
  };

  const TRAIL_COLORS = {
    base: "rgba(241, 238, 228, 0.12)",
    lime: "rgba(213, 237, 121, 0.22)",
    purple: "rgba(138, 92, 255, 0.26)",
    glitchLime: "rgba(213, 237, 121, 0.32)",
    glitchPurple: "rgba(169, 139, 255, 0.34)"
  };

  // High-speed varied per-row speeds (all moving right -> left)
  const ROW_SPEEDS = [260, 490, 340, 620, 290, 440, 570, 315, 470, 385, 640, 275];
  const MIN_SPEED = 260;
  const MAX_SPEED = 640;

  function buildRowData(rowIndex) {
    const chars = [];
    const tones = [];
    const tokenCount = 8;
    for (let i = 0; i < tokenCount; i++) {
      const tok = TOKENS[(rowIndex * 3 + i * 5) % TOKENS.length];
      for (let c = 0; c < tok.text.length; c++) {
        chars.push(tok.text[c]);
        tones.push(tok.tone);
      }
      // Generous horizontal spacing so the stream breathes instead of forming a dense wall
      const gapLen = 14 + ((rowIndex * 7 + i * 11) % 14);
      const sep = " ".repeat(gapLen);
      for (let s = 0; s < sep.length; s++) {
        chars.push(sep[s]);
        tones.push("base");
      }
    }
    const speed = ROW_SPEEDS[rowIndex % ROW_SPEEDS.length];
    const t = Math.max(0, Math.min(1, (speed - MIN_SPEED) / (MAX_SPEED - MIN_SPEED)));
    // Faster rows are more translucent (1.15x at slowest -> 0.38x at fastest)
    const alphaScale = 1.15 - 0.77 * t;
    return {
      orig: chars.slice(),
      curr: chars.slice(),
      tones,
      mutations: new Map(),
      scrollX: (rowIndex * 193) % 720,
      speed,
      alphaScale
    };
  }

  function createInsiderCodeController(container) {
    if (!container) return { start() {}, stop() {} };

    const trailCanvas = container.querySelector(".insider-code-trail");
    const sharpCanvas = container.querySelector(".insider-code-sharp");
    if (!trailCanvas || !sharpCanvas) return { start() {}, stop() {} };

    const trailCtx = trailCanvas.getContext("2d");
    const sharpCtx = sharpCanvas.getContext("2d");
    const scratchCanvas = document.createElement("canvas");
    const scratchCtx = scratchCanvas.getContext("2d");

    const fontSize = 12;
    const lineHeight = 20;
    const fontSpec = `600 ${fontSize}px "JetBrains Mono Variable", "JetBrains Mono", Menlo, monospace`;

    let width = 0;
    let height = 0;
    let dpr = 1;
    let charW = 7.2;
    let rows = [];
    let rafId = 0;
    let running = false;
    let lastTs = 0;
    let lastMutateTs = 0;

    function resize() {
      const rect = container.getBoundingClientRect();
      width = Math.max(1, Math.floor(rect.width));
      height = Math.max(1, Math.floor(rect.height));
      dpr = Math.min(window.devicePixelRatio || 1, 2);

      for (const cvs of [trailCanvas, sharpCanvas, scratchCanvas]) {
        cvs.width = Math.floor(width * dpr);
        cvs.height = Math.floor(height * dpr);
      }
      trailCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
      sharpCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
      scratchCtx.setTransform(dpr, 0, 0, dpr, 0, 0);

      sharpCtx.font = fontSpec;
      charW = sharpCtx.measureText("M").width || 7.2;

      const rowCount = Math.ceil(height / lineHeight) + 1;
      rows = [];
      for (let r = 0; r < rowCount; r++) {
        rows.push(buildRowData(r));
      }
    }

    function updateMutations(now) {
      for (const row of rows) {
        for (const [idx, info] of row.mutations.entries()) {
          if (now >= info.until) {
            row.curr[idx] = row.orig[idx];
            row.mutations.delete(idx);
          } else if (Math.random() < 0.45) {
            row.curr[idx] = MUTATE_CHARS[(Math.random() * MUTATE_CHARS.length) | 0];
          }
        }
      }

      // Higher character mutation rate across rows
      if (now - lastMutateTs > 14) {
        lastMutateTs = now;
        const burst = Math.max(8, Math.floor(rows.length * 1.1));
        for (let i = 0; i < burst; i++) {
          const row = rows[(Math.random() * rows.length) | 0];
          if (!row) continue;
          const idx = (Math.random() * row.orig.length) | 0;
          if (row.orig[idx] === " ") continue;
          row.curr[idx] = MUTATE_CHARS[(Math.random() * MUTATE_CHARS.length) | 0];
          row.mutations.set(idx, {
            until: now + 90 + Math.random() * 200,
            tone: Math.random() < 0.55 ? "glitchLime" : "glitchPurple"
          });
        }
      }
    }

    function drawFrame(ctx, palette) {
      ctx.font = fontSpec;
      ctx.textBaseline = "top";

      for (let r = 0; r < rows.length; r++) {
        const row = rows[r];
        const y = r * lineHeight + 6;
        const totalChars = row.curr.length;
        const loopWidth = totalChars * charW;
        if (loopWidth <= 0) continue;

        ctx.save();
        ctx.globalAlpha = row.alphaScale;

        const offset = row.scrollX % loopWidth;
        const startChar = Math.floor(offset / charW);
        const startX = -(offset - startChar * charW);
        const visibleChars = Math.ceil(width / charW) + 2;

        let runTone = null;
        let runText = "";
        let runX = startX;

        for (let i = 0; i < visibleChars; i++) {
          const idx = (startChar + i) % totalChars;
          const mut = row.mutations.get(idx);
          const tone = mut ? mut.tone : row.tones[idx];
          const ch = row.curr[idx];
          const x = startX + i * charW;

          if (tone !== runTone) {
            if (runText.length > 0) {
              ctx.fillStyle = palette[runTone] || palette.base;
              ctx.fillText(runText, runX, y);
            }
            runTone = tone;
            runText = ch;
            runX = x;
          } else {
            runText += ch;
          }
        }
        if (runText.length > 0) {
          ctx.fillStyle = palette[runTone] || palette.base;
          ctx.fillText(runText, runX, y);
        }
        ctx.restore();
      }
    }

    function step(now) {
      if (!running) return;
      if (!lastTs) lastTs = now;
      const dt = Math.min(0.05, Math.max(0.001, (now - lastTs) / 1000));
      lastTs = now;

      for (let r = 0; r < rows.length; r++) {
        rows[r].scrollX += rows[r].speed * dt;
      }

      updateMutations(now);

      // 1) Trail canvas: shift previous wake rightward with slower decay for a longer phosphor tail
      scratchCtx.clearRect(0, 0, width, height);
      scratchCtx.drawImage(trailCanvas, 0, 0, width, height);

      trailCtx.clearRect(0, 0, width, height);
      trailCtx.save();
      trailCtx.globalAlpha = 0.92;
      trailCtx.drawImage(scratchCanvas, Math.max(4.5, 460 * dt * 0.9), 0, width, height);
      trailCtx.restore();

      drawFrame(trailCtx, TRAIL_COLORS);

      // 2) Sharp canvas: crisp unblurred code
      sharpCtx.clearRect(0, 0, width, height);
      drawFrame(sharpCtx, COLORS);

      rafId = requestAnimationFrame(step);
    }

    function renderStaticOnce() {
      resize();
      trailCtx.clearRect(0, 0, width, height);
      sharpCtx.clearRect(0, 0, width, height);
      drawFrame(sharpCtx, COLORS);
    }

    const reducedMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

    function start() {
      if (running) return;
      resize();
      if (reducedMotion) {
        renderStaticOnce();
        return;
      }
      trailCtx.clearRect(0, 0, width, height);
      sharpCtx.clearRect(0, 0, width, height);
      running = true;
      lastTs = 0;
      rafId = requestAnimationFrame(step);
    }

    function stop() {
      running = false;
      if (rafId) {
        cancelAnimationFrame(rafId);
        rafId = 0;
      }
    }

    window.addEventListener("resize", () => {
      if (running) resize();
    });

    return { start, stop };
  }

  window.createInsiderCodeController = createInsiderCodeController;
})();

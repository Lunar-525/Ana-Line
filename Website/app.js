(() => {
  const I18N = window.ANALINE_I18N;
  const MODULES = window.ANALINE_MODULES;

  const deck = document.getElementById("deck");
  const modulesMount = document.getElementById("modulesMount");
  const channelRail = document.getElementById("channelRail");
  const topbarLogo = document.getElementById("topbarLogo");
  const channelReadout = document.getElementById("channelReadout");
  const langToggle = document.getElementById("langToggle");

  let lang = localStorage.getItem("analine-lang") || "zh";
  let activeChannelIdx = 0;
  const moduleSlideState = {};
  MODULES.forEach((m) => {
    moduleSlideState[m.id] = 0;
  });

  function t(key) {
    return (I18N[lang] && I18N[lang][key]) || key;
  }

  function pad2(n) {
    return String(n).padStart(2, "0");
  }

  function isVideoPath(src) {
    return /\.(mp4|webm|mov)(\?.*)?$/i.test(src);
  }

  function buildPlaceholderHTML(mod, feat, idx) {
    const letter = String.fromCharCode(65 + idx);
    return `
      <div class="placeholder-box">
        <img src="${mod.logo}" alt="ANA-LINE ${mod.code}" class="placeholder-logo" />
        <span class="placeholder-caption">${t("placeholderCaption")}</span>
      </div>
      <span class="media-corner-index">${mod.index}-${letter}</span>
      <span class="media-slot-badge">SLOT · ${feat.media.slot}</span>
    `;
  }

  function buildMediaHTML(mod, feat, idx) {
    if (feat.id === "radio-01") {
      return `<div class="radio-demo-mount" id="radioDemoMount"></div>`;
    }
    if (feat.id === "radio-02") {
      return `<div class="radio-demo-mount" id="radioDemoBMount"></div>`;
    }
    if (feat.id === "radio-03") {
      return `<div class="radio-demo-mount" id="radioDemoCMount"></div>`;
    }
    const letter = String.fromCharCode(65 + idx);
    if (feat.media && feat.media.type === "compare") {
      const leftLabel = feat.media.leftLabel ? feat.media.leftLabel[lang] : "A";
      const rightLabel = feat.media.rightLabel ? feat.media.rightLabel[lang] : "B";
      return `
        <div class="ab-compare" data-pos="50" style="--pos: 50%">
          <img class="ab-img ab-img-right" src="${feat.media.rightSrc}" alt="${rightLabel}" draggable="false" />
          <img class="ab-img ab-img-left" src="${feat.media.leftSrc}" alt="${leftLabel}" draggable="false" />
          <div class="ab-divider" aria-hidden="true">
            <span class="ab-handle">◀ ▶</span>
          </div>
          <span class="ab-label ab-label-left">${leftLabel}</span>
          <span class="ab-label ab-label-right">${rightLabel}</span>
        </div>
      `;
    }
    const src = (feat.media && feat.media.src || "").trim();
    if (!src) {
      return buildPlaceholderHTML(mod, feat, idx);
    }
    if (isVideoPath(src)) {
      return `
        <video class="real-media" src="${src}" autoplay muted loop playsinline controls></video>
        <span class="media-corner-index">${mod.index}-${letter}</span>
      `;
    }
    return `
      <img class="real-media" src="${src}" alt="${feat.title[lang]}" loading="lazy"
           onerror="this.parentElement.dataset.fallback='1'; this.remove();" />
      <span class="media-corner-index">${mod.index}-${letter}</span>
    `;
  }

  function renderModules() {
    modulesMount.innerHTML = MODULES.map((mod, mIdx) => {
      const currentSlide = moduleSlideState[mod.id] || 0;
      const total = mod.features.length;

      const cardsHTML = mod.features
        .map((feat, fIdx) => {
          const specsHTML = feat.specs
            .map(
              (sp) => `
                <div class="spec-item">
                  <span class="spec-label">${sp.label[lang]}</span>
                  <span class="spec-val">${sp.value[lang]}</span>
                </div>
              `
            )
            .join("");

          return `
            <article class="feature-card ${fIdx === currentSlide ? "is-active" : ""}" data-slide-idx="${fIdx}">
              <div class="media-stage ${feat.id === "radio-01" || feat.id === "radio-02" || feat.id === "radio-03" ? "is-interactive" : ""}" data-mod="${mod.id}" data-fidx="${fIdx}">
                ${buildMediaHTML(mod, feat, fIdx)}
              </div>
              <div class="feature-body">
                <div>
                  <div class="feature-kicker">${feat.kicker[lang]}</div>
                  <h3 class="feature-title heti">${feat.title[lang]}</h3>
                  ${feat.subtitle ? `<p class="feature-subtitle heti">${feat.subtitle[lang]}</p>` : ""}
                  <p class="feature-desc heti">${feat.desc[lang]}</p>
                </div>
                <div>
                  <div class="spec-list">${specsHTML}</div>
                </div>
              </div>
            </article>
          `;
        })
        .join("");

      const dotsHTML = mod.features
        .map(
          (_, fIdx) => `
            <button type="button" class="slide-dot ${fIdx === currentSlide ? "active" : ""}"
                    data-mod="${mod.id}" data-goto="${fIdx}" aria-label="Feature ${fIdx + 1}"></button>
          `
        )
        .join("");

      return `
        <section class="channel channel-module"
                 id="ch-${mod.id}"
                 style="--ch-accent:${mod.accent}"
                 data-channel="${mIdx + 1}"
                 data-module-id="${mod.id}"
                 data-logo="${mod.logo}"
                 data-accent="${mod.accent}"
                 data-code="${mod.code}">
          <div class="channel-inner">
            <div class="module-header">
              <div class="module-meta">
                <div class="module-tag-row">
                  <span class="module-code">CH ${mod.index} · ${mod.code}</span>
                  <img src="${mod.logo}" alt="ANA-LINE ${mod.code}" class="module-logo-inline" />
                  <span class="module-accent-chip">
                    <i style="background:${mod.accent}"></i>${mod.accent.toUpperCase()}
                  </span>
                </div>
                <h2 class="module-title">
                  <span>${mod.name[lang]}</span>
                  <span class="module-subtitle">${mod.subtitle[lang]}</span>
                </h2>
              </div>

              <div class="module-controls">
                <span class="slide-counter" id="counter-${mod.id}">
                  <strong>${pad2(currentSlide + 1)}</strong> / ${pad2(total)}
                </span>
                <button type="button" class="nav-btn" data-mod="${mod.id}" data-dir="-1" aria-label="Previous feature" ${currentSlide === 0 ? "disabled" : ""}>←</button>
                <button type="button" class="nav-btn" data-mod="${mod.id}" data-dir="1" aria-label="Next feature" ${currentSlide === total - 1 ? "disabled" : ""}>→</button>
              </div>
            </div>

            <div class="feature-viewport">
              <div class="feature-track" id="track-${mod.id}" data-mod="${mod.id}">
                ${cardsHTML}
              </div>
              <div class="slide-dots" id="dots-${mod.id}">
                ${dotsHTML}
              </div>
            </div>
          </div>
        </section>
      `;
    }).join("");

    // Wire up horizontal tracks & restore positions
    MODULES.forEach((mod) => {
      const track = document.getElementById(`track-${mod.id}`);
      if (!track) return;

      let scrollTimer = null;
      track.addEventListener("scroll", () => {
        if (scrollTimer) clearTimeout(scrollTimer);
        scrollTimer = setTimeout(() => syncTrackIndex(mod.id), 60);
      });

      const savedIdx = moduleSlideState[mod.id] || 0;
      if (savedIdx > 0) {
        const card = track.children[savedIdx];
        if (card) {
          track.scrollTo({ left: card.offsetLeft, behavior: "instant" });
        }
      }
    });

    // Click handlers for arrows and dots
    modulesMount.querySelectorAll(".nav-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        const modId = btn.dataset.mod;
        const dir = Number(btn.dataset.dir);
        stepModuleSlide(modId, dir);
      });
    });

    modulesMount.querySelectorAll(".slide-dot").forEach((dot) => {
      dot.addEventListener("click", () => {
        const modId = dot.dataset.mod;
        const idx = Number(dot.dataset.goto);
        scrollToModuleSlide(modId, idx);
      });
    });

    // Mount live 01-A, 01-B & 01-C TX/RX Web Audio demos
    const radioDemoMount = document.getElementById("radioDemoMount");
    if (radioDemoMount && window.ANALINE_RADIO_DEMO) {
      window.ANALINE_RADIO_DEMO.mount(radioDemoMount, lang);
    }
    const radioDemoBMount = document.getElementById("radioDemoBMount");
    if (radioDemoBMount && window.ANALINE_RADIO_DEMO_B) {
      window.ANALINE_RADIO_DEMO_B.mount(radioDemoBMount, lang);
    }
    const radioDemoCMount = document.getElementById("radioDemoCMount");
    if (radioDemoCMount && window.ANALINE_RADIO_DEMO_C) {
      window.ANALINE_RADIO_DEMO_C.mount(radioDemoCMount, lang);
    }

    // Wire up interactive A/B image compare sliders
    modulesMount.querySelectorAll(".ab-compare").forEach((el) => {
      let dragging = false;
      const updatePos = (clientX) => {
        const rect = el.getBoundingClientRect();
        const pct = Math.max(0, Math.min(100, ((clientX - rect.left) / Math.max(1, rect.width)) * 100));
        el.style.setProperty("--pos", `${pct.toFixed(2)}%`);
      };

      el.addEventListener("pointerdown", (e) => {
        dragging = true;
        e.stopPropagation();
        el.setPointerCapture(e.pointerId);
        updatePos(e.clientX);
      });
      el.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        e.stopPropagation();
        updatePos(e.clientX);
      });
      el.addEventListener("pointerup", () => {
        dragging = false;
      });
      el.addEventListener("pointercancel", () => {
        dragging = false;
      });
    });

    // Fallback check if an image fails to load
    modulesMount.querySelectorAll(".media-stage").forEach((stage) => {
      const img = stage.querySelector("img.real-media");
      if (img) {
        img.addEventListener("error", () => {
          const mod = MODULES.find((m) => m.id === stage.dataset.mod);
          const fIdx = Number(stage.dataset.fidx);
          if (mod && mod.features[fIdx]) {
            stage.innerHTML = buildPlaceholderHTML(mod, mod.features[fIdx], fIdx);
          }
        });
      }
    });
  }

  function renderRail() {
    const items = [
      { id: "ch-hero", num: "00", label: `00 · ${t("channelHero")}` },
      ...MODULES.map((m) => ({
        id: `ch-${m.id}`,
        num: m.index,
        label: `${m.index} · ${m.code}`
      })),
      { id: "ch-engine", num: "08", label: `08 · ${t("channelEngine")}` }
    ];

    channelRail.innerHTML = items
      .map(
        (item, idx) => `
          <a href="#${item.id}" class="rail-item ${idx === activeChannelIdx ? "active" : ""}"
             data-rail-idx="${idx}" data-label="${item.label}" aria-label="${item.label}">
            ${item.num}
          </a>
        `
      )
      .join("");
  }

  function applyStaticI18n() {
    document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
    document.title = t("pageTitle");

    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const key = el.dataset.i18n;
      const val = t(key);
      if (val.includes("<br")) {
        el.innerHTML = val;
      } else if (el.querySelector(".arrow")) {
        el.firstElementChild.textContent = val;
      } else {
        el.textContent = val;
      }
    });

    langToggle.querySelectorAll(".lang-opt").forEach((opt) => {
      opt.classList.toggle("active", opt.dataset.lang === lang);
    });
  }

  function getAllChannels() {
    return Array.from(document.querySelectorAll(".channel"));
  }

  function updateActiveChannelUI(section) {
    if (!section) return;
    const chIdx = Number(section.dataset.channel || 0);
    activeChannelIdx = chIdx;

    const logo = section.dataset.logo || "assets/logos/ana-line-master.svg";
    const accent = section.dataset.accent || "#d5ed79";
    const code = section.dataset.code || "MASTER";

    if (topbarLogo.getAttribute("src") !== logo) {
      topbarLogo.style.opacity = "0.35";
      setTimeout(() => {
        topbarLogo.setAttribute("src", logo);
        topbarLogo.style.opacity = "1";
      }, 100);
    }

    channelReadout.textContent = `CH ${pad2(chIdx)} // ${code}`;
    document.documentElement.style.setProperty("--module-accent", accent);
    setFluidAccent(accent);

    // Auto-stop Radio audio demos when navigating away from Radio channel
    if (chIdx !== 1) {
      if (window.ANALINE_RADIO_DEMO) window.ANALINE_RADIO_DEMO.stop();
      if (window.ANALINE_RADIO_DEMO_B) window.ANALINE_RADIO_DEMO_B.stop();
      if (window.ANALINE_RADIO_DEMO_C) window.ANALINE_RADIO_DEMO_C.stop();
    }

    channelRail.querySelectorAll(".rail-item").forEach((el) => {
      el.classList.toggle("active", Number(el.dataset.railIdx) === chIdx);
    });
  }

  let channelObserver = null;
  function observeChannels() {
    if (channelObserver) channelObserver.disconnect();
    channelObserver = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting && entry.intersectionRatio >= 0.45) {
            updateActiveChannelUI(entry.target);
          }
        });
      },
      { root: deck, threshold: [0.45, 0.7] }
    );

    getAllChannels().forEach((ch) => channelObserver.observe(ch));
  }

  function updateModuleControls(modId, idx) {
    const mod = MODULES.find((m) => m.id === modId);
    if (!mod) return;
    const total = mod.features.length;
    moduleSlideState[modId] = idx;

    // Seamless crossfade handoff across 01-A / 01-B / 01-C; stop when entering 01-D
    if (modId === "radio") {
      const demos = [
        window.ANALINE_RADIO_DEMO,
        window.ANALINE_RADIO_DEMO_B,
        window.ANALINE_RADIO_DEMO_C
      ];
      const anyPlaying = demos.some((d) => d && d.isPlaying && d.isPlaying());
      if (idx >= 0 && idx <= 2) {
        if (anyPlaying && demos[idx] && demos[idx].start) {
          demos[idx].start();
        }
      } else {
        demos.forEach((d) => d && d.stop && d.stop());
      }
    }

    const counter = document.getElementById(`counter-${modId}`);
    if (counter) {
      counter.innerHTML = `<strong>${pad2(idx + 1)}</strong> / ${pad2(total)}`;
    }

    const section = document.getElementById(`ch-${modId}`);
    if (!section) return;

    const prevBtn = section.querySelector('.nav-btn[data-dir="-1"]');
    const nextBtn = section.querySelector('.nav-btn[data-dir="1"]');
    if (prevBtn) prevBtn.disabled = idx <= 0;
    if (nextBtn) nextBtn.disabled = idx >= total - 1;

    section.querySelectorAll(".feature-card").forEach((card, i) => {
      card.classList.toggle("is-active", i === idx);
    });
    section.querySelectorAll(".slide-dot").forEach((dot, i) => {
      dot.classList.toggle("active", i === idx);
    });
  }

  function syncTrackIndex(modId) {
    const track = document.getElementById(`track-${modId}`);
    if (!track) return;
    const cards = Array.from(track.children);
    let bestIdx = 0;
    let bestDist = Infinity;
    cards.forEach((card, i) => {
      const dist = Math.abs(card.offsetLeft - track.scrollLeft);
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    });
    updateModuleControls(modId, bestIdx);
  }

  function scrollToModuleSlide(modId, idx) {
    const mod = MODULES.find((m) => m.id === modId);
    const track = document.getElementById(`track-${modId}`);
    if (!mod || !track) return;
    const clamped = Math.max(0, Math.min(mod.features.length - 1, idx));
    const card = track.children[clamped];
    if (card) {
      track.scrollTo({ left: card.offsetLeft, behavior: "smooth" });
      updateModuleControls(modId, clamped);
    }
  }

  function stepModuleSlide(modId, delta) {
    const current = moduleSlideState[modId] || 0;
    scrollToModuleSlide(modId, current + delta);
  }

  function scrollToChannel(idx) {
    const channels = getAllChannels();
    const clamped = Math.max(0, Math.min(channels.length - 1, idx));
    channels[clamped].scrollIntoView({ behavior: "smooth" });
  }

  // Insider modal controls
  const insiderModal = document.getElementById("insiderModal");
  const insiderCodeCtrl = typeof window.createInsiderCodeController === "function"
    ? window.createInsiderCodeController(document.getElementById("insiderCodeBg"))
    : { start() {}, stop() {} };

  function isInsiderModalOpen() {
    return Boolean(insiderModal && !insiderModal.hidden);
  }

  function openInsiderModal() {
    if (!insiderModal) return;
    insiderModal.hidden = false;
    requestAnimationFrame(() => {
      insiderModal.classList.add("is-open");
      insiderCodeCtrl.start();
    });
  }

  function closeInsiderModal() {
    if (!insiderModal || insiderModal.hidden) return;
    insiderModal.classList.remove("is-open");
    insiderCodeCtrl.stop();
    window.setTimeout(() => {
      if (!insiderModal.classList.contains("is-open")) {
        insiderModal.hidden = true;
      }
    }, 180);
  }

  document.querySelectorAll('[data-action="insider"]').forEach((trigger) => {
    trigger.addEventListener("click", openInsiderModal);
  });

  if (insiderModal) {
    insiderModal.querySelectorAll("[data-insider-close]").forEach((closer) => {
      closer.addEventListener("click", closeInsiderModal);
    });
  }

  // Keyboard navigation: Up/Down for modules, Left/Right for features
  window.addEventListener("keydown", (e) => {
    if (isInsiderModalOpen()) {
      if (e.key === "Escape") {
        e.preventDefault();
        closeInsiderModal();
      }
      return;
    }
    if (e.metaKey || e.ctrlKey || e.altKey) return;
    if (["INPUT", "TEXTAREA", "SELECT"].includes(document.activeElement?.tagName)) return;

    if (e.key === "ArrowDown" || e.key === "PageDown") {
      e.preventDefault();
      scrollToChannel(activeChannelIdx + 1);
    } else if (e.key === "ArrowUp" || e.key === "PageUp") {
      e.preventDefault();
      scrollToChannel(activeChannelIdx - 1);
    } else if (e.key === "ArrowRight" || e.key === "ArrowLeft") {
      const channels = getAllChannels();
      const current = channels[activeChannelIdx];
      const modId = current?.dataset.moduleId;
      if (modId) {
        e.preventDefault();
        stepModuleSlide(modId, e.key === "ArrowRight" ? 1 : -1);
      }
    }
  });

  // Language switch
  langToggle.addEventListener("click", () => {
    lang = lang === "zh" ? "en" : "zh";
    localStorage.setItem("analine-lang", lang);
    renderAll();
  });

  function applyHetiSpacing() {
    if (typeof window.Heti === "function") {
      try {
        const heti = new window.Heti(".heti");
        heti.autoSpacing();
      } catch (_) {
        // Gracefully ignore if Heti CDN is offline
      }
    }
  }

  function renderAll() {
    applyStaticI18n();
    renderHeroSubbrand();
    renderModules();
    renderRail();
    observeChannels();
    applyHetiSpacing();
    fitHeroStackWidths();

    const channels = getAllChannels();
    if (channels[activeChannelIdx]) {
      updateActiveChannelUI(channels[activeChannelIdx]);
    }
  }

  function initFineGrain() {
    const layer = document.querySelector(".grain-layer");
    if (!layer) return;
    const dpr = Math.min(window.devicePixelRatio || 2, 3);
    const size = Math.round(128 * dpr);
    const canvas = document.createElement("canvas");
    canvas.width = size;
    canvas.height = size;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const img = ctx.createImageData(size, size);
    const data = img.data;
    for (let i = 0; i < data.length; i += 4) {
      // Physical 1px fine film grain (gaussian-like distribution for smoother micro-texture)
      const n = (Math.random() + Math.random() + Math.random()) / 3;
      const v = Math.max(0, Math.min(255, Math.round((n - 0.35) * 320)));
      data[i] = v;
      data[i + 1] = v;
      data[i + 2] = Math.round(v * 0.97);
      data[i + 3] = 255;
    }
    ctx.putImageData(img, 0, 0);
    layer.style.backgroundImage = `url(${canvas.toDataURL("image/png")})`;
  }

  function initHeroWatermark() {
    const container = document.getElementById("heroWatermark");
    if (!container) return;
    const rows = 36;
    const repeats = 18;
    const seq = Array.from(
      { length: repeats },
      () => `<img src="assets/logos/ana-line-master.svg" alt="" class="wm-logo" decoding="async" />`
    ).join("");
    container.innerHTML = Array.from({ length: rows }, (_, i) => {
      const cls = i % 2 === 1 ? "wm-row reverse" : "wm-row";
      return `<div class="${cls}"><div class="wm-seq">${seq}</div><div class="wm-seq">${seq}</div></div>`;
    }).join("");
  }

  function renderHeroSubbrand() {
    const el = document.getElementById("heroSubbrand");
    if (!el) return;
    const text = t("heroSubbrand");
    el.setAttribute("aria-label", text);
    el.classList.toggle("is-en", lang === "en");
    el.innerHTML = Array.from(text)
      .map((ch) =>
        ch === " "
          ? `<span class="sb-space" aria-hidden="true"></span>`
          : `<span class="sb-char">${ch}</span>`
      )
      .join("");
  }

  const fluidColor = { r: 213, g: 237, b: 121 };
  const targetFluidColor = { r: 213, g: 237, b: 121 };

  function setFluidAccent(hex) {
    if (!hex || typeof hex !== "string") return;
    const clean = hex.replace("#", "").trim();
    if (clean.length !== 6) return;
    targetFluidColor.r = parseInt(clean.slice(0, 2), 16);
    targetFluidColor.g = parseInt(clean.slice(2, 4), 16);
    targetFluidColor.b = parseInt(clean.slice(4, 6), 16);
  }

  function initCursorAndWatermarkHover() {
    const canvas = document.getElementById("cursorGlow");
    const ctx = canvas ? canvas.getContext("2d") : null;
    const hero = document.getElementById("ch-hero");
    const watermark = document.getElementById("heroWatermark");
    const heroWordmark = document.querySelector(".hero-wordmark");

    // Render fluid glow at 0.5x CSS scale for buttery smoothness & organic softness
    const scale = 0.5;
    let cw = 0;
    let ch = 0;

    function resizeGlowCanvas() {
      if (!canvas) return;
      cw = Math.max(1, Math.round(window.innerWidth * scale));
      ch = Math.max(1, Math.round(window.innerHeight * scale));
      canvas.width = cw;
      canvas.height = ch;
    }
    resizeGlowCanvas();
    window.addEventListener("resize", resizeGlowCanvas);

    const VARIANT_LOGOS = MODULES.map((m) => m.logo);
    // Preload all 7 variant SVGs so crossfade starts immediately with zero flash
    VARIANT_LOGOS.forEach((src) => {
      const preload = new Image();
      preload.src = src;
    });
    let lastHitLogo = null;
    let hitMorphTimer = null;

    // Double-body viscous fluid model: roams autonomously within bounds & gets disturbed by cursor
    const body = {
      x: window.innerWidth * 0.5,
      y: window.innerHeight * 0.48,
      vx: 0,
      vy: 0,
      alpha: 0.92
    };
    const core = {
      x: window.innerWidth * 0.5,
      y: window.innerHeight * 0.48,
      vx: 0,
      vy: 0
    };
    const wander = {
      tx: window.innerWidth * 0.5,
      ty: window.innerHeight * 0.48,
      nextPick: 0,
      phase: Math.random() * Math.PI * 2
    };

    let pointerX = body.x;
    let pointerY = body.y;
    let lastPointerX = body.x;
    let lastPointerY = body.y;
    let pointerActive = false;
    let pointerImpulseX = 0;
    let pointerImpulseY = 0;
    let lastMoveTime = 0;
    let rafId = null;

    // Wake droplets left behind when stirring through thick liquid
    const wake = [];
    const MAX_WAKE = 64;
    const activeGlowLogos = new Map(); // img -> 'glow-near' | 'glow-far'
    let hoverDirty = false;
    let cachedRows = null;
    let cachedRowLogos = null;

    function ensureRowCache() {
      if (!cachedRows && watermark) {
        cachedRows = Array.from(watermark.querySelectorAll(".wm-row"));
        cachedRowLogos = cachedRows.map((r) => Array.from(r.querySelectorAll(".wm-logo")));
      }
    }

    function pickWanderTarget(now) {
      const w = window.innerWidth;
      const h = window.innerHeight;
      // Roam smoothly within the central 56% × 48% region
      wander.tx = w * (0.22 + Math.random() * 0.56);
      wander.ty = h * (0.26 + Math.random() * 0.48);
      wander.nextPick = now + 2600 + Math.random() * 2400;
    }

    function spawnWake(x, y, mvx, mvy, softAmbient = false) {
      const speed = Math.hypot(mvx, mvy);
      if (!softAmbient && speed < 0.8) return;
      const safeSpeed = Math.max(speed, 0.001);
      const nx = -mvy / safeSpeed;
      const ny = mvx / safeSpeed;
      const curl = (Math.random() - 0.5) * Math.min(speed * 0.16, 3.2);

      wake.push({
        x,
        y,
        vx: mvx * (softAmbient ? 0.35 : 0.19) + nx * curl,
        vy: mvy * (softAmbient ? 0.35 : 0.19) + ny * curl,
        radius: softAmbient ? 170 : 150 + Math.min(speed * 2.0, 105),
        maxRadius: softAmbient ? 310 : 320 + Math.min(speed * 3.0, 160),
        alpha: softAmbient ? 0.012 : Math.min(0.032, 0.011 + speed * 0.00075),
        life: 1
      });
      if (wake.length > MAX_WAKE) wake.shift();
    }

    function drawSoftBlob(x, y, rx, ry, angle, alpha) {
      if (!ctx || alpha <= 0.0006) return;
      const rCol = Math.round(fluidColor.r);
      const gCol = Math.round(fluidColor.g);
      const bCol = Math.round(fluidColor.b);
      ctx.save();
      ctx.translate(x * scale, y * scale);
      if (angle) ctx.rotate(angle);
      ctx.scale(1, ry / rx);
      const r = rx * scale;
      const g = ctx.createRadialGradient(0, 0, 0, 0, 0, r);
      g.addColorStop(0, `rgba(${rCol}, ${gCol}, ${bCol}, ${alpha})`);
      g.addColorStop(0.36, `rgba(${rCol}, ${gCol}, ${bCol}, ${alpha * 0.44})`);
      g.addColorStop(0.70, `rgba(${rCol}, ${gCol}, ${bCol}, ${alpha * 0.12})`);
      g.addColorStop(1, `rgba(${rCol}, ${gCol}, ${bCol}, 0)`);
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(0, 0, r, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }

    function cancelPendingMorph() {
      if (hitMorphTimer) {
        clearTimeout(hitMorphTimer);
        hitMorphTimer = null;
      }
      lastHitLogo = null;
    }

    function clearLogoGlows() {
      cancelPendingMorph();
      activeGlowLogos.forEach((cls, img) => {
        img.classList.remove(cls);
      });
      activeGlowLogos.clear();
      if (heroWordmark) {
        heroWordmark.classList.remove("is-glowing");
      }
    }

    function morphLogoToRandomVariant(img) {
      if (!img || VARIANT_LOGOS.length === 0 || img.dataset.morphing === "1") return;
      const currentSrc = img.getAttribute("src") || "";
      const pool = VARIANT_LOGOS.filter((src) => src !== currentSrc);
      const nextSrc = pool[Math.floor(Math.random() * pool.length)] || VARIANT_LOGOS[0];
      const seq = img.parentElement;
      if (!seq) {
        img.setAttribute("src", nextSrc);
        return;
      }

      img.dataset.morphing = "1";

      // Create an exact overlapping clone of the outgoing logo to crossfade out
      const ghost = img.cloneNode(false);
      ghost.classList.add("wm-logo-ghost");
      ghost.style.left = `${img.offsetLeft}px`;
      ghost.style.top = `${img.offsetTop}px`;
      ghost.style.width = `${img.offsetWidth}px`;
      ghost.style.height = `${img.offsetHeight}px`;
      const startOpacity = getComputedStyle(img).opacity;
      ghost.style.opacity = startOpacity;
      seq.appendChild(ghost);

      // Swap underlying img to the new variant and fade it in from 0 while ghost fades out
      img.style.transition = "none";
      img.style.opacity = "0";
      img.setAttribute("src", nextSrc);

      requestAnimationFrame(() => {
        requestAnimationFrame(() => {
          img.style.transition = "opacity 0.45s ease";
          img.style.opacity = "";
          ghost.style.opacity = "0";
        });
      });

      setTimeout(() => {
        ghost.remove();
        img.style.transition = "";
        delete img.dataset.morphing;
      }, 480);
    }

    function updateProximityLogoGlow(clientX, clientY, matchedIdx) {
      ensureRowCache();
      const nextGlowing = new Map();
      let directHit = null;

      // READ PHASE ONLY: gather rects without mutating DOM (prevents layout thrashing)
      if (matchedIdx >= 0 && cachedRowLogos) {
        const outerRadius = 210;
        const innerRadius = 115;
        const start = Math.max(0, matchedIdx - 1);
        const end = Math.min(cachedRowLogos.length - 1, matchedIdx + 1);

        for (let r = start; r <= end; r++) {
          const logos = cachedRowLogos[r];
          for (let i = 0; i < logos.length; i++) {
            const img = logos[i];
            const rect = img.getBoundingClientRect();
            if (rect.right < clientX - outerRadius || rect.left > clientX + outerRadius) continue;

            if (
              !directHit &&
              clientX >= rect.left &&
              clientX <= rect.right &&
              clientY >= rect.top &&
              clientY <= rect.bottom
            ) {
              directHit = img;
            }

            const lx = rect.left + rect.width * 0.5;
            const ly = rect.top + rect.height * 0.5;
            const dist = Math.hypot(clientX - lx, clientY - ly);
            if (dist < innerRadius) {
              nextGlowing.set(img, "glow-near");
            } else if (dist < outerRadius) {
              nextGlowing.set(img, "glow-far");
            }
          }
        }
      }

      let mainGlow = false;
      if (heroWordmark) {
        const rect = heroWordmark.getBoundingClientRect();
        const cx = Math.max(rect.left, Math.min(clientX, rect.right));
        const cy = Math.max(rect.top, Math.min(clientY, rect.bottom));
        mainGlow = Math.hypot(clientX - cx, clientY - cy) < 220;
      }

      // WRITE PHASE ONLY: toggle fixed GPU-cached classes
      activeGlowLogos.forEach((oldCls, img) => {
        const newCls = nextGlowing.get(img);
        if (newCls !== oldCls) {
          img.classList.remove(oldCls);
          if (newCls) {
            img.classList.add(newCls);
            activeGlowLogos.set(img, newCls);
          } else {
            activeGlowLogos.delete(img);
          }
        }
      });

      nextGlowing.forEach((newCls, img) => {
        if (!activeGlowLogos.has(img)) {
          img.classList.add(newCls);
          activeGlowLogos.set(img, newCls);
        }
      });

      if (heroWordmark) {
        heroWordmark.classList.toggle("is-glowing", mainGlow);
      }

      // 1-second sustained hit triggers random variant morph
      if (directHit !== lastHitLogo) {
        if (hitMorphTimer) {
          clearTimeout(hitMorphTimer);
          hitMorphTimer = null;
        }
        lastHitLogo = directHit;
        if (directHit) {
          const targetLogo = directHit;
          hitMorphTimer = setTimeout(() => {
            if (lastHitLogo === targetLogo) {
              morphLogoToRandomVariant(targetLogo);
            }
            hitMorphTimer = null;
          }, 1000);
        }
      }
    }

    let ambientWakeCounter = 0;

    function tickFluid(now = performance.now()) {
      if (!ctx) return;

      // Smoothly morph fluid glow RGB toward active channel's theme accent
      fluidColor.r += (targetFluidColor.r - fluidColor.r) * 0.045;
      fluidColor.g += (targetFluidColor.g - fluidColor.g) * 0.045;
      fluidColor.b += (targetFluidColor.b - fluidColor.b) * 0.045;

      // 1. Autonomous organic wandering inside central region
      if (now >= wander.nextPick) {
        pickWanderTarget(now);
      }
      wander.phase += 0.008;
      const driftX = wander.tx + Math.cos(wander.phase * 1.1) * 46;
      const driftY = wander.ty + Math.sin(wander.phase * 0.85) * 34;

      // Gentle autonomous pull toward wandering point
      let fx = (driftX - body.x) * 0.0018;
      let fy = (driftY - body.y) * 0.0018;

      // 2. Pointer disturbance: attracts fluid & injects stirring momentum when moving nearby
      if (pointerActive) {
        const dx = pointerX - body.x;
        const dy = pointerY - body.y;
        const dist = Math.hypot(dx, dy);
        const recentlyMoved = now - lastMoveTime < 1400;
        const pull = recentlyMoved ? 0.014 : 0.0055;
        fx += dx * pull;
        fy += dy * pull;

        // Fluid wake impulse from stirring mouse speed (stronger when pointer is closer)
        const proximity = Math.max(0.25, 1 - dist / 760);
        fx += pointerImpulseX * 0.095 * proximity;
        fy += pointerImpulseY * 0.095 * proximity;
      }

      pointerImpulseX *= 0.82;
      pointerImpulseY *= 0.82;

      // Viscous water damping -> heavy momentum & soft drag
      const damping = 0.915;
      body.vx = (body.vx + fx) * damping;
      body.vy = (body.vy + fy) * damping;
      body.x += body.vx;
      body.y += body.vy;

      // Soft boundary cushion so autonomous glow stays neatly inside screen
      const padX = window.innerWidth * 0.12;
      const padY = window.innerHeight * 0.12;
      if (body.x < padX) body.vx += (padX - body.x) * 0.01;
      if (body.x > window.innerWidth - padX) body.vx -= (body.x - (window.innerWidth - padX)) * 0.01;
      if (body.y < padY) body.vy += (padY - body.y) * 0.01;
      if (body.y > window.innerHeight - padY) body.vy -= (body.y - (window.innerHeight - padY)) * 0.01;

      // Secondary lagging viscous core pulled by primary body
      core.vx = (core.vx + (body.x - core.x) * 0.020) * 0.895;
      core.vy = (core.vy + (body.y - core.y) * 0.020) * 0.895;
      core.x += core.vx;
      core.y += core.vy;

      // Occasional subtle wake trail even during autonomous drifting
      ambientWakeCounter++;
      if (ambientWakeCounter % 7 === 0 && Math.hypot(body.vx, body.vy) > 0.35) {
        spawnWake(body.x, body.y, body.vx, body.vy, true);
      }

      ctx.clearRect(0, 0, cw, ch);
      ctx.globalCompositeOperation = "lighter";

      // Update & draw thick fluid wake trail
      for (let i = wake.length - 1; i >= 0; i--) {
        const p = wake[i];
        p.x += p.vx;
        p.y += p.vy;
        p.vx *= 0.955; // thick viscous drag
        p.vy *= 0.955;
        p.radius += (p.maxRadius - p.radius) * 0.022;
        p.life -= 0.0085; // lingers gently like stirred ink in water
        if (p.life <= 0) {
          wake.splice(i, 1);
          continue;
        }
        const fade = p.life * p.life;
        drawSoftBlob(p.x, p.y, p.radius, p.radius, 0, p.alpha * fade);
      }

      // Draw large primary liquid halo + lagging viscous core
      const speed = Math.hypot(body.vx, body.vy);
      const stretch = Math.min(speed * 0.018, 0.34);
      const baseR = 420;
      const rx = baseR * (1 + stretch);
      const ry = baseR * (1 - stretch * 0.42);
      const angle = speed > 0.12 ? Math.atan2(body.vy, body.vx) : 0;
      drawSoftBlob(body.x, body.y, rx, ry, angle, 0.056 * body.alpha);
      drawSoftBlob(core.x, core.y, 260, 260, 0, 0.035 * body.alpha);

      // Process watermark hover/glow at most once per animation frame
      if (hoverDirty) {
        hoverDirty = false;
        updatePausedWatermarkRow(pointerX, pointerY);
      }

      rafId = requestAnimationFrame(tickFluid);
    }

    function ensureLoop() {
      if (!rafId) {
        rafId = requestAnimationFrame(tickFluid);
      }
    }

    let lastPausedIdx = -1;

    function updatePausedWatermarkRow(clientX, clientY) {
      if (!hero || !watermark) return;
      ensureRowCache();
      if (!cachedRows) return;

      const heroRect = hero.getBoundingClientRect();
      if (
        clientX < heroRect.left ||
        clientX > heroRect.right ||
        clientY < heroRect.top ||
        clientY > heroRect.bottom
      ) {
        if (lastPausedIdx >= 0 && cachedRows[lastPausedIdx]) {
          cachedRows[lastPausedIdx].classList.remove("is-paused");
          lastPausedIdx = -1;
        }
        clearLogoGlows();
        return;
      }

      // Project cursor into watermark's -12deg rotated coordinate system
      const wmRect = watermark.getBoundingClientRect();
      const cx = wmRect.left + wmRect.width / 2;
      const cy = wmRect.top + wmRect.height / 2;
      const dx = clientX - cx;
      const dy = clientY - cy;
      const rad = (12 * Math.PI) / 180; // inverse of -12deg
      const localY = dx * Math.sin(rad) + dy * Math.cos(rad);
      const localYFromTop = localY + watermark.offsetHeight / 2;

      let matchedIdx = -1;
      for (let i = 0; i < cachedRows.length; i++) {
        const row = cachedRows[i];
        const top = row.offsetTop;
        const bottom = top + row.offsetHeight;
        if (localYFromTop >= top - 4 && localYFromTop <= bottom + 4) {
          matchedIdx = i;
          break;
        }
      }

      if (matchedIdx !== lastPausedIdx) {
        if (lastPausedIdx >= 0 && cachedRows[lastPausedIdx]) {
          cachedRows[lastPausedIdx].classList.remove("is-paused");
        }
        if (matchedIdx >= 0 && cachedRows[matchedIdx]) {
          cachedRows[matchedIdx].classList.add("is-paused");
        }
        lastPausedIdx = matchedIdx;
      }

      updateProximityLogoGlow(clientX, clientY, matchedIdx);
    }

    window.addEventListener("pointermove", (e) => {
      if (e.pointerType !== "mouse") return;
      const mvx = e.clientX - lastPointerX;
      const mvy = e.clientY - lastPointerY;
      pointerX = e.clientX;
      pointerY = e.clientY;
      lastMoveTime = performance.now();

      if (!pointerActive) {
        pointerActive = true;
      } else {
        pointerImpulseX += Math.max(-28, Math.min(28, mvx));
        pointerImpulseY += Math.max(-28, Math.min(28, mvy));
        spawnWake(pointerX, pointerY, mvx, mvy, false);
      }

      lastPointerX = pointerX;
      lastPointerY = pointerY;
      hoverDirty = true;
      ensureLoop();
    });

    document.addEventListener("pointerleave", () => {
      pointerActive = false;
      hoverDirty = false;
      cancelPendingMorph();
      if (lastPausedIdx >= 0 && cachedRows && cachedRows[lastPausedIdx]) {
        cachedRows[lastPausedIdx].classList.remove("is-paused");
        lastPausedIdx = -1;
      }
      clearLogoGlows();
    });

    // Start autonomous fluid roaming immediately on page load
    pickWanderTarget(performance.now());
    ensureLoop();
  }

  function fitHeroStackWidths() {
    const stack = document.getElementById("heroStack");
    const zh = document.getElementById("taglineZh");
    const en = document.getElementById("taglineEn");
    if (!stack || !zh || !en) return;

    const targetW = stack.clientWidth;
    if (targetW <= 0) return;

    const measureContentWidth = (el) => {
      const range = document.createRange();
      range.selectNodeContents(el);
      return range.getBoundingClientRect().width;
    };

    const fitLine = (lineEl, opticalTrailRatio, extraShiftPx = 0) => {
      const text = (lineEl.textContent || "").trim();
      const count = Array.from(text).length;
      if (count <= 1) return;

      lineEl.style.setProperty("--ls", "0px");
      lineEl.style.transform = "";
      const rawW = measureContentWidth(lineEl);
      const ls = Math.max(0, (targetW - rawW) / (count - 1));
      lineEl.style.setProperty("--ls", `${ls.toFixed(2)}px`);

      // Compensate trailing letter-spacing + end punctuation optical right-side whitespace
      // so the inked glyphs sit optically centered over the 3-button row
      const fontSize = parseFloat(getComputedStyle(lineEl).fontSize) || 18;
      const shiftX = (ls + fontSize * opticalTrailRatio) * 0.5 + extraShiftPx;
      lineEl.style.transform = `translateX(${shiftX.toFixed(2)}px)`;
    };

    // Heti + OpenType halt/chws compresses full-width 。; apply remaining optical balance
    fitLine(zh, 0.32, -7);
    fitLine(en, 0.14, 0);
  }

  initFineGrain();
  initHeroWatermark();
  initCursorAndWatermarkHover();
  renderAll();
  fitHeroStackWidths();
  if (document.fonts && document.fonts.ready) {
    document.fonts.ready.then(fitHeroStackWidths);
  }
  window.addEventListener("resize", fitHeroStackWidths);
})();

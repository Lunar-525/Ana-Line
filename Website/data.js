// ANA-LINE Website Content & Media Manifest
// 后期嵌入实机图片或视频：
// 1. 将文件放入 Website/assets/media/
// 2. 在对应 feature 的 media.src 填入路径（如 'assets/media/radio-01.png' 或 'assets/media/tv-01.mp4'）
// 3. 留空 src 时自动展示灰底 ANA-LINE Logo 占位框

window.ANALINE_I18N = {
  zh: {
    pageTitle: "ANA-LINE — 模拟影像与音频实验工具",
    navDownload: "下载",
    heroSubbrand: "为影像与声音创作者打造的模拟信号处理工具",
    heroDownload: "下载",
    heroInsider: "加入 Insider",
    engineSub: "驱动 ANA-LINE 地面模拟电视与无线电电视通道的核心仿真引擎，采用复数 I/Q 等效信号、4fsc 图像栅格与 384 kHz 伴音栅格。",
    pipeProp: "传播 · 天气 · 噪声",
    pipeRx: "调谐 · 中频 · 同步",
    pipeCable: "线缆 · CRT / HDR",
    dlMacTitle: "ANA-LINE 桌面端（全七种模式）",
    dlMacDesc: "包含 Radio、Terrestrial、Tape、Film、SSTV、JPEG、3GP 完整工作区，支持本地编译与预编译 Alpha 安装包。",
    dlMacBtn: "下载 v0.2.0-alpha.1",
    dlSourceBtn: "从源码构建",
    dlIosTitle: "ANA-LINE iOS 独立端",
    dlIosDesc: "内置地面模拟电视工作流，原生 AVFoundation 解码，支持 Full / Fast 双档流水线与 MOV 离线导出，无需 FFmpeg。",
    dlOpenTitle: "开源协议与生态",
    dlOpenDesc: "原创代码与文档以 GNU AGPLv3 开源，品牌标识与美术设计保留所有权利（Copyright © 2026 Selenic Luna）。另附 VST3/AU 无线电 DAW 插件与 C++20 跨平台多人联机服务端。",
    footerNote: "Copyright © 2026 Selenic Luna · 代码 GNU AGPLv3 · 美术与品牌保留所有权利",
    placeholderCaption: "MEDIA SLOT · 后期替换为实机截图 / 视频",
    slideHint: "左右滑动或点击箭头翻阅特性",
    channelHero: "总览",
    channelEngine: "引擎与下载",
    insiderEyebrow: "INSIDER PROGRAM · EARLY ACCESS",
    insiderTitle: "加入 ANA-LINE Insider | 001",
    insiderLead: "首批核心体验群现已开放。抢先体验最新构建、在真实影像与声音创作中测试极限表现，并直接向开发者反馈建议。作为首批 Insider，你的反馈将直接影响 ANA-LINE 未来的功能与设计方向。",
    insiderSpec1Label: "适用平台",
    insiderSpec1Val: "macOS 13+（Apple Silicon），包含 Radio、Terrestrial、Tape、Film、SSTV、JPEG、3GP 全部七种模式。",
    insiderSpec2Label: "加入流程",
    insiderSpec2Val: "填写 1–2 分钟简短申请问卷，提交后页面将自动展示 Insider | 001 QQ 群号与加群验证口令。",
    insiderSpec3Label: "测试须知",
    insiderSpec3Val: "Alpha 阶段持续迭代；预编译版首次打开需执行 xattr 解除隔离，视频与 3GP 功能需本机安装 FFmpeg。",
    insiderApplyBtn: "前往填写申请问卷",
    insiderQrLabel: "手机扫码填写问卷",
    insiderQrSub: "SCAN TO APPLY · ~2 MIN"
  },
  en: {
    pageTitle: "ANA-LINE — Analog Imaging & Audio Laboratory",
    navDownload: "Download",
    heroSubbrand: "Analog Signal Tools for Visual & Audio Creators",
    heroDownload: "Download",
    heroInsider: "Join Insider",
    engineSub: "Core simulation engine powering ANA-LINE Terrestrial TV and in-scene Radio TV channels, built on complex I/Q baseband, 4fsc video grids, and 384 kHz audio grids.",
    pipeProp: "Propagation · Weather",
    pipeRx: "Tuner · IF · Sync",
    pipeCable: "Cable · CRT / HDR",
    dlMacTitle: "ANA-LINE Desktop (All 7 Modes)",
    dlMacDesc: "Complete macOS suite covering Radio, Terrestrial TV, Tape, Film, SSTV, JPEG, and 3GP. Available as prebuilt Alpha or from source.",
    dlMacBtn: "Download v0.2.0-alpha.1",
    dlSourceBtn: "Build from Source",
    dlIosTitle: "ANA-LINE for iOS",
    dlIosDesc: "Standalone iPhone & iPad app for Terrestrial TV with native AVFoundation decoding, Full / Fast pipelines, and offline MOV export without FFmpeg.",
    dlOpenTitle: "Open Source & Ecosystem",
    dlOpenDesc: "Original code and docs are licensed under GNU AGPLv3; brand marks and artwork are All Rights Reserved (Copyright © 2026 Selenic Luna). Includes VST3/AU Radio DAW plugins and a cross-platform C++20 multiplayer server.",
    footerNote: "Copyright © 2026 Selenic Luna · Code: GNU AGPLv3 · Artwork & Brand: All Rights Reserved",
    placeholderCaption: "MEDIA SLOT · REPLACE WITH CAPTURE / VIDEO",
    slideHint: "Swipe or use arrows to browse features",
    channelHero: "Overview",
    channelEngine: "Engine & Download",
    insiderEyebrow: "INSIDER PROGRAM · EARLY ACCESS",
    insiderTitle: "Join ANA-LINE Insider | 001",
    insiderLead: "Our first early-access cohort is open. Test upcoming builds in real visual & audio workflows and share direct feedback with the developer. As part of our first Insider cohort, your feedback will directly shape ANA-LINE's future features and design direction.",
    insiderSpec1Label: "Platform",
    insiderSpec1Val: "macOS 13+ (Apple Silicon), covering all 7 modes: Radio, Terrestrial, Tape, Film, SSTV, JPEG, and 3GP.",
    insiderSpec2Label: "How to Join",
    insiderSpec2Val: "Complete a short 1–2 minute questionnaire to receive the Insider | 001 QQ group number and entry pass immediately on submission.",
    insiderSpec3Label: "Alpha Notes",
    insiderSpec3Val: "Builds evolve rapidly; prebuilt apps require xattr quarantine removal on first launch, and video / 3GP modes require local FFmpeg.",
    insiderApplyBtn: "Open Application Form",
    insiderQrLabel: "Scan with Phone to Apply",
    insiderQrSub: "SCAN TO APPLY · ~2 MIN"
  }
};

window.ANALINE_MODULES = [
  {
    id: "radio",
    index: "01",
    code: "RADIO",
    logo: "assets/logos/ana-line-radio.svg",
    accent: "#b8a1f2",
    name: { zh: "共享无线电环境", en: "Shared Radio Environment" },
    subtitle: {
      zh: "多发射机、多接收机、干扰源与地面电视共存的实时物理频谱空间",
      en: "Real-time shared RF space with multi-TX/RX, jammers, and live terrestrial TV"
    },
    features: [
      {
        id: "radio-01",
        kicker: { zh: "实时 I/Q 收发 · 射频干扰", en: "LIVE I/Q TX/RX · RF JAMMING" },
        title: {
          zh: "实时复数 I/Q 调制解调与射频干扰",
          en: "Real-Time Complex I/Q Modulation & Jamming"
        },
        subtitle: {
          zh: "完整端支持 16 TX / 4 RX / 8 干扰源 + 2 组场景内地面电视同空间交互",
          en: "Full suite scales to 16 TX / 4 RX / 8 jammers + 2 live in-scene TV links"
        },
        desc: {
          zh: "在左侧体验真实复数 I/Q 基带的 FM / AM 调制解调、RX 失谐与扫频脉冲干扰压制。所有发射机、接收机、干扰源与地面电视在同一物理频谱中实时混频，任意 RX 均可直接解调电视伴音。",
          en: "Experience real complex I/Q FM/AM modulation, RX detuning, and sweep-radar jamming on the left. All transmitters, receivers, jammers, and TV links interact live in one shared physical spectrum."
        },
        specs: [
          { label: { zh: "并发节点", en: "Nodes" }, value: { zh: "16 TX · 4 RX · 8 JAM", en: "16 TX · 4 RX · 8 JAM" } },
          { label: { zh: "调制制式", en: "Modulation" }, value: { zh: "30+ 模拟与数字（FM/AM/FT8/LoRa）", en: "30+ Analog & Digital Modes" } },
          { label: { zh: "射频干扰", en: "Jammers" }, value: { zh: "17 种类型 · 扫频 / 脉冲雷达 / 电弧", en: "17 Types · Sweep / Radar / Arc" } },
          { label: { zh: "场景电视", en: "In-Scene TV" }, value: { zh: "2× PAL-D/K & NTSC-M + WAV 录制", en: "2× PAL/NTSC TV + WAV Rec" } }
        ],
        media: { src: "", slot: "assets/media/radio-01.png" }
      },
      {
        id: "radio-02",
        kicker: { zh: "2D 天线方向图 · 天气与天电", en: "2D ANTENNA PATTERN · WEATHER" },
        title: {
          zh: "2D 天线方向图与降雨雷暴传播",
          en: "2D Antenna Polar Pattern & Weather Propagation"
        },
        subtitle: {
          zh: "完整端覆盖 30+ 模拟与数字调制、17 种干扰源与 30 种专业天线模型",
          en: "Full suite covers 30+ analog & digital modes, 17 jammers & 30 antenna models"
        },
        desc: {
          zh: "旋转左侧 2D 雷达对比全向、偶极零陷与八木高定向主瓣，并切换降雨衰减与雷暴天电脉冲。完整版内置 30 种天线（含方位/仰角与线圆极化失配），将指向与天气变化直接映射到真实接收信噪比。",
          en: "Rotate the 2D polar plot to compare omni, dipole nulls, and Yagi directivity under rain fade and lightning QRN bursts. Full desktop adds 30 antenna models with elevation and polarization loss."
        },
        specs: [
          { label: { zh: "天线模型", en: "Antennas" }, value: { zh: "30 种（全向 / 偶极 / 八木 / 抛物面）", en: "30 Types (Omni / Dipole / Yagi / Dish)" } },
          { label: { zh: "空间指向", en: "Directivity" }, value: { zh: "方位角 / 仰角 / 线圆极化失配", en: "Azimuth / Elevation / Polarization" } },
          { label: { zh: "天气传播", en: "Weather" }, value: { zh: "降雨衰减 / 散射起伏 / 雷暴脉冲", en: "Rain Fade / Scatter / Storm QRN" } },
          { label: { zh: "信号建模", en: "RF Model" }, value: { zh: "复数 I/Q 门限与真实信噪比", en: "Complex I/Q Threshold & SNR" } }
        ],
        media: { src: "", slot: "assets/media/radio-02.png" }
      },
      {
        id: "radio-03",
        kicker: { zh: "1.8–3000 MHz · 地形绕射与全景", en: "1.8–3000 MHz · TERRAIN & WEBSDR" },
        title: {
          zh: "1.8–3000 MHz 山体绕射与频段特性",
          en: "1.8–3000 MHz Mountain Diffraction & Band Physics"
        },
        subtitle: {
          zh: "完整端配备连续对数宽带全景、自由探针与全球真实 WebSDR 桥接",
          en: "Full suite adds a continuous log-scale wideband waterfall, probe & WebSDR bridge"
        },
        desc: {
          zh: "上下拖动左侧山峰并从 1.8 MHz 扫到 3000 MHz，直观听出 HF 短波绕射/天波与 UHF/SHF 视距遮蔽的物理分界。完整版支持在宽带瀑布图上自由探针监听，并接入全球实时 WebSDR 射频流。",
          en: "Drag the mountain peak and sweep 1.8–3000 MHz to hear HF diffraction and skywave versus SHF line-of-sight blocking. Full desktop pairs this with a wideband waterfall, free probe, and live WebSDR feeds."
        },
        specs: [
          { label: { zh: "频率覆盖", en: "Coverage" }, value: { zh: "1.8 – 3000 MHz（HF 至 SHF）", en: "1.8 – 3000 MHz (HF to SHF)" } },
          { label: { zh: "地形绕射", en: "Diffraction" }, value: { zh: "1D / 2D 山体与菲涅耳区刀刃绕射", en: "1D / 2D Fresnel Knife-Edge" } },
          { label: { zh: "波段特性", en: "Band Physics" }, value: { zh: "HF 天波 QSB 衰落 vs 微波视距遮蔽", en: "HF Skywave QSB vs SHF LOS" } },
          { label: { zh: "外设桥接", en: "Live Bridge" }, value: { zh: "全球 WebSDR 实时射频环境接入", en: "Live Global WebSDR Streams" } }
        ],
        media: { src: "", slot: "assets/media/radio-03.png" }
      },
      {
        id: "radio-04",
        kicker: { zh: "DAW 插件 · 多人联机", en: "VST3/AU PLUGINS · MULTIPLAYER" },
        title: {
          zh: "VST3 / AU 宿主桥接与跨平台 C++20 多人联机房间",
          en: "VST3 / AU DAW Bridge & C++20 Multiplayer Radio Rooms"
        },
        desc: {
          zh: "通过无锁共享内存将任意 DAW 音轨接入 TX 1–16 / RX 1–4，75+ 射频与天线参数可画自动化曲线；另配零依赖 C++20 无头服务端，支持多人连入同一虚拟频谱实时通联。",
          en: "Route DAW tracks into TX 1–16 and RX 1–4 via lock-free shared memory with 75+ automatable RF parameters, or host cross-platform C++20 multiplayer rooms with frequency-AOI audio streaming."
        },
        specs: [
          { label: { zh: "插件格式", en: "Plugins" }, value: { zh: "VST3 & AU (TX / RX)", en: "VST3 & AU (TX / RX)" } },
          { label: { zh: "可自动化参数", en: "Automation" }, value: { zh: "75+ TX / 74+ RX 参数", en: "75+ TX / 74+ RX Params" } },
          { label: { zh: "联机服务端", en: "Server" }, value: { zh: "C++20 零依赖 HTTP + WS", en: "Zero-Dep C++20 HTTP + WS" } },
          { label: { zh: "实时音频帧", en: "Audio Frame" }, value: { zh: "40B ALMP · 频段 AOI 过滤", en: "40B ALMP · Band AOI Filter" } }
        ],
        media: { src: "assets/media/radio-04.jpg", slot: "assets/media/radio-04.jpg" }
      }
    ]
  },
  {
    id: "terrestrial",
    index: "02",
    code: "TERRESTRIAL",
    logo: "assets/logos/ana-line-tv.svg",
    accent: "#ead477",
    name: { zh: "地面模拟电视", en: "Terrestrial Analog TV" },
    subtitle: {
      zh: "AsyncAlter 物理广播链路：从编码发射、多径雷电、线缆仿真到 HDR CRT 显示",
      en: "AsyncAlter broadcast chain: RF transmission, multipath weather, cables & HDR CRT"
    },
    features: [
      {
        id: "tv-01",
        kicker: { zh: "双制式核心 · ASYNCALTER", en: "DUAL STANDARD · ASYNCALTER" },
        title: {
          zh: "PAL-D/K 与 NTSC-M 完整广播链路",
          en: "Full PAL-D/K & NTSC-M Broadcast Signal Chain"
        },
        desc: {
          zh: "画面经 CVBS 编码、负极性 VSB 调制与 FM 伴音复用同一 RF 信道；可调节微分增益/相位、色同步漂移、群延迟与功放压缩，失锁时呈现真实的自由行场滚动与色彩失步。",
          en: "Video encodes to CVBS, negative-polarity VSB, and FM sound sharing one RF channel. Dial differential gain/phase, burst drift, group delay, and PA compression with authentic free-running sync loss."
        },
        specs: [
          { label: { zh: "PAL-D/K", en: "PAL-D/K" }, value: { zh: "625/50 · 8 MHz / +6.5 MHz", en: "625/50 · 8 MHz / +6.5 MHz" } },
          { label: { zh: "NTSC-M", en: "NTSC-M" }, value: { zh: "525/59.94 · 6 MHz / +4.5 MHz", en: "525/59.94 · 6 MHz / +4.5 MHz" } },
          { label: { zh: "离线输出", en: "Offline Export" }, value: { zh: "无损 PNG MOV + PCM 伴音", en: "Lossless PNG MOV + PCM" } },
          { label: { zh: "会话文件", en: "Sessions" }, value: { zh: ".analine 会话保存与恢复", en: ".analine Project Sessions" } }
        ],
        media: {
          type: "compare",
          leftSrc: "assets/media/terrestrial-01-a.jpg",
          rightSrc: "assets/media/terrestrial-01-b.jpg",
          leftLabel: { zh: "A · NTSC-M", en: "A · NTSC-M" },
          rightLabel: { zh: "B · PAL-D/K", en: "B · PAL-D/K" },
          slot: "assets/media/terrestrial-01.png"
        }
      },
      {
        id: "tv-02",
        kicker: { zh: "交互传播 · 天气与雷电", en: "PROPAGATION · WEATHER" },
        title: {
          zh: "拖拽式地形多径、恶劣天气与雷电 RF 脉冲",
          en: "Interactive Terrain Multipath, Weather & Lightning Pulses"
        },
        desc: {
          zh: "在交互场景中直接拖拽天线、山体与反射面，实时观察多径重影与场强衰减；叠加雨、雪、雾、电离层远台干扰与雷电脉冲，画面撕裂与伴音爆裂同步发生。",
          en: "Drag antennas, hills, and reflectors directly in the scene to watch ghosting and path loss shift live. Layer rain, snow, fog, sporadic-E DX interference, and RF lightning bursts across video and audio."
        },
        specs: [
          { label: { zh: "场景交互", en: "Scene Control" }, value: { zh: "天线 / 地形 / 反射面拖拽", en: "Drag Antenna / Hill / Echo" } },
          { label: { zh: "天气系统", en: "Weather" }, value: { zh: "雨 / 雪 / 雾 / 雷电脉冲", en: "Rain / Snow / Fog / Lightning" } },
          { label: { zh: "同频干扰", en: "DX Co-Channel" }, value: { zh: "电离层远台与杂波注入", en: "Ionospheric DX & Noise" } },
          { label: { zh: "音画联动", en: "Coupled RF" }, value: { zh: "图像与伴音共用频道损伤", en: "Shared Video & Audio RF" } }
        ],
        media: { src: "assets/media/terrestrial-02.jpg", slot: "assets/media/terrestrial-02.jpg" }
      },
      {
        id: "tv-03",
        kicker: { zh: "接收机架 · METAL 线缆", en: "RECEIVER RACK · GPU CABLES" },
        title: {
          zh: "接收机仪表、I/Q 瀑布图与 Metal GPU 线缆仿真",
          en: "Receiver Telemetry, I/Q Waterfall & Metal GPU Cable Sim"
        },
        desc: {
          zh: "提供调谐、中频带宽、AGC、AFT 与独立 H/V/Color Sync 指示灯；解码后可经 AV/BNC、S-Video 或 YPbPr 线缆，单独拔插某根色差接头或靠近电源线、微波炉与变压器制造滚条干扰。",
          en: "Tune IF bandwidth, AGC, AFT, and watch H/V/Color Sync lamps with a 10s I/Q waterfall. Route output through Metal-accelerated CVBS, S-Video, or YPbPr cables with loose plugs and mains/microwave hum."
        },
        specs: [
          { label: { zh: "线缆类型", en: "Cable Types" }, value: { zh: "AV/BNC · S-Video · YPbPr", en: "AV/BNC · S-Video · YPbPr" } },
          { label: { zh: "物理接触", en: "Connectors" }, value: { zh: "逐根阻抗 / 松紧 / 拔插", en: "Per-Pin Impedance & Unplug" } },
          { label: { zh: "外部干扰", en: "EMI Sources" }, value: { zh: "电源线 / 微波炉 / 变压器", en: "Mains / Microwave / Ground" } },
          { label: { zh: "后端加速", en: "Acceleration" }, value: { zh: "Metal GPU / CPU 一键切换", en: "Metal GPU / CPU Switch" } }
        ],
        media: { src: "", slot: "assets/media/terrestrial-03.png" }
      },
      {
        id: "tv-04",
        kicker: { zh: "CRT 显示 · PVM OSD", en: "CRT DISPLAY · PVM OSD" },
        title: {
          zh: "7 种荧光点阵、HDR 发光、PVM 面板与 Clean Feed",
          en: "7 Phosphor Masks, HDR Glow, PVM OSD & Clean Feed"
        },
        desc: {
          zh: "Metal 线性光绘制 7 种荧光点排列与扫描线，利用 XDR 余量模拟真实荧光粉发光；竖向 PVM 控制条驱动经 CRT 渲染的绿色 OSD，可选实时摄像头玻璃反射与纯净节目输出窗。",
          en: "Linear-light Metal shader renders 7 phosphor masks with EDR/XDR phosphor peaks. Navigate a CRT-rendered green OSD via the vertical PVM bezel, add live webcam glass reflection, or open Clean Feed."
        },
        specs: [
          { label: { zh: "荧光点阵", en: "Masks" }, value: { zh: "荫栅 / 荫罩 / 槽孔等 7 种", en: "7 Types incl. Grille & Slot" } },
          { label: { zh: "亮度渲染", en: "HDR Glow" }, value: { zh: "线性光 EDR 荧光粉峰值", en: "Linear EDR Phosphor Peak" } },
          { label: { zh: "玻璃反射", en: "Glass" }, value: { zh: "曲率 / 辉光 / 摄像头反射", en: "Curve / Bloom / Cam Reflect" } },
          { label: { zh: "纯净输出", en: "Clean Feed" }, value: { zh: "独立无 OSD 节目窗口", en: "Dedicated Clean Window" } }
        ],
        media: { src: "", slot: "assets/media/terrestrial-04.png" }
      }
    ]
  },
  {
    id: "tape",
    index: "03",
    code: "TAPE",
    logo: "assets/logos/ana-line-tape.svg",
    accent: "#82a8f5",
    name: { zh: "磁带音频", en: "Cassette Tape Deck" },
    subtitle: {
      zh: "36 种实测标定经典磁带配方、4× 过采样磁滞建模与纯矢量 AIWA FF8 实体面板",
      en: "36 measured vintage tape formulations, 4× oversampled hysteresis & vector FF8 deck"
    },
    features: [
      {
        id: "tape-01",
        kicker: { zh: "原生矢量面板 · AIWA FF8", en: "VECTOR FRONT PANEL · FF8" },
        title: {
          zh: "无贴图纯代码绘制的 AIWA FF8 风格走带面板",
          en: "100% Native Vector AIWA FF8-Inspired Cassette Deck"
        },
        desc: {
          zh: "不使用任何照片皮肤，拉丝铝饰面、烟熏玻璃仓、20× 快进/快退走带键、可清零时间计数器与双声道峰值表全部由矢量代码实时绘制，任意分辨率下保持锐利。",
          en: "Built purely in scalable vector code with zero bitmap skins: brushed aluminum fascia, smoked glass bay, 20× REW/FFWD transport keys, resettable counter, and live dual-channel peak meters."
        },
        specs: [
          { label: { zh: "外观参考", en: "Deck Style" }, value: { zh: "AIWA FF8 拉丝铝 + 烟熏玻璃", en: "AIWA FF8 Brushed Aluminum" } },
          { label: { zh: "走带控制", en: "Transport" }, value: { zh: "PLAY / STOP / PAUSE / 20×", en: "PLAY / STOP / PAUSE / 20×" } },
          { label: { zh: "仪表显示", en: "Metering" }, value: { zh: "双声道实时峰值表", en: "Dual-Channel Peak Meter" } },
          { label: { zh: "对照监听", en: "Monitoring" }, value: { zh: "SOURCE 原声一键切换", en: "Instant SOURCE A/B Toggle" } }
        ],
        media: { src: "", slot: "assets/media/tape-01.png" }
      },
      {
        id: "tape-02",
        kicker: { zh: "实测磁带库 · 36 种配方", en: "MEASURED LIBRARY · 36 TAPES" },
        title: {
          zh: "收录 1970–2012 年 36 款经典卡带配方",
          en: "36 Classic Cassette Formulations (1970–2012)"
        },
        desc: {
          zh: "基于 Audiochrome 实测数据标定，横跨 Sony CHF 60 / HF / BHF / HF-ES、TDK D / A / FE、Maxell UL / LN / UR 与 Agfa Ferrocolor 等 36 种带型，独立映射灵敏度、THD、底噪与 MOL/SOL。",
          en: "Calibrated from Audiochrome measurements across Sony CHF/HF/HF-ES, TDK D/A/FE, Maxell UL/LN/UR, and Agfa Ferrocolor—each mapping sensitivity, THD, noise floor, and MOL/SOL."
        },
        specs: [
          { label: { zh: "配方数量", en: "Formulations" }, value: { zh: "36 款经典铁氧盘带", en: "36 Classic Type-I Tapes" } },
          { label: { zh: "涵盖品牌", en: "Brands" }, value: { zh: "Sony · TDK · Maxell · Agfa", en: "Sony · TDK · Maxell · Agfa" } },
          { label: { zh: "时间跨度", en: "Era" }, value: { zh: "1970 – 2012 年代演变", en: "1970 – 2012 Generations" } },
          { label: { zh: "参考基准", en: "Reference" }, value: { zh: "Sony CHF 60 (1978)", en: "Sony CHF 60 (1978)" } }
        ],
        media: { src: "", slot: "assets/media/tape-02.png" }
      },
      {
        id: "tape-03",
        kicker: { zh: "CHOW 磁滞 · 物理劣化", en: "HYSTERESIS DSP · WEAR" },
        title: {
          zh: "4× 过采样立体声磁滞与磁头/磁带健康度模拟",
          en: "4× Oversampled Stereo Hysteresis & Head/Tape Wear"
        },
        desc: {
          zh: "C++ 衍生 CHOW 磁滞核心保留真实立体声；可独立推动 L/R 录音电平至饱和，并分别降低磁头健康度（高频与电平衰减）与磁带健康度（嘶声、闷糊与电平波动）。",
          en: "C++ CHOW-derived hysteresis runs at 4× oversampling in true stereo. Push independent L/R input drive into saturation and degrade head health (treble loss) or tape health (hiss & flutter)."
        },
        specs: [
          { label: { zh: "DSP 核心", en: "DSP Core" }, value: { zh: "C++ CHOW 磁滞 · 4× 过采样", en: "C++ CHOW · 4× Oversample" } },
          { label: { zh: "增益控制", en: "Gain" }, value: { zh: "独立 L/R 输入 + 输出增益", en: "Dual L/R Input + Output dB" } },
          { label: { zh: "磁头健康度", en: "Head Health" }, value: { zh: "高频衰减与电平损失", en: "Treble & Level Roll-off" } },
          { label: { zh: "磁带健康度", en: "Tape Health" }, value: { zh: "底噪嘶声与响度波动", en: "Hiss, Dullness & Dropouts" } }
        ],
        media: { src: "", slot: "assets/media/tape-03.png" }
      }
    ]
  },
  {
    id: "film",
    index: "04",
    code: "FILM",
    logo: "assets/logos/ana-line-film.svg",
    accent: "#efaa71",
    name: { zh: "虚拟暗房", en: "Virtual Film Darkroom" },
    subtitle: {
      zh: "非一键滤镜：从曝光、显影、定影到烘干扫描的七阶段银盐化学流程",
      en: "Not a one-click filter: 7-stage silver-halide darkroom from exposure to scan"
    },
    features: [
      {
        id: "film-01",
        kicker: { zh: "七阶段工艺 · 状态延续", en: "7-STAGE PROCESS · STATEFUL" },
        title: {
          zh: "曝光 → 显影 → 停显 → 定影 → 水洗 → 干燥 → 扫描",
          en: "Exposure → Develop → Stop → Fix → Wash → Dry → Scan"
        },
        desc: {
          zh: "使用乳剂反应与扩散模型逐阶段推进，前一步留下的银盐与药液残留会持续影响后续成像。支持随时暂停、手动步进、当前阶段回退、时间撤销及关闭自动续传。",
          en: "A stateful emulsion diffusion model carries chemical residue and silver density from stage to stage. Pause anytime, step manually, rewind the current stage, or resume automatically after restart."
        },
        specs: [
          { label: { zh: "完整阶段", en: "Stages" }, value: { zh: "7 阶段不可跳步状态机", en: "7 Stateful Darkroom Stages" } },
          { label: { zh: "时间控制", en: "Time Control" }, value: { zh: "暂停 / 步进 / 阶段回退", en: "Pause / Step / Stage Rewind" } },
          { label: { zh: "自动存档", en: "Auto-Save" }, value: { zh: "重启以暂停态恢复暗房", en: "Resume Paused on Reopen" } },
          { label: { zh: "输出质量", en: "Export" }, value: { zh: "原图全分辨率 PNG 导出", en: "Full-Resolution PNG Export" } }
        ],
        media: { src: "", slot: "assets/media/film-01.png" }
      },
      {
        id: "film-02",
        kicker: { zh: "交互设备 · 乳剂截面", en: "EQUIPMENT · EMULSION PROBE" },
        title: {
          zh: "可拖拽暗房设备场景与中灰乳剂截面探针",
          en: "Interactive Darkroom Apparatus & Emulsion Cross-Section"
        },
        desc: {
          zh: "在暗房视图中直接上下拖动光源色温、曝光 EV、漏光、温控、药液浓度、搅动、水洗进水阀与烘干风机/灰尘，下方实时绘制药液波动与表层/深层金属银、卤化银、残留和水膜读数。",
          en: "Drag apparatus handles for Kelvin, EV, light leaks, temp, agitation, wash flow, airflow, and dust while watching live tray waves and cross-section readouts for silver, halide, residue, and water film."
        },
        specs: [
          { label: { zh: "曝光控制", en: "Exposure" }, value: { zh: "2000–12000 K · ±6 EV · 漏光", en: "2000–12000 K · ±6 EV · Leak" } },
          { label: { zh: "药液控制", en: "Chemistry" }, value: { zh: "10–45°C · 浓度 / 新鲜度 / 搅动", en: "10–45°C · Strength / Agitation" } },
          { label: { zh: "干燥环境", en: "Drying" }, value: { zh: "湿度 / 气流 / 矿物质 / 灰尘", en: "Humidity / Airflow / Dust" } },
          { label: { zh: "实时探针", en: "Live Probe" }, value: { zh: "银 / 卤化银 / 残留 / 水膜", en: "Silver / Halide / Residue / Water" } }
        ],
        media: { src: "", slot: "assets/media/film-02.png" }
      },
      {
        id: "film-03",
        kicker: { zh: "经典显影液 · 553 LUT", en: "DEVELOPERS · 553 LUTS" },
        title: {
          zh: "四大经典显影液配方与 553 个胶片 LUT 扫描库",
          en: "4 Classic Developers & 553-Preset Film LUT Scanner"
        },
        desc: {
          zh: "内置 ID-11、PERCEPTOL、MICROPHEN、DD-X 四种显影液特性；扫描阶段接入 4 个资源库共 553 个 CUBE / Hald LUT 与 ICC 色彩空间转换，按需下载并校验 Git blob SHA。",
          en: "Choose ID-11, PERCEPTOL, MICROPHEN, or DD-X chemistry, then scan negatives with 553 CUBE/Hald LUT presets across 4 curated libraries with ICC color management and SHA-verified on-demand fetch."
        },
        specs: [
          { label: { zh: "显影液", en: "Developers" }, value: { zh: "ID-11 / PERCEPTOL / MICROPHEN / DD-X", en: "ID-11 / PERCEPTOL / MICROPHEN / DD-X" } },
          { label: { zh: "LUT 预设", en: "LUT Catalog" }, value: { zh: "4 个资源库 · 553 个预设", en: "4 Libraries · 553 Presets" } },
          { label: { zh: "格式支持", en: "Formats" }, value: { zh: "CUBE · Hald CLUT · ICC", en: "CUBE · Hald CLUT · ICC" } },
          { label: { zh: "底片扫描", en: "Scan Stage" }, value: { zh: "扫描曝光 / 反差 / 颗粒渲染", en: "Scan EV / Contrast / Grain" } }
        ],
        media: { src: "", slot: "assets/media/film-03.png" }
      }
    ]
  },
  {
    id: "sstv",
    index: "05",
    code: "SSTV",
    logo: "assets/logos/ana-line-sstv.svg",
    accent: "#8ddcdb",
    name: { zh: "慢扫描电视", en: "Slow-Scan Television" },
    subtitle: {
      zh: "四大业余无线电图像制式、时变信道损伤与麦克风实时声学干扰",
      en: "4 amateur radio image modes, time-varying channels & live mic acoustic injection"
    },
    features: [
      {
        id: "sstv-01",
        kicker: { zh: "四大经典制式 · 连续相位", en: "4 MODES · CONTINUOUS PHASE" },
        title: {
          zh: "Robot36 / Martin M1 / Scottie S1 / PD120 逐行传输",
          en: "Robot36, Martin M1, Scottie S1 & PD120 Line-by-Line"
        },
        desc: {
          zh: "将图片编码为 12 kHz 连续相位音频并附带 VIS 报头，严格保留各模式的扫描分辨率、时序与色彩结构；支持 1× 原速监听嘟嘟声，或 4× / 16× 倍速观察逐行重建。",
          en: "Encodes images into 12 kHz continuous-phase audio with VIS headers, faithfully preserving each mode's dimensions, timing, and color order. Watch at 1× with live TX audio or accelerate 4× / 16×."
        },
        specs: [
          { label: { zh: "支持制式", en: "Modes" }, value: { zh: "Robot36 / Martin / Scottie / PD120", en: "Robot36 / Martin / Scottie / PD120" } },
          { label: { zh: "采样基准", en: "Audio Rate" }, value: { zh: "12 kHz 连续相位 + VIS 报头", en: "12 kHz Continuous + VIS" } },
          { label: { zh: "播放倍率", en: "Speed" }, value: { zh: "1× / 4× / 16× 或瞬间预览", en: "1× / 4× / 16× or Instant" } },
          { label: { zh: "实时监听", en: "TX Monitor" }, value: { zh: "1× 原速实时播放 SSTV 音频", en: "Live 1× TX Audio Monitor" } }
        ],
        media: { src: "", slot: "assets/media/sstv-01.png" }
      },
      {
        id: "sstv-02",
        kicker: { zh: "时变信道 · 实时拧参数", en: "TIME-VARYING CHANNEL" },
        title: {
          zh: "传输中途动态改参数：时钟斜切、漂移与单音干扰",
          en: "Live Mid-Scan Impairments: Clock Slant, Drift & Tones"
        },
        desc: {
          zh: "支持在逐行扫描过程中实时调节噪声、频偏、频率漂移、±3000 ppm 时钟误差（画面真实斜切）、丢包与单音干扰，参数变动只作用于接下来的扫描行。",
          en: "Tweak noise, frequency offset, drift, ±3000 ppm clock error (authentic image slant), dropout, and tone interference mid-transmission—changes affect only subsequent scan lines."
        },
        specs: [
          { label: { zh: "时钟误差", en: "Clock Error" }, value: { zh: "±3000 ppm（真实画面倾斜）", en: "±3000 ppm (Real Slant)" } },
          { label: { zh: "频率漂移", en: "Freq Drift" }, value: { zh: "±400 Hz 频偏与时变漂移", en: "±400 Hz Offset & Drift" } },
          { label: { zh: "单音干扰", en: "Tone Jam" }, value: { zh: "1000 – 2800 Hz 可调干扰音", en: "1000 – 2800 Hz Tone" } },
          { label: { zh: "快捷预设", en: "Presets" }, value: { zh: "弱信号 / 漂移一键套用", en: "Weak Signal / Drift Presets" } }
        ],
        media: { src: "", slot: "assets/media/sstv-02.png" }
      },
      {
        id: "sstv-03",
        kicker: { zh: "MIC → CHANNEL · 声画直连", en: "MIC → CHANNEL · LIVE INPUT" },
        title: {
          zh: "把你的麦克风声音直接“吼”进正在扫描的画面",
          en: "Inject Live Microphone Sound Directly into the Scan"
        },
        desc: {
          zh: "开启麦克风噪声注入后，在收发过程中对着麦克风说话、拍手或播放声音，声波会按可调增益直接混入 SSTV 音频信道，在对应扫描行上炸出即时的视觉条纹与噪点。",
          en: "Enable MIC → Channel during TX/RX and speak, clap, or play audio into your microphone—with adjustable mic gain, ambient sound feeds straight into the baseband and paints real-time glitches onto the scan."
        },
        specs: [
          { label: { zh: "输入链路", en: "Signal Path" }, value: { zh: "麦克风 → 实时音频信道", en: "Mic → Live Audio Channel" } },
          { label: { zh: "增益调节", en: "Mic Gain" }, value: { zh: "0 – 20× 实时电平指示", en: "0 – 20× with Live Meter" } },
          { label: { zh: "实时接收", en: "Acoustic RX" }, value: { zh: "支持麦克风接收外部 SSTV", en: "Decode External SSTV Audio" } },
          { label: { zh: "中断保留", en: "Partial Keep" }, value: { zh: "随时停止并保留已接收行", en: "Stop Anytime & Keep Rows" } }
        ],
        media: { src: "", slot: "assets/media/sstv-03.png" }
      }
    ]
  },
  {
    id: "jpeg",
    index: "06",
    code: "JPEG",
    logo: "assets/logos/ana-line-jpeg.svg",
    accent: "#7eeb66",
    name: { zh: "JPEG 电子包浆", en: "JPEG Generational Decay" },
    subtitle: {
      zh: "1–12 手真实逐代重编码、旧安卓绿偏（JPEGreen）与 2000s 蓝白论坛界面",
      en: "1–12 real re-encoding generations, Old Android green drift & 2000s forum UI"
    },
    features: [
      {
        id: "jpeg-01",
        kicker: { zh: "1–12 手逐代转存", en: "1–12 GENERATIONS" },
        title: {
          zh: "真实解码上一手像素，逐代累积缩图与 DCT 伪影",
          en: "True Decode-Resize-Reencode Accumulation Across 12 Hands"
        },
        desc: {
          zh: "支持打开图片或 ⌘V 粘贴，内置「聊天小图」「论坛转载」「老安卓相册」预设；每一手真实读取上一手解码像素再重压，可拖动分隔线实时对照原图与任意代副本。",
          en: "Open or paste (⌘V) any image with Chat Attachment, Forum Repost, or Old Android presets. Each generation decodes the previous copy and re-encodes it, with a live split-line comparison against the original."
        },
        specs: [
          { label: { zh: "迭代深度", en: "Generations" }, value: { zh: "第 1 手 – 第 12 手任选", en: "Generation 1 through 12" } },
          { label: { zh: "场景预设", en: "Presets" }, value: { zh: "聊天小图 / 论坛转载 / 老安卓", en: "Chat / Forum / Old Android" } },
          { label: { zh: "工作分辨率", en: "Working Size" }, value: { zh: "自动按 EXIF 校正 · 最长边 1400px", en: "EXIF-Aware · Up to 1400px" } },
          { label: { zh: "实时反馈", en: "Telemetry" }, value: { zh: "显示每手实际像素与体积", en: "Live Dimensions & File Size" } }
        ],
        media: { src: "", slot: "assets/media/jpeg-01.png" }
      },
      {
        id: "jpeg-02",
        kicker: { zh: "JPEGREEN · 自定义水印", en: "JPEGREEN · WATERMARKS" },
        title: {
          zh: "旧安卓色度取整绿偏与逐代变糊水印叠加",
          en: "Old Android Chroma Green Drift & Compounding Watermarks"
        },
        desc: {
          zh: "设「保留边长」为 100% 即可纯粹观察反复编码与旧安卓色度取整误差带来的画面逐渐发绿（参考 patina 与 JPEGreen），并可叠加逐代模糊的自定义文字水印，直接导出所选代 JPEG。",
          en: "Keep 100% scale to isolate pure re-compression and Old Android chroma rounding green drift (inspired by patina & JPEGreen), stack custom watermarks that blur each pass, and export the exact generation."
        },
        specs: [
          { label: { zh: "色偏模型", en: "Color Drift" }, value: { zh: "旧安卓色度取整绿偏开关", en: "Old Android Chroma Green" } },
          { label: { zh: "缩图控制", en: "Rescaling" }, value: { zh: "可单独关闭缩图观察纯压缩", en: "100% Scale Pure-Codec Mode" } },
          { label: { zh: "水印系统", en: "Watermark" }, value: { zh: "自定义水印随代数自然糊化", en: "Custom Per-Gen Watermark" } },
          { label: { zh: "导出格式", en: "Export" }, value: { zh: "直接写入选中代的真实 JPEG", en: "Direct Selected-Gen JPEG" } }
        ],
        media: { src: "", slot: "assets/media/jpeg-02.png" }
      },
      {
        id: "jpeg-03",
        kicker: { zh: "千禧年蓝白论坛风格", en: "2000S FORUM INTERFACE" },
        title: {
          zh: "致敬早期互联网的蓝白贴吧 / 论坛拟物工作区",
          en: "Nostalgic 2000s Blue-and-White Web Forum Workspace"
        },
        desc: {
          zh: "模块专属设计了 2000 年代经典论坛的蓝灰边框、高亮分页按钮与渐变表单控件，让翻看第 1 手到第 12 手电子包浆的过程本身就像在刷旧帖附件。",
          en: "A bespoke early-web forum palette—steel-blue rules, numbered pagination tabs, and classic glossy form buttons—makes flipping through generations 1 to 12 feel like browsing archived forum attachments."
        },
        specs: [
          { label: { zh: "界面主题", en: "UI Theme" }, value: { zh: "DamageForumStyle 复古论坛", en: "DamageForumStyle Classic Web" } },
          { label: { zh: "快速交互", en: "Quick Input" }, value: { zh: "支持 ⌘V 直接粘贴剪贴板图片", en: "Instant ⌘V Clipboard Paste" } },
          { label: { zh: "对照方式", en: "Comparison" }, value: { zh: "可拖动分隔线对比原图", en: "Draggable Original Split" } },
          { label: { zh: "共享源图", en: "Shared Source" }, value: { zh: "与工作区其他图片模式同步", en: "Synced Across Image Modes" } }
        ],
        media: { src: "", slot: "assets/media/jpeg-03.png" }
      }
    ]
  },
  {
    id: "threegp",
    index: "07",
    code: "3GP",
    logo: "assets/logos/ana-line-threegp.svg",
    accent: "#f2878b",
    name: { zh: "3GP 年代手机录像", en: "3GP Vintage Handset Video" },
    subtitle: {
      zh: "QVGA/QCIF 低码率压缩、8 kHz 单声道削波、逐代变糊时间戳与功能机银蓝 UI",
      en: "QVGA/QCIF low-bitrate video, 8 kHz clipped mono audio & 2000s handset UI"
    },
    features: [
      {
        id: "threegp-01",
        kicker: { zh: "年代预设 · 1–5 代再压", en: "ERA PRESETS · 1–5 PASSES" },
        title: {
          zh: "「彩信 2004」「街拍 2010」「论坛五连」一键穿越",
          en: "MMS 2004, Street 2010 & 5-Pass Forum Re-Encode"
        },
        desc: {
          zh: "支持 QVGA (320×240)、QCIF (176×144) 与 CIF，15–25 fps，采用关闭 deblocking 的 40–120 kbps MPEG-4 SP / H.264 baseline，可连续转码 1–5 代并导出真实 `.3gp` 文件。",
          en: "Encode to QVGA (320×240), QCIF (176×144), or CIF at 15–25 fps using 40–120 kbps MPEG-4 SP or H.264 baseline without deblocking—chain 1 to 5 generations and export authentic `.3gp` files."
        },
        specs: [
          { label: { zh: "分辨率", en: "Resolution" }, value: { zh: "QCIF 176×144 · QVGA 320×240", en: "QCIF 176×144 · QVGA 320×240" } },
          { label: { zh: "编码码率", en: "Bitrate" }, value: { zh: "40–120 kbps · 关闭 Deblock", en: "40–120 kbps · No Deblock" } },
          { label: { zh: "年代预设", en: "Presets" }, value: { zh: "彩信 2004 / 街拍 2010 / 论坛五连", en: "MMS 2004 / Street 2010 / 5×" } },
          { label: { zh: "连续转码", en: "Multi-Gen" }, value: { zh: "1–5 代逐代解码重压 + .3gp 导出", en: "1–5 Passes + .3gp Export" } }
        ],
        media: { src: "", slot: "assets/media/threegp-01.png" }
      },
      {
        id: "threegp-02",
        kicker: { zh: "光学劣化 · 8 KHZ 削波", en: "OPTICS & 8 KHZ MONO" },
        title: {
          zh: "强行 4:3 压扁、逐代变糊时间戳与 8 kHz 破音单声道",
          en: "Forced 4:3 Squeeze, Blurring Timestamps & 8 kHz Audio"
        },
        desc: {
          zh: "可把任意画幅强行压成 4:3，叠加偏绿/偏黄/偏品红白平衡、锐化白边与动态模糊；时间戳以 PNG 逐代叠在画面上随压缩变糊；音频切掉 4 kHz 以上高频并加入麦克风削波。",
          en: "Force any aspect ratio into 4:3, add green/yellow/magenta tint, halo sharpening, and motion blur. Burned-in PNG timestamps soften with every pass while AAC 8 kHz mono slices off everything above 4 kHz."
        },
        specs: [
          { label: { zh: "画面畸变", en: "Optics" }, value: { zh: "强行 4:3 压扁 · 锐化白边 · 偏色", en: "4:3 Squeeze · Halo · Tint" } },
          { label: { zh: "时间戳", en: "Timestamp" }, value: { zh: "Core Graphics PNG 逐代叠糊", en: "Per-Gen Blurred Timestamp" } },
          { label: { zh: "音频编码", en: "Audio" }, value: { zh: "AAC 8000 Hz 单声道 12–24 kbps", en: "AAC 8 kHz Mono 12–24 kbps" } },
          { label: { zh: "麦克风效果", en: "Mic Clip" }, value: { zh: "4 kHz 截止 + 可选麦克风削波", en: "4 kHz Cutoff + Mic Clipping" } }
        ],
        media: { src: "", slot: "assets/media/threegp-02.png" }
      },
      {
        id: "threegp-03",
        kicker: { zh: "功能机银蓝光泽 UI", en: "2000S HANDSET INTERFACE" },
        title: {
          zh: "致敬千禧年功能机的金属光泽按键与播放器面板",
          en: "Glossy Silver-and-Blue 2000s Feature-Phone Player UI"
        },
        desc: {
          zh: "专属打造了高光金属边框、银蓝双色立体按键与深蓝待机屏风格的功能机面板，播放器支持随时切回原片对比，完整复现当年在手机小屏回看录像的氛围。",
          en: "Crafted with metallic bevels, glossy silver/blue tactile keys, and a deep-blue standby screen—switch between the original clip and any compressed generation right inside the handset player."
        },
        specs: [
          { label: { zh: "界面主题", en: "UI Theme" }, value: { zh: "DamageHandsetStyle 银蓝功能机", en: "DamageHandsetStyle Handset" } },
          { label: { zh: "播放对照", en: "Playback" }, value: { zh: "一键切回原片对比观看", en: "Toggle Original vs 3GP" } },
          { label: { zh: "转码后端", en: "Backend" }, value: { zh: "自动探测本机 FFmpeg / ffprobe", en: "Auto-Detected FFmpeg" } },
          { label: { zh: "帧率选项", en: "Frame Rate" }, value: { zh: "15 / 20 / 25 fps 可选", en: "15 / 20 / 25 fps" } }
        ],
        media: { src: "", slot: "assets/media/threegp-03.png" }
      }
    ]
  }
];

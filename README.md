<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Design/Logo/ana-line-tv-proof.png">
    <img alt="AnaLine" src="Design/Logo/ana-line-master.svg" width="360">
  </picture>
</p>

AnaLine 是一个主要用 Swift 编写的模拟影像与音频实验工具。macOS 端提供七种模式，覆盖虚拟暗房、JPEG 转存、3GP 手机录像、慢扫描电视、地面模拟电视、共享无线电环境与磁带音频。你可以调整曝光和药液、发射与接收设备、传播环境、线缆及显示器，观察这些环节如何改变最终的画面与声音。

## 主要功能

| 模式 | 主要功能 |
| --- | --- |
| **Film Damage · 虚拟暗房** | 黑白负片从曝光、显影到扫描的七阶段流程；药液与环境控制、状态观察、时间回退、进度恢复及原分辨率 PNG 导出 |
| **JPEG Damage** | 逐代 JPEG 转存、缩图、旧安卓绿偏与自定义水印，可对比原图并导出选中代的 JPEG |
| **3GP Damage** | 2010 年代手机录像：QVGA／QCIF、15 fps、低码率压缩、偏色过曝、动态模糊、8 kHz 单声道削波，可逐代再压 1–5 次并导出 3GP |
| **SSTV · 慢扫描电视** | Robot36、Martin M1、Scottie S1、PD120；逐行传输、时变信道、声音监听与麦克风实时接收 |
| **Terrestrial · 地面模拟电视** | PAL-D/K / NTSC-M 图像与 FM 伴音收发、交互传播与天气、接收仪表、线缆仿真、CRT 显示、Clean Feed、会话与离线输出 |
| **Radio · 共享无线电环境** | 最高 16 TX / 4 RX / 8 干扰源 / 2 组地面电视收发（TVT/TVR）；模拟与数字调制解调、17 种射频干扰源、1.8–3000 MHz 宽带全景、1D/2D 传播模型、WebSDR 桥接与 WAV 录制 |
| **Tape · 磁带音频** | CHF60 近似模型、立体声实时处理、FF8 风格走带面板、录音电平、磁头／磁带健康度、底噪与原声对比 |

### Film Damage：逐步虚拟暗房

载入照片后，依次完成 **曝光 → 显影 → 停显 → 定影 → 水洗 → 干燥 → 扫描成像**。流程使用简化的乳剂反应／扩散模型，前一步留下的胶片和药液状态会继续影响后续处理。

- 调整曝光、光源色温与漏光；选择 ID-11、PERCEPTOL、MICROPHEN 或 DD-X，并控制稀释、温度、浓度、新鲜度和搅动。
- 控制水洗流量、干燥温湿度、气流、矿物质与灰尘；通过交互场景调节设备，观察潜影、金属银、卤化银、化学残留与水膜。
- 支持开始／暂停、手动推进、当前阶段回退和撤销到上一步；中途改变条件只影响接下来的处理。
- 自动保存输入与暗房进度，重新打开后以暂停状态恢复。扫描阶段调整曝光、反差与 LUT，按原图分辨率导出 PNG。

LUT 目录包含 **4 个资源库、553 个预设**，支持 CUBE / Hald 和 ICC／色彩空间转换；部分资源随 App 提供，其余首次选择时下载并校验 Git blob SHA。模型与操作详见[虚拟暗房说明](Docs/Film-Process.md)，资源来源见 [LUT 许可与归属](Assets/LUTLibrary/ATTRIBUTION.md)。

### JPEG Damage

打开图片或按 ⌘V 粘贴，选择「聊天小图」「论坛转载」或「老安卓相册」，再点选第 1 到第 12 手。每一手都读取上一手解码出的像素，按设定比例缩图，可叠加旧安卓色度取整误差和水印，然后重新编码为 JPEG。拖动分隔线可对照原图与当前副本。

输入按 EXIF 方向读取，工作图最长边为 1400 像素。设「保留边长」为 100% 即可单独观察反复编码和绿偏。导出直接写入所选代的 JPEG，面板显示它的实际尺寸与文件大小。转存流程与色偏模型分别参考 [itorr/patina](https://github.com/itorr/patina) 和 [m13253/JPEGreen](https://github.com/m13253/JPEGreen)。

### 3GP Damage

载入视频后，可用「彩信 2004」「街拍 2010」「论坛五连」一键套用年代预设，也可以逐项调整。每一代都会重新解码上一代的 3GP，再走一遍同一套滤镜和编码，所以色块、蚊式噪声与色带会自然累积。

- **画面**：QVGA 320×240、QCIF 176×144 或 CIF 352×288；15／20／25 fps；对比度、饱和度、偏绿／偏黄／偏品红白平衡、锐化白边、动态模糊，以及把任意画幅强行压成 4:3（人物变瘦）。
- **压缩**：MPEG-4 SP 或 H.264 baseline，关闭 deblocking，视频码率 40–120 kbps。时间戳由 Core Graphics 生成 PNG 后逐代叠加，因此会随压缩一起变糊。
- **声音**：AAC 8000 Hz 单声道 12–24 kbps，可选麦克风削波；超过 4 kHz 的高频被切掉。
- 支持 1–5 代连续转码，播放器可切回原片对比，导出写入所选代的 `.3gp`。转码依赖 PATH 或 Homebrew／MacPorts 中的 `ffmpeg`／`ffprobe`。

参考早期 3GP／MPEG-4 SP 手机录像与聊天软件二次压缩的观感，不是对某一机型的实测还原。

### Terrestrial：地面模拟电视

地面模拟电视是项目的重心，仿真引擎名为 **AsyncAlter**。视频会编码成 CVBS，再经过 VSB 图像调制、FM 伴音、传播、接收与同步恢复；图像和伴音共用频道条件。

![AnaLine Terrestrial 工作区](Assets/screenshot.png)

*Terrestrial 工作区截图；具体面板与布局以当前构建为准。*

- **双制式与视频播放**：支持 PAL-D/K、NTSC-M，固定 4:3 监视器、原图／处理后对照、播放／暂停、跳转与静音。导入时一次准备两种制式及单声道伴音，并以源文件完整 SHA-256 持久缓存。
- **编码与发射机架**：控制微分增益／相位、色同步漂移、VSB 过渡带、群延迟、发射功率、功放压缩与载频；旁路老化模型时仍继续编码和发射。
- **交互传播场景**：拖动天线、地形和反射路径，调整距离、高度、方向、增益、多径与折射；加入雨、雪、雾、雷电、电离层远台干扰和杂波。雷电向 RF 链路注入脉冲，图像与伴音共同受影响。
- **接收与仪表**：调谐、中频带宽、AGC、AFT、载波恢复、同步重建及 Y/C 分离；独立 H / V / Color Sync 指示灯、真实 RX I/Q 频谱与最近 10 秒瀑布图。失锁时继续显示自由运行的扫描画面。
- **会话与输出**：保存 `.analine` 会话，或把整段视频按当前参数离线处理为 MOV；视频使用无损 PNG 编码，有音轨时附带恢复后的单声道 float32 PCM 伴音。

#### 接收机到显示器的线缆

接收机解码后，还可经过 **AV / BNC（CVBS）、S-Video（Y/C）或 Component（YPbPr）** 线缆，Off 为直通。线缆效果进入预览、Clean Feed 和离线视频输出。

- 调整线缆阻抗与健康度，以及每根线的接头阻抗、健康度、松紧度和拔插状态；切换类型保留各自设置。
- 添加电源线、微波炉、压缩机、变压器或地电位差干扰，分别控制强度与距离。
- CABLE 标题栏可切换 CPU / GPU。支持 Metal 且没有历史偏好时默认启用 GPU；不可用或处理失败时回退 CPU。GPU 路径包含 CVBS／Y-C／YPbPr 编解码、线缆损伤、外部干扰及参数驱动的同步近似。
- 会话保存线缆参数、干扰源和 CPU/GPU 选择；旧会话缺少线缆字段时使用 Off，缺少 GPU 字段时使用 CPU。

CPU 快速路径与 GPU 路径的画面并不完全一致；同步近似尚非波形同步检测器。参考实现、验证与边界见 [CRT 与线缆技术记录](Docs/TV-CRT.md)。

#### CRT 显示与 Clean Feed

- **七种荧光点排列**：荫栅、三角圆点荫罩、槽孔、一字点、实验性六边形单元、实验性横向 RGB 条纹与束索引竖条。
- **显示调节**：CRT 行数、扫描线、荧光粉栅格、曲率、辉光与玻璃／反射；支持条纹点对点显示、最佳全幅行数建议及摩尔纹风险提示。可选实时摄像头玻璃反射，需在应用内启用并授权。
- **HDR 荧光粉**：Metal 在线性光中绘制点阵，使用屏幕可用 EDR 余量呈现亮度；可自动跟随 XDR 余量或手动设置峰值。接收画面仍为 SDR，这一功能模拟显示器发光。
- **监视器面板与 OSD**：通过 POWER / MENU / UP / DOWN / ENTER 或方向键调整主要 CRT 参数，OSD 本身经过 CRT 显示效果。
- **Clean Feed**：独立窗口只显示处理后的节目画面，跟随主窗口 CRT 设置；不显示对比分隔线、标签、OSD 或摩尔纹提示。可从控制栏或 `Window → Clean Feed`（⇧⌘L）打开。

CRT 属于显示层；离线 MOV 输出包含线缆处理后的画面，CRT 显示效果与 OSD 不烘焙进视频。详细设置见 [CRT 显示器说明](Docs/TV-CRT.md)。

### SSTV：慢扫描电视

支持 **Robot36、Martin M1、Scottie S1、PD120** 四种模式，将图片编码成连续相位信号，经信道损伤后解调并逐行重建。可快速预览完整传输，也可按真实时间观察接收过程、监听 TX 声音或通过麦克风接收 SSTV。不同模式保留各自的扫描尺寸、时序与颜色结构。

操作与限制见[使用说明的 SSTV 章节](Docs/Usage.md#sstv--多模式)，时序依据与验证见 [SSTV 调研](Docs/SSTV-research.md)。

### Radio：共享无线电与地面电视环境

支持最高 **16 路发射机（TX）、4 路接收机（RX）、8 路射频干扰源（JAM）** 以及 **2 组专用地面模拟电视发射／接收机（TVT / TVR）**，在同一物理传播与噪声空间中实时交互。

- **模拟与数字调制**：TX 与 RX 独立选择，覆盖 **AM、DSB-SC、VSB、FM、NBFM、WFM 立体声、USB / LSB、CW、PM、PWM、PPM**，以及 **RTTY、PSK31/63/125、FT8/FT4、WSPR、JT65/JT9、JS8、Olivia/Contestia、MFSK16、MT63、Hellschreiber、Thor/DominoEX、APRS、POCSAG、C4FM、LoRa、SSTV**；支持音频文件、测试音与文本／图像实时编码。
- **17 种射频干扰源与 14 个预设**：覆盖宽带底噪、CW 阻塞、扫频干扰、脉冲雷达、开关电源、高压电弧、微波炉、电机火花、数字宽带噪声等，支持频谱斜率、频率漂移、AM/FM 调制与随机抖动调节。
- **场景内地面模拟电视（TVT / TVR）**：复用 AsyncAlter 真实 17.734 / 14.318 MHz PAL-D/K 与 NTSC-M 通道及三段重叠 `TVFramePipeline`；支持彩条、图片与视频（含进度条拖拽），可将带内电台与干扰源实时上采样混入电视 RF 通道，并直接复用主场景 FM 接收机解调电视伴音（与普通 RX 调谐到 `TV·S` 伴音载波完全同步）。
- **宽带全景、传播与外设桥接**：提供 **1.8–3000 MHz** 连续对数缩放全景、自由全景探针、1D/2D 地形与天气传播模型、多种天线方向图、WebSDR 实时射频环境桥接，以及单路／全路监听与立体声 WAV 录制。

详见[共享无线电场景](Docs/Radio-Scene.md)与[调制／解调核心](Docs/Radio-FM.md)。

### Tape：CHF60 立体声音频

通过「选择音频」或面板 **REC** 导入文件，按 **PLAY** 实时处理；REC 是文件选择入口。FF8 风格面板提供 20× 快退／快进、STOP、PAUSE、MUTE、可清零时间计数器及双声道峰值表。

可独立调整 L/R 输入电平、输出增益、底噪、磁头与磁带健康度，并切换 SOURCE 对比原声。DSP 使用 CHOW 衍生磁滞模型、4× 过采样和有效频响／噪声模型，保留立体声。目前没有麦克风直通、音频导出或 Tape 会话保存。

CHF60 是参考公开 CHF 测量数据的近似模型，FF8 面板为外观参考。标定范围与第三方代码来源见[磁带模型说明](Docs/Tape-CHF60.md)。

## 安装与构建

### 预编译 Alpha Release（macOS Apple Silicon）

可在 [GitHub Releases](https://github.com/Lunar-525/Ana-Line/releases/tag/v0.2.0-alpha.1) 下载预编译的 `.dmg` 或 `.zip` 安装包（`arm64`），拖入 `/Applications` 即可使用。由于 Alpha 构建使用本地 ad-hoc 签名、尚未经过 Apple 公证，如遇 Gatekeeper 提示无法打开，可执行：

```sh
xattr -dr com.apple.quarantine /Applications/AnaLine.app
```

视频导入与导出功能需要本机安装 `ffmpeg` / `ffprobe`（例如 `brew install ffmpeg`）。

### 从源码构建

macOS 端要求 **macOS 13+**，以及支持 **Swift 6** 的 Xcode 或 Command Line Tools。Swift 包无需下载外部构建依赖；Tape DSP 包含 C++ 代码与 GPLv3 的 CHOW 衍生实现。Terrestrial 视频导入与输出需要本机安装 **FFmpeg / ffprobe**，作为外部程序调用，不随项目分发。

```sh
./build.sh              # Release，输出 build/AnaLine.app
./build.sh --debug      # 开发版，DSP 未优化，不适合性能测量
./build.sh --test       # 先运行当前构建配置的测试
./build.sh --open       # 构建后打开
```

`sh Scripts/build-app.sh [release|debug]` 仍然可用。FFmpeg 优先从 PATH 查找，再检查 Homebrew／MacPorts 的常用目录。

直接从源码运行：

```sh
swift run -c release AnaLine
swift run -c release AnaLine /路径/image.jpg
swift test
```

SSTV 麦克风输入、TX 声音监听和 CRT 摄像头反射建议使用打包后的 `build/AnaLine.app`，其中包含用途声明与本地 ad-hoc 签名。

### 命令行图片处理

`analog` 提供独立的 CPU 图片效果链，使用 JSON 配方，与 GUI 的逐步虚拟暗房流程不同：

```sh
swift run analog --demo /tmp/analog-demo.png
swift run -c release analog input.jpg output.png
swift run -c release analog input.jpg output.png recipe.json
```

配方与处理范围见[命令行使用说明](Docs/Usage.md)。

## AsyncAlter 引擎与实现边界

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Design/AsyncAlter/asyncalter-wordmark-v5.svg">
    <img alt="AsyncAlter" src="Design/AsyncAlter/asyncalter-preview-v5.png" width="400">
  </picture>
</p>

地面电视的处理链如下；音视频共享传播、增益、多径与调谐条件：

```text
RGB → CVBS → 负极性 AM / VSB 图像 + FM 伴音
    → 传播、地形、回波、天气与噪声
    → 共用接收前端、调谐、中频滤波、AGC 与载波恢复
    → 图像／伴音检测、同步与色同步恢复、Y/C → RGB
    → 线缆仿真 → 处理后图像 → CRT 显示 / Clean Feed
```

| 制式 | 扫描 | 频道 / 视频带宽 | FM 伴音 |
| --- | --- | --- | --- |
| PAL-D/K | 625/50 | 8 MHz / 6 MHz | +6.5 MHz、±50 kHz、50 µs 预加重 |
| NTSC-M | 525/59.94 | 6 MHz / 4.2 MHz | +4.5 MHz、±25 kHz、75 µs 预加重 |

- 内部使用载波附近的复数 I/Q 等效信号，不直接采样 VHF/UHF；图像采用 4fsc 网格，伴音采用 384 kHz 网格，并统一时间栅格。图像和伴音包络分别取样显示，不是单个全频道宽带采样流。
- 伴音输入混合为 48 kHz 单声道，经过预加重、FM、信道、鉴频与去加重。当前没有 BTSC / A2 / NICAM 立体声或图像引入的伴音蜂鸣模型。
- macOS 提供 **Full / Fast** 档位，Fast 对应经过容差验证的 `mobile` 参数；参考精度默认 Full。播放固定 1×，后台默认提前处理 8 帧，缓冲不足时丢弃过期帧，显示器跟随音频消费时钟。
- `.analine` 当前用于 macOS Terrestrial，记录视频引用、制式、模拟参数、噪声种子、线缆设置、播放位置与静音状态，不嵌入视频。原视频缺失时可重新关联；CRT 显示偏好保存在本机。
- RF 主链路主要使用 CPU + Accelerate。`TVMetalAccelerator` 尚未接入该主链路；线缆 GPU 后端和 CRT Metal 显示层已单独接入，二者应分别看待。

所有模型都是可控的创意／工程近似，尚非经过实测标定的完整胶片、广播或磁带系统。功率、场强和频谱读数按各自相对参考量表示，没有瓦数或 dBm 的绝对标定。更多参数与验证范围见[引擎边界](Docs/Engine-boundary.md)、[Terrestrial 技术记录](Docs/Terrestrial.md)及[统一频道设计](Docs/Unified-TV-channel.md)。

## 性能记录

**以下是历史构建的测量，不能代表当前启用线缆、CRT 和多个显示窗口后的完整应用性能。** PAL 每帧预算为 40.00 ms，NTSC 为 33.37 ms；吞吐量依赖硬件、场景、构建配置与热状态。

| 历史测量 | PAL-D/K | NTSC-M | 范围 |
| --- | --- | --- | --- |
| Apple M3 Max 核心链路 | 29.40 ms | 18.09 ms | 2026-10-09，Release / Full，彩条＋中等多径 |
| Apple M3 Max 持续播放 240 帧 | 均值 32.76 ms | 均值 20.73 ms | 同轮引擎测试，两种制式均无超预算帧 |
| iPhone 14 Pro 冷机 8 s，损伤场景 | 20.39 ms | 14.87 ms | mobile＋三段流水线，nominal / fair |
| iPhone 14 Pro 持续热透 180 s，损伤场景 | 48.98 ms | 31.91 ms | mobile＋三段流水线，serious；PAL 超预算 |

手机持续热态的结果与冷机差异明显。iOS 诊断数据不包含 UI 呈现与实际音频播放，超预算计数也不等于播放掉帧；iPhone 16 Pro 留存报告使用更早的构建，不能直接用来比较芯片性能。

原始数据、M3 Max 30 / 180 秒回放记录、档位误差容差与测量方法分别见[性能记录](Docs/Terrestrial-performance.md)、[macOS 基准数据](Docs/Benchmarks/)、[iOS 流水线测量](iOS/Reports/p2-pipeline.md)与[iOS 真机报告](iOS/Reports/iPhone14Pro-results.md)。线缆 GPU 的阶段耗时见 [CRT 与线缆技术记录](Docs/TV-CRT.md)，不应与完整 RF 链路耗时混用。

```sh
swift test -c release --filter TVPerformanceTests
swift test -c release --filter RadioSceneTests
```

性能基准用于诊断和数值回归，不构成任意设备上的实时保证。

## iOS

`iOS/AnaLine.xcodeproj` 是独立的 **iOS 17+ / iPhone / iPad** App（scheme `AnaLine`，bundle ID `com.analine.ios`），目前提供地面电视工作流：原生视频解码、4:3 适配、连续流水线、Full / Fast、播放与伴音、参数预设、JSON 会话及 H.264 / PCM MOV 离线输出。它不需要桌面版的 FFmpeg；支持的输入取决于 AVFoundation。

iOS 会话格式与 macOS `.analine` 不直接兼容；当前也不包含桌面端全部七种模式。构建与功能边界见 [iOS App 说明](iOS/INITIAL-APP.md)。`iOS/AnaLineBenchmark.xcodeproj` 保留为独立设备性能诊断工程，见 [iOS 基准说明](iOS/README.md)。

## 项目结构

| 路径 | 内容 |
| --- | --- |
| `Sources/AnalogCore` | CVBS / VSB 与统一频道、传播天气、SSTV、Radio、暗房状态与化学近似、磁带接口、LUT 解析 |
| `Sources/AnalogImaging` | LUT / 暗房渲染、媒体缓存与 FFmpeg、线缆 CPU / Metal 路径、视频输出 |
| `Sources/AnalogGUI` | 七种模式的 SwiftUI 工作区、播放、机架与场景、CRT / OSD、Clean Feed、会话 |
| `Sources/CTapeDSP`, `Sources/CAtomicRing` | C++ 磁带 DSP 与音频环形队列 |
| `Sources/analog` | 命令行图片处理器 |
| `Tests` | 单元、回归、媒体与渲染测试及 SSTV 频率夹具 |
| `iOS` | iOS App、基准工程与设备报告 |
| `Design` | 标志、图标与设计稿 |
| `Docs` | 功能说明、技术记录、性能与验证数据 |
| `Assets`, `Demos`, `ThirdParty` | LUT / 测试资源、AV 串扰演示及第三方代码许可 |

## 文档

- [虚拟暗房](Docs/Film-Process.md)、[CRT 与线缆](Docs/TV-CRT.md)、[Tape / CHF60](Docs/Tape-CHF60.md)
- [共享无线电场景](Docs/Radio-Scene.md)、[Radio 调制／解调核心](Docs/Radio-FM.md)、[SSTV 调研](Docs/SSTV-research.md)
- [引擎架构与边界](Docs/Engine-boundary.md)、[Terrestrial 技术记录](Docs/Terrestrial.md)、[统一频道设计](Docs/Unified-TV-channel.md)
- [性能记录](Docs/Terrestrial-performance.md)、[基准原始数据](Docs/Benchmarks/)、[颗粒模型](Docs/Grain-model.md)
- [使用说明与命令行配方](Docs/Usage.md)（部分 GUI 描述保留旧版流程，以当前界面和上述专项文档为准）
- [待处理技术债](Docs/Technical-debt.md)、[参考项目](Docs/References.md)

## 许可与版权

- **原创代码与文档**：采用 **[GNU AGPLv3](LICENSE)**（中文译文见 [LICENSE_zh-cn.txt](LICENSE_zh-cn.txt)，为非官方译文，以英文原文为准）。
- **原创美术、品牌标识与设计文件**：**Copyright © 2026 Selenic Luna. All Rights Reserved.** `Design/`、`Website/assets/`、官方图标与截图，以及 `Sources/AnalogGUI/AnaLineLogo.swift`、`Sources/AnalogGUI/AsyncAlterMark.swift` 中的官方品牌矢量图形**不在 GNU AGPLv3 授权范围内**。未经书面许可，禁止复制、修改、再分发或用于其他项目/商业用途；修改版分发须移除或替换官方品牌标识。详见 [LICENSE-ASSETS.txt](LICENSE-ASSETS.txt) 与 [TRADEMARK.md](TRADEMARK.md)。

第三方 LUT 与素材保留各自许可，**不在本项目的 AGPL 授权范围内**：来源、许可证与参考用途汇总于[第三方许可说明](THIRD_PARTY_NOTICES.md)与[参考项目列表](Docs/References.md)。部分 LUT 上游仅提供集合级许可声明，单项资源的权利链仍未核实。

Bliss 壁纸、测试视频与 `Assets/HandInHand.mp4` 属于本地测试素材，默认不纳入版本控制；克隆项目后请使用自己的图片与视频。

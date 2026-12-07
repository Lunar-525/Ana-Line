# Windows 端 Radio 多人模式适配与实现方案（Agent 交接文档）

本文档面向在 `codex/windows-radio-port` 分支上工作的 Windows 端开发 Agent，配套协议规范见 [Radio-Multiplayer-Protocol.md](./Radio-Multiplayer-Protocol.md)。

目标是让 Windows 端（WPF 客户端 + `RadioWorker.exe`）同时具备 **建房（Server）** 与 **入房（Client）** 能力，并与 macOS 端遵循同一套 `analine-radio-mp/1` 协议互通。

---

## 1. 现状梳理（基于 `codex/windows-radio-port`）

当前 Windows 端架构为：
- **DSP 进程**：`Sources/RadioWorker/main.swift` 编译为 `RadioWorker.exe`，内部直接运行 `AnalogCore`（`RadioSceneEngine` + `RadioSceneInputs`）。
- **IPC 桥接**：`Windows/Radio/RadioWorker.cs` 通过 `stdin`（行分隔 JSON 命令）与 `stdout`（12B header + JSON + Int16 PCM + Float 频谱）通信。
- **WPF UI 与会话**：`Windows/Radio.Wpf/RadioDesk.cs`、`RadioDesk.Session.cs`、`RadioDesk.Backend.cs`、`RadioDesk.Decks.cs`、`RadioDesk.Mixer.cs`、`Windows/Radio/RadioSession.cs`、`RadioAudio.cs`。

当前所有 TX 音频/SSTV 源都通过本地文件路径由 `RadioWorker` 一次性加载进 `RadioSceneClip`，尚无：
1. 流式音频输入（实时 MP3/Opus 推流）；
2. 服务端采样时钟对齐（`sampleOffset`）；
3. 网络层（Server + Client）与多人 UI 权限区分（本地可编辑 TX vs 远端只读 TX）。

---

## 2. 分层改造计划

### 阶段 A：共享 `AnalogCore` 与 `RadioWorker` 流式输入 + 时钟对齐

这一步同时服务 macOS 与 Windows，改动极小且不碰 `RadioSceneEngine.process(...)` 核心 DSP。

#### A1. `Sources/AnalogCore/RadioSceneInputs.swift`
新增一个线程安全（或引擎线程独享）的流式音频源缓冲 `RadioSceneStreamBuffer`：
- 每个活跃的 `live_audio` TX 对应一个独立环形缓冲（建议容量 1 秒 = 48,000 stereo Float 样本，目标 Jitter Buffer 水位约 60–80 ms = 2,880–3,840 samples）。
- 提供两个方法：
  - `enqueue(txID: UUID, left: [Float], right: [Float]?, reset: Bool)`：写入解码后的 48 kHz Float 样本；若缓冲超过上限（如 300 ms）则丢弃最旧样本防止延迟累积。
  - `pop(txID: UUID, count: Int) -> (left: [Float], right: [Float]?)`：每次 `block(...)` 取出 `1024` 样本；若不足，将尾端做 32-sample 线性淡出后补零（避免咔哒声）。
- 在 `RadioSceneInputs.block(settings:clips:streams:cursor:count:)` 中：
  - 优先检查 `streams[tx.id]`（若该 TX 为 `live_audio` 模式），否则沿用现有的 `clips[tx.id]` / 文本编码 / 测试音逻辑。
- **时钟偏移**：允许传入 `alignedCursor = engine.audioCursor + clockOffsetSamples`，确保循环 `RadioSceneClip`、CW/RTTY/APRS/SSTV 以及 FT8/WSPR 时隙与服务器时间轴一致。

#### A2. `Sources/RadioWorker/main.swift` & `Windows/Radio/RadioWorker.cs`
扩展 `Command` 操作（保持向后兼容）：
1. **`syncClock`**：
   ```json
   { "operation": "syncClock", "clockOffsetSamples": 84724358400000 }
   ```
   更新 `worker` 内部 `clockOffsetSamples`，后续 `inputs.block(...)` 与 `seekSource` 均基于 `engine.audioCursor + clockOffsetSamples` 计算。
2. **`pushStreamAudio`**：
   ```json
   {
     "operation": "pushStreamAudio",
     "sourceID": "tx-uuid",
     "channels": 2,
     "reset": false,
     "pcm16Base64": "..."
   }
   ```
   - 由 WPF/Client 侧完成 MP3/Opus 解码并重采样到 **48 kHz Int16 PCM**，分块推给 `RadioWorker`（每个 20–48 ms 帧 Base64 仅 ~2.5–6 KB，经本地匿名管道吞吐远低于 1% CPU）。
   - `RadioWorker` 解包转为 `Float`（`/ 32768.0`）写入 `streams[sourceID]`，返回空 `Response()`。
3. **`configure` 增强**：
   - 支持每个 `Source` 可选附带 `startSample: Int64`（用于多人静态音频/SSTV 按服务器时间戳对齐起始位置，而不是用本地 `engine.audioCursor`）。
   - `source.kind` 新增 `"liveStream"`：标记该 TX 走 `RadioSceneStreamBuffer`，不从磁盘读文件，不回退到测试音。

---

### 阶段 B：Windows 端 Server 与 Client 网络模块

#### 实现语言选择（二选一，协议完全一致）
- **方案 1（推荐，最快落地且零额外依赖）：C# .NET 内嵌实现**
  - WPF 项目已是 .NET 8/9，原生内置 `System.Net.WebSockets`（`ClientWebSocket` + `HttpListener` / Kestrel `WebSocket`）、`HttpClient`、`System.Text.Json` 与 `SHA256`。
  - 直接建在 `Windows/Radio/Multiplayer/` 下，零 CMake/vcpkg 依赖，一键随 WPF 打包。
- **方案 2（若希望 macOS/Win 复用同一份独立 Server 二进制）：C++20 独立 Server**
  - 在 `Server/` 下用 C++20 + `IXWebSocket`（或 `Boost.Beast` / `uWebSockets`）+ `nlohmann::json` 实现无头服务端 `AnaLineRadioServer`，通过 CMake 同时编译 Windows `.exe` 与 macOS 可执行文件，GUI 启动房主模式时作为子进程拉起（类似 `RadioWorker`）。

> 无论选方案 1 还是方案 2，**对外暴露的端口、路径、JSON 字段与 40B 二进制帧必须严格遵守 [Radio-Multiplayer-Protocol.md](./Radio-Multiplayer-Protocol.md)**。

#### 模块划分建议（以 `Windows/Radio/Multiplayer/` 为例）
1. `MultiplayerProtocol.cs`（或 C++ `protocol.hpp`）
   - 定义控制面信封 `MpEnvelope`、`EnvironmentState`、`TxSourceDescriptor`、`TransmitterDescriptor`、`InterfererDescriptor`、`RxInterestWindow`。
   - 实现 40 字节 `ALMP` 二进制帧编解码（严格小端序 + RFC 4122 16B UUID 字节序）。
2. `RadioMultiplayerServer.cs`（或 C++ `server.cpp`）
   - 单端口（默认 `19840`）HTTP + WebSocket 监听：
     - `GET /api/v1/info`
     - `POST /api/v1/assets`（校验 Bearer token、大小上限 ≤ 32 MB、计算 SHA-256 落盘/内存缓存）
     - `GET /api/v1/assets/{assetId}`
     - `WS /ws`（子协议 `analine-radio-mp.v1`）
   - 维护权威状态：
     - `ServerSample`：`DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() * 48L`
     - `Clients` 字典（`clientId`、role、token、lastSeen、rxInterestWindows、sendQueue）
     - `Transmitters` 字典（按 `txId` 索引，校验 `ownerClientId` 权限与数量上限）
     - `Environment` 与 `Interferers`（仅 `host` 可修改，可选开关允许全员修改）
   - 心跳超时巡检（每 5s 检查，15s 超时踢出并广播 `client_left` + 清理其 TX）。
   - `LIVE_AUDIO` 转发：校验 owner → 过滤不回环 → 仅发给 `rx_interest` 覆盖 `carrierHz` 的客户端 → 发送队列积压 > 200 ms 时丢弃旧音频帧。
3. `RadioMultiplayerClient.cs`
   - 连接 `ws://<host>:<port>/ws`，完成 `hello` → `welcome` 握手。
   - **时钟同步器**：连接后立即发 3 次 `clock_ping`，之后每 15s 一次，取最小 RTT 样本计算 `clockOffsetSamples`，调用 `RadioWorker.syncClock`。
   - **静态资源管理器**：收到 `asset_audio` / `asset_image` 后先查本地缓存目录（按 `assetId` 命名），未命中则 `GET /api/v1/assets/{assetId}` 下载，再利用现有 Windows 媒体解码管线（MediaFoundation / NAudio）转为 `RadioWorker` 所需的 48 kHz Float 裸音频或 640×496 BGRA 图像。
   - **实时音频编解码管线**：
     - **推流（TX 侧）**：支持两种来源——① 本地 MP3 文件按帧切包定时推送（按 48 kHz 节拍发送，避免一口气发完）；② 本地麦克风/环回采集（WASAPI）编码为 MP3/Opus/PCM16 封装 `ALMP` 二进制帧发送。
     - **收流（RX 侧）**：收到 `ALMP` 二进制帧后，按 `txId` 路由到对应解码器（MP3 用 MediaFoundation / `NLayer` / `minimp3`，Opus 用 `Concentus` / `libopus`，PCM16 直接透传），输出 48 kHz Int16 PCM 调用 `RadioWorker.pushStreamAudio`。
   - **发送节流**：本地旋钮拖动合并为 20–30 Hz 的 `tx_patch`；本地 RX 调谐变化合并为 10 Hz 的 `rx_interest`。

---

### 阶段 C：WPF 前端（`Windows/Radio.Wpf/`）适配

1. **顶部工具栏新增「Multiplayer」入口**
   - 弹窗提供两个标签页：
     - **Host Room（建房）**：端口（默认 `19840`）、房间名、可选密码、每人最大 TX 数；启动本地 Server 并自动以 `host` 身份连接 `ws://127.0.0.1:<port>/ws`。
     - **Join Room（入房）**：服务器地址（`host:port`）、昵称、密码。
   - 连接状态栏展示：`Online · RoomName · N users · RTT xx ms`，并提供「Disconnect」按钮（断开后无缝恢复本地单人模式）。
2. **TX 卡片权限与槽位映射**
   - 在 `RadioDesk.Decks.cs` 中为每张 TX 卡片区分来源：
     - **本地拥有（Owned）**：可完整编辑参数、开关电源、上传 MP3/图片或开启实时推流（PTT / MP3 流），卡片标题带 `[ME]` 标识。
     - **远端玩家（Remote）**：只读展示（禁用旋钮/电源/音源编辑，但仍实时显示频谱、载波频率、坐标和 `[Alice]` 所有者标签）。
   - 当房间总 TX 数 > 16 时，按协议第 7 节规则（本地 TX 优先 → 落入本地 RX ±384 kHz 窗口内的远端 TX 按估算场强排序）动态映射进 `RadioSceneSettings.transmitters` 的 16 个槽位。
3. **共享环境与干扰源权限**
   - 仅 `host` 可编辑环境面板（噪声底、多径、地形、天气）和干扰源；`participant` 侧置为只读并实时同步展示。
4. **RX 面板保持完全本地独立**
   - 每个玩家自由添加/调谐 1–4 台本地 RX、切换解调模式、调整本地 RX 坐标/天线，并在调谐改变时触发 `rx_interest` 上报。

---

## 3. 建议的开发与验收顺序

建议 Windows Agent 按以下里程碑逐步提交与验证：

1. **M1 — `AnalogCore` + `RadioWorker` 流式输入验证**
   - 实现 `RadioSceneStreamBuffer`、`syncClock`、`pushStreamAudio` 与 `startSample` 对齐。
   - 编写单元测试：持续向 `RadioWorker` 推送 48 kHz 正弦波 PCM 块，验证解调输出连续、无欠载、断流时平滑淡出不爆音。
2. **M2 — 协议编解码与单机回环 Server/Client**
   - 实现 `RadioMultiplayerServer` + `RadioMultiplayerClient`。
   - 编写自动化测试：启动本地 Server，接入 2 个模拟 Client，验证：
     - `hello`/`welcome`、密码校验、心跳超时清理；
     - `tx_upsert` / `tx_patch` / `tx_remove` 权限隔离（B 不能改 A 的 TX）；
     - HTTP `/api/v1/assets` 上传与 SHA-256 去重下载；
     - `ALMP` 二进制帧 40B 头部解析与 `rx_interest` 频段过滤。
3. **M3 — WPF UI 联调（双实例实测）**
   - 在同一台 Windows 机器上开两个 WPF 实例（一个 Host，一个 Join）：
     - 测试 1：Client A 上传 MP3 作为 WFM 广播电台，Client B 调谐收听并确认播放进度与 A 同步；
     - 测试 2：Client A 开启实时 MP3/Opus 音频流，Client B 在本地移动 RX 坐标/调偏移，验证真实衰减与同频干扰；
     - 测试 3：Client A 发送 CW / RTTY / FT8 报文及 SSTV 图片，Client B 在本地真实解调出文字与图像。
4. **M4 — 跨平台互通测试（Windows ↔ macOS）**
   - Windows 开房 + macOS 入房，以及 macOS 开房 + Windows 入房，验证 JSON Schema、UUID 字节序、40B 二进制帧及 FT8 时隙对齐完全一致。

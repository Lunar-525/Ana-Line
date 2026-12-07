# Ana-LIne Radio Multiplayer Protocol (`analine-radio-mp/1`)

## 1. 概述与设计原则

Ana-LIne Radio 多人模式采用 **Server + Client** 架构，核心原则为：

1. **服务端零 DSP**：Server 只负责房间状态权威、时钟基准、TX 描述符同步、静态资源中继与实时媒体帧转发，不执行任何调制、解调或混音。
2. **客户端全本地 DSP**：每个 Client 独立维护自己的 RX（位置、高度、天线、调谐频率、增益/过载、解调模式），将远端与本地 TX 描述符注入本地 `AnalogCore`（macOS/iOS 原生 Swift，Windows 经 `RadioWorker.exe`），在本地完成真实的 RF 传播、多径衰落、邻频干扰与捕获效应仿真。
3. **双端均可建房（macOS & Windows）**：协议基于标准 **HTTP/1.1 + WebSocket (RFC 6455)** 单端口复用，不依赖特定语言序列化库。macOS（Swift `Network.framework`）、Windows（C++ 或 C# .NET）均可作为 Server 或 Client 无缝互通。
4. **Schema 同构**：控制面 JSON 字段名与物理单位（`Hz`、`dB`、`km`、`m`）与 [RadioScene.swift](../Sources/AnalogCore/RadioScene.swift) 中的 `Codable` 模型保持一致。

---

## 2. 传输层与端点

默认监听单一 TCP 端口（建议默认 `19840`），同时提供 HTTP 与 WebSocket 服务：

| 端点 | 方法 / 协议 | 用途 |
| --- | --- | --- |
| `/ws` | `WebSocket` (Subprotocol: `analine-radio-mp.v1`) | 控制面 JSON 文本帧 + 实时媒体二进制帧 |
| `/api/v1/info` | `GET` | 房间元信息（房间名、在线人数、协议版本、是否需要密码） |
| `/api/v1/assets` | `POST` | 上传静态媒体资源（MP3/WAV/OGG 音频、PNG/JPEG 图片），返回 `assetId`（SHA-256） |
| `/api/v1/assets/{assetId}` | `GET` | 按内容哈希下载静态资源（支持 `If-None-Match` / 本地持久化缓存） |

### 安全与限制建议
- 鉴权：客户端在 `hello` 消息中携带可选 `roomPassword`；通过后 Server 颁发 `sessionToken`，用于 HTTP 资源上传/下载的 `Authorization: Bearer <token>`。
- 资源大小限制：默认单个音频文件 ≤ 32 MB（或 ≤ 5 分钟），单张 SSTV 图片 ≤ 8 MB；Server 按需做 LRU 淘汰。
- 局域网发现（可选）：支持 mDNS / Bonjour（`_analine-radio._tcp.local.`）广播房间名与端口。

---

## 3. 时钟与采样时间轴同步

Ana-LIne 的所有调制器、循环音频源以及时隙数字模式（FT8 15s、FT4 7.5s、WSPR 120s、JT65/JT9 60s、JS8 15s）均锚定在 **48 kHz 单调采样时钟**上。

- Server 维护权威采样时钟 `serverSample: Int64`（从建房开始单调递增，每秒 +48,000，或以 UTC Epoch 换算 `Int64(utcSeconds * 48000)`）。
- 推荐默认使用 **UTC Epoch 采样时钟**（`floor(unixTimeMs * 48)`），这样 FT8/FT4/WSPR 时隙天然与真实世界 UTC 对齐。
- 客户端连接后立即执行 3 次 `clock_ping` / `clock_pong`（之后每 15 秒一次），采用 SNTP 四时间戳法计算偏差：
  - `rttMs = (t3 - t0) - (t2 - t1)`
  - 选取最小 RTT 样本，估算服务端此刻采样位置：`estimatedServerSample = serverSampleAtT2 + Int64((t3 - t2 + rttMs / 2) * 48)`
  - 本地时钟偏移：`sampleOffset = estimatedServerSample - localAudioCursor`
- 任何带有 `startSample` 的循环音频、SSTV 图片、CW/RTTY/数字报文均以 `alignedCursor = localAudioCursor + sampleOffset` 计算读取位置。
- 当 `|drift| > 2400 samples (50 ms)` 时硬对齐；小漂移（< 50 ms）允许平滑忽略或按块微调，避免音频爆音。

---

## 4. 控制面 JSON Schema（WebSocket Text Frames）

所有控制面消息使用统一的信封格式：

```json
{
  "type": "tx_upsert",
  "reqId": "optional-client-request-id",
  "ts": 1765090800123,
  "payload": { ... }
}
```

### 4.1 核心数据结构

#### `EnvironmentState`（对应 `RadioSceneSettings` 共享环境字段）
```json
{
  "noiseDB": -80.0,
  "echoGain": 0.0,
  "echoDelayMicroseconds": 30.0,
  "seed": 42,
  "propagation": {
    "dimension": "2D",
    "refractionK": 1.3333334,
    "ridgeEnabled": false,
    "ridgeHeightM": 85.0,
    "ridgePositionXKm": 0.0,
    "ridgePositionYKm": 0.0,
    "ridgeRadiusKm": 1.5,
    "groundReflection": 0.0,
    "surfaceRoughnessM": 0.08,
    "weather": { "...": "同 TVWeatherSettings" }
  }
}
```

#### `TxSourceDescriptor`（TX 基带数据源描述符）
```json
{
  "kind": "tone | text | asset_audio | asset_image | live_audio",
  "revision": 1,
  "startSample": 84724358400000,

  "assetId": "sha256-hex-string",
  "mime": "audio/mpeg",
  "loop": true,
  "durationSeconds": 182.4,
  "seekOffsetSeconds": 0.0,

  "codec": "mp3 | opus | pcm16",
  "sampleRate": 48000,
  "channels": 2,
  "bitrateKbps": 128
}
```

不同 `kind` 的必填字段与行为：
| `kind` | 适用模式 | 必填字段 | 客户端 DSP 行为 |
| --- | --- | --- | --- |
| `tone` | AM/FM/SSB/WFM 等 | `kind` | 使用 `tx.toneHz` 生成测试音（WFM 为双音立体声信标） |
| `text` | CW/RTTY/PSK/FT8/FT4/WSPR/JT65/JT9/JS8/APRS/POCSAG/C4FM/LoRa/Olivia 等 | `kind`, `revision`, `startSample` | 从 `tx.morseText` / `tx.rttyText` / `tx.parameters.*` 合成基带，按 `startSample` 对齐 |
| `asset_audio` | AM/FM/NBFM/WFM/USB/LSB/DSB-SC/VSB/PM/PWM/PPM | `kind`, `assetId`, `mime`, `loop`, `startSample`, `seekOffsetSeconds` | 通过 HTTP 下载并缓存文件，解码为 48 kHz Float PCM，按 `startSample` 循环读取 |
| `asset_image` | SSTV | `kind`, `assetId`, `mime`, `startSample` | 下载图片缩放至目标 SSTV 分辨率并生成 `RadioSSTVCodec` 循环 PCM，按 `startSample` 播放 |
| `live_audio` | AM/FM/NBFM/WFM/USB/LSB/DSB-SC/VSB/PM/PWM/PPM | `kind`, `codec`, `sampleRate`, `channels` | 通过 WebSocket 二进制帧接收实时编码包，解码进对应 TX 的 Jitter Buffer 后送入 `RadioSceneInputs` |

#### `TransmitterDescriptor`（对应 `RadioSceneTX` + 多人元信息）
```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "ownerClientId": "client-uuid",
  "label": "BG1ABC Broadcast",
  "revision": 12,
  "tx": {
    "id": "550e8400-e29b-41d4-a716-446655440000",
    "enabled": true,
    "mode": "FM",
    "carrierHz": 100060000.0,
    "powerDB": 0.0,
    "positionKm": 1.2,
    "positionYKm": -0.5,
    "heightM": 40.0,
    "toneHz": 440.0,
    "morseText": "CQ DE ANA LINE",
    "wordsPerMinute": 20.0,
    "rttyText": "RYRYRY CQ DE ANA LINE 73",
    "parameters": { "...": "同 RadioStationParameters（可只传当前 mode 子键，缺失按默认值补齐）" },
    "antenna": { "...": "同 RadioAntennaSettings，可选" }
  },
  "source": { "...": "TxSourceDescriptor" }
}
```

#### `InterfererDescriptor`（对应 `RadioSceneInterferer` + 归属）
```json
{
  "id": "interferer-uuid",
  "ownerClientId": "client-uuid",
  "revision": 3,
  "interferer": { "...": "同 RadioSceneInterferer" }
}
```

---

### 4.2 消息列表

#### 1) 握手与房间快照
- **C → S `hello`**
  ```json
  {
    "type": "hello",
    "reqId": "1",
    "payload": {
      "protocolVersion": 1,
      "clientName": "Alice-Win",
      "platform": "windows | macos | ios",
      "roomPassword": ""
    }
  }
  ```
- **S → C `welcome`**
  ```json
  {
    "type": "welcome",
    "reqId": "1",
    "payload": {
      "clientId": "client-uuid",
      "role": "host | participant",
      "sessionToken": "opaque-token",
      "roomName": "Ana-LIne Room",
      "limits": {
        "maxTransmittersTotal": 32,
        "maxTransmittersPerClient": 4,
        "maxInterferersTotal": 8,
        "maxAssetBytes": 33554432,
        "supportedLiveCodecs": ["mp3", "opus", "pcm16"]
      },
      "serverSample": 84724358400000,
      "environment": { "...": "EnvironmentState" },
      "transmitters": [ { "...": "TransmitterDescriptor" } ],
      "interferers": [ { "...": "InterfererDescriptor" } ],
      "clients": [
        { "clientId": "client-uuid", "clientName": "Alice-Win", "platform": "windows", "role": "participant" }
      ]
    }
  }
  ```

#### 2) 时钟同步与心跳
- **C → S `clock_ping`**: `{ "t0": 1765090800100 }`
- **S → C `clock_pong`**: `{ "t0": 1765090800100, "t1": 1765090800112, "t2": 1765090800112, "serverSample": 84724358405376 }`
- 心跳：每 5 秒客户端发 `ping`（或复用 `clock_ping`），15 秒无响应则 Server 断开连接并清理该客户端拥有的 TX。

#### 3) TX 描述符同步（增 / 改 / 删）
- **C → S `tx_upsert`**：创建或全量更新自己拥有的 TX（`id` 为空则由 Server 分配 UUID）。
  ```json
  { "id": "tx-uuid", "label": "My FM", "tx": { ... }, "source": { ... } }
  ```
- **C → S `tx_patch`**：高频增量更新（旋钮拖动节流至 **20–30 Hz**），仅包含变更字段：
  ```json
  {
    "id": "tx-uuid",
    "patch": {
      "tx": { "carrierHz": 100125000.0, "powerDB": -3.5 },
      "source": { "seekOffsetSeconds": 42.0, "startSample": 84724360000000 }
    }
  }
  ```
- **C → S `tx_remove`**：`{ "id": "tx-uuid" }`
- **S → All `tx_state`**：Server 校验权限与范围（如 `carrierHz` ∈ `[1.8 MHz, 3 GHz]`）后递增 `revision` 并广播完整或增量更新（广播 `tx_upsert` / `tx_patch` / `tx_remove`）。

#### 4) 共享环境与干扰源（默认仅 `host` 可修改，或开放房间权限）
- **C → S `env_update`** → **S → All `env_update`**：更新 `EnvironmentState`。
- **C → S `interferer_upsert` / `interferer_remove`** → **S → All 同名广播**。

#### 5) RX 兴趣窗口上报（AOI，用于节省实时音频流带宽）
- **C → S `rx_interest`**（RX 调谐变化时节流发送，如 10 Hz）：
  ```json
  {
    "windows": [
      { "centerHz": 100000000.0, "halfSpanHz": 420000.0 },
      { "centerHz": 14074000.0, "halfSpanHz": 420000.0 }
    ]
  }
  ```
  - Server **始终广播**所有 TX 的控制面元数据（用于全景标记/列表显示），但**仅转发** `carrierHz` 落在客户端任一 `windows` 内的 `live_audio` 二进制帧。
  - 若客户端不发 `rx_interest`，默认订阅全部 `live_audio` 流。

#### 6) 成员事件与错误
- **S → All `client_joined` / `client_left`**：`{ "clientId": "...", "clientName": "...", "removedTxIds": [...] }`
- **S → C `error`**：`{ "code": "AUTH_FAILED | FORBIDDEN | INVALID_TX | LIMIT_EXCEEDED | NOT_FOUND", "message": "..." }`

---

## 5. 媒体面二进制帧协议（WebSocket Binary Frames）

用于 `source.kind == "live_audio"` 的低延迟推流（MP3 帧 / Opus 包 / PCM16 块）。

### 帧头布局（固定 40 字节，Little-Endian；UUID 按 RFC 4122 16 字节序）

| 偏移 | 长度 | 类型 | 字段 | 说明 |
| --- | --- | --- | --- | --- |
| `0` | 4 B | `char[4]` | `magic` | 固定 `"ALMP"` (`0x41 0x4C 0x4D 0x50`) |
| `4` | 1 B | `uint8` | `version` | 固定 `1` |
| `5` | 1 B | `uint8` | `frameType` | `1 = LIVE_AUDIO` |
| `6` | 1 B | `uint8` | `codec` | `1 = MP3`, `2 = OPUS`, `3 = PCM_S16LE` |
| `7` | 1 B | `uint8` | `flags` | bit0: `1=Stereo/0=Mono`; bit1: `DISCONTINUITY`(重置解码器); bit2: `EOS`(PTT 松开/结束推流) |
| `8` | 16 B | `uint8[16]` | `txId` | 目标 TX 的 UUID 原始字节 |
| `24` | 4 B | `uint32` | `seq` | 单调递增包序号（用于丢包检测） |
| `28` | 8 B | `int64` | `serverSample` | 本帧首样本对应的 48 kHz 服务器采样时刻 |
| `36` | 4 B | `uint32` | `payloadLen` | 载荷字节数（≤ 65536） |
| `40` | `payloadLen` | `uint8[]` | `payload` | 编码后的音频帧（建议 MP3 每包 1–2 帧即 24–48 ms；Opus 每包 20 ms） |

### 服务端转发规则
1. 校验发送者是否为 `txId` 的 `ownerClientId` 且该 TX `enabled == true`。
2. **不回环**给发送者自己（本地 TX 音频可由本地直接环回监听或省去网络往返）。
3. 仅转发给 `rx_interest` 覆盖该 TX `carrierHz` 的在线客户端。
4. 若某客户端发送队列积压超过 200 ms，Server 直接丢弃旧的 `LIVE_AUDIO` 帧，避免拖垮控制面。

---

## 6. 典型消息时序

```mermaid
sequenceDiagram
    participant A as Client A (TX)
    participant S as Server (macOS / Win)
    participant B as Client B (RX)

    A->>S: WS /ws: hello
    S-->>A: welcome (clientId, token, serverSample, roomState)
    A->>S: clock_ping (t0)
    S-->>A: clock_pong (t0, t1, t2, serverSample)

    B->>S: WS /ws: hello + rx_interest (100 MHz ± 420 kHz)
    S-->>B: welcome

    Note over A,S: 场景 1：静态 MP3 广播 / SSTV 图片
    A->>S: HTTP POST /api/v1/assets (music.mp3)
    S-->>A: 200 { assetId: "sha256..." }
    A->>S: WS: tx_upsert (mode=WFM, source.kind=asset_audio, assetId, startSample)
    S-->>B: WS: tx_upsert
    B->>S: HTTP GET /api/v1/assets/{assetId}
    S-->>B: 200 music.mp3 (本地解码并按 startSample 对齐循环)

    Note over A,S: 场景 2：实时 MP3 / Opus 语音流
    A->>S: WS: tx_upsert (mode=FM, source.kind=live_audio, codec=mp3)
    S-->>B: WS: tx_upsert
    loop 每 20~48 ms
        A->>S: WS Binary [ALMP LIVE_AUDIO txId seq serverSample payload]
        S-->>B: WS Binary [转发给窗口内订阅者]
    end
```

---

## 7. 超过 16 个 TX 槽位时的客户端映射策略

`RadioSceneEngine` 本地一次最多仿真 `RadioSceneSettings.transmitterSlots = 16` 个活跃 TX。当多人房间内总 TX 数 > 16 时，客户端按以下优先级动态挑选 16 个注入本地引擎：

1. **本地用户自己拥有的 TX**（确保自己发出的台本地始终可见/可测）。
2. **落入任一本地 RX 宽带窗口（±384 kHz）内的远端 `enabled == true` TX**，按粗略预估接收场强（`powerDB - 20*log10(max(0.25, distKm))`）降序取前 N 个。
3. 其余远端 TX 仍在房间列表 UI 中展示，但暂不占本地 DSP 槽位，直到用户调谐到其频段。

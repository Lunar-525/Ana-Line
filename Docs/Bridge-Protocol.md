# ANA-LINE Bridge Protocol (`analine-bridge/1`)

## 1. 概述

ANA-LINE Bridge 协议用于连接 Minecraft 服务端 Mod（Fabric / Forge / NeoForge）与独立的 Rust Bridge Server（`Server/BridgeServer`），完成 Phase 1 所需的握手、协议版本协商、心跳与断线重连、世界注册、设备 UUID 分配与状态同步。

本协议在信封结构、WebSocket 传输和 48 kHz UTC 采样时钟语义上沿用 [Radio 多人协议](Radio-Multiplayer-Protocol.md)（`analine-radio-mp/1`），并针对 Minecraft 世界与设备同步做了专门扩展。

---

## 2. 与现有 `analine-radio-mp/1`（C++ `Server/RadioServer`）的差异

| 维度 | `analine-radio-mp/1`（C++ `RadioServer`） | `analine-bridge/1`（Rust `BridgeServer`） |
| --- | --- | --- |
| 默认端口 | `19840` | `19841` |
| WebSocket 子协议 | `analine-radio-mp.v1` | `analine-bridge.v1` |
| 握手版本字段 | 单一 `protocolVersion: 1` | 区间协商 `minProtocolVersion` / `maxProtocolVersion`，服务端返回协商后的 `protocolVersion`；不兼容时返回 `UNSUPPORTED_PROTOCOL` 错误并关闭连接 |
| 鉴权字段 | `roomPassword` | `authToken`（可选，服务端配置 `--auth-token` 时强制校验） |
| 心跳与时钟 | `clock_ping` / `clock_pong`（5s 心跳，15s 超时） | `ping` / `pong`（携带 `t0`, `t1`, `t2`, `serverSample`，间隔与超时由 `welcome` 下发，默认 5s / 15s） |
| 领域实体 | 房间内的 `TransmitterDescriptor` / `InterfererDescriptor` / `EnvironmentState` | 多世界注册（`world_register` / `world_unregister`）与设备状态同步（`device_upsert` / `device_patch` / `device_remove` / `device_snapshot`） |
| 二进制媒体帧 | 支持 `ALMP` 40 字节帧头实时音频转发 | Phase 1 仅保留控制面 JSON 文本帧；Phase 2 起按需复用 `ALMP` 媒体帧 |

---

## 3. 传输层与 HTTP 端点

默认监听 `127.0.0.1:19841`（可通过 `--bind` / `--port` 覆盖），单端口复用 HTTP/1.1 与 WebSocket (RFC 6455)：

| 端点 | 方法 / 协议 | 用途 |
| --- | --- | --- |
| `/ws` | `WebSocket` (Subprotocol: `analine-bridge.v1`) | Bridge 控制面 JSON 文本帧 |
| `/api/v1/health` | `GET` | 存活探针，返回 `{"status":"ok"}` |
| `/api/v1/info` | `GET` | 服务版本、支持协议区间、当前在线会话数、已注册世界与设备数量 |
| `/api/v1/state` | `GET` | 实时快照（供 ANA-LINE App Radio 模块 MC Host UI 轮询显示在线会话、已注册世界列表与设备列表） |

---

## 4. 控制面 JSON 信封

所有 WebSocket 文本帧采用统一信封：

```json
{
  "type": "hello",
  "reqId": "1",
  "ts": 1765090800123,
  "payload": {}
}
```

- `type`：必填，消息类型字符串。
- `reqId`：可选，客户端请求关联 ID，服务端在对应响应或错误中回传。
- `ts`：UTC 毫秒时间戳。
- `payload`：必填，JSON 对象。

---

## 5. 消息定义

### 5.1 握手与协议版本协商

- **C → S `hello`**
  ```json
  {
    "type": "hello",
    "reqId": "1",
    "ts": 1765090800100,
    "payload": {
      "minProtocolVersion": 1,
      "maxProtocolVersion": 1,
      "clientName": "analine-mc-1.21.1-fabric",
      "platform": "minecraft-fabric",
      "modVersion": "0.1.0",
      "mcVersion": "1.21.1",
      "authToken": ""
    }
  }
  ```
- **S → C `welcome`**（协商成功）
  ```json
  {
    "type": "welcome",
    "reqId": "1",
    "ts": 1765090800102,
    "payload": {
      "sessionId": "550e8400-e29b-41d4-a716-446655440000",
      "protocolVersion": 1,
      "serverVersion": "0.1.0",
      "heartbeatIntervalMs": 5000,
      "heartbeatTimeoutMs": 15000,
      "serverSample": 84724358400000,
      "capabilities": ["world_registry", "device_sync", "clock_sync"]
    }
  }
  ```
- **版本协商规则**：
  - 服务端支持区间为 `[SERVER_MIN_PROTOCOL, SERVER_MAX_PROTOCOL]`（当前 `[1, 1]`）。
  - 交集为 `[max(clientMin, serverMin), min(clientMax, serverMax)]`。
  - 若交集非空，选择交集上界 `min(clientMax, serverMax)` 作为 `protocolVersion`。
  - 若交集为空，服务端返回 `error`（`code = "UNSUPPORTED_PROTOCOL"`，`details` 包含 `serverMinProtocolVersion`、`serverMaxProtocolVersion`）并关闭连接。

### 5.2 心跳与时钟同步

- **C → S `ping`**
  ```json
  { "t0": 1765090805100 }
  ```
- **S → C `pong`**
  ```json
  {
    "t0": 1765090805100,
    "t1": 1765090805102,
    "t2": 1765090805102,
    "serverSample": 84724358644896
  }
  ```
- 客户端按 `heartbeatIntervalMs` 发送 `ping`；若超过 `heartbeatTimeoutMs` 未收到 `pong`，主动断开并进入指数退避重连（`1s -> 2s -> 4s -> 8s -> 15s`）。
- 重连握手成功后，Java SDK 自动重新发送已注册的世界列表与本地设备状态。

### 5.3 世界注册（单活跃 World 窗口）

Bridge Server 同一时间仅维护**单个活跃 World**（新世界注册时自动替换旧世界并清理旧世界设备）。当 Mod 运行在服务端（`ServerLevel`）时，需携带原始 `seed` 字段以便后续地形与传播计算。

- **C → S `world_register`**
  ```json
  {
    "worldId": "3f2504e0-4f89-41d3-9a0c-0305e82c3301",
    "dimension": "minecraft:overworld",
    "worldName": "world",
    "seed": -4172144997902289642,
    "seedHash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "seaLevel": 63,
    "minY": -64,
    "maxY": 320
  }
  ```
- **S → C `world_registered`**
  ```json
  {
    "worldId": "3f2504e0-4f89-41d3-9a0c-0305e82c3301",
    "dimension": "minecraft:overworld",
    "revision": 1,
    "devices": []
  }
  ```
- **C → S `world_unregister`** → **S → C `world_unregistered`**
  ```json
  {
    "worldId": "3f2504e0-4f89-41d3-9a0c-0305e82c3301",
    "dimension": "minecraft:overworld"
  }
  ```

### 5.4 设备 UUID 与状态同步

- **C → S `device_upsert`**（`deviceId` 为空时由服务端分配标准 UUIDv4）
  ```json
  {
    "deviceId": "550e8400-e29b-41d4-a716-446655440000",
    "worldId": "3f2504e0-4f89-41d3-9a0c-0305e82c3301",
    "dimension": "minecraft:overworld",
    "kind": "signal_test",
    "pos": { "x": 12, "y": 90, "z": -4 },
    "state": { "lightLevel": 7, "powered": true }
  }
  ```
- **C → S `device_patch`**（局部更新 `pos` 与/或 `state` 字段）
  ```json
  {
    "deviceId": "550e8400-e29b-41d4-a716-446655440000",
    "pos": { "x": 12, "y": 91, "z": -4 },
    "state": { "powered": false }
  }
  ```
- **C → S `device_remove`**
  ```json
  { "deviceId": "550e8400-e29b-41d4-a716-446655440000" }
  ```
- **C → S `device_sync_request`** → **S → C `device_snapshot`**
  ```json
  {
    "worldId": "3f2504e0-4f89-41d3-9a0c-0305e82c3301",
    "dimension": "minecraft:overworld"
  }
  ```
- **S → Subscribers `device_state` / `device_removed`**
  - 服务端校验设备所属世界已注册、UUID 合法后递增 `revision`，向同 `(worldId, dimension)` 的在线会话广播 `device_state` 或 `device_removed`，并在发给请求者的消息中携带原 `reqId`。

### 5.5 设备遥测（S 表 / SNR / 瀑布图）与实时语音帧（Phase 2）

- **Host → MC `device_telemetry`**（JSON 控制帧，约 10 Hz）：
  ```json
  {
    "deviceId": "550e8400-e29b-41d4-a716-446655440000",
    "worldId": "3f2504e0-4f89-41d3-9a0c-0305e82c3301",
    "dimension": "minecraft:overworld",
    "rssiDbm": -63.0,
    "snrDb": 22.5,
    "sUnits": 10.5,
    "sText": "S9+10",
    "overloaded": false,
    "waterfall": [12, 18, 42, 180]
  }
  ```
- **双向 `ALMP` 二进制实时语音帧**（WebSocket Binary Frame，固定 40 字节小端帧头 + 48 kHz 单声道 PCM16LE 载荷）：
  - `magic = "ALMP"`，`version = 1`，`frameType = 1`（MC TX 麦克风上行）或 `2`（ANA-LINE RX 解调下行），`codec = 3`（`PCM_S16LE`），`deviceId`（RFC 4122 16 字节），`seq`（u32 LE），`serverSample`（i64 LE），`payloadLen`（u32 LE）。
  - Bridge Server 对合法 `ALMP` 帧执行零 DSP 低延迟转发（不回环发送者）。

### 5.6 错误消息

- **S → C `error`**
  ```json
  {
    "code": "UNSUPPORTED_PROTOCOL | AUTH_FAILED | NOT_HANDSHAKEN | INVALID_MESSAGE | WORLD_NOT_REGISTERED | NOT_FOUND",
    "message": "human readable reason",
    "details": {}
  }
  ```

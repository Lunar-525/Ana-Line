# ANA-LINE Minecraft Mod 开发交接

## 一、当前进度

电台分层工作分支为 `mc/radio-layers`，基于 `mc/phase-0`。详见 [Host 配置与电台接口](RADIO.md)。Phase 0 尚缺五个目标的单人世界验收。先从 P0 开始。
复选框表示已验证的进度。按版本记录结果，全部目标通过后再勾选整项。

## 二、支持矩阵

| MC 版本 | Fabric | Forge | NeoForge | 优先级 |
| --- | --- | --- | --- | --- |
| 1.20.1 | ✅ | ✅ | — | P0 |
| 1.21.1 | ✅ | ✅ | ✅ | P1 |

加载器版本见 [targets.json](targets.json)，Fabric 依赖见 [fabric-api.json](fabric-api.json)。

## 三、工程入口

在 `minecraft/` 目录工作。JDK 21、Gradle 8.12.1、Python 3.11+。Stonecutter 管理版本，Architectury Loom 处理加载器构建，使用 Mojang 映射。
共享代码在 `src/main/java/`，资源在 `src/main/resources/`，平台注册与元数据在 `platform/<loader>/`。
构建和运行命令见 [README](README.md)。[CI 工作流](../.github/workflows/minecraft.yml) 构建五个 JAR，执行 verify.py 并生成 Prism 包。

## 四、验收记录与下一步

五个目标已完成构建、独立服启动、放置和读回 `analine:signal_test`，日志返回 `ANALINE_OK`。测试未覆盖在线认证或玩家登录。
Forge 1.21.1 的 Loom 开发服仍有 Java 模块冲突。用官方安装器和构建后的 JAR 验证，其他四个目标使用 Loom 开发服。
本地沙箱测试使用了禁用 Unix 域套接字探测的临时 Loom 副本。仓库与 CI 使用原版。

打开 Prism 的 `ANA-LINE WIP` 分组，每个实例分别新建允许命令的创造世界，执行 `/give @s analine:signal_test`。
检查物品名、放置后的模型和发光效果，保存退出后重进，确认方块仍在。记录构建提交、日志和异常。

| 单人世界 | Fabric | Forge | NeoForge |
| --- | --- | --- | --- |
| 1.20.1 | 待测 | 待测 | — |
| 1.21.1 | 待测 | 待测 | 待测 |

## 五、Bridge 接入前核对

已阅读 [Radio 多人协议](../Docs/Radio-Multiplayer-Protocol.md) 和 [现有 C++ 协议实现](../Server/RadioServer/src/protocol.hpp)。
Phase 1 已在本仓库新建零外部依赖的 Rust Bridge Server（`Server/BridgeServer`，版本 `0.1.0`，WebSocket 子协议 `analine-bridge.v1`，默认端口 `19841`），并在 [Bridge 协议文档](../Docs/Bridge-Protocol.md) 中完整记录了握手、版本区间协商、心跳、世界注册、设备状态同步格式及其与 `analine-radio-mp/1` 的差异。

Phase 1 验证范围：
- `Server/BridgeServer`：`cargo test`（4 项单元测试 + 2 项集成测试）全部通过。
- Java SDK（`minecraft/src/main/java/org/analine/bridge/`）：已验证 `--release 17`（class major 61）与 `--release 21`（class major 65）编译通过。
- 端到端验证：`python3 minecraft/test_bridge.py` 实测 Rust Server ↔ Java SDK 握手、协议版本协商/拒绝、鉴权拒绝、心跳保活、断线指数退避重连与自动重同步、世界注册及多客户端设备 UUID 分配/更新/快照/移除广播全部通过。
- 注：本地环境未安装 Gradle，五目标 Mod JAR 的完整编译与 `verify.py` 校验由 GitHub Actions `minecraft.yml`（已新增 `bridge` 任务）执行。

## 六、许可与资产

代码和构建脚本采用 AGPL-3.0-only。原创美术、音频和品牌资产为 Copyright © 2026 Selenic Luna. All Rights Reserved.
遵守 [Mod 版权规范](../Docs/MC-Mod-Asset-Copyright-Instructions.md)。不要提交可编辑美术原稿。
新增加载器时保留双轨许可声明并用 verify.py 检查最终 JAR。第三方素材单独记录在 [第三方许可说明](../THIRD_PARTY_NOTICES.md)。

## 七、实际开发路线

### Phase 0 — 验证工程架构

- [x] 创建多加载器工程
- [x] 接入 Stonecutter
- [x] Fabric 和 Forge 同时注册测试方块
- [x] 验证独立服务器启动
- [ ] 验证单人世界
- [x] 建立自动构建矩阵

### Phase 1 — ANA-LINE Bridge

- [x] Java SDK
- [x] Rust Server 握手
- [x] 协议版本协商
- [x] 心跳与断线重连
- [x] 世界注册
- [x] 设备 UUID 与状态同步

### Phase 2 — 第一台无线电

- [x] 放置收发信机（`analine:creative_tx` / `analine:creative_rx` + 持久化 `RadioBlockEntity`）
- [x] 调节频率（`RadioDeviceScreen` 粗/细步进调频 + 服务端通过 `device_upsert` 同步完整状态）
- [x] 设置发射功率（TX 0–70 dBm / 1 mW–10 kW 任意功率，RX -20–+80 dB 增益，全调制模式与全天线参数）
- [x] PTT（GUI 按钮 + `V` 键按住发射）
- [x] S 表（`device_telemetry` 反向推送 RSSI / SNR / S 值与 64×48 实时瀑布图）
- [x] 实时语音收发（`ALMP` 40 字节二进制 PCM16LE 帧 + `BridgeVoiceAudio` 48 kHz 麦克风/扬声器）
- [x] 接入现有 ANA-LINE Radio（`MC 主机` 模式自动映射 `RadioSceneTX` / `RadioSceneRX` 并回传遥测与解调音频）

### Mod 图标

采用作者确认的 ANALINE-Mod-01-Antenna 256×256 透明 PNG。Fabric、Forge 和 NeoForge 共用 `assets/analine/icon.png`。verify.py 检查成品 JAR 的声明和文件内容。原始 ZIP 不随包发布，图标沿用美术资产许可。

### Phase 2 补充 — 电台分层

- [x] Host URL 保存、非法输入保护、损坏配置回退。Java 17 测试通过。
- [x] Rust 与 Java SDK 的主世界和下界重连、设备 UUID 与天线参数恢复。[CI #16](https://github.com/Lunar-525/Ana-Line/actions/runs/52789643406) 的 bridge 作业通过。
- [ ] 五个目标实机验收配置入口、资源包面板、区块卸载和旧面板写入保护。App 的单维度场景筛选也需在 macOS 验收。
- [ ] 独立服多人编辑消息。当前独立服报告设备，远程玩家界面仅预览。先评估 Balm 的版本和加载器依赖。

### Phase 2.5 — 中继台（MC Repeater，下阶段优先）

- [ ] 新增中继台方块与持久化 `BlockEntity`（配置上行接收频率 `rxHz`、下行发射频率 `txHz`、频差/异频模式、静噪门限 `squelchDbm` / `snrThresholdDb`、发射功率、挂机延迟 `hangTimeMs`、尾音/呼号信标）
- [ ] ANA-LINE App `MC 主机` 侧将中继台映射为成对的 RX + TX 槽位：静噪打开时自动把 RX 解调音频低延迟环回注入对应 TX（带防自激隔离/频差校验与挂机尾音），实现山顶/高塔中继覆盖
- [ ] 中继台 GUI 显示上行 S 表、静噪状态（`IDLE` / `REPEATING` / `HANG`）、实时瀑布图及频差快捷设置

### Phase 3 — 电磁环境

- [ ] Seed 地形预测
- [ ] 存档地形修正
- [ ] 天线系统
- [ ] 本底噪声
- [ ] 信道干扰
- [ ] 传播路径缓存

### Phase 4 — 模拟电视与工业联动

- [ ] CVBS
- [ ] 摄像机
- [ ] CRT
- [ ] 模拟电视发射机
- [ ] 外部音视频源
- [ ] 工业设备电磁干扰

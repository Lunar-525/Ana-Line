# ANA-LINE Minecraft Mod 开发交接

## 一、当前进度

电台分层工作分支为 `mc/radio-layers`，基于 `mc/phase-0`。详见 [Host 配置与电台接口](RADIO.md)。Phase 0 尚缺五个目标的单人世界验收。先从 P0 开始。
除 Phase 2 功能清单外，复选框表示已验证的进度。按版本记录结果，全部目标通过后再勾选整项。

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

目标是让玩家在单人世界、局域网联机和独立服务器中放置电台，通过 ANA-LINE Radio 引擎完成实时无线电通信。

**当前优先级**：先完成多人设备控制与状态同步、玩家独立音频会话，再做双机通话验收。局域网测试中，加入房主世界的玩家在 `RadioClientBridge.openScreen` 进入本地预览，修改不会提交，也没有音频和遥测。独立服的远程玩家同样受影响。

以下 A–H 按功能记录实现情况。已勾选表示已有对应实现，部分实现或待实测的项目保留空框并注明。最终验收单独记录，构建成功不能代替游戏实测。

#### A. 设备与方块

- [x] Creative TX 创造模式发射机（`analine:creative_tx`）
- [x] Creative RX 创造模式接收机（`analine:creative_rx`）
- [x] CR-9000 独立模型资源（预留 `analine:creative_trx`，四向方块、物品和静态面板）。已检查几何范围、可见面 UV 和离线预览，尚未注册或进游戏验收。
- [x] 方块与物品模型
- [x] 方块朝向与碰撞箱
- [x] 设备独立 UUID
- [x] `RadioBlockEntity` 通过 NBT 持久化配置
- [ ] （部分实现或待实测）区块加载时自动注册，卸载时自动注销
- [ ] （部分实现或待实测）方块破坏后清除 Host 对应设备
- [ ] （部分实现或待实测）世界重载后恢复设备状态

#### B. 无线电参数

- [x] 工作频率粗调与细调
- [x] TX 发射功率调节（0–70 dBm，1 mW–10 kW）
- [x] RX 接收增益调节（−20 至 +80 dB）
- [x] 调制模式选择
- [x] 天线类型选择
- [x] 天线方位角（Azimuth）
- [x] 天线俯仰角（Elevation）
- [x] 天线增益（dBi）
- [x] 电源开关
- [ ] （部分实现或待实测）服务端通过 `device_upsert` 实时同步完整参数
- [ ] （部分实现或待实测）逐项核对游戏和 Host 的参数、单位及取值范围

#### C. 服务端（Server Backend）

- [x] 世界注册
- [x] 维度识别
- [x] 上报设备坐标 X、Y、Z
- [x] 上报设备属性
- [x] Host 断线重连
- [x] 重连后恢复设备注册
- [ ] （部分实现或待实测）维护所有已加载区块的设备，避免重复注册、残留或强制加载区块
- [x] 实现局域网和独立服共用的多人设备控制数据包（`device_control` + 原版 `ClientboundBlockEntityDataPacket`）
- [x] 由服务端校验并广播设备的最终状态
- [x] 校验操作距离、权限、维度、设备类型与 UUID，拒绝旧面板写入同坐标的新设备
- [x] 处理多人同时操作同一设备时的冲突（PTT 持有者锁）
- [x] 玩家断线后释放 PTT（`player_disconnected` → `RadioBackend.releasePlayerPtt`）

#### D. 客户端（Client Frontend）

- [x] 发射机操作面板
- [x] 接收机操作面板
- [x] 频率显示与步进调节
- [x] 功率及增益显示
- [x] 调制模式显示
- [x] 天线参数调节
- [x] PTT 按钮与按住 V 键发射
- [x] S 表
- [x] RSSI、SNR 显示
- [x] 64×48 实时瀑布图
- [x] Host 连接状态指示
- [x] 设备在线状态指示
- [x] 连接失败原因和错误提示
- [x] 多人操作时实时刷新面板

#### E. 实时音频通信

- [x] 麦克风采集
- [x] PCM16LE 音频传输（`BridgeVoiceAudio`，48 kHz）
- [x] ALMP 音频协议（40 字节帧头）
- [x] 接收机音频播放
- [ ] （部分实现或待实测）验证 PTT 按下和释放能控制 Host 的实际发射状态
- [x] 为每个玩家建立独立音频会话
- [x] 路由多名玩家的麦克风音频
- [x] 绑定玩家与当前操作设备
- [x] 支持多人同时发射及接收
- [x] 音频断线恢复
- [x] 玩家离开设备后停止音频会话
- [x] 选择音频输入和输出设备

#### F. ANA-LINE Host 集成

- [x] ANA-LINE App 内置 Host
- [x] Standalone Bridge Server
- [x] WebSocket 握手与协议协商
- [x] Fabric Mod Menu 和 Forge / NeoForge Config 中配置 Host 地址
- [x] 心跳与自动重连
- [x] MC TX 映射至 `RadioSceneTX`
- [x] MC RX 映射至 `RadioSceneRX`
- [ ] （部分实现或待实测）Host 射频计算与解调音频回传
- [ ] （部分实现或待实测）通过 `device_telemetry` 实时回传遥测
- [x] 远程玩家客户端独立连接 Host
- [x] 关联玩家身份与设备操作会话
- [x] 支持 MC 服务端下发 Host 地址或玩家手动配置，明确多人环境的地址优先级
- [x] 提供连接测试按钮
- [ ] 跨机器局域网通信验收

#### G. 自定义无线电 API

- [x] 前后端职责分离
- [x] 自定义方块模型
- [x] 自定义物品模型
- [x] 资源包自定义面板配色
- [x] 第三方 Screen 注册接口
- [x] 统一设备参数提交接口
- [x] 遥测与音频访问接口
- [x] [示例资源包](examples/amber)
- [x] 自定义设备类型注册 API（`RadioDeviceRegistry` / `RadioDeviceSpec`）
- [x] 自定义设备参数范围
- [x] 自定义支持的频段与调制模式
- [x] 自定义 GUI 布局与控件（`RadioFrontend.register`）
- [x] 提供第三方附属 Mod 开发示例（见 `RADIO.md`）

#### H. 工程与兼容性

- [x] Fabric、Forge、NeoForge 支持
- [x] Stonecutter 多版本管理
- [x] 自动构建矩阵
- [x] Prism Launcher 测试实例
- [x] 官方 Antenna 图标
- [x] 代码与美术资产许可分离
- [ ] 评估 Balm 的版本、加载器依赖及跨加载器网络层接入方案，通过兼容性验证后接入
- [ ] 五个版本组合完整游戏验收

#### Phase 2 最终验收

逐个记录 MC 版本、加载器、测试环境和结果。全部适用目标通过后再勾选对应场景。

- [ ] 单人游戏。放置 TX 和 RX，完成信号收发。
- [ ] 局域网游戏。两台电脑分别操作 TX 和 RX，交换角色后均能完成语音通信。
- [ ] 独立服务器。多名远程玩家能操作各自的设备。
- [ ] 参数同步。玩家 A 修改频率，玩家 B 的面板实时显示新值。
- [ ] 射频模拟。改变频率、发射功率和接收增益，验证接收结果随之变化。
- [ ] 设备卸载。卸载区块后对应设备停止参与模拟。
- [ ] 设备恢复。重载区块后 UUID 和配置保持一致。
- [ ] Host 重启。自动重连并恢复设备与音频会话。
- [ ] 玩家掉线。发射状态和音频会话均无残留。
- [ ] 自定义设备。第三方通过公开接口制作并运行自己的电台。

**范围边界**：中继台归入 Phase 2.5。独立天线方块、馈线、Seed 地形预测、存档地形修正、地形遮挡、传播路径缓存及环境本底噪声归入 Phase 3。工业设备干扰由 Phase 3 与 Phase 4 衔接。CVBS、摄像机、CRT 和模拟电视收发归入 Phase 4。

#### 已有验证与待验事项

[CI #18](https://github.com/Lunar-525/Ana-Line/actions/runs/52791812471) 已通过五个目标的构建与 JAR 检查、Bridge 测试及 Prism 打包。

#### Mod 图标

采用作者确认的 ANALINE-Mod-01-Antenna 256×256 透明 PNG。Fabric、Forge 和 NeoForge 共用 `assets/analine/icon.png`。verify.py 检查成品 JAR 的声明和文件内容。原始 ZIP 不随包发布，图标沿用美术资产许可。

#### 电台分层验证记录

- [x] Host URL 保存、非法输入保护、损坏配置回退。Java 17 测试通过。
- [x] Rust 与 Java SDK 的主世界和下界重连、设备 UUID 与天线参数恢复。[CI #16](https://github.com/Lunar-525/Ana-Line/actions/runs/52789643406) 的 bridge 作业通过。
- [ ] 五个目标实机验收配置入口、资源包面板、区块卸载和旧面板写入保护。App 的单维度场景筛选也需在 macOS 验收。

### Phase 2.5 — 脚本化无线电控制与中继台（Lua Runtime + MC Repeater）

- [x] **Step 0：沙箱 Lua 脚本引擎（`RadioLuaRuntime`）**：零依赖指令预算（10,000 ops/帧）Lua 子集解释器，支持 `on_rx_frame(rx, tx, radio)` 回调、`radio.param` / `route_audio` / `unroute_audio` / `beep` / `timer_reset` / `timer_expired` / `set_status` 与内置 `repeater` / `cw_beacon` 脚本（5 项 Swift 单元测试通过）
- [x] **开发者专属硬件角色 `RadioDeviceSpec.Role`（`RX` / `TX` / `TRX`）**：角色仅由开发者在注册设备规范时定义，玩家 GUI 不可修改
- [x] 新增中继台方块（`analine:repeater`，`Role.TRX`）与持久化 `BlockEntity`（保存上行 `rxHz`、下行 `txHz`、静噪门限 `squelchDbm` / `snrMinDb`、发射功率、挂机延迟 `hangMs`、Lua 预设/自定义脚本及区块强加载开关）
- [x] **区块强加载（`RepeaterChunkForcer`）**：按维度+区块引用计数调用 `ServerLevel.setChunkForced`，确保远距中继台区块常驻加载并在破坏/关闭时释放
- [x] **世界空间方块发声与声学拾音（`WorldRadioAudio` + `BridgeVoiceAudio`）**：方块状态持久化并在区块加载后自动保持运行（无需打开 GUI），区块卸载后停止；声音由世界中的通电 RX/TRX 方块发出（24 格距离衰减 + 立体声方位感），且玩家听到的世界内电台声会与麦克风采集混合后送入 TX；纯 TX 仅允许玩家在 GUI 交互距离内工作，关闭 GUI 或离开方块范围立即停止 PTT
- [x] ANA-LINE App `MC 主机` 侧将 `TRX` / `repeater` 映射为成对的 RX + TX 槽位：由 Lua 驱动动态启停 TX、零跳 RX→TX 解调音频环回注入、频差防自激校验与挂机尾音（Roger Beep），并回传实时 Lua 状态
- [x] 中继台 GUI 显示上行 S 表、实时 Lua 状态（`IDLE` / `REPEATING` / `HANG` / `OFFSET_ERR`）、64×48 瀑布图、频差快捷按钮、Lua 预设切换/自定义编辑框及区块强加载开关
- [ ] （待实机验收）游戏内验证中继台跨距离异频语音中继、离开区块后强加载保活、方块 3D 发声与声学拾音、离开 TX 自动断 PTT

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

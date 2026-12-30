# ANA-LINE 电台开发与换肤

## 连接 Host

Fabric 客户端可选装 [Mod Menu](https://modrinth.com/mod/modmenu)，在 Mods → ANA-LINE → 配置中修改 Host。Forge 和 NeoForge 使用自带的模组列表 → ANA-LINE → Config。

填写完整地址，例如 `ws://127.0.0.1:19841/ws`。也支持 `wss://`。点完成后重启游戏。重置按钮恢复默认值，需点完成才保存。只连接信任的 Host，连接后会发送世界种子、设备坐标与状态。跨公网使用 WSS。

- 单人世界读取实例目录的 `config/analine-host.txt`。地址不接受用户信息、查询串或片段。无效输入不会覆盖原值。
- 独立服忽略玩家配置。两种环境均优先使用 JVM 参数 `-Danaline.bridge.url=...`，其次为 `ANALINE_BRIDGE_URL`。可通过 `ANALINE_BRIDGE_ENABLED=false` 禁用。
- 如需认证，请同时指定部署地址和 `ANALINE_BRIDGE_TOKEN`。菜单选择非默认地址时不会自动转发部署令牌。请勿把令牌写进资源包。

## 玩家资源包

将 [amber](examples/amber) 整个文件夹放入实例的 resourcepacks 目录，启用后重开电台。示例引用原版模型，覆盖 RX 的方块和物品展示，并修改 TX/RX 面板。替换外观不会改变碰撞箱、设备身份、射频行为或配方。

所有路径均相对资源包中的 `assets/analine/`。使用自己的美术素材，原项目美术许可见 [资产许可](../LICENSE-ASSETS.txt)。

| 用途 | 覆盖路径 |
| --- | --- |
| TX 两格模型 | `models/block/creative_tx_lower.json`、`models/block/creative_tx_upper.json` |
| RX 方块模型 | `models/block/creative_rx.json` |
| 物品模型 | `models/item/creative_tx.json`、`models/item/creative_rx.json` |
| 方向和上下半部 | `blockstates/creative_tx.json`、`blockstates/creative_rx.json` |
| 面板 | `radio/creative_tx.json`、`radio/creative_rx.json` |

面板字段均可省略。title 最多 32 个 UTF-16 单元，background、accent、frequency 使用 #AARRGGBB。screen 选择客户端已注册的界面，未安装对应附属 Mod 时回退到默认面板。每次打开时读取资源。F3+T 后重新打开可预览。每种设备使用当前资源包栈中优先级最高的定义。

## 附属 Mod

仅在客户端初始化时注册。资源包中写入 `"screen": "myradio:desktop"` 即可选用下例。可以返回自己的 Screen。

```java
RadioFrontend.register("myradio:desktop", session -> new RadioDeviceScreen(session));
```

自定义 Screen 通过 session.telemetry() 和 session.waterfall() 读取仪表，通过 session.monitor(boolean) 和 session.microphone(boolean) 切换音频。关闭时释放 PTT、麦克风和监听。session.preview() 为 true 时不连接音频。修改会话副本后提交。不要从渲染线程获取 ServerLevel 或直接调用 Bridge SDK。

```java
RadioDeviceData edit = session.initial().copy();
edit.setFrequencyHz(100_000_000);
session.submit().accept(edit);
```

这是已有 TX/RX 的展示和控件扩展接口。新增注册 ID、方块几何行为或设备类型仍需编写 Mod。当前单人世界支持提交，远程多人界面仅供预览，尚需实现客户端到独立服的消息传输。

## 服务端与 Host

- RadioBlockEntity 在挂载、属性变化时通过 RadioBackend 上报。破坏或卸载时撤销登记。TX 只使用下半部坐标。PTT 在存档重载时复位。
- 服务端在主线程验证玩家、交互权限、距离、维度、已加载区块、类型和 UUID。旧面板不能写入同坐标新设备。Host 收到 worldId、dimension、deviceId、kind、pos 和 state。state 包含 Hz、模式、天线类型、方位角、仰角、dBi、电源，以及 TX 的 dBm 和 PTT 或 RX 的增益 dB。
- Bridge 在同一存档中维护多个维度。重连先注册各维度，再重试离线移除和重发本地设备。切换存档会清空之前的维度。Rust 快照的 worlds 和 devices 保留全量，world 优先选择有设备的主世界，其次选择有设备的其他维度。App 当前只模拟选中维度。
- 游戏验收时在主世界和下界各放一台设备，记录 UUID。在另一维度观察区块卸载和重载，再断开 Host、移除设备并重连。确认快照不复活已移除设备，剩余设备参数保持不变。另测旧面板、资源包回退、取消和重置配置。

## 库选型

按 Modrinth 正式版文件核对目标加载器。以下为候选版本，未加入运行依赖，仍需用项目锁定的加载器逐一实测。

| 库 | 1.20.1 Fabric / Forge | 1.21.1 Fabric / Forge / NeoForge | 建议 |
| --- | --- | --- | --- |
| [Balm](https://modrinth.com/mod/balm/versions) | 7.3.44 | 21.0.68 | 优先评估多人编辑的网络消息与生命周期事件。保留 Stonecutter 和 Loom。 |
| [GeckoLib](https://modrinth.com/mod/geckolib/versions) | 4.8.6 | 4.9.6 | 需要实体表针、旋钮或折叠天线动画时再接入。 |
| [Cloth Config](https://modrinth.com/mod/cloth-config/versions) | 11.1.165 | 15.0.166 | 配置项增多后再考虑。单个地址输入框使用原版控件即可。 |

Architectury API 与 Resourceful Lib 在此次查询中缺少 1.21.1 Forge 正式包。Architectury Loom 是构建工具，两者可以独立选择。

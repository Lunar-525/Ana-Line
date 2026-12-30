# ANA-LINE 电台包规范 v1（Radio Pack Specification）

> 设计定位：**介于纯资源包与附属 Mod 之间的中间形态（类 TaCZ 枪包）**。  
> 创作者只需打包一个**文件夹或 `.zip` 压缩包**放入 `config/analine/radiopacks/`，**无需编写或编译任何 Java 代码**，即可新增一台拥有独立硬件参数、频段边界、默认脚本行为、3D 模型与控制面板风格的无线电设备。

---

## 1. 目录结构（支持文件夹或 `.zip`）

将电台包直接放入游戏实例目录的 `config/analine/radiopacks/<pack_name>/` 或 `config/analine/radiopacks/<pack_name>.zip`：

```text
my_ham_pack/                          # 或 my_ham_pack.zip
├── radiopack.meta.json               # [必填] 包元数据
├── data/
│   └── myham/                        # 你的命名空间（[a-z0-9_.-]+）
│       ├── radios/
│       │   ├── ic7300_hf.json        # [必填] 电台硬件与行为定义（可放多个）
│       │   └── mountain_rpt.json
│       └── scripts/                  # [可选] 外部 Lua 行为脚本
│           └── crossband_rpt.lua
└── assets/
    └── myham/                        # [可选] 视觉与本地化资源
        ├── models/
        │   ├── block/ic7300_hf.json  # Blockbench 导出的方块模型
        │   └── item/ic7300_hf.json   # 物品模型
        ├── textures/
        │   └── block/ic7300_hf.png   # 贴图
        ├── radio/
        │   └── ic7300_hf.json        # 面板配色 / 标题 / 自定义 Screen 覆盖
        └── lang/
            ├── en_us.json
            └── zh_cn.json
```

---

## 2. `radiopack.meta.json`（必填）

位于包根目录，声明包身份与版本：

```json
{
  "schema_version": 1,
  "pack_id": "myham",
  "name": "My Amateur Radio Pack",
  "version": "1.0.0",
  "author": "Callsign_BG1XYZ",
  "license": "CC-BY-NC-4.0",
  "description": "HF/VHF amateur transceivers and mountain repeaters for ANA-LINE."
}
```

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `schema_version` | 是 | 固定为 `1` |
| `pack_id` | 是 | 包唯一标识，匹配 `[a-z0-9_.-]+` |
| `name` | 是 | 显示名称（≤ 64 字符） |
| `version` | 是 | 语义化版本号（如 `"1.0.0"`） |
| `author` | 否 | 作者名 / 呼号 |
| `license` | 否 | 资产许可声明 |
| `description` | 否 | 简介 |

---

## 3. 电台定义 `data/<namespace>/radios/<id>.json`（必填）

每个 JSON 文件定义一台独立电台。设备完整 ID 为 `<namespace>:<id>`（或由文件内 `id` 字段显式指定）。

```json
{
  "id": "myham:ic7300_hf",
  "display_name": "IC-7300 HF Transceiver",
  "role": "TRX",
  "frequency_hz": {
    "min": 1800000,
    "max": 54000000,
    "default_rx": 14270000,
    "default_tx": 14270000
  },
  "tx_power_dbm": {
    "min": 0,
    "max": 50,
    "default": 40
  },
  "rx_gain_db": {
    "min": -20,
    "max": 40,
    "default": 0
  },
  "modes": ["USB", "LSB", "CW", "AM", "FM", "FT8", "RTTY"],
  "default_mode": "USB",
  "antennas": ["Half-wave dipole", "Quarter-wave whip", "Yagi (directional)"],
  "default_antenna": "Half-wave dipole",
  "chunk_force_load_default": false,
  "script": {
    "preset": "repeater",
    "script_file": "data/myham/scripts/crossband_rpt.lua",
    "lua": ""
  },
  "panel": {
    "title": "IC-7300 HF",
    "screen": "analine:default",
    "background": "#F014171C",
    "accent": "#FF39D3FF",
    "frequency": "#FF8BE9FD",
    "show_waterfall": true,
    "show_s_meter": true,
    "show_advanced_lua": true
  },
  "model": "myham:block/ic7300_hf"
}
```

### 字段规范与约束

1. **硬件角色 `role`（必填，仅创作者/包定义，玩家 GUI 不可修改）**：
   - `"RX"`：纯接收机（区块加载后自动运行，世界空间 3D 发声）。
   - `"TX"`：纯发射机（仅玩家交互 GUI 且在 8 格范围内可发射，关闭/离开即断 PTT）。
   - `"TRX"`：收发一体 / 中继台（在 ANA-LINE Host 侧映射为成对 RX+TX，可由内置预设或 Lua 脚本驱动）。
2. **射频参数边界（服务端强制校验）**：
   - `frequency_hz.min` / `max`：允许调谐范围（Hz，需 `1000 <= min <= max <= 10e9`）。
   - `tx_power_dbm.min` / `max`：发射功率上下限（dBm，范围 `-30..80`）。
   - `rx_gain_db.min` / `max`：接收 LNA 增益上下限（dB，范围 `-40..100`）。
   - `modes` / `antennas`：非空字符串数组，限定该机型支持的调制模式与天线类型。
3. **行为脚本 `script`（可选，开箱即用 + KDE 精神）**：
   - 一般机型可完全省略 `script`（`TRX` 默认使用内置 `repeater` 预设，开箱即用）。
   - `preset`：`"repeater"` | `"cw_beacon"` | `"custom"`。
   - `script_file`：指向包内相对路径（如 `data/myham/scripts/xxx.lua`），加载器会校验相对路径并拒绝 `..` 或绝对路径穿越。
   - `lua`：内联 Lua 代码（优先级低于 `script_file`）。脚本运行在 ANA-LINE 沙箱解释器中（每帧 10,000 指令预算，无文件/网络访问）。
4. **面板 `panel`（可选）**：
   - `title`：≤ 32 UTF-16 字符。
   - `background` / `accent` / `frequency`：`#AARRGGBB` 8 位十六进制颜色。
   - `screen`：默认 `"analine:default"`，也可指向附属 Mod 注册的自定义 Screen ID（未安装时自动回退默认界面）。
   - `show_waterfall` / `show_s_meter` / `show_advanced_lua`：控制面板功能区显隐（默认均为 `true`）。

---

## 4. 安全与联机约定

- **单包故障隔离**：单个电台包 JSON 格式错误或脚本路径非法时，仅跳过该条目并记录错误到 `RadioPackRegistry.errors()`，不会导致游戏崩溃或影响其他电台包。
- **路径安全**：`script_file` 禁止包含 `..`、反斜杠或绝对路径，且仅允许读取 `.lua` 文本（上限 32 KB）。
- **禁止敏感信息**：禁止在电台包中写入 `ANALINE_BRIDGE_TOKEN` 或私有服务器凭据。
- **联机一致性**：多人服务器以服务端加载的 `RadioDeviceSpec` 为准进行参数校验；客户端安装同一电台包后获得完整模型、贴图与面板外观（未安装客户端回退默认外观与面板，不影响通信功能）。
- **版权规范**：请勿将 `.bbmodel` / `.psd` / `.aseprite` 等可编辑美术原稿打包进发布的电台包 ZIP，并避免直接再分发 `assets/analine/**` 保留版权资产。

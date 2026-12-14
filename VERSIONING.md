# AnaLine Versioning Policy（版本号规范）

> **致所有开发者与 AI Agent**：在执行版本号变更、打包、打 Tag 或发布 GitHub Release 时，**必须严格遵守本文件规范**。

AnaLine 遵循 **[Semantic Versioning 2.0.0（语义化版本控制）](https://semver.org/)** + **预发布标识（Pre-release Identifier）**。

---

## 1. 版本号格式

```text
vMAJOR.MINOR.PATCH[-PRERELEASE.N]
```

| 载体 | 格式约定 | 示例 |
| :--- | :--- | :--- |
| Git Tag / GitHub Release | 带 `v` 前缀 | `v0.2.0-alpha.1`、`v1.0.0` |
| macOS `Info.plist` (`CFBundleShortVersionString`) | 不带 `v` 前缀 | `0.2.0-alpha.1`、`1.0.0` |
| macOS `Info.plist` (`CFBundleVersion`) | 构建时刻 Unix 秒（大写十六进制） | `6B1FD79B` |
| DAW 插件 `Plugins/RadioDAW/CMakeLists.txt` (`VERSION`) | 三段数字 `MAJOR.MINOR.PATCH` | `0.2.0`、`1.0.0` |
| 发布包文件名 | `AnaLine-v<VERSION>-<ARCH>.<ext>` | `AnaLine-v0.2.0-alpha.1-arm64.dmg` |

---

## 2. 各段语义与递增规则

### `MAJOR`（主版本号）
- **`0`**：公开测试 / 预览阶段（`0.x.y`）。核心架构、`.analine` 会话格式、多人电台协议（`analine-radio-mp`）或 DAW 插件共享内存 ABI 仍可能演进。
- **`1` 及以上**：正式稳定版。仅在引入不兼容的破坏性变更（会话格式不兼容、协议破坏性升级、插件 ABI 变更等）时递增，同时重置 `MINOR = 0`、`PATCH = 0`。

### `MINOR`（次版本号）
- **在 `0.x` 阶段**：引入**里程碑级新子系统、重大架构能力或核心物理模型重构**时递增（例如新增多人联机系统、DAW VST3/AU 插件生态、物理单位校准 RF 模型、全新工作区等）。
- **在 `1.x+` 阶段**：新增向下兼容的功能时递增，同时重置 `PATCH = 0`。

### `PATCH`（修订号）
- 仅包含 Bug 修复、性能优化、UI/文案微调或文档更新，不引入新子系统或协议变更时递增（主要适用于无预发布后缀的正式版本）。

### 预发布标识（`-PRERELEASE.N`）
- **`-alpha.N`**：早期功能开发与快速验证阶段。功能面持续扩展，允许存在已知限制、本地 ad-hoc 签名或配置迁移。
- **`-beta.N`**：当前次版本目标功能基本冻结，进入稳定性、跨平台兼容性与性能打磨阶段。
- **`-rc.N`**：候选发布版（Release Candidate）。无严重缺陷即可去掉后缀发布对应的正式版。

#### 预发布递增规则
1. 同一 `MAJOR.MINOR.PATCH` 下的演进顺序：
   `alpha.1` → `alpha.2` → … → `beta.1` → `beta.2` → … → `rc.1` → 正式版（去掉后缀）。
2. 当 `MINOR` 或 `MAJOR` 递增时，预发布序号**重置为 `.1`**（例如 `v0.1.0-alpha.1` → `v0.2.0-alpha.1`）。
3. 同一 `0.x` 次版本内仅做修复、交互微调或局部增强时，递增预发布序号（如 `v0.2.0-alpha.1` → `v0.2.0-alpha.2`）；引入新的里程碑级子系统时，递增 `MINOR`（如 `v0.2.0-alpha.1` → `v0.3.0-alpha.1`）。

---

## 3. 版本演进记录与示例

| 版本号 | 类型 | 说明 |
| :--- | :--- | :--- |
| `v0.1.0-alpha.1` | 首个公开 Alpha | 模拟地面电视、多台站无线电场景、胶片/磁带/SSTV/JPEG/3GP 等核心工作区。 |
| `v0.2.0-alpha.1` | Minor 递增（新子系统） | 新增 DAW VST3/AU 无线电插件生态、多人联机无线电服务端与 `analine-radio-mp/1` 协议、物理单位校准 RF 模型与 DSP 基准测试窗口。 |
| `v0.2.0-alpha.2` | 预发布迭代（示例） | `0.2.0` 周期内的 Bug 修复、UI 优化或小幅增强。 |
| `v0.2.0-beta.1` | 阶段跃迁（示例） | `0.2.0` 功能冻结，进入稳定性与兼容性测试。 |
| `v1.0.0` | 正式版（示例） | 核心模块、会话格式、多人协议与 DAW 插件 ABI 稳定。 |

---

## 4. 发布检查清单（Agent / Maintainer Checklist）

每次发布新版本时，请按顺序同步以下位置：

1. **确定版本号**：对比上一 Tag 的 `git log`，按第 2 节规则确定目标版本号 `vX.Y.Z[-prerelease.N]`。
2. **同步元数据**：
   - `Scripts/build-app.sh`：更新默认 `APP_VERSION`（不含 `v`）。
   - `Plugins/RadioDAW/CMakeLists.txt`：更新 `project(AnaLineRadioDAW VERSION X.Y.Z ...)`。
   - `README.md`、`Website/index.html`、`Website/data.js`：更新最新版本下载链接与文案。
3. **构建与打包**：
   - 运行 `./build.sh --release` 生成 `build/AnaLine.app`（内含 `AnaLineRadioServer`）。
   - 使用 CMake/Ninja 构建 `Plugins/RadioDAW` 生成 VST3 & AU 插件包。
   - 在 `build/release/v<VERSION>/` 下打包 `.dmg`、`.zip`（含 DAW 插件压缩包）、`SHA256SUMS.txt` 与 `RELEASE_NOTES.md`。
4. **提交、打 Tag 并发布**：
   - 提交元数据与文档变更至 `main`。
   - 创建 annotated tag：`git tag -a v<VERSION> -m "Release v<VERSION>"` 并推送到 `origin`。
   - 在 GitHub Releases 创建对应 Release（带预发布后缀时必须标记 `prerelease: true`），上传全部打包产物与校验和文件。

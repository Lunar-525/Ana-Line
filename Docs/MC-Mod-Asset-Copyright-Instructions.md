# Agent Instructions: ANA-LINE Minecraft Mod 美术资源版权保护规范

> **适用对象**：所有在 `mc/*` 分支（如 `mc/phase-0` 及后续阶段）上开发、构建或发布 `minecraft/` 子工程的 AI Agent 与开发者。
> **版权主体**：`Copyright © 2026 Selenic Luna. All Rights Reserved.`
> **生效时机**：必须在向公开仓库提交任何原创贴图、模型、图标或音效**之前**完成以下配置。

---

## 1. 授权边界（强制规则）

ANA-LINE Minecraft Mod 采用**代码与美术分离的双轨授权**：

- **源代码与构建脚本**（`minecraft/src/main/java/**`、`minecraft/platform/*/java/**`、`*.gradle`、`*.py` 等）：采用仓库根目录的 **GNU AGPLv3**（`AGPL-3.0-only`）。
- **原创美术、音频与品牌资产**（`minecraft/src/main/resources/assets/analine/**` 下的贴图 `textures/`、模型 `models/`、音效 `sounds/`、粒子、GUI 贴图、Mod 图标 `icon.png` / `logo.png` 等）：**Copyright © 2026 Selenic Luna. All Rights Reserved.**，**不在 GNU AGPLv3 授权范围内**。
- **品牌与商标**：`AnaLine`、`ANA-LINE`、`AsyncAlter`、`XunYi`（讯易）名称与视觉标志受根目录 [TRADEMARK.md](../TRADEMARK.md) 保护（援引 GNU AGPLv3 §7(c)、§7(e)）。第三方修改并分发 fork 时必须移除或替换官方图标、名称与美术资产。

---

## 2. `mc/phase-0` 必须立即执行的改动清单

在 `mc/phase-0`（或任何首个含 `minecraft/` 的分支）上，Agent 必须按以下 6 项完成配置：

### 2.1 创建资产目录版权文件
新建 `minecraft/src/main/resources/assets/analine/LICENSE`（该路径会自动随资源打包进每个 `.jar` 的 `assets/analine/LICENSE`）：

```text
Copyright © 2026 Selenic Luna. All Rights Reserved.

All original artwork, textures, 3D models, block/item icons, GUI graphics,
particles, sounds, and brand marks under `assets/analine/` are proprietary
assets of Selenic Luna and are NOT covered by the GNU AGPLv3 license that
applies to the mod's source code.

Without prior written permission from Selenic Luna:
  - You may NOT copy, modify, extract, redistribute, sublicense, or reuse
    these assets in other mods, forks, resource packs, or commercial works.
  - Forks distributing modified builds of the AGPLv3 source code must remove
    or replace these proprietary assets and official brand marks.

Permitted community uses:
  - Unmodified official builds of ANA-LINE may be included in public modpacks
    with attribution and without rehosting outside official distribution platforms.
  - Players may create and distribute original, from-scratch resource packs
    targeting ANA-LINE asset paths, provided no original ANA-LINE textures or
    models are copied or redistributed.
```

### 2.2 更新三端加载器元数据（禁止仅写 `AGPL-3.0-only`）
将以下 3 个文件中的 `license` 字段统一更新，明确标注代码与美术分离：

1. `minecraft/platform/fabric/resources/fabric.mod.json`：
   ```json
   "license": "AGPL-3.0-only (Code), All Rights Reserved (Assets)"
   ```
2. `minecraft/platform/forge/resources/META-INF/mods.toml`：
   ```toml
   license="AGPL-3.0-only (Code), All Rights Reserved (Assets)"
   ```
3. `minecraft/platform/neoforge/resources/META-INF/neoforge.mods.toml`：
   ```toml
   license="AGPL-3.0-only (Code), All Rights Reserved (Assets)"
   ```

> 后续每当 Stonecutter 新增 MC 版本或加载器模板时，**同样禁止写裸 `AGPL-3.0-only`**。

### 2.3 在 `minecraft/build.gradle` 中把版权文件打进 `.jar` 根目录
在 `minecraft/build.gradle` 的 `jar` 任务（以及 `remapJar` 等最终产物任务）中，确保每个产出的 `.jar` 根目录包含：
- 仓库根目录的 `LICENSE`（代码 AGPLv3）
- 仓库根目录的 `LICENSE-ASSETS.txt`（美术 All Rights Reserved，如该分支已同步主分支；否则附带 `src/main/resources/assets/analine/LICENSE` 并命名为 `LICENSE-ASSETS.txt`）
- 仓库根目录的 `TRADEMARK.md`（若存在）

示例（按需适配当前 Gradle / Loom 任务）：
```groovy
tasks.named('jar') {
    from(rootProject.file('../LICENSE')) { into('') }
    if (rootProject.file('../LICENSE-ASSETS.txt').exists()) {
        from(rootProject.file('../LICENSE-ASSETS.txt')) { into('') }
    } else {
        from(rootProject.file('src/main/resources/assets/analine/LICENSE')) {
            rename { 'LICENSE-ASSETS.txt' }
        }
    }
    if (rootProject.file('../TRADEMARK.md').exists()) {
        from(rootProject.file('../TRADEMARK.md')) { into('') }
    }
}
```

### 2.4 在 `minecraft/.gitignore` 中屏蔽可编辑美术原稿
向 `minecraft/.gitignore` 追加以下条目，防止高精度源文件意外推送到公开仓库：

```gitignore
# Proprietary raw art sources (keep local or in a private repository)
*.bbmodel
*.aseprite
*.ase
*.psd
*.psb
*.xcf
*.kra
*.blend
*.blend1
```

### 2.5 在 `minecraft/README.md` 补充许可章节
在 `minecraft/README.md` 末尾新增「许可与版权」段落，写明：
- 代码与构建脚本：GNU AGPLv3
- `assets/analine/` 原创美术、音频与品牌资产：`Copyright © 2026 Selenic Luna. All Rights Reserved.`

### 2.6 在 `minecraft/verify.py` 增加自动化防回归检查
在 `minecraft/verify.py` 检查构建产出的 `.jar` 时，增加两条断言：
1. `.jar` 内必须存在 `assets/analine/LICENSE` 与根目录 `LICENSE-ASSETS.txt`。
2. `.jar` 内的 `fabric.mod.json` / `META-INF/mods.toml` / `META-INF/neoforge.mods.toml` 中的 `license` 字段必须包含 `All Rights Reserved`，不得退化为裸 `AGPL-3.0-only`。

---

## 3. 后续所有 Phase 的红线规则（Agent 长期遵守）

1. **严禁提交原稿**：任何时候都不得将 `.bbmodel`、`.aseprite`、`.psd`、`.blend` 等源文件提交到公开 Git 仓库。
2. **严禁扩大 AGPLv3 范围**：不要在 README、元数据、CI 发布配置（Modrinth / CurseForge）或注释中把美术、贴图、模型、音效或品牌图标归入 AGPLv3。
3. **发布平台一致性**：在 Modrinth / CurseForge 配置项目许可时，使用 Custom License 指向仓库的双轨许可说明（或明确标注 `Code: AGPL-3.0-only / Assets: All Rights Reserved`）。
4. **第三方素材隔离**：若引入任何第三方 CC0 / MIT / CC-BY 贴图或音效，必须单独记录在 `THIRD_PARTY_NOTICES.md` 并标明文件路径，不得与 Selenic Luna 的原创 `All Rights Reserved` 资产混写。
5. **分支合并注意**：`mc/*` 分支从 `main` 合并后，应继承根目录的 `LICENSE-ASSETS.txt` 与 `TRADEMARK.md`，保持本体与 MOD 的版权主体（`Copyright © 2026 Selenic Luna`）与条款完全一致。

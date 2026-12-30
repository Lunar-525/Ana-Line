# ANA-LINE Minecraft · Radio

[开发路线与接手说明](INSTRUCTIONS.md) · [Host 配置、换肤与电台接口](RADIO.md)

独立 Gradle 工程。使用 JDK 21、Gradle 8.12.1、Python 3.11+。
Stonecutter 管理版本，Architectury Loom 使用 Mojang 映射，每次选择一个加载器。
共享方块在 src/main，平台注册入口和元数据在 platform。Fabric 需要 Fabric API 的 registry-sync 模块。无需安装 Architectury API。
targets.json 固定五个组合。1.20.1 输出 Java 17 字节码，1.21.1 输出 Java 21 字节码。

## 在 minecraft 目录构建

```sh
gradle --configure-on-demand -Ploom.platform=fabric :1.20.1:build
python3 verify.py 1.20.1 fabric
gradle --configure-on-demand -Ploom.platform=forge :1.20.1:build
python3 verify.py 1.20.1 forge
```

P1 改用 1.21.1 和 fabric、forge 或 neoforge。请串行切换本地加载器。
GitHub Actions 分别构建五个目标并检查 jar。产物位于 versions/<mc>/build/<loader>/libs/。
不要将构建成功视为游戏验收通过。

## 独立服务器

阅读并同意 [Minecraft EULA](https://aka.ms/MinecraftEULA) 后，在 Linux 或 macOS 执行以下命令。
脚本为该目标新建仅监听本机的测试服，等待启动后放置方块并读取其 ID，再停服。
重测前将 versions/<mc>/run/smoke-<loader> 移到备份目录。保留日志用于排查。

```sh
python3 smoke.py 1.20.1 fabric --accept-eula
```

## Prism Launcher 与单人验收

关闭 Prism，确认使用默认 instances 子目录。将五个 CI 压缩包中的 jar 放到同一目录。
以下是 macOS 默认路径。使用 --jars 时会从 Fabric Maven 下载并验证两版 Fabric API。省略 --jars 可先建空实例。脚本备份已有分组，拒绝接管同名实例。

```sh
python3 prism.py "$HOME/Library/Application Support/PrismLauncher" --jars ./jars
```

打开 ANA-LINE WIP，优先验证 1.20.1 两个实例，再验证 1.21.1 三个实例。
选择对应 Java，进入允许命令的新创造世界，执行 `/give @s analine:signal_test`。
放置橙色发光方块，检查物品名、方块模型与光照，保存退出，重新进入确认方块仍存在。
逐项记录客户端日志及测试结果。不要跨加载器复用存档。

CI 的 ANA-LINE-WIP-Prism 压缩包包含已配置的独立数据目录 PrismLauncher、安装脚本和 jars。
使用已有启动器时，在解压目录按上述命令运行脚本合并分组，切勿直接覆盖原有 instgroups.json。
使用独立数据目录时，可以在启动 Prism 时用 --dir 指向解压后的 PrismLauncher 目录。

### Forge 1.21.1 的服务端验证

当前 Loom 的 1.21.1 Forge 开发服启动路径存在 Java 模块冲突。此组合改用官方 Forge 52.0.28 安装器，在新目录中安装独立服并加载构建后的 JAR。请先从 Forge 官网取得对应版本的官方安装器，确认同意 EULA 后执行以下命令。

```sh
python3 smoke.py 1.21.1 forge --forge-installer ~/Downloads/forge-1.21.1-52.0.28-installer.jar --accept-eula
```

另外四个目标用 Loom 的 runServer。成功标准为启动完成、放置方块、条件执行返回 ANALINE_OK、正常停服。服务器测试没有覆盖客户端渲染、存档重载或在线玩家登录。

## Bridge Server 与 Phase 1 端到端测试

Rust Bridge Server 位于 `../Server/BridgeServer`（零外部依赖，默认监听 `127.0.0.1:19841`，协议见 [Bridge-Protocol.md](../Docs/Bridge-Protocol.md)）。
运行以下命令可一次性执行 Rust 单元/集成测试、Java 17/21 SDK 编译校验及实时 WebSocket 端到端测试：

```sh
python3 test_bridge.py
```

在 Minecraft 服务端中，Mod 默认会自动连接本机 ANA-LINE App 的 **Radio → MC Host**（`ws://127.0.0.1:19841/ws`），无需手动配置任何 JVM 参数；如未开启 MC Host，Mod 会在后台静默退避重连，不影响离线单人或 Phase 0 验收。如需覆盖地址、设置令牌或关闭自动连接，可使用：

```sh
ANALINE_BRIDGE_URL=ws://127.0.0.1:19841/ws ANALINE_BRIDGE_TOKEN=optional-secret
# 或关闭自动连接：ANALINE_BRIDGE_ENABLED=false
```

## 许可与版权

源代码、构建脚本和文档使用 [GNU AGPLv3](../LICENSE)（AGPL-3.0-only）。

`assets/analine/` 下的原创美术、模型、音频和品牌资产不在 AGPLv3 授权范围内。
Copyright © 2026 Selenic Luna. All Rights Reserved.

分发修改版时请移除或替换官方美术与品牌标识。整合包收录及原创资源包的使用范围见
[Mod 资产许可](src/main/resources/assets/analine/LICENSE)、[美术版权声明](../LICENSE-ASSETS.txt)
和[商标政策](../TRADEMARK.md)。第三方资源遵循各自的许可。

# AnaLineRadioServer (C++20 Headless Server)

跨平台（macOS / Windows / Linux）零第三方依赖的 C++20 无头服务端，实现 [Radio-Multiplayer-Protocol.md](../../Docs/Radio-Multiplayer-Protocol.md)（`analine-radio-mp/1`）。

- 单端口（默认 `19840`）同时提供 HTTP/1.1（`/api/v1/info`、`/api/v1/assets`）与 RFC 6455 WebSocket（`/ws`）
- 零外部库依赖（纯 C++20 STL + POSIX sockets / Winsock2 + 内置 SHA-1 / SHA-256 / Base64 / JSON DOM）
- 仅转发控制面 TX 描述符、静态媒体资产（SHA-256 去重 + LRU + ETag 304）与 40B `ALMP` 实时音频二进制帧（支持 `rx_interest` 频段 AOI 过滤）

## 编译

### macOS / Linux (clang++)
```bash
mkdir -p build/RadioServer
clang++ -std=c++20 -Wall -Wextra -Wpedantic -O2 \
  -IServer/RadioServer/src \
  Server/RadioServer/src/main.cpp Server/RadioServer/src/server.cpp \
  -o build/RadioServer/AnaLineRadioServer -lpthread
```

### Windows / macOS / Linux (CMake)
```bash
cmake -S Server/RadioServer -B build/RadioServer -DCMAKE_BUILD_TYPE=Release
cmake --build build/RadioServer --config Release
```

## 运行

```bash
./build/RadioServer/AnaLineRadioServer --port 19840 --name "Ana-LIne Room"
```

启动成功后会在 `stdout` 输出一行 `LISTENING <bind>:<port>`（支持 `--port 0` 自动分配空闲端口），便于 macOS / Windows GUI 作为受管子进程拉起。

## 运行集成测试

```bash
clang++ -std=c++20 -Wall -Wextra -Wpedantic -O2 \
  -IServer/RadioServer/src \
  Server/RadioServer/tests/server_test.cpp Server/RadioServer/src/server.cpp \
  -o build/RadioServer/server_test -lpthread
./build/RadioServer/server_test
```

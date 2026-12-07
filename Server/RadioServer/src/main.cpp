#include "server.hpp"

#include <csignal>
#include <cstdlib>
#include <iostream>
#include <string>
#ifdef _WIN32
#include <windows.h>
#endif

namespace {

analine::mp::RadioServer* gServer = nullptr;

void handleSignal(int) {
    if (gServer) {
        gServer->stop();
    }
}

void printUsage(const char* argv0) {
    std::cout
        << "Ana-LIne Radio Multiplayer Server (protocol analine-radio-mp/1)\n"
        << "Usage: " << argv0 << " [options]\n"
        << "  --bind <ip>                Bind IPv4 address (default: 0.0.0.0)\n"
        << "  --port <port>              TCP port, 0 for ephemeral (default: 19840)\n"
        << "  --name <room-name>         Room display name (default: Ana-LIne Room)\n"
        << "  --password <secret>        Optional room password\n"
        << "  --max-tx <n>               Max total transmitters (default: 32)\n"
        << "  --max-tx-per-client <n>    Max transmitters per client (default: 4)\n"
        << "  --max-asset-mb <mb>        Max single asset size in MB (default: 32)\n"
        << "  --heartbeat-timeout <sec>  Client idle timeout in seconds (default: 15)\n"
        << "  --open-env                 Allow any participant to modify environment/interferers\n"
        << "  --help                     Show this help\n";
}

} // namespace

static int runServer(int argc, char** argv) {
    analine::mp::RoomConfig cfg;
#ifndef _WIN32
    if (const char* password = std::getenv("ANALINE_RADIO_ROOM_PASSWORD")) cfg.roomPassword = password;
#endif

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        auto needValue = [&](const char* flag) -> std::string {
            if (i + 1 >= argc) {
                std::cerr << "Missing value for " << flag << "\n";
                std::exit(2);
            }
            return argv[++i];
        };

        if (arg == "--help" || arg == "-h") {
            printUsage(argv[0]);
            return 0;
        } else if (arg == "--bind") {
            cfg.bindAddress = needValue("--bind");
        } else if (arg == "--port") {
            cfg.port = static_cast<uint16_t>(std::stoi(needValue("--port")));
        } else if (arg == "--name") {
            cfg.roomName = needValue("--name");
        } else if (arg == "--password") {
            cfg.roomPassword = needValue("--password");
        } else if (arg == "--max-tx") {
            cfg.maxTransmittersTotal = std::max(1, std::stoi(needValue("--max-tx")));
        } else if (arg == "--max-tx-per-client") {
            cfg.maxTransmittersPerClient = std::max(1, std::stoi(needValue("--max-tx-per-client")));
        } else if (arg == "--max-asset-mb") {
            int mb = std::max(1, std::stoi(needValue("--max-asset-mb")));
            cfg.maxAssetBytes = static_cast<size_t>(mb) * 1024u * 1024u;
        } else if (arg == "--heartbeat-timeout") {
            cfg.heartbeatTimeoutSec = std::max(3, std::stoi(needValue("--heartbeat-timeout")));
        } else if (arg == "--open-env") {
            cfg.openEnvironment = true;
        } else {
            std::cerr << "Unknown option: " << arg << "\n";
            printUsage(argv[0]);
            return 2;
        }
    }

    analine::mp::RadioServer server(cfg);
    std::string err;
    if (!server.start(err)) {
        std::cerr << "Error: " << err << "\n";
        return 1;
    }

    gServer = &server;
    std::signal(SIGINT, handleSignal);
    std::signal(SIGTERM, handleSignal);

    std::cout << "LISTENING " << cfg.bindAddress << ":" << server.boundPort() << std::endl;
    server.run();
    gServer = nullptr;
    return 0;
}

#ifdef _WIN32
static std::string utf8(const wchar_t* value) {
    int size = WideCharToMultiByte(CP_UTF8, 0, value, -1, nullptr, 0, nullptr, nullptr);
    if (size <= 1) return {};
    std::string result(static_cast<size_t>(size), '\0');
    WideCharToMultiByte(CP_UTF8, 0, value, -1, result.data(), size, nullptr, nullptr);
    result.pop_back();
    return result;
}

int wmain(int argc, wchar_t** argv) {
    std::vector<std::string> args;
    for (int i = 0; i < argc; ++i) args.push_back(utf8(argv[i]));
    if (const wchar_t* password = _wgetenv(L"ANALINE_RADIO_ROOM_PASSWORD")) {
        args.insert(args.begin() + 1, {"--password", utf8(password)});
    }
    std::vector<char*> pointers;
    for (auto& arg : args) pointers.push_back(arg.data());
    return runServer(static_cast<int>(pointers.size()), pointers.data());
}
#else
int main(int argc, char** argv) { return runServer(argc, argv); }
#endif

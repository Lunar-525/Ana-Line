#pragma once

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstring>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
namespace analine::mp::net {
using SocketHandle = SOCKET;
inline constexpr SocketHandle kInvalidSocket = INVALID_SOCKET;
using PollFd = WSAPOLLFD;

inline bool initSockets() {
    WSADATA wsa{};
    return WSAStartup(MAKEWORD(2, 2), &wsa) == 0;
}
inline void shutdownSockets() { WSACleanup(); }
inline void closeSocket(SocketHandle s) {
    if (s != kInvalidSocket) closesocket(s);
}
inline bool setNonBlocking(SocketHandle s) {
    u_long mode = 1;
    return ioctlsocket(s, FIONBIO, &mode) == 0;
}
inline bool setTcpNoDelay(SocketHandle s) {
    BOOL flag = TRUE;
    return setsockopt(s, IPPROTO_TCP, TCP_NODELAY, reinterpret_cast<const char*>(&flag), sizeof(flag)) == 0;
}
inline bool setReuseAddr(SocketHandle s) {
    BOOL flag = TRUE;
    return setsockopt(s, SOL_SOCKET, SO_REUSEADDR, reinterpret_cast<const char*>(&flag), sizeof(flag)) == 0;
}
inline bool lastErrorWouldBlock() {
    int err = WSAGetLastError();
    return err == WSAEWOULDBLOCK || err == WSAEINPROGRESS;
}
inline int pollSockets(PollFd* fds, size_t count, int timeoutMs) {
    return WSAPoll(fds, static_cast<ULONG>(count), timeoutMs);
}
inline ptrdiff_t sendBytes(SocketHandle s, const uint8_t* data, size_t len) {
    return static_cast<ptrdiff_t>(send(s, reinterpret_cast<const char*>(data), static_cast<int>(len), 0));
}
inline ptrdiff_t recvBytes(SocketHandle s, uint8_t* buf, size_t len) {
    return static_cast<ptrdiff_t>(recv(s, reinterpret_cast<char*>(buf), static_cast<int>(len), 0));
}
} // namespace analine::mp::net
#else
#include <arpa/inet.h>
#include <cerrno>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
namespace analine::mp::net {
using SocketHandle = int;
inline constexpr SocketHandle kInvalidSocket = -1;
using PollFd = struct pollfd;

inline bool initSockets() {
    signal(SIGPIPE, SIG_IGN);
    return true;
}
inline void shutdownSockets() {}
inline void closeSocket(SocketHandle s) {
    if (s != kInvalidSocket) close(s);
}
inline bool setNonBlocking(SocketHandle s) {
    int flags = fcntl(s, F_GETFL, 0);
    if (flags < 0) return false;
    return fcntl(s, F_SETFL, flags | O_NONBLOCK) == 0;
}
inline bool setTcpNoDelay(SocketHandle s) {
    int flag = 1;
    return setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &flag, sizeof(flag)) == 0;
}
inline bool setReuseAddr(SocketHandle s) {
    int flag = 1;
    return setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &flag, sizeof(flag)) == 0;
}
inline bool lastErrorWouldBlock() {
    return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINPROGRESS;
}
inline int pollSockets(PollFd* fds, size_t count, int timeoutMs) {
    return poll(fds, static_cast<nfds_t>(count), timeoutMs);
}
inline ptrdiff_t sendBytes(SocketHandle s, const uint8_t* data, size_t len) {
#ifdef MSG_NOSIGNAL
    return send(s, data, len, MSG_NOSIGNAL);
#else
    return send(s, data, len, 0);
#endif
}
inline ptrdiff_t recvBytes(SocketHandle s, uint8_t* buf, size_t len) {
    return recv(s, buf, len, 0);
}
} // namespace analine::mp::net
#endif

namespace analine::mp {

inline std::string toLowerAscii(std::string_view sv) {
    std::string out;
    out.reserve(sv.size());
    for (unsigned char c : sv) out.push_back(static_cast<char>(std::tolower(c)));
    return out;
}

inline std::string trimAscii(std::string_view sv) {
    size_t b = 0, e = sv.size();
    while (b < e && (sv[b] == ' ' || sv[b] == '\t' || sv[b] == '\r' || sv[b] == '\n')) ++b;
    while (e > b && (sv[e - 1] == ' ' || sv[e - 1] == '\t' || sv[e - 1] == '\r' || sv[e - 1] == '\n')) --e;
    return std::string(sv.substr(b, e - b));
}

struct HttpRequest {
    std::string method;
    std::string path;
    std::string query;
    std::map<std::string, std::string> headers; // lowercase keys
    std::vector<uint8_t> body;

    std::string header(std::string_view key) const {
        auto it = headers.find(toLowerAscii(key));
        return it == headers.end() ? std::string{} : it->second;
    }
};

enum class HttpParseStatus {
    Incomplete,
    Complete,
    TooLarge,
    Invalid
};

inline HttpParseStatus tryParseHttpRequest(std::vector<uint8_t>& rxBuf, size_t maxBodyBytes, HttpRequest& out) {
    static constexpr const char kDelim[] = "\r\n\r\n";
    auto it = std::search(rxBuf.begin(), rxBuf.end(), kDelim, kDelim + 4);
    if (it == rxBuf.end()) {
        if (rxBuf.size() > 64 * 1024) return HttpParseStatus::TooLarge;
        return HttpParseStatus::Incomplete;
    }

    size_t headerEnd = static_cast<size_t>(it - rxBuf.begin());
    std::string_view headerView(reinterpret_cast<const char*>(rxBuf.data()), headerEnd);

    size_t firstLineEnd = headerView.find("\r\n");
    std::string_view reqLine = (firstLineEnd == std::string_view::npos) ? headerView : headerView.substr(0, firstLineEnd);
    size_t sp1 = reqLine.find(' ');
    if (sp1 == std::string_view::npos) return HttpParseStatus::Invalid;
    size_t sp2 = reqLine.find(' ', sp1 + 1);
    if (sp2 == std::string_view::npos) return HttpParseStatus::Invalid;

    HttpRequest req;
    req.method = std::string(reqLine.substr(0, sp1));
    std::string_view target = reqLine.substr(sp1 + 1, sp2 - sp1 - 1);
    size_t qpos = target.find('?');
    if (qpos == std::string_view::npos) {
        req.path = std::string(target);
    } else {
        req.path = std::string(target.substr(0, qpos));
        req.query = std::string(target.substr(qpos + 1));
    }

    size_t pos = (firstLineEnd == std::string_view::npos) ? headerView.size() : firstLineEnd + 2;
    while (pos < headerView.size()) {
        size_t next = headerView.find("\r\n", pos);
        std::string_view line = (next == std::string_view::npos) ? headerView.substr(pos) : headerView.substr(pos, next - pos);
        pos = (next == std::string_view::npos) ? headerView.size() : next + 2;
        if (line.empty()) continue;
        size_t colon = line.find(':');
        if (colon == std::string_view::npos) continue;
        std::string k = toLowerAscii(trimAscii(line.substr(0, colon)));
        std::string v = trimAscii(line.substr(colon + 1));
        req.headers[std::move(k)] = std::move(v);
    }

    size_t contentLength = 0;
    if (auto itLen = req.headers.find("content-length"); itLen != req.headers.end()) {
        try {
            contentLength = static_cast<size_t>(std::stoull(itLen->second));
        } catch (...) {
            return HttpParseStatus::Invalid;
        }
    }
    if (contentLength > maxBodyBytes) return HttpParseStatus::TooLarge;

    size_t bodyStart = headerEnd + 4;
    if (rxBuf.size() < bodyStart + contentLength) {
        return HttpParseStatus::Incomplete;
    }

    req.body.assign(rxBuf.begin() + static_cast<ptrdiff_t>(bodyStart),
                    rxBuf.begin() + static_cast<ptrdiff_t>(bodyStart + contentLength));
    rxBuf.erase(rxBuf.begin(), rxBuf.begin() + static_cast<ptrdiff_t>(bodyStart + contentLength));
    out = std::move(req);
    return HttpParseStatus::Complete;
}

inline std::vector<uint8_t> buildHttpResponse(
    int statusCode,
    std::string_view statusText,
    std::string_view contentType,
    const uint8_t* body,
    size_t bodyLen,
    const std::vector<std::pair<std::string, std::string>>& extraHeaders = {}
) {
    std::string head;
    head.reserve(256);
    head += "HTTP/1.1 " + std::to_string(statusCode) + " " + std::string(statusText) + "\r\n";
    if (!contentType.empty()) {
        head += "Content-Type: " + std::string(contentType) + "\r\n";
    }
    head += "Content-Length: " + std::to_string(bodyLen) + "\r\n";
    head += "Connection: close\r\n";
    for (const auto& [k, v] : extraHeaders) {
        head += k + ": " + v + "\r\n";
    }
    head += "\r\n";

    std::vector<uint8_t> out;
    out.reserve(head.size() + bodyLen);
    out.insert(out.end(), head.begin(), head.end());
    if (body && bodyLen > 0) {
        out.insert(out.end(), body, body + bodyLen);
    }
    return out;
}

inline std::vector<uint8_t> buildHttpJsonResponse(
    int statusCode,
    std::string_view statusText,
    std::string_view jsonBody,
    const std::vector<std::pair<std::string, std::string>>& extraHeaders = {}
) {
    return buildHttpResponse(
        statusCode,
        statusText,
        "application/json; charset=utf-8",
        reinterpret_cast<const uint8_t*>(jsonBody.data()),
        jsonBody.size(),
        extraHeaders
    );
}

// MARK: - RFC 6455 WebSocket Framing

enum class WsOpcode : uint8_t {
    Continuation = 0x0,
    Text = 0x1,
    Binary = 0x2,
    Close = 0x8,
    Ping = 0x9,
    Pong = 0xA
};

struct WsFrame {
    bool fin = true;
    WsOpcode opcode = WsOpcode::Text;
    std::vector<uint8_t> payload;
};

enum class WsParseStatus {
    Incomplete,
    Complete,
    ProtocolError,
    TooLarge
};

inline WsParseStatus tryParseWsFrame(std::vector<uint8_t>& rxBuf, size_t maxPayloadBytes, WsFrame& out) {
    if (rxBuf.size() < 2) return WsParseStatus::Incomplete;
    uint8_t b0 = rxBuf[0];
    uint8_t b1 = rxBuf[1];
    bool fin = (b0 & 0x80u) != 0;
    uint8_t rsv = b0 & 0x70u;
    if (rsv != 0) return WsParseStatus::ProtocolError;
    uint8_t opcode = b0 & 0x0Fu;
    bool masked = (b1 & 0x80u) != 0;
    uint64_t payloadLen = b1 & 0x7Fu;

    size_t offset = 2;
    if (payloadLen == 126) {
        if (rxBuf.size() < offset + 2) return WsParseStatus::Incomplete;
        payloadLen = (static_cast<uint64_t>(rxBuf[offset]) << 8) | rxBuf[offset + 1];
        offset += 2;
    } else if (payloadLen == 127) {
        if (rxBuf.size() < offset + 8) return WsParseStatus::Incomplete;
        payloadLen = 0;
        for (int i = 0; i < 8; ++i) {
            payloadLen = (payloadLen << 8) | rxBuf[offset + i];
        }
        offset += 8;
    }

    if (payloadLen > maxPayloadBytes) return WsParseStatus::TooLarge;

    uint8_t maskKey[4] = {0, 0, 0, 0};
    if (masked) {
        if (rxBuf.size() < offset + 4) return WsParseStatus::Incomplete;
        std::memcpy(maskKey, rxBuf.data() + offset, 4);
        offset += 4;
    }

    if (rxBuf.size() < offset + payloadLen) return WsParseStatus::Incomplete;

    out.fin = fin;
    out.opcode = static_cast<WsOpcode>(opcode);
    out.payload.resize(static_cast<size_t>(payloadLen));
    if (payloadLen > 0) {
        std::memcpy(out.payload.data(), rxBuf.data() + offset, static_cast<size_t>(payloadLen));
        if (masked) {
            for (size_t i = 0; i < out.payload.size(); ++i) {
                out.payload[i] ^= maskKey[i & 3u];
            }
        }
    }
    rxBuf.erase(rxBuf.begin(), rxBuf.begin() + static_cast<ptrdiff_t>(offset + payloadLen));
    return WsParseStatus::Complete;
}

inline std::vector<uint8_t> encodeWsFrame(WsOpcode opcode, const uint8_t* payload, size_t len) {
    std::vector<uint8_t> out;
    out.reserve(len + 10);
    out.push_back(static_cast<uint8_t>(0x80u | static_cast<uint8_t>(opcode)));
    if (len < 126) {
        out.push_back(static_cast<uint8_t>(len));
    } else if (len <= 0xFFFFu) {
        out.push_back(126);
        out.push_back(static_cast<uint8_t>((len >> 8) & 0xFFu));
        out.push_back(static_cast<uint8_t>(len & 0xFFu));
    } else {
        out.push_back(127);
        uint64_t len64 = static_cast<uint64_t>(len);
        for (int i = 7; i >= 0; --i) {
            out.push_back(static_cast<uint8_t>((len64 >> (i * 8)) & 0xFFu));
        }
    }
    if (payload && len > 0) {
        out.insert(out.end(), payload, payload + len);
    }
    return out;
}

} // namespace analine::mp

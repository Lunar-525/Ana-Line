#include "server.hpp"

#include <cassert>
#include <chrono>
#include <cstring>
#include <iostream>
#include <thread>

using namespace analine::mp;

namespace {

net::SocketHandle connectLoopback(uint16_t port) {
    net::SocketHandle fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    assert(fd != net::kInvalidSocket);
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);
    int rc = connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr));
    assert(rc == 0);
    return fd;
}

void sendAll(net::SocketHandle fd, const uint8_t* data, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ptrdiff_t n = net::sendBytes(fd, data + sent, len - sent);
        assert(n > 0);
        sent += static_cast<size_t>(n);
    }
}

void sendAll(net::SocketHandle fd, const std::string& s) {
    sendAll(fd, reinterpret_cast<const uint8_t*>(s.data()), s.size());
}

std::string httpExchange(uint16_t port, const std::string& rawReq) {
    auto fd = connectLoopback(port);
    sendAll(fd, rawReq);
    std::string resp;
    uint8_t buf[4096];
    while (true) {
        ptrdiff_t n = net::recvBytes(fd, buf, sizeof(buf));
        if (n <= 0) break;
        resp.append(reinterpret_cast<const char*>(buf), static_cast<size_t>(n));
    }
    net::closeSocket(fd);
    return resp;
}

struct TestWsClient {
    net::SocketHandle fd = net::kInvalidSocket;
    std::vector<uint8_t> rxBuf;

    void connectWs(uint16_t port) {
        fd = connectLoopback(port);
        std::string key = "dGhlIHNhbXBsZSBub25jZQ==";
        std::string req =
            "GET /ws HTTP/1.1\r\n"
            "Host: 127.0.0.1\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            "Sec-WebSocket-Key: " + key + "\r\n"
            "Sec-WebSocket-Version: 13\r\n"
            "Sec-WebSocket-Protocol: analine-radio-mp.v1\r\n\r\n";
        sendAll(fd, req);

        std::string expectedAccept = websocketAcceptKey(key);
        std::string headers;
        uint8_t buf[4096];
        while (headers.find("\r\n\r\n") == std::string::npos) {
            ptrdiff_t n = net::recvBytes(fd, buf, sizeof(buf));
            assert(n > 0);
            headers.append(reinterpret_cast<const char*>(buf), static_cast<size_t>(n));
        }
        size_t end = headers.find("\r\n\r\n") + 4;
        if (end < headers.size()) {
            rxBuf.insert(rxBuf.end(), headers.begin() + static_cast<ptrdiff_t>(end), headers.end());
        }
        assert(headers.find("101 Switching Protocols") != std::string::npos);
        assert(headers.find(expectedAccept) != std::string::npos);
        assert(headers.find("Sec-WebSocket-Protocol: analine-radio-mp.v1") != std::string::npos);
    }

    void sendMasked(WsOpcode op, const uint8_t* payload, size_t len) {
        std::vector<uint8_t> out;
        out.push_back(static_cast<uint8_t>(0x80u | static_cast<uint8_t>(op)));
        if (len < 126) {
            out.push_back(static_cast<uint8_t>(0x80u | len));
        } else {
            out.push_back(static_cast<uint8_t>(0x80u | 126));
            out.push_back(static_cast<uint8_t>((len >> 8) & 0xFFu));
            out.push_back(static_cast<uint8_t>(len & 0xFFu));
        }
        uint8_t mask[4] = {0x12, 0x34, 0x56, 0x78};
        out.insert(out.end(), mask, mask + 4);
        for (size_t i = 0; i < len; ++i) {
            out.push_back(payload[i] ^ mask[i & 3u]);
        }
        sendAll(fd, out.data(), out.size());
    }

    void sendText(const JsonValue& j) {
        std::string s = j.dump();
        sendMasked(WsOpcode::Text, reinterpret_cast<const uint8_t*>(s.data()), s.size());
    }

    bool recvFrame(WsFrame& out, int timeoutMs = 2000) {
        auto deadline = steadyTimeMs() + timeoutMs;
        while (steadyTimeMs() < deadline) {
            auto st = tryParseWsFrame(rxBuf, kMaxControlFrameBytes, out);
            if (st == WsParseStatus::Complete) return true;
            assert(st == WsParseStatus::Incomplete);

            net::PollFd pfd{};
            pfd.fd = fd;
            pfd.events = POLLIN;
            int r = net::pollSockets(&pfd, 1, 50);
            if (r > 0 && (pfd.revents & POLLIN)) {
                uint8_t buf[8192];
                ptrdiff_t n = net::recvBytes(fd, buf, sizeof(buf));
                if (n <= 0) return false;
                rxBuf.insert(rxBuf.end(), buf, buf + n);
            }
        }
        return false;
    }

    JsonValue recvJson(int timeoutMs = 2000) {
        WsFrame f;
        bool ok = recvFrame(f, timeoutMs);
        assert(ok);
        assert(f.opcode == WsOpcode::Text);
        auto parsed = JsonParser::parse(std::string_view(reinterpret_cast<const char*>(f.payload.data()), f.payload.size()));
        assert(parsed.has_value());
        return *parsed;
    }

    void close() {
        if (fd != net::kInvalidSocket) {
            net::closeSocket(fd);
            fd = net::kInvalidSocket;
        }
    }
};

std::vector<uint8_t> buildAlmpFrame(const std::string& uuidStr, uint32_t seq, int64_t sample,
                                    uint8_t codec, uint8_t flags, const std::vector<uint8_t>& payload) {
    std::vector<uint8_t> out(kAlmpHeaderSize + payload.size(), 0);
    out[0] = 'A'; out[1] = 'L'; out[2] = 'M'; out[3] = 'P';
    out[4] = 1;
    out[5] = 1;
    out[6] = codec;
    out[7] = flags;
    // parse UUID hex into 16 bytes
    std::string hex;
    for (char c : uuidStr) if (c != '-') hex.push_back(c);
    assert(hex.size() == 32);
    for (int i = 0; i < 16; ++i) {
        out[8 + i] = static_cast<uint8_t>(std::stoul(hex.substr(static_cast<size_t>(i * 2), 2), nullptr, 16));
    }
    for (int i = 0; i < 4; ++i) out[24 + i] = static_cast<uint8_t>((seq >> (i * 8)) & 0xFFu);
    uint64_t s = static_cast<uint64_t>(sample);
    for (int i = 0; i < 8; ++i) out[28 + i] = static_cast<uint8_t>((s >> (i * 8)) & 0xFFu);
    uint32_t plen = static_cast<uint32_t>(payload.size());
    for (int i = 0; i < 4; ++i) out[36 + i] = static_cast<uint8_t>((plen >> (i * 8)) & 0xFFu);
    if (!payload.empty()) std::memcpy(out.data() + kAlmpHeaderSize, payload.data(), payload.size());
    return out;
}

} // namespace

int main() {
    RoomConfig cfg;
    cfg.bindAddress = "127.0.0.1";
    cfg.port = 0;
    cfg.roomName = "Test Radio Room";
    cfg.roomPassword = "secret";
    cfg.heartbeatTimeoutSec = 10;

    RadioServer server(cfg);
    std::string err;
    assert(server.start(err));
    uint16_t port = server.boundPort();
    assert(port != 0);

    std::thread serverThread([&] { server.run(); });

    // 1. GET /api/v1/info
    {
        auto resp = httpExchange(port, "GET /api/v1/info HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n");
        assert(resp.find("200 OK") != std::string::npos);
        assert(resp.find("Test Radio Room") != std::string::npos);
        assert(resp.find("\"requiresPassword\":true") != std::string::npos);
    }

    // 2. Wrong password rejected
    {
        TestWsClient bad;
        bad.connectWs(port);
        JsonValue hello = JsonValue::object();
        hello["protocolVersion"] = 1;
        hello["clientName"] = "Bad";
        hello["platform"] = "macos";
        hello["roomPassword"] = "wrong";
        bad.sendText(makeEnvelope("hello", hello, "r0"));
        auto reply = bad.recvJson();
        assert(reply.find("type")->asString() == "error");
        assert(reply.find("payload")->find("code")->asString() == "AUTH_FAILED");
        bad.close();
    }

    // 3. Client A (host) + Client B (participant) connect
    TestWsClient clientA, clientB;
    clientA.connectWs(port);
    {
        JsonValue hello = JsonValue::object();
        hello["protocolVersion"] = 1;
        hello["clientName"] = "Alice-Mac";
        hello["platform"] = "macos";
        hello["roomPassword"] = "secret";
        clientA.sendText(makeEnvelope("hello", hello, "a1"));
    }
    auto welcomeA = clientA.recvJson();
    assert(welcomeA.find("type")->asString() == "welcome");
    assert(welcomeA.find("payload")->find("role")->asString() == "host");
    std::string tokenA = welcomeA.find("payload")->find("sessionToken")->asString();
    assert(!tokenA.empty());

    clientB.connectWs(port);
    {
        JsonValue hello = JsonValue::object();
        hello["protocolVersion"] = 1;
        hello["clientName"] = "Bob-Win";
        hello["platform"] = "windows";
        hello["roomPassword"] = "secret";
        clientB.sendText(makeEnvelope("hello", hello, "b1"));
    }
    auto welcomeB = clientB.recvJson();
    assert(welcomeB.find("type")->asString() == "welcome");
    assert(welcomeB.find("payload")->find("role")->asString() == "participant");

    auto joinedOnA = clientA.recvJson();
    assert(joinedOnA.find("type")->asString() == "client_joined");

    // 4. clock_ping -> clock_pong
    {
        JsonValue ping = JsonValue::object();
        ping["t0"] = static_cast<int64_t>(123456);
        clientB.sendText(makeEnvelope("clock_ping", ping, "b2"));
        auto pong = clientB.recvJson();
        assert(pong.find("type")->asString() == "clock_pong");
        assert(pong.find("payload")->find("t0")->asInt() == 123456);
        assert(pong.find("payload")->find("serverSample")->asInt() > 0);
    }

    // 5. Asset upload & download + 304 ETag + 401 unauthorized
    {
        auto unauth = httpExchange(port, "POST /api/v1/assets HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 4\r\n\r\ntest");
        assert(unauth.find("401 Unauthorized") != std::string::npos);

        std::string mp3Data = "ID3-FAKE-MP3-PAYLOAD-12345";
        std::string uploadReq =
            "POST /api/v1/assets HTTP/1.1\r\n"
            "Host: 127.0.0.1\r\n"
            "Authorization: Bearer " + tokenA + "\r\n"
            "Content-Type: audio/mpeg\r\n"
            "Content-Length: " + std::to_string(mp3Data.size()) + "\r\n\r\n" + mp3Data;
        auto uploadResp = httpExchange(port, uploadReq);
        assert(uploadResp.find("200 OK") != std::string::npos);
        size_t bodyPos = uploadResp.find("\r\n\r\n") + 4;
        auto uploadJson = JsonParser::parse(uploadResp.substr(bodyPos));
        assert(uploadJson.has_value());
        std::string assetId = uploadJson->find("assetId")->asString();
        assert(assetId.size() == 64);

        std::string getReq =
            "GET /api/v1/assets/" + assetId + " HTTP/1.1\r\n"
            "Host: 127.0.0.1\r\n"
            "Authorization: Bearer " + tokenA + "\r\n\r\n";
        auto getResp = httpExchange(port, getReq);
        assert(getResp.find("200 OK") != std::string::npos);
        assert(getResp.find(mp3Data) != std::string::npos);

        std::string condReq =
            "GET /api/v1/assets/" + assetId + " HTTP/1.1\r\n"
            "Host: 127.0.0.1\r\n"
            "Authorization: Bearer " + tokenA + "\r\n"
            "If-None-Match: \"" + assetId + "\"\r\n\r\n";
        auto condResp = httpExchange(port, condReq);
        assert(condResp.find("304 Not Modified") != std::string::npos);
    }

    // 6. tx_upsert + ownership check + tx_patch
    std::string txId;
    {
        JsonValue tx = JsonValue::object();
        tx["enabled"] = true;
        tx["mode"] = "FM";
        tx["carrierHz"] = 100'100'000.0;
        tx["powerDB"] = 0.0;
        JsonValue src = JsonValue::object();
        src["kind"] = "live_audio";
        src["codec"] = "mp3";
        src["sampleRate"] = 48000;
        src["channels"] = 2;

        JsonValue req = JsonValue::object();
        req["label"] = "Alice FM";
        req["tx"] = tx;
        req["source"] = src;
        clientA.sendText(makeEnvelope("tx_upsert", req, "a2"));

        auto ackA = clientA.recvJson();
        assert(ackA.find("type")->asString() == "tx_upsert");
        txId = ackA.find("payload")->find("id")->asString();
        assert(isValidUuidString(txId));

        auto bcastB = clientB.recvJson();
        assert(bcastB.find("type")->asString() == "tx_upsert");
        assert(bcastB.find("payload")->find("id")->asString() == txId);

        // Bob tries to patch Alice's TX -> FORBIDDEN
        JsonValue badPatch = JsonValue::object();
        badPatch["id"] = txId;
        badPatch["patch"] = JsonValue::object();
        clientB.sendText(makeEnvelope("tx_patch", badPatch, "b3"));
        auto errB = clientB.recvJson();
        assert(errB.find("type")->asString() == "error");
        assert(errB.find("payload")->find("code")->asString() == "FORBIDDEN");

        // Alice patches carrierHz -> 100.125 MHz
        JsonValue txDiff = JsonValue::object();
        txDiff["carrierHz"] = 100'125'000.0;
        JsonValue patchObj = JsonValue::object();
        patchObj["tx"] = txDiff;
        JsonValue patchReq = JsonValue::object();
        patchReq["id"] = txId;
        patchReq["patch"] = patchObj;
        clientA.sendText(makeEnvelope("tx_patch", patchReq, "a3"));

        auto patchAckA = clientA.recvJson();
        assert(patchAckA.find("payload")->find("revision")->asInt() == 2);
        auto patchB = clientB.recvJson();
        assert(patchB.find("type")->asString() == "tx_patch");
        assert(patchB.find("payload")->find("revision")->asInt() == 2);
    }

    // 7. ALMP binary frame relay + rx_interest AOI filtering
    {
        // Bob tunes to 100.0 MHz ± 420 kHz (covers 100.125 MHz)
        JsonValue win = JsonValue::object();
        win["centerHz"] = 100'000'000.0;
        win["halfSpanHz"] = 420'000.0;
        JsonValue wins = JsonValue::array();
        wins.push_back(win);
        JsonValue ri = JsonValue::object();
        ri["windows"] = wins;
        clientB.sendText(makeEnvelope("rx_interest", ri));
        std::this_thread::sleep_for(std::chrono::milliseconds(50));

        std::vector<uint8_t> audioBytes = {0xFF, 0xFB, 0x90, 0x64, 0x01, 0x02, 0x03, 0x04};
        auto almp = buildAlmpFrame(txId, 7, 999999, 1 /*MP3*/, 1 /*stereo*/, audioBytes);
        clientA.sendMasked(WsOpcode::Binary, almp.data(), almp.size());

        WsFrame binFrame;
        assert(clientB.recvFrame(binFrame, 1000));
        assert(binFrame.opcode == WsOpcode::Binary);
        assert(binFrame.payload == almp);

        // Bob retunes to 14.074 MHz ± 420 kHz (out of window)
        JsonValue win2 = JsonValue::object();
        win2["centerHz"] = 14'074'000.0;
        win2["halfSpanHz"] = 420'000.0;
        JsonValue wins2 = JsonValue::array();
        wins2.push_back(win2);
        JsonValue ri2 = JsonValue::object();
        ri2["windows"] = wins2;
        clientB.sendText(makeEnvelope("rx_interest", ri2));
        std::this_thread::sleep_for(std::chrono::milliseconds(50));

        auto almp2 = buildAlmpFrame(txId, 8, 1001023, 1, 1, audioBytes);
        clientA.sendMasked(WsOpcode::Binary, almp2.data(), almp2.size());

        WsFrame shouldTimeout;
        assert(!clientB.recvFrame(shouldTimeout, 150));
    }

    // 8. Disconnect cleanup
    {
        clientA.close();
        auto leftMsg = clientB.recvJson(2000);
        assert(leftMsg.find("type")->asString() == "client_left");
        const auto& removed = leftMsg.find("payload")->find("removedTxIds")->asArray();
        assert(removed.size() == 1 && removed[0].asString() == txId);

        auto infoResp = httpExchange(port, "GET /api/v1/info HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n");
        assert(infoResp.find("\"transmitterCount\":0") != std::string::npos);
    }

    clientB.close();
    server.stop();
    serverThread.join();

    std::cout << "ALL RADIO MULTIPLAYER SERVER TESTS PASSED!" << std::endl;
    return 0;
}

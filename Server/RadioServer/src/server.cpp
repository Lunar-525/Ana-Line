#include "server.hpp"

#include <algorithm>
#include <iostream>

namespace analine::mp {

RadioServer::RadioServer(RoomConfig config)
    : config_(std::move(config)) {}

RadioServer::~RadioServer() {
    stop();
    for (auto& c : connections_) {
        net::closeSocket(c->fd);
    }
    connections_.clear();
    if (listenFd_ != net::kInvalidSocket) {
        net::closeSocket(listenFd_);
        listenFd_ = net::kInvalidSocket;
    }
    net::shutdownSockets();
}

bool RadioServer::start(std::string& errorOut) {
    if (!net::initSockets()) {
        errorOut = "Failed to initialize platform sockets";
        return false;
    }

    listenFd_ = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (listenFd_ == net::kInvalidSocket) {
        errorOut = "Failed to create listen socket";
        return false;
    }

    net::setReuseAddr(listenFd_);
    net::setNonBlocking(listenFd_);

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(config_.port);
    if (config_.bindAddress.empty() || config_.bindAddress == "0.0.0.0") {
        addr.sin_addr.s_addr = htonl(INADDR_ANY);
    } else if (inet_pton(AF_INET, config_.bindAddress.c_str(), &addr.sin_addr) != 1) {
        errorOut = "Invalid bind address: " + config_.bindAddress;
        net::closeSocket(listenFd_);
        listenFd_ = net::kInvalidSocket;
        return false;
    }

    if (bind(listenFd_, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) != 0) {
        errorOut = "Failed to bind " + config_.bindAddress + ":" + std::to_string(config_.port);
        net::closeSocket(listenFd_);
        listenFd_ = net::kInvalidSocket;
        return false;
    }

    if (listen(listenFd_, 64) != 0) {
        errorOut = "Failed to listen on socket";
        net::closeSocket(listenFd_);
        listenFd_ = net::kInvalidSocket;
        return false;
    }

    sockaddr_in bound{};
    socklen_t boundLen = sizeof(bound);
    if (getsockname(listenFd_, reinterpret_cast<sockaddr*>(&bound), &boundLen) == 0) {
        boundPort_ = ntohs(bound.sin_port);
    } else {
        boundPort_ = config_.port;
    }

    running_.store(true);
    lastSweepMs_ = steadyTimeMs();
    return true;
}

void RadioServer::stop() {
    running_.store(false);
}

void RadioServer::run() {
    std::vector<net::PollFd> fds;
    while (running_.load()) {
        fds.clear();
        fds.reserve(1 + connections_.size());

        net::PollFd listenPfd{};
        listenPfd.fd = listenFd_;
        listenPfd.events = POLLIN;
        fds.push_back(listenPfd);

        for (const auto& c : connections_) {
            net::PollFd pfd{};
            pfd.fd = c->fd;
            pfd.events = POLLIN;
            if (!c->txBuf.empty()) pfd.events |= POLLOUT;
            fds.push_back(pfd);
        }

        int ready = net::pollSockets(fds.data(), fds.size(), 50);
        if (ready > 0) {
            if (fds[0].revents & POLLIN) {
                acceptPending();
            }
            size_t count = std::min(connections_.size(), fds.size() - 1);
            for (size_t i = 0; i < count; ++i) {
                auto& conn = *connections_[i];
                if (conn.fd == net::kInvalidSocket) continue;
                short rev = fds[i + 1].revents;
                if (rev & (POLLERR | POLLHUP | POLLNVAL)) {
                    disconnectClient(conn);
                    continue;
                }
                if (rev & POLLIN) {
                    handleReadable(conn);
                }
                if (conn.fd != net::kInvalidSocket && (rev & POLLOUT)) {
                    handleWritable(conn);
                }
            }
        }

        int64_t now = steadyTimeMs();
        if (now - lastSweepMs_ >= 1000) {
            lastSweepMs_ = now;
            sweepHeartbeats(now);
        }
        removeClosedConnections();
    }
}

void RadioServer::acceptPending() {
    while (true) {
        sockaddr_in peer{};
        socklen_t peerLen = sizeof(peer);
        net::SocketHandle clientFd = accept(listenFd_, reinterpret_cast<sockaddr*>(&peer), &peerLen);
        if (clientFd == net::kInvalidSocket) {
            break;
        }
        net::setNonBlocking(clientFd);
        net::setTcpNoDelay(clientFd);
#ifdef SO_NOSIGPIPE
        int one = 1;
        setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
        auto conn = std::make_unique<Connection>();
        conn->fd = clientFd;
        conn->lastSeenMs = steadyTimeMs();
        connections_.push_back(std::move(conn));
    }
}

void RadioServer::handleReadable(Connection& conn) {
    uint8_t buf[16384];
    while (conn.fd != net::kInvalidSocket) {
        ptrdiff_t n = net::recvBytes(conn.fd, buf, sizeof(buf));
        if (n > 0) {
            conn.rxBuf.insert(conn.rxBuf.end(), buf, buf + n);
            conn.lastSeenMs = steadyTimeMs();
            if (conn.mode == ConnMode::Http) {
                processHttp(conn);
            } else if (conn.mode == ConnMode::WebSocket) {
                processWebSocket(conn);
            }
        } else if (n == 0) {
            disconnectClient(conn);
            return;
        } else {
            if (!net::lastErrorWouldBlock()) {
                disconnectClient(conn);
            }
            return;
        }
    }
}

void RadioServer::handleWritable(Connection& conn) {
    while (!conn.txBuf.empty() && conn.fd != net::kInvalidSocket) {
        size_t chunk = std::min<size_t>(conn.txBuf.size(), 65536);
        ptrdiff_t n = net::sendBytes(conn.fd, conn.txBuf.data(), chunk);
        if (n > 0) {
            conn.txBuf.erase(conn.txBuf.begin(), conn.txBuf.begin() + n);
        } else if (n < 0 && net::lastErrorWouldBlock()) {
            return;
        } else {
            disconnectClient(conn);
            return;
        }
    }
    if (conn.txBuf.empty() && conn.closeAfterFlush) {
        disconnectClient(conn);
    }
}

void RadioServer::removeClosedConnections() {
    connections_.erase(
        std::remove_if(connections_.begin(), connections_.end(),
                       [](const std::unique_ptr<Connection>& c) { return c->fd == net::kInvalidSocket; }),
        connections_.end());
}

void RadioServer::disconnectClient(Connection& conn) {
    if (conn.fd == net::kInvalidSocket) return;
    net::closeSocket(conn.fd);
    conn.fd = net::kInvalidSocket;

    if (!conn.authenticated) return;
    conn.authenticated = false;

    std::string departedId = conn.clientId;
    std::string departedName = conn.clientName;
    bool wasHost = (conn.role == "host");

    JsonValue removedTxIds = JsonValue::array();
    for (auto it = transmitters_.begin(); it != transmitters_.end();) {
        if (it->second.ownerClientId == departedId) {
            removedTxIds.push_back(it->first);
            it = transmitters_.erase(it);
        } else {
            ++it;
        }
    }

    JsonValue removedIfIds = JsonValue::array();
    for (auto it = interferers_.begin(); it != interferers_.end();) {
        if (it->second.ownerClientId == departedId) {
            removedIfIds.push_back(it->first);
            it = interferers_.erase(it);
        } else {
            ++it;
        }
    }

    std::string promotedHost;
    if (wasHost) {
        for (auto& other : connections_) {
            if (other->fd != net::kInvalidSocket && other->authenticated) {
                other->role = "host";
                promotedHost = other->clientId;
                break;
            }
        }
    }

    JsonValue payload = JsonValue::object();
    payload["clientId"] = departedId;
    payload["clientName"] = departedName;
    payload["removedTxIds"] = std::move(removedTxIds);
    payload["removedInterfererIds"] = std::move(removedIfIds);
    if (!promotedHost.empty()) payload["hostClientId"] = promotedHost;
    broadcastJson(makeEnvelope("client_left", std::move(payload)));
}

void RadioServer::sweepHeartbeats(int64_t nowMs) {
    int64_t timeoutMs = static_cast<int64_t>(config_.heartbeatTimeoutSec) * 1000LL;
    for (auto& c : connections_) {
        if (c->fd == net::kInvalidSocket) continue;
        if (nowMs - c->lastSeenMs > timeoutMs) {
            disconnectClient(*c);
        }
    }
}

// MARK: - HTTP Handling

void RadioServer::processHttp(Connection& conn) {
    HttpRequest req;
    auto status = tryParseHttpRequest(conn.rxBuf, config_.maxAssetBytes, req);
    if (status == HttpParseStatus::Incomplete) return;
    if (status == HttpParseStatus::TooLarge) {
        queueRaw(conn, buildHttpJsonResponse(413, "Payload Too Large", R"({"error":"Payload too large"})"));
        conn.mode = ConnMode::HttpClosing;
        conn.closeAfterFlush = true;
        handleWritable(conn);
        return;
    }
    if (status == HttpParseStatus::Invalid) {
        queueRaw(conn, buildHttpJsonResponse(400, "Bad Request", R"({"error":"Malformed HTTP request"})"));
        conn.mode = ConnMode::HttpClosing;
        conn.closeAfterFlush = true;
        handleWritable(conn);
        return;
    }

    handleHttpRequest(conn, req);
}

void RadioServer::handleHttpRequest(Connection& conn, const HttpRequest& req) {
    // 1) WebSocket Upgrade on /ws
    if (req.method == "GET" && req.path == "/ws") {
        std::string upgrade = toLowerAscii(req.header("upgrade"));
        std::string wsKey = req.header("sec-websocket-key");
        if (upgrade != "websocket" || wsKey.empty()) {
            queueRaw(conn, buildHttpJsonResponse(400, "Bad Request", R"({"error":"Expected WebSocket upgrade"})"));
            conn.mode = ConnMode::HttpClosing;
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }

        std::string acceptKey = websocketAcceptKey(wsKey);
        std::string resp =
            "HTTP/1.1 101 Switching Protocols\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            "Sec-WebSocket-Accept: " + acceptKey + "\r\n";

        std::string offeredProto = req.header("sec-websocket-protocol");
        if (offeredProto.find(kSubprotocol) != std::string::npos) {
            resp += std::string("Sec-WebSocket-Protocol: ") + kSubprotocol + "\r\n";
        }
        resp += "\r\n";

        std::vector<uint8_t> raw(resp.begin(), resp.end());
        queueRaw(conn, raw);
        conn.mode = ConnMode::WebSocket;
        handleWritable(conn);
        if (!conn.rxBuf.empty()) {
            processWebSocket(conn);
        }
        return;
    }

    // 2) GET /api/v1/info
    if (req.method == "GET" && req.path == "/api/v1/info") {
        JsonValue info = JsonValue::object();
        info["protocolVersion"] = kProtocolVersion;
        info["roomName"] = config_.roomName;
        info["requiresPassword"] = !config_.roomPassword.empty();
        info["clientCount"] = static_cast<int64_t>(authenticatedClientCount());
        info["transmitterCount"] = static_cast<int64_t>(transmitters_.size());
        info["limits"] = makeLimitsJson(config_);
        queueRaw(conn, buildHttpJsonResponse(200, "OK", info.dump()));
        conn.mode = ConnMode::HttpClosing;
        conn.closeAfterFlush = true;
        handleWritable(conn);
        return;
    }

    // 3) POST /api/v1/assets
    if (req.method == "POST" && req.path == "/api/v1/assets") {
        if (!verifyBearerToken(req)) {
            queueRaw(conn, buildHttpJsonResponse(401, "Unauthorized", R"({"error":"Invalid or missing session token"})"));
            conn.mode = ConnMode::HttpClosing;
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }
        if (req.body.empty()) {
            queueRaw(conn, buildHttpJsonResponse(400, "Bad Request", R"({"error":"Empty asset body"})"));
            conn.mode = ConnMode::HttpClosing;
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }
        std::string mime = req.header("content-type");
        if (mime.empty()) mime = "application/octet-stream";
        size_t maxAssetBytes = config_.maxAssetBytes;
        if (toLowerAscii(mime).starts_with("image/")) {
            maxAssetBytes = std::min<size_t>(maxAssetBytes, 8 * 1024 * 1024);
        }
        if (req.body.size() > maxAssetBytes) {
            queueRaw(conn, buildHttpJsonResponse(413, "Payload Too Large", R"({"error":"Asset exceeds maxAssetBytes"})"));
            conn.mode = ConnMode::HttpClosing;
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }

        std::string assetId = sha256Hex(req.body.data(), req.body.size());

        auto it = assets_.find(assetId);
        if (it == assets_.end()) {
            evictAssetsIfNeeded(req.body.size());
            AssetRecord rec;
            rec.assetId = assetId;
            rec.mime = mime;
            rec.bytes = req.body;
            rec.lastAccessMs = steadyTimeMs();
            totalAssetBytes_ += rec.bytes.size();
            assets_.emplace(assetId, std::move(rec));
        } else {
            it->second.lastAccessMs = steadyTimeMs();
            mime = it->second.mime;
        }

        JsonValue res = JsonValue::object();
        res["assetId"] = assetId;
        res["bytes"] = static_cast<int64_t>(req.body.size());
        res["mime"] = mime;
        queueRaw(conn, buildHttpJsonResponse(200, "OK", res.dump()));
        conn.mode = ConnMode::HttpClosing;
        conn.closeAfterFlush = true;
        handleWritable(conn);
        return;
    }

    // 4) GET /api/v1/assets/{assetId}
    static constexpr std::string_view kAssetPrefix = "/api/v1/assets/";
    if (req.method == "GET" && req.path.size() > kAssetPrefix.size() &&
        req.path.compare(0, kAssetPrefix.size(), kAssetPrefix) == 0) {
        if (!verifyBearerToken(req)) {
            queueRaw(conn, buildHttpJsonResponse(401, "Unauthorized", R"({"error":"Invalid or missing session token"})"));
            conn.mode = ConnMode::HttpClosing;
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }
        std::string assetId = toLowerAscii(req.path.substr(kAssetPrefix.size()));
        auto it = assets_.find(assetId);
        if (it == assets_.end()) {
            queueRaw(conn, buildHttpJsonResponse(404, "Not Found", R"({"error":"Asset not found"})"));
            conn.mode = ConnMode::HttpClosing;
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }
        it->second.lastAccessMs = steadyTimeMs();
        std::string etag = "\"" + assetId + "\"";
        std::string inm = req.header("if-none-match");
        if (inm == etag || inm == assetId) {
            queueRaw(conn, buildHttpResponse(304, "Not Modified", "", nullptr, 0, {{"ETag", etag}}));
        } else {
            queueRaw(conn, buildHttpResponse(
                200, "OK", it->second.mime,
                it->second.bytes.data(), it->second.bytes.size(),
                {{"ETag", etag}, {"Cache-Control", "public, max-age=86400, immutable"}}
            ));
        }
        conn.mode = ConnMode::HttpClosing;
        conn.closeAfterFlush = true;
        handleWritable(conn);
        return;
    }

    queueRaw(conn, buildHttpJsonResponse(404, "Not Found", R"({"error":"Not found"})"));
    conn.mode = ConnMode::HttpClosing;
    conn.closeAfterFlush = true;
    handleWritable(conn);
}

bool RadioServer::verifyBearerToken(const HttpRequest& req) const {
    std::string auth = req.header("authorization");
    static constexpr std::string_view kBearer = "Bearer ";
    if (auth.size() <= kBearer.size()) return false;
    if (toLowerAscii(std::string_view(auth).substr(0, kBearer.size())) != "bearer ") return false;
    std::string token = trimAscii(std::string_view(auth).substr(kBearer.size()));
    if (token.empty()) return false;
    for (const auto& c : connections_) {
        if (c->fd != net::kInvalidSocket && c->authenticated && c->sessionToken == token) {
            return true;
        }
    }
    return false;
}

void RadioServer::evictAssetsIfNeeded(size_t incomingBytes) {
    while (totalAssetBytes_ + incomingBytes > config_.maxAssetCacheBytes && !assets_.empty()) {
        auto oldest = assets_.begin();
        for (auto it = assets_.begin(); it != assets_.end(); ++it) {
            if (it->second.lastAccessMs < oldest->second.lastAccessMs) {
                oldest = it;
            }
        }
        totalAssetBytes_ -= oldest->second.bytes.size();
        assets_.erase(oldest);
    }
}

// MARK: - WebSocket Handling

void RadioServer::processWebSocket(Connection& conn) {
    while (conn.fd != net::kInvalidSocket) {
        WsFrame frame;
        auto status = tryParseWsFrame(conn.rxBuf, kMaxControlFrameBytes, frame);
        if (status == WsParseStatus::Incomplete) return;
        if (status == WsParseStatus::ProtocolError || status == WsParseStatus::TooLarge) {
            auto closeFrame = encodeWsFrame(WsOpcode::Close, nullptr, 0);
            queueRaw(conn, closeFrame);
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }

        // Control frames may be interleaved with fragmented data frames
        if (frame.opcode == WsOpcode::Ping) {
            queueRaw(conn, encodeWsFrame(WsOpcode::Pong, frame.payload.data(), frame.payload.size()));
            handleWritable(conn);
            continue;
        }
        if (frame.opcode == WsOpcode::Pong) {
            conn.lastSeenMs = steadyTimeMs();
            continue;
        }
        if (frame.opcode == WsOpcode::Close) {
            queueRaw(conn, encodeWsFrame(WsOpcode::Close, nullptr, 0));
            conn.closeAfterFlush = true;
            handleWritable(conn);
            return;
        }

        if (frame.opcode == WsOpcode::Text || frame.opcode == WsOpcode::Binary) {
            if (frame.fin) {
                conn.fragActive = false;
                conn.fragBuf.clear();
                handleWsMessage(conn, frame.opcode, frame.payload);
            } else {
                conn.fragActive = true;
                conn.fragOpcode = frame.opcode;
                conn.fragBuf = std::move(frame.payload);
            }
        } else if (frame.opcode == WsOpcode::Continuation && conn.fragActive) {
            if (conn.fragBuf.size() + frame.payload.size() > kMaxControlFrameBytes) {
                disconnectClient(conn);
                return;
            }
            conn.fragBuf.insert(conn.fragBuf.end(), frame.payload.begin(), frame.payload.end());
            if (frame.fin) {
                WsOpcode op = conn.fragOpcode;
                auto full = std::move(conn.fragBuf);
                conn.fragActive = false;
                conn.fragBuf.clear();
                handleWsMessage(conn, op, full);
            }
        }
    }
}

void RadioServer::handleWsMessage(Connection& conn, WsOpcode opcode, const std::vector<uint8_t>& payload) {
    if (opcode == WsOpcode::Text) {
        std::string_view text(reinterpret_cast<const char*>(payload.data()), payload.size());
        handleControlMessage(conn, text);
    } else if (opcode == WsOpcode::Binary) {
        handleBinaryMessage(conn, payload);
    }
}

void RadioServer::handleControlMessage(Connection& conn, std::string_view text) {
    auto parsed = JsonParser::parse(text);
    if (!parsed || !parsed->isObject()) {
        sendError(conn, "INVALID_MESSAGE", "Invalid JSON message", std::nullopt);
        return;
    }

    const auto* typeVal = parsed->find("type");
    if (!typeVal || !typeVal->isString()) {
        sendError(conn, "INVALID_MESSAGE", "Missing message type", std::nullopt);
        return;
    }
    std::string type = typeVal->asString();
    std::optional<std::string> reqId;
    if (const auto* r = parsed->find("reqId"); r && r->isString()) {
        reqId = r->asString();
    }
    const JsonValue emptyObj = JsonValue::object();
    const JsonValue& payload = parsed->find("payload") ? *parsed->find("payload") : emptyObj;

    if (type == "hello") {
        onHello(conn, payload, reqId);
        return;
    }

    if (!conn.authenticated) {
        sendError(conn, "AUTH_FAILED", "Must send hello before other messages", reqId);
        return;
    }

    if (type == "clock_ping") {
        onClockPing(conn, payload, reqId);
    } else if (type == "ping") {
        sendJson(conn, makeEnvelope("pong", JsonValue::object(), reqId));
    } else if (type == "tx_upsert") {
        onTxUpsert(conn, payload, reqId);
    } else if (type == "tx_patch") {
        onTxPatch(conn, payload, reqId);
    } else if (type == "tx_remove") {
        onTxRemove(conn, payload, reqId);
    } else if (type == "env_update") {
        onEnvUpdate(conn, payload, reqId);
    } else if (type == "interferer_upsert") {
        onInterfererUpsert(conn, payload, reqId);
    } else if (type == "interferer_remove") {
        onInterfererRemove(conn, payload, reqId);
    } else if (type == "rx_interest") {
        onRxInterest(conn, payload);
    } else {
        sendError(conn, "INVALID_MESSAGE", "Unknown message type: " + type, reqId);
    }
}

void RadioServer::handleBinaryMessage(Connection& conn, const std::vector<uint8_t>& payload) {
    if (!conn.authenticated) return;
    auto hdr = AlmpHeader::parse(payload.data(), payload.size());
    if (!hdr) return;

    auto it = transmitters_.find(hdr->txId);
    if (it == transmitters_.end()) return;
    const TxRecord& rec = it->second;
    if (rec.ownerClientId != conn.clientId || !rec.enabled()) return;

    double freqHz = rec.carrierHz();
    auto wsPacket = encodeWsFrame(WsOpcode::Binary, payload.data(), payload.size());

    for (auto& other : connections_) {
        if (other.get() == &conn) continue;
        if (other->fd == net::kInvalidSocket || !other->authenticated) continue;
        if (other->txBuf.size() > kMaxLiveAudioQueueBytes) continue; // drop stale live audio on congested client

        if (other->hasRxInterest) {
            bool interested = false;
            for (const auto& w : other->rxWindows) {
                if (w.contains(freqHz)) {
                    interested = true;
                    break;
                }
            }
            if (!interested) continue;
        }
        queueRaw(*other, wsPacket);
        handleWritable(*other);
    }
}

// MARK: - Control Message Handlers

void RadioServer::onHello(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    if (conn.authenticated) {
        sendError(conn, "INVALID_MESSAGE", "Already authenticated", reqId);
        return;
    }

    int ver = static_cast<int>(payload.find("protocolVersion") ? payload.find("protocolVersion")->asInt(0) : 0);
    if (ver != kProtocolVersion) {
        sendError(conn, "PROTOCOL_MISMATCH", "Unsupported protocolVersion; expected 1", reqId);
        conn.closeAfterFlush = true;
        return;
    }

    if (!config_.roomPassword.empty()) {
        std::string pwd = payload.find("roomPassword") ? payload.find("roomPassword")->asString() : "";
        if (pwd != config_.roomPassword) {
            sendError(conn, "AUTH_FAILED", "Invalid room password", reqId);
            conn.closeAfterFlush = true;
            return;
        }
    }

    conn.authenticated = true;
    conn.clientId = randomUuidV4();
    conn.clientName = payload.find("clientName") && payload.find("clientName")->isString() &&
                              !payload.find("clientName")->asString().empty()
                          ? payload.find("clientName")->asString()
                          : ("Operator-" + conn.clientId.substr(0, 6));
    conn.platform = payload.find("platform") && payload.find("platform")->isString()
                        ? payload.find("platform")->asString()
                        : "other";
    conn.role = hasHost() ? "participant" : "host";
    conn.sessionToken = randomTokenHex(24);

    JsonValue welcome = JsonValue::object();
    welcome["clientId"] = conn.clientId;
    welcome["role"] = conn.role;
    welcome["sessionToken"] = conn.sessionToken;
    welcome["roomName"] = config_.roomName;
    welcome["limits"] = makeLimitsJson(config_);
    welcome["serverSample"] = utcServerSample();
    welcome["environment"] = environment_;

    JsonValue txArr = JsonValue::array();
    for (const auto& [_, rec] : transmitters_) txArr.push_back(rec.toDescriptorJson());
    welcome["transmitters"] = std::move(txArr);

    JsonValue ifArr = JsonValue::array();
    for (const auto& [_, rec] : interferers_) ifArr.push_back(rec.toDescriptorJson());
    welcome["interferers"] = std::move(ifArr);

    JsonValue clientsArr = JsonValue::array();
    for (const auto& c : connections_) {
        if (c->fd == net::kInvalidSocket || !c->authenticated) continue;
        JsonValue ci = JsonValue::object();
        ci["clientId"] = c->clientId;
        ci["clientName"] = c->clientName;
        ci["platform"] = c->platform;
        ci["role"] = c->role;
        clientsArr.push_back(std::move(ci));
    }
    welcome["clients"] = std::move(clientsArr);

    sendJson(conn, makeEnvelope("welcome", std::move(welcome), reqId));

    JsonValue joinedClient = JsonValue::object();
    joinedClient["clientId"] = conn.clientId;
    joinedClient["clientName"] = conn.clientName;
    joinedClient["platform"] = conn.platform;
    joinedClient["role"] = conn.role;
    JsonValue joinedPayload = JsonValue::object();
    joinedPayload["client"] = std::move(joinedClient);
    broadcastJson(makeEnvelope("client_joined", std::move(joinedPayload)), &conn);
}

void RadioServer::onClockPing(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    int64_t t1 = unixTimeMs();
    int64_t t0 = payload.find("t0") ? payload.find("t0")->asInt(0) : 0;
    JsonValue pong = JsonValue::object();
    pong["t0"] = t0;
    pong["t1"] = t1;
    pong["t2"] = unixTimeMs();
    pong["serverSample"] = utcServerSample();
    sendJson(conn, makeEnvelope("clock_pong", std::move(pong), reqId));
}

void RadioServer::onTxUpsert(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    const auto* txVal = payload.find("tx");
    if (!txVal || !txVal->isObject()) {
        sendError(conn, "INVALID_TX", "tx_upsert requires tx object", reqId);
        return;
    }

    std::string err;
    if (!validateTxJson(*txVal, err)) {
        sendError(conn, "INVALID_TX", err, reqId);
        return;
    }

    std::string id;
    if (const auto* idVal = payload.find("id"); idVal && idVal->isString() && !idVal->asString().empty()) {
        id = normalizeUuidLower(idVal->asString());
        if (!isValidUuidString(id)) {
            sendError(conn, "INVALID_TX", "Invalid tx UUID format", reqId);
            return;
        }
    } else if (const auto* txIdVal = txVal->find("id"); txIdVal && txIdVal->isString() && !txIdVal->asString().empty()) {
        id = normalizeUuidLower(txIdVal->asString());
        if (!isValidUuidString(id)) {
            sendError(conn, "INVALID_TX", "Invalid tx.id UUID format", reqId);
            return;
        }
    } else {
        id = randomUuidV4();
    }

    auto existing = transmitters_.find(id);
    if (existing != transmitters_.end()) {
        if (existing->second.ownerClientId != conn.clientId) {
            sendError(conn, "FORBIDDEN", "Cannot modify another client's transmitter", reqId);
            return;
        }
        existing->second.revision += 1;
        if (const auto* lbl = payload.find("label"); lbl && lbl->isString()) {
            existing->second.label = lbl->asString();
        }
        existing->second.tx = *txVal;
        existing->second.tx["id"] = id;
        if (const auto* src = payload.find("source"); src && src->isObject()) {
            existing->second.source = *src;
        }
        auto desc = existing->second.toDescriptorJson();
        sendJson(conn, makeEnvelope("tx_upsert", desc, reqId));
        broadcastJson(makeEnvelope("tx_upsert", std::move(desc)), &conn);
        return;
    }

    if (static_cast<int>(transmitters_.size()) >= config_.maxTransmittersTotal ||
        countClientTransmitters(conn.clientId) >= config_.maxTransmittersPerClient) {
        sendError(conn, "LIMIT_EXCEEDED", "Transmitter limit exceeded", reqId);
        return;
    }

    TxRecord rec;
    rec.id = id;
    rec.ownerClientId = conn.clientId;
    rec.label = (payload.find("label") && payload.find("label")->isString()) ? payload.find("label")->asString() : "";
    rec.revision = 1;
    rec.tx = *txVal;
    rec.tx["id"] = id;
    if (const auto* src = payload.find("source"); src && src->isObject()) {
        rec.source = *src;
    } else {
        JsonValue defaultSrc = JsonValue::object();
        defaultSrc["kind"] = "tone";
        defaultSrc["revision"] = static_cast<int64_t>(1);
        defaultSrc["startSample"] = utcServerSample();
        rec.source = std::move(defaultSrc);
    }

    auto desc = rec.toDescriptorJson();
    transmitters_.emplace(id, std::move(rec));
    sendJson(conn, makeEnvelope("tx_upsert", desc, reqId));
    broadcastJson(makeEnvelope("tx_upsert", std::move(desc)), &conn);
}

void RadioServer::onTxPatch(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    const auto* idVal = payload.find("id");
    const auto* patchVal = payload.find("patch");
    if (!idVal || !idVal->isString() || !patchVal || !patchVal->isObject()) {
        sendError(conn, "INVALID_TX", "tx_patch requires id and patch object", reqId);
        return;
    }

    std::string id = normalizeUuidLower(idVal->asString());
    auto it = transmitters_.find(id);
    if (it == transmitters_.end()) {
        sendError(conn, "NOT_FOUND", "Transmitter not found", reqId);
        return;
    }
    if (it->second.ownerClientId != conn.clientId) {
        sendError(conn, "FORBIDDEN", "Cannot patch another client's transmitter", reqId);
        return;
    }

    JsonValue candidateTx = it->second.tx;
    if (const auto* txPatch = patchVal->find("tx"); txPatch && txPatch->isObject()) {
        candidateTx.mergeObject(*txPatch);
        candidateTx["id"] = id;
        std::string err;
        if (!validateTxJson(candidateTx, err)) {
            sendError(conn, "INVALID_TX", err, reqId);
            return;
        }
    }

    it->second.tx = std::move(candidateTx);
    if (const auto* srcPatch = patchVal->find("source"); srcPatch && srcPatch->isObject()) {
        it->second.source.mergeObject(*srcPatch);
    }
    if (const auto* lbl = patchVal->find("label"); lbl && lbl->isString()) {
        it->second.label = lbl->asString();
    }
    it->second.revision += 1;

    JsonValue outPayload = JsonValue::object();
    outPayload["id"] = id;
    outPayload["revision"] = static_cast<int64_t>(it->second.revision);
    outPayload["patch"] = *patchVal;
    sendJson(conn, makeEnvelope("tx_patch", outPayload, reqId));
    broadcastJson(makeEnvelope("tx_patch", std::move(outPayload)), &conn);
}

void RadioServer::onTxRemove(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    const auto* idVal = payload.find("id");
    if (!idVal || !idVal->isString()) {
        sendError(conn, "INVALID_TX", "tx_remove requires id", reqId);
        return;
    }
    std::string id = normalizeUuidLower(idVal->asString());
    auto it = transmitters_.find(id);
    if (it == transmitters_.end()) {
        sendError(conn, "NOT_FOUND", "Transmitter not found", reqId);
        return;
    }
    if (it->second.ownerClientId != conn.clientId && conn.role != "host") {
        sendError(conn, "FORBIDDEN", "Cannot remove another client's transmitter", reqId);
        return;
    }

    transmitters_.erase(it);
    JsonValue out = JsonValue::object();
    out["id"] = id;
    sendJson(conn, makeEnvelope("tx_remove", out, reqId));
    broadcastJson(makeEnvelope("tx_remove", std::move(out)), &conn);
}

void RadioServer::onEnvUpdate(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    if (!config_.openEnvironment && conn.role != "host") {
        sendError(conn, "FORBIDDEN", "Only host can modify room environment", reqId);
        return;
    }
    if (!payload.isObject()) {
        sendError(conn, "INVALID_MESSAGE", "env_update requires JSON object", reqId);
        return;
    }
    if (const auto* n = payload.find("ambientNoiseDBmPerHz")) {
        if (!n->isNumber() || n->asDouble() < -200.0 || n->asDouble() > -90.0) {
            sendError(conn, "INVALID_MESSAGE", "ambientNoiseDBmPerHz out of range [-200, -90]", reqId);
            return;
        }
    }
    if (const auto* n = payload.find("noiseDB")) {
        if (!n->isNumber() || n->asDouble() < -140.0 || n->asDouble() > 0.0) {
            sendError(conn, "INVALID_MESSAGE", "noiseDB out of range [-140, 0]", reqId);
            return;
        }
    }
    if (const auto* g = payload.find("echoGain")) {
        if (!g->isNumber() || g->asDouble() < 0.0 || g->asDouble() > 0.8) {
            sendError(conn, "INVALID_MESSAGE", "echoGain out of range [0, 0.8]", reqId);
            return;
        }
    }

    environment_.mergeObject(payload);
    sendJson(conn, makeEnvelope("env_update", environment_, reqId));
    broadcastJson(makeEnvelope("env_update", environment_), &conn);
}

void RadioServer::onInterfererUpsert(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    if (!config_.openEnvironment && conn.role != "host") {
        sendError(conn, "FORBIDDEN", "Only host can modify interferers", reqId);
        return;
    }
    const auto* ifVal = payload.find("interferer");
    if (!ifVal || !ifVal->isObject()) {
        sendError(conn, "INVALID_MESSAGE", "interferer_upsert requires interferer object", reqId);
        return;
    }

    std::string id;
    if (const auto* idVal = payload.find("id"); idVal && idVal->isString() && !idVal->asString().empty()) {
        id = normalizeUuidLower(idVal->asString());
        if (!isValidUuidString(id)) {
            sendError(conn, "INVALID_MESSAGE", "Invalid interferer UUID", reqId);
            return;
        }
    } else {
        id = randomUuidV4();
    }

    auto existing = interferers_.find(id);
    if (existing != interferers_.end()) {
        existing->second.revision += 1;
        existing->second.interferer = *ifVal;
        existing->second.interferer["id"] = id;
        auto desc = existing->second.toDescriptorJson();
        sendJson(conn, makeEnvelope("interferer_upsert", desc, reqId));
        broadcastJson(makeEnvelope("interferer_upsert", std::move(desc)), &conn);
        return;
    }

    if (static_cast<int>(interferers_.size()) >= config_.maxInterferersTotal) {
        sendError(conn, "LIMIT_EXCEEDED", "Interferer limit exceeded", reqId);
        return;
    }

    InterfererRecord rec;
    rec.id = id;
    rec.ownerClientId = conn.clientId;
    rec.revision = 1;
    rec.interferer = *ifVal;
    rec.interferer["id"] = id;
    auto desc = rec.toDescriptorJson();
    interferers_.emplace(id, std::move(rec));
    sendJson(conn, makeEnvelope("interferer_upsert", desc, reqId));
    broadcastJson(makeEnvelope("interferer_upsert", std::move(desc)), &conn);
}

void RadioServer::onInterfererRemove(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId) {
    if (!config_.openEnvironment && conn.role != "host") {
        sendError(conn, "FORBIDDEN", "Only host can remove interferers", reqId);
        return;
    }
    const auto* idVal = payload.find("id");
    if (!idVal || !idVal->isString()) {
        sendError(conn, "INVALID_MESSAGE", "interferer_remove requires id", reqId);
        return;
    }
    std::string id = normalizeUuidLower(idVal->asString());
    auto it = interferers_.find(id);
    if (it == interferers_.end()) {
        sendError(conn, "NOT_FOUND", "Interferer not found", reqId);
        return;
    }
    interferers_.erase(it);
    JsonValue out = JsonValue::object();
    out["id"] = id;
    sendJson(conn, makeEnvelope("interferer_remove", out, reqId));
    broadcastJson(makeEnvelope("interferer_remove", std::move(out)), &conn);
}

void RadioServer::onRxInterest(Connection& conn, const JsonValue& payload) {
    const auto* windowsVal = payload.find("windows");
    if (!windowsVal || !windowsVal->isArray()) {
        conn.hasRxInterest = false;
        conn.rxWindows.clear();
        return;
    }
    std::vector<RxInterestWindow> parsed;
    for (const auto& item : windowsVal->asArray()) {
        if (!item.isObject()) continue;
        const auto* c = item.find("centerHz");
        const auto* h = item.find("halfSpanHz");
        if (!c || !c->isNumber()) continue;
        double center = c->asDouble();
        double halfSpan = (h && h->isNumber()) ? h->asDouble(420'000.0) : 420'000.0;
        if (std::isfinite(center) && std::isfinite(halfSpan) && halfSpan >= 0.0) {
            parsed.push_back(RxInterestWindow{center, halfSpan});
        }
    }
    conn.hasRxInterest = true;
    conn.rxWindows = std::move(parsed);
}

// MARK: - Helpers

void RadioServer::queueRaw(Connection& conn, const std::vector<uint8_t>& bytes) {
    conn.txBuf.insert(conn.txBuf.end(), bytes.begin(), bytes.end());
}

void RadioServer::sendJson(Connection& conn, const JsonValue& envelope) {
    std::string dumped = envelope.dump();
    auto frame = encodeWsFrame(WsOpcode::Text, reinterpret_cast<const uint8_t*>(dumped.data()), dumped.size());
    queueRaw(conn, frame);
    handleWritable(conn);
}

void RadioServer::sendError(Connection& conn, const std::string& code, const std::string& message,
                            const std::optional<std::string>& reqId) {
    JsonValue payload = JsonValue::object();
    payload["code"] = code;
    payload["message"] = message;
    sendJson(conn, makeEnvelope("error", std::move(payload), reqId));
}

void RadioServer::broadcastJson(const JsonValue& envelope, const Connection* exclude) {
    std::string dumped = envelope.dump();
    auto frame = encodeWsFrame(WsOpcode::Text, reinterpret_cast<const uint8_t*>(dumped.data()), dumped.size());
    for (auto& c : connections_) {
        if (c.get() == exclude) continue;
        if (c->fd == net::kInvalidSocket || !c->authenticated) continue;
        queueRaw(*c, frame);
        handleWritable(*c);
    }
}

size_t RadioServer::authenticatedClientCount() const {
    size_t n = 0;
    for (const auto& c : connections_) {
        if (c->fd != net::kInvalidSocket && c->authenticated) ++n;
    }
    return n;
}

int RadioServer::countClientTransmitters(const std::string& clientId) const {
    int n = 0;
    for (const auto& [_, rec] : transmitters_) {
        if (rec.ownerClientId == clientId) ++n;
    }
    return n;
}

bool RadioServer::hasHost() const {
    for (const auto& c : connections_) {
        if (c->fd != net::kInvalidSocket && c->authenticated && c->role == "host") return true;
    }
    return false;
}

} // namespace analine::mp

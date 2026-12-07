#pragma once

#include "protocol.hpp"
#include "ws_http.hpp"

#include <atomic>
#include <deque>
#include <map>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

namespace analine::mp {

class RadioServer {
public:
    explicit RadioServer(RoomConfig config = {});
    ~RadioServer();

    RadioServer(const RadioServer&) = delete;
    RadioServer& operator=(const RadioServer&) = delete;

    bool start(std::string& errorOut);
    void run();
    void stop();

    uint16_t boundPort() const { return boundPort_; }
    const RoomConfig& config() const { return config_; }

private:
    enum class ConnMode {
        Http,
        HttpClosing,
        WebSocket
    };

    struct Connection {
        net::SocketHandle fd = net::kInvalidSocket;
        ConnMode mode = ConnMode::Http;
        std::vector<uint8_t> rxBuf;
        std::vector<uint8_t> txBuf;
        bool closeAfterFlush = false;
        int64_t lastSeenMs = 0;

        // WebSocket fragment reassembly
        bool fragActive = false;
        WsOpcode fragOpcode = WsOpcode::Text;
        std::vector<uint8_t> fragBuf;

        // Authenticated client state
        bool authenticated = false;
        std::string clientId;
        std::string clientName;
        std::string platform = "other";
        std::string role = "participant";
        std::string sessionToken;
        bool hasRxInterest = false;
        std::vector<RxInterestWindow> rxWindows;
    };

    RoomConfig config_;
    net::SocketHandle listenFd_ = net::kInvalidSocket;
    uint16_t boundPort_ = 0;
    std::atomic<bool> running_{false};
    int64_t lastSweepMs_ = 0;

    std::vector<std::unique_ptr<Connection>> connections_;
    JsonValue environment_ = makeDefaultEnvironmentJson();
    std::map<std::string, TxRecord> transmitters_;
    std::map<std::string, InterfererRecord> interferers_;
    std::unordered_map<std::string, AssetRecord> assets_;
    size_t totalAssetBytes_ = 0;

    void acceptPending();
    void handleReadable(Connection& conn);
    void handleWritable(Connection& conn);
    void removeClosedConnections();
    void disconnectClient(Connection& conn);
    void sweepHeartbeats(int64_t nowMs);

    // HTTP handling
    void processHttp(Connection& conn);
    void handleHttpRequest(Connection& conn, const HttpRequest& req);
    bool verifyBearerToken(const HttpRequest& req) const;
    void evictAssetsIfNeeded(size_t incomingBytes);

    // WebSocket handling
    void processWebSocket(Connection& conn);
    void handleWsMessage(Connection& conn, WsOpcode opcode, const std::vector<uint8_t>& payload);
    void handleControlMessage(Connection& conn, std::string_view text);
    void handleBinaryMessage(Connection& conn, const std::vector<uint8_t>& payload);

    // Control message handlers
    void onHello(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onClockPing(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onTxUpsert(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onTxPatch(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onTxRemove(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onEnvUpdate(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onInterfererUpsert(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onInterfererRemove(Connection& conn, const JsonValue& payload, const std::optional<std::string>& reqId);
    void onRxInterest(Connection& conn, const JsonValue& payload);

    // Outbound helpers
    void queueRaw(Connection& conn, const std::vector<uint8_t>& bytes);
    void sendJson(Connection& conn, const JsonValue& envelope);
    void sendError(Connection& conn, const std::string& code, const std::string& message, const std::optional<std::string>& reqId);
    void broadcastJson(const JsonValue& envelope, const Connection* exclude = nullptr);
    size_t authenticatedClientCount() const;
    int countClientTransmitters(const std::string& clientId) const;
    bool hasHost() const;
};

} // namespace analine::mp

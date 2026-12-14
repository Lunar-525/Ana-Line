#pragma once

#include "crypto.hpp"
#include "json.hpp"

#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <vector>

namespace analine::mp {

inline constexpr int kProtocolVersion = 1;
inline constexpr const char* kSubprotocol = "analine-radio-mp.v1";
inline constexpr uint16_t kDefaultPort = 19840;
inline constexpr double kMinFrequencyHz = 1'800'000.0;
inline constexpr double kMaxFrequencyHz = 3'000'000'000.0;
inline constexpr size_t kAlmpHeaderSize = 40;
inline constexpr size_t kMaxLiveAudioPayloadBytes = 65'536;
inline constexpr size_t kMaxControlFrameBytes = 2 * 1024 * 1024;
inline constexpr size_t kMaxLiveAudioQueueBytes = 256 * 1024;

inline int64_t unixTimeMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

inline int64_t steadyTimeMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

inline int64_t utcServerSample() {
    return unixTimeMs() * 48LL;
}

inline uint32_t readU32LE(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

inline int64_t readI64LE(const uint8_t* p) {
    uint64_t v = 0;
    for (int i = 0; i < 8; ++i) {
        v |= static_cast<uint64_t>(p[i]) << (i * 8);
    }
    int64_t out = 0;
    std::memcpy(&out, &v, sizeof(out));
    return out;
}

struct AlmpHeader {
    uint8_t version = 0;
    uint8_t frameType = 0;
    uint8_t codec = 0;
    uint8_t flags = 0;
    std::string txId; // lowercase canonical UUID
    uint32_t seq = 0;
    int64_t serverSample = 0;
    uint32_t payloadLen = 0;

    static std::optional<AlmpHeader> parse(const uint8_t* data, size_t len) {
        if (len < kAlmpHeaderSize) return std::nullopt;
        if (data[0] != 0x41 || data[1] != 0x4C || data[2] != 0x4D || data[3] != 0x50) return std::nullopt;
        AlmpHeader h;
        h.version = data[4];
        h.frameType = data[5];
        h.codec = data[6];
        h.flags = data[7];
        if (h.version != static_cast<uint8_t>(kProtocolVersion)) return std::nullopt;
        if (h.frameType != 1) return std::nullopt; // LIVE_AUDIO
        if (h.codec < 1 || h.codec > 3) return std::nullopt; // 1=MP3, 2=OPUS, 3=PCM16
        h.txId = formatUuidBytes(data + 8);
        h.seq = readU32LE(data + 24);
        h.serverSample = readI64LE(data + 28);
        h.payloadLen = readU32LE(data + 36);
        if (h.payloadLen > kMaxLiveAudioPayloadBytes) return std::nullopt;
        if (len != kAlmpHeaderSize + h.payloadLen) return std::nullopt;
        return h;
    }
};

struct RxInterestWindow {
    double centerHz = 100'000'000.0;
    double halfSpanHz = 420'000.0;

    bool contains(double freqHz) const {
        return std::abs(freqHz - centerHz) <= (halfSpanHz > 0.0 ? halfSpanHz : 0.0);
    }
};

struct RoomConfig {
    std::string bindAddress = "0.0.0.0";
    uint16_t port = kDefaultPort;
    std::string roomName = "Ana-LIne Room";
    std::string roomPassword;
    int maxTransmittersTotal = 32;
    int maxTransmittersPerClient = 4;
    int maxInterferersTotal = 8;
    size_t maxAssetBytes = 32 * 1024 * 1024;
    size_t maxAssetCacheBytes = 256 * 1024 * 1024;
    bool openEnvironment = false;
    int heartbeatTimeoutSec = 15;
};

struct TxRecord {
    std::string id;
    std::string ownerClientId;
    std::string label;
    uint64_t revision = 1;
    JsonValue tx = JsonValue::object();
    JsonValue source = JsonValue::object();

    double carrierHz() const {
        if (const auto* v = tx.find("carrierHz"); v && v->isNumber()) return v->asDouble(100'000'000.0);
        return 100'000'000.0;
    }

    bool enabled() const {
        if (const auto* v = tx.find("enabled"); v && v->isBool()) return v->asBool(true);
        return true;
    }

    JsonValue toDescriptorJson() const {
        JsonValue j = JsonValue::object();
        j["id"] = id;
        j["ownerClientId"] = ownerClientId;
        j["label"] = label;
        j["revision"] = static_cast<int64_t>(revision);
        j["tx"] = tx;
        j["source"] = source;
        return j;
    }
};

struct InterfererRecord {
    std::string id;
    std::string ownerClientId;
    uint64_t revision = 1;
    JsonValue interferer = JsonValue::object();

    JsonValue toDescriptorJson() const {
        JsonValue j = JsonValue::object();
        j["id"] = id;
        j["ownerClientId"] = ownerClientId;
        j["revision"] = static_cast<int64_t>(revision);
        j["interferer"] = interferer;
        return j;
    }
};

struct AssetRecord {
    std::string assetId;
    std::string mime;
    std::vector<uint8_t> bytes;
    int64_t lastAccessMs = 0;
};

inline JsonValue makeDefaultEnvironmentJson() {
    JsonValue env = JsonValue::object();
    env["ambientNoiseDBmPerHz"] = -164.0;
    env["echoGain"] = 0.0;
    env["echoDelayMicroseconds"] = 30.0;
    env["seed"] = static_cast<int64_t>(42);

    JsonValue prop = JsonValue::object();
    prop["dimension"] = "1D";
    prop["refractionK"] = 4.0 / 3.0;
    prop["ridgeEnabled"] = false;
    prop["ridgeHeightM"] = 85.0;
    prop["ridgePositionXKm"] = 0.0;
    prop["ridgePositionYKm"] = 0.0;
    prop["ridgeRadiusKm"] = 1.5;
    prop["groundReflection"] = 0.0;
    prop["surfaceRoughnessM"] = 0.08;
    env["propagation"] = std::move(prop);
    return env;
}

inline JsonValue makeLimitsJson(const RoomConfig& cfg) {
    JsonValue limits = JsonValue::object();
    limits["maxTransmittersTotal"] = cfg.maxTransmittersTotal;
    limits["maxTransmittersPerClient"] = cfg.maxTransmittersPerClient;
    limits["maxInterferersTotal"] = cfg.maxInterferersTotal;
    limits["maxAssetBytes"] = static_cast<int64_t>(cfg.maxAssetBytes);
    JsonValue codecs = JsonValue::array();
    codecs.push_back("mp3");
    codecs.push_back("opus");
    codecs.push_back("pcm16");
    limits["supportedLiveCodecs"] = std::move(codecs);
    return limits;
}

inline JsonValue makeEnvelope(std::string type, JsonValue payload, const std::optional<std::string>& reqId = std::nullopt) {
    JsonValue env = JsonValue::object();
    env["type"] = std::move(type);
    if (reqId && !reqId->empty()) env["reqId"] = *reqId;
    env["ts"] = unixTimeMs();
    env["payload"] = std::move(payload);
    return env;
}

inline bool validateTxJson(const JsonValue& tx, std::string& errorOut) {
    if (!tx.isObject()) {
        errorOut = "tx must be a JSON object";
        return false;
    }
    if (const auto* f = tx.find("carrierHz")) {
        if (!f->isNumber()) {
            errorOut = "carrierHz must be a number";
            return false;
        }
        double hz = f->asDouble();
        if (!std::isfinite(hz) || hz < kMinFrequencyHz || hz > kMaxFrequencyHz) {
            errorOut = "carrierHz out of range [1.8 MHz, 3.0 GHz]";
            return false;
        }
    }
    if (const auto* p = tx.find("powerDBm")) {
        if (!p->isNumber() || !std::isfinite(p->asDouble()) || p->asDouble() < 0.0 || p->asDouble() > 70.0) {
            errorOut = "powerDBm out of range [0, 70]";
            return false;
        }
    }
    if (const auto* p = tx.find("powerDB")) {
        if (!p->isNumber() || !std::isfinite(p->asDouble())) {
            errorOut = "powerDB must be finite";
            return false;
        }
    }
    return true;
}

} // namespace analine::mp

#pragma once

#include "RadioDAWBridge.h"
#include <juce_audio_processors/juce_audio_processors.h>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <random>
#include <thread>
#include <vector>

namespace analine {

/// Lock-free shared memory client for AnaLine Radio TX / RX VST3 & AU plugins.
/// Safe to poll on the audio thread (shm_open reconnect happens only when unmapped,
/// throttled to once per second so processBlock never stalls).
class DAWBridgeClient {
public:
    DAWBridgeClient() {
        std::random_device rd;
        instanceId_ = (rd() & 0x7FFFFFFFu) | 1u;
    }

    ~DAWBridgeClient() {
        disconnect();
    }

    void disconnect() {
        if (shm_) {
            radio_daw_shm_close(shm_, fd_, 0);
            shm_ = nullptr;
            fd_ = -1;
        }
    }

    /// Attempts to open the shared memory created by AnaLine (or creates it if host
    /// has not opened it yet so DAW projects can load before AnaLine launches).
    bool ensureConnected() {
        if (shm_) return true;
        const int64_t now = radio_daw_now_ns();
        if (now - lastOpenAttemptNs_ < 500000000LL) return false;
        lastOpenAttemptNs_ = now;
        int outFd = -1;
        shm_ = radio_daw_shm_open(1, &outFd);
        fd_ = outFd;
        return shm_ != nullptr;
    }

    RadioDAWSharedMemory* shm() const noexcept { return shm_; }
    uint32_t instanceId() const noexcept { return instanceId_; }

    bool isHostAlive() const noexcept {
        if (!shm_) return false;
        const int64_t hb = radio_daw_atomic_load_i64(&shm_->hostHeartbeatNs);
        if (hb <= 0) return false;
        const int64_t now = radio_daw_now_ns();
        return (now - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS;
    }

    bool isHostDAWModeActive() const noexcept {
        if (!isHostAlive()) return false;
        return radio_daw_atomic_load_i32(&shm_->hostModeActive) != 0;
    }

    bool isHostEngineRunning() const noexcept {
        if (!isHostAlive()) return false;
        return radio_daw_atomic_load_i32(&shm_->hostEngineRunning) != 0;
    }

    /// Updates DAW transport metadata for future Offline Bounce (lock-step) support.
    void publishTransport(const juce::AudioPlayHead* playHead, bool isNonRealtime) noexcept {
        if (!shm_) return;
        radio_daw_atomic_store_i32(&shm_->transportMode,
                                   isNonRealtime ? RADIO_DAW_TRANSPORT_OFFLINE_BOUNCE : RADIO_DAW_TRANSPORT_REALTIME);
        if (!playHead) return;
        if (auto pos = playHead->getPosition()) {
            radio_daw_atomic_store_i32(&shm_->transportPlaying, pos->getIsPlaying() ? 1 : 0);
            if (auto samples = pos->getTimeInSamples()) {
                radio_daw_atomic_store_i64(&shm_->transportSamplePos, *samples);
            }
            if (auto bpm = pos->getBpm()) {
                shm_->transportBPM = *bpm;
            }
        }
    }

    void heartbeatTX(int slot, int sampleRate, int blockSize, bool isOffline) noexcept {
        if (!shm_ || slot < 0 || slot >= RADIO_DAW_MAX_TX) return;
        auto& s = shm_->tx[slot];
        s.pluginInstanceId = instanceId_;
        s.pluginSampleRate = sampleRate;
        s.pluginBlockSize = blockSize;
        s.pluginIsOffline = isOffline ? 1 : 0;
        radio_daw_atomic_store_i64(&s.pluginHeartbeatNs, radio_daw_now_ns());
    }

    void releaseTX(int slot) noexcept {
        if (!shm_ || slot < 0 || slot >= RADIO_DAW_MAX_TX) return;
        auto& s = shm_->tx[slot];
        if (s.pluginInstanceId == instanceId_) {
            radio_daw_atomic_store_i64(&s.pluginHeartbeatNs, 0);
        }
    }

    void heartbeatRX(int slot, int sampleRate, int blockSize, bool isOffline) noexcept {
        if (!shm_ || slot < 0 || slot >= RADIO_DAW_MAX_RX) return;
        auto& s = shm_->rx[slot];
        s.pluginInstanceId = instanceId_;
        s.pluginSampleRate = sampleRate;
        s.pluginBlockSize = blockSize;
        s.pluginIsOffline = isOffline ? 1 : 0;
        radio_daw_atomic_store_i64(&s.pluginHeartbeatNs, radio_daw_now_ns());
    }

    void releaseRX(int slot) noexcept {
        if (!shm_ || slot < 0 || slot >= RADIO_DAW_MAX_RX) return;
        auto& s = shm_->rx[slot];
        if (s.pluginInstanceId == instanceId_) {
            radio_daw_atomic_store_i64(&s.pluginHeartbeatNs, 0);
        }
    }

    /// Atomically bumps `bounceSessionId` when transitioning from RealTime into Offline Bounce.
    void notifyOfflineSessionStart() noexcept {
        if (!shm_) return;
        int32_t expected = RADIO_DAW_TRANSPORT_REALTIME;
        if (__atomic_compare_exchange_n(&shm_->transportMode, &expected, RADIO_DAW_TRANSPORT_OFFLINE_BOUNCE,
                                        false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            const int32_t nextSession = radio_daw_atomic_load_i32(&shm_->bounceSessionId) + 1;
            radio_daw_atomic_store_i32(&shm_->bounceSessionId, nextSession);
        }
    }

    /// Waits briefly for all active offline TX plugins to push at least `needed48k` samples
    /// into their TX rings, avoiding multi-core scheduling races between TX and RX tracks.
    void waitForOfflineTXData(int needed48k, int timeoutMs = 80) noexcept {
        if (!shm_ || needed48k <= 0) return;
        const int64_t deadlineNs = radio_daw_now_ns() + static_cast<int64_t>(timeoutMs) * 1000000LL;
        while (true) {
            const int64_t now = radio_daw_now_ns();
            bool allReady = true;
            for (int i = 0; i < RADIO_DAW_MAX_TX; ++i) {
                const auto& slot = shm_->tx[i];
                const int64_t hb = radio_daw_atomic_load_i64(&slot.pluginHeartbeatNs);
                if (hb > 0 && (now - hb) < RADIO_DAW_HEARTBEAT_TIMEOUT_NS && slot.pluginIsOffline != 0) {
                    if (radio_daw_ring_available(&slot.audio) < static_cast<int64_t>(needed48k)) {
                        allReady = false;
                        break;
                    }
                }
            }
            if (allReady || now >= deadlineNs) return;
            std::this_thread::sleep_for(std::chrono::microseconds(50));
        }
    }

    /// Lock-step Offline Bounce handshake: asks AnaLine to render exactly `samples48k`
    /// samples synchronously and waits for completion (bounded by `timeoutMs`).
    bool requestOfflineBlockAndWait(int samples48k, int timeoutMs = 500) noexcept {
        if (!shm_ || samples48k <= 0 || !isHostDAWModeActive() || !isHostEngineRunning()) return false;
        const int clamped = std::clamp(samples48k, 1, 8192);
        waitForOfflineTXData(clamped, 80);
        radio_daw_atomic_store_i32(&shm_->bounceReqSamples, clamped);
        const int64_t nextSeq = radio_daw_atomic_load_i64(&shm_->bounceReqSeq) + 1;
        radio_daw_atomic_store_i64(&shm_->bounceReqSeq, nextSeq);

        const int64_t deadlineNs = radio_daw_now_ns() + static_cast<int64_t>(timeoutMs) * 1000000LL;
        while (radio_daw_atomic_load_i64(&shm_->bounceDoneSeq) < nextSeq) {
            if (radio_daw_now_ns() >= deadlineNs) return false;
            std::this_thread::sleep_for(std::chrono::microseconds(50));
        }
        return true;
    }

private:
    RadioDAWSharedMemory* shm_ = nullptr;
    int fd_ = -1;
    uint32_t instanceId_ = 1;
    int64_t lastOpenAttemptNs_ = 0;
};

/// Continuous phase-preserving stereo sample-rate converter between DAW host sample rate
/// and AnaLine's 48 kHz grid (maintains residual input history across blocks so 44.1 / 96 kHz
/// never click or crackle at block boundaries).
class StereoResampler {
public:
    void prepare(double hostSampleRate, int maxHostBlockSize) {
        hostRate_ = hostSampleRate > 0.0 ? hostSampleRate : 48000.0;
        maxHostBlockSize_ = std::max(64, maxHostBlockSize);
        ratioTo48k_ = hostRate_ / 48000.0;
        ratioFrom48k_ = 48000.0 / hostRate_;
        interpL_.reset();
        interpR_.reset();
        inCount_ = 0;
        const int maxOut = std::max(8192, static_cast<int>(std::ceil(maxHostBlockSize_ * std::max(ratioFrom48k_, ratioTo48k_))) + 256);
        bufL_.assign(static_cast<size_t>(maxOut), 0.0f);
        bufR_.assign(static_cast<size_t>(maxOut), 0.0f);
        inL_.assign(static_cast<size_t>(maxOut), 0.0f);
        inR_.assign(static_cast<size_t>(maxOut), 0.0f);
    }

    bool isNative48k() const noexcept {
        return std::abs(hostRate_ - 48000.0) < 1.0;
    }

    void reset() noexcept {
        interpL_.reset();
        interpR_.reset();
        inCount_ = 0;
    }

    /// Adaptive safe real-time RX target latency in 48 kHz samples based on the DAW's block size.
    int32_t recommendedTargetLatency48k(int currentHostBlockSize) const noexcept {
        const int blk = std::max(64, currentHostBlockSize);
        const int32_t hostBlock48k = static_cast<int32_t>(std::ceil(static_cast<double>(blk) * 48000.0 / hostRate_));
        return std::max<int32_t>(RADIO_DAW_TARGET_LATENCY, hostBlock48k + RADIO_DAW_BLOCK_SIZE * 2);
    }

    /// Resamples `numHostSamples` at `hostRate_` into 48 kHz and pushes to `ring`.
    /// Uses per-sample gain smoothing to eliminate zipper noise when automating DAW Input Gain.
    void pushToRing(RadioDAWAudioRing* ring,
                    const float* left,
                    const float* right,
                    int numHostSamples,
                    juce::SmoothedValue<float, juce::ValueSmoothingTypes::Linear>& gainSmoother) {
        if (!ring || !left || numHostSamples <= 0) return;
        if (isNative48k()) {
            const int n = std::min(numHostSamples, static_cast<int>(bufL_.size()));
            for (int i = 0; i < n; ++i) {
                const float g = gainSmoother.getNextValue();
                bufL_[static_cast<size_t>(i)] = left[i] * g;
                bufR_[static_cast<size_t>(i)] = (right ? right[i] : left[i]) * g;
            }
            radio_daw_ring_push(ring, bufL_.data(), right ? bufR_.data() : nullptr, n);
            return;
        }

        const int cap = static_cast<int>(inL_.size());
        const int copyN = std::min(numHostSamples, cap - inCount_);
        for (int i = 0; i < copyN; ++i) {
            const float g = gainSmoother.getNextValue();
            inL_[static_cast<size_t>(inCount_ + i)] = left[i] * g;
            inR_[static_cast<size_t>(inCount_ + i)] = (right ? right[i] : left[i]) * g;
        }
        const int totalIn = inCount_ + copyN;
        if (totalIn <= 8) {
            inCount_ = totalIn;
            return;
        }
        const int outSamples = std::min(static_cast<int>(bufL_.size()),
                                        std::max(0, static_cast<int>(std::floor(static_cast<double>(totalIn - 6) / ratioTo48k_))));
        if (outSamples <= 0) {
            inCount_ = totalIn;
            return;
        }
        const int usedL = interpL_.process(ratioTo48k_, inL_.data(), bufL_.data(), outSamples, totalIn, 0);
        if (right) {
            (void)interpR_.process(ratioTo48k_, inR_.data(), bufR_.data(), outSamples, totalIn, 0);
        }
        const int remain = std::max(0, totalIn - usedL);
        if (remain > 0 && usedL > 0) {
            std::memmove(inL_.data(), inL_.data() + usedL, static_cast<size_t>(remain) * sizeof(float));
            std::memmove(inR_.data(), inR_.data() + usedL, static_cast<size_t>(remain) * sizeof(float));
        }
        inCount_ = remain;
        radio_daw_ring_push(ring, bufL_.data(), right ? bufR_.data() : nullptr, outSamples);
    }

    /// Pops 48 kHz samples from `ring` using a per-instance cursor (SPMC-safe),
    /// resamples to `hostRate_`, and writes `numHostSamples` into output with per-sample gain smoothing.
    void popFromRing(DAWBridgeClient& client,
                     RadioDAWAudioRing* ring,
                     int64_t& cursor,
                     float* outLeft,
                     float* outRight,
                     int numHostSamples,
                     juce::SmoothedValue<float, juce::ValueSmoothingTypes::Linear>& gainSmoother,
                     bool isOffline) {
        if (!ring || !outLeft || numHostSamples <= 0) return;
        const int32_t targetLat = isOffline ? 0 : recommendedTargetLatency48k(numHostSamples);
        const int32_t maxLat = isOffline ? 0 : (targetLat + std::max<int32_t>(512, targetLat));

        if (isNative48k()) {
            if (isOffline) {
                // Multi-RX deduplicated lock-step: only ask AnaLine for the missing delta
                // if another RX plugin hasn't already stepped the engine for this block.
                const int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_ACQUIRE);
                const int64_t avail = std::max<int64_t>(0, w - cursor);
                if (avail < static_cast<int64_t>(numHostSamples)) {
                    const int missing = static_cast<int>(static_cast<int64_t>(numHostSamples) - avail);
                    client.requestOfflineBlockAndWait(missing);
                }
            }
            radio_daw_ring_pop_cursor(ring, &cursor, outLeft, outRight, numHostSamples, targetLat, maxLat);
            for (int i = 0; i < numHostSamples; ++i) {
                const float g = gainSmoother.getNextValue();
                outLeft[i] *= g;
                if (outRight) outRight[i] *= g;
            }
            return;
        }

        const int cap = static_cast<int>(inL_.size());
        const int totalNeeded = std::min(cap, static_cast<int>(std::ceil(static_cast<double>(numHostSamples) * ratioFrom48k_)) + 8);
        const int fetch = std::max(0, totalNeeded - inCount_);
        if (fetch > 0) {
            if (isOffline) {
                const int64_t w = __atomic_load_n(&ring->writePos, __ATOMIC_ACQUIRE);
                const int64_t avail = std::max<int64_t>(0, w - cursor);
                if (avail < static_cast<int64_t>(fetch)) {
                    const int missing = static_cast<int>(static_cast<int64_t>(fetch) - avail);
                    client.requestOfflineBlockAndWait(missing);
                }
            }
            radio_daw_ring_pop_cursor(ring, &cursor,
                                      inL_.data() + inCount_,
                                      inR_.data() + inCount_,
                                      fetch, targetLat, maxLat);
            inCount_ += fetch;
        }

        const int usedL = interpL_.process(ratioFrom48k_, inL_.data(), outLeft, numHostSamples, inCount_, 0);
        if (outRight) {
            (void)interpR_.process(ratioFrom48k_, inR_.data(), outRight, numHostSamples, inCount_, 0);
        }
        const int remain = std::max(0, inCount_ - usedL);
        if (remain > 0 && usedL > 0) {
            std::memmove(inL_.data(), inL_.data() + usedL, static_cast<size_t>(remain) * sizeof(float));
            std::memmove(inR_.data(), inR_.data() + usedL, static_cast<size_t>(remain) * sizeof(float));
        }
        inCount_ = remain;

        for (int i = 0; i < numHostSamples; ++i) {
            const float g = gainSmoother.getNextValue();
            outLeft[i] *= g;
            if (outRight) outRight[i] *= g;
        }
    }

private:
    double hostRate_ = 48000.0;
    int maxHostBlockSize_ = 512;
    double ratioTo48k_ = 1.0;
    double ratioFrom48k_ = 1.0;
    juce::LagrangeInterpolator interpL_;
    juce::LagrangeInterpolator interpR_;
    std::vector<float> bufL_, bufR_, inL_, inR_;
    int inCount_ = 0;
};

} // namespace analine

#include "RadioHam.h"
#include "dect2/hfdig/hfdig_ftx.h"
#include "dect2/hfdig/hfdig_gen.h"
#include "dect2/hfdig/hfdig_kbd.h"
#include "dect2/js8/js8_gen.h"
#include "dect2/js8/js8_proto.h"
#include "dect2/js8/js8_rx.h"
#include "dect2/js8/js8_tel.h"
#include "dect2/mt63/mt63_gen.h"
#include "dect2/mt63/mt63_rx.h"
#include "dect2/mt63/mt63_tel.h"
#include <algorithm>
#include <cstring>
#include <memory>

namespace {
using namespace dect2;
constexpr double baseAudioRate = 8000;
constexpr double complexInputRate = 24000;

int weakSignalMode(int mode) {
    switch (mode) {
    case RADIO_HAM_FT8: return 0;
    case RADIO_HAM_FT4: return 1;
    case RADIO_HAM_WSPR: return 3;
    case RADIO_HAM_JT65: return 4;
    case RADIO_HAM_JT9: return 5;
    default: return -1;
    }
}

KbdConfig keyboardMode(int mode) {
    KbdConfig config;
    config.autoCentre = false;
    switch (mode) {
    case RADIO_HAM_OLIVIA: config.family = KbdOlivia; break;
    case RADIO_HAM_CONTESTIA: config.family = KbdContestia; break;
    case RADIO_HAM_MFSK16: config.family = KbdMfsk; break;
    case RADIO_HAM_HELL: config.family = KbdHell; break;
    case RADIO_HAM_THOR: config.family = KbdThor; break;
    case RADIO_HAM_DOMINOEX: config.family = KbdDominoex; break;
    default: config.family = -1; break;
    }
    return config;
}

template<class Generator>
class RealAudio final : public HfdigTestAudio {
    Generator generator_;
    std::vector<cf32> complex_;
public:
    template<class Config>
    explicit RealAudio(const Config& config) : generator_(config) {}
    void generate(float *out, size_t count) override {
        complex_.resize(count);
        generator_.generate(complex_.data(), count);
        for (size_t index = 0; index < count; ++index) {
            out[index] = complex_[index].real();
        }
    }
};

std::unique_ptr<HfdigTestAudio> makeTransmitter(int mode, const std::string& message, double startTime) {
    const int weak = weakSignalMode(mode);
    if (weak >= 0) {
        return makeFtxTxAudio(weak, message, 1500, false, false, startTime);
    }
    if (mode == RADIO_HAM_JS8) {
        // Accept only messages the JS8 text encoder can carry in full.
        std::string remaining = message;
        uint8_t bits[72];
        while (!remaining.empty()) {
            const int packed = js8::packData(remaining, bits);
            if (packed <= 0) return nullptr;
            remaining.erase(0, packed);
        }
        Js8GenStation station;
        station.kind = Js8GenStation::Text;
        station.text = message;
        station.to = "@ALLCALL";
        station.hz = 1500;
        station.snrDb = 20;
        station.everySlots = 1;
        Js8GenConfig config;
        config.rate = baseAudioRate;
        config.noiseSigma = 0;
        config.slotPhaseSec = startTime;
        config.stations.push_back(station);
        return std::make_unique<RealAudio<Js8Generator>>(config);
    }
    if (mode == RADIO_HAM_MT63) {
        Mt63GenConfig config;
        config.rate = baseAudioRate;
        config.noiseSigma = 0;
        Mt63GenSignal signal;
        signal.text = message;
        config.signals.push_back(signal);
        return std::make_unique<RealAudio<Mt63Generator>>(config);
    }
    const auto keyboard = keyboardMode(mode);
    if (keyboard.family < 0) return nullptr;
    KbdTxConfig settings;
    settings.cfg = keyboard;
    settings.text = message;
    settings.pauseSec = 1.0;
    return makeKbdTx(settings);
}
}

struct RadioHamTX {
    std::unique_ptr<HfdigTestAudio> source;
};

struct RadioHamRX {
    std::unique_ptr<HfdigKbd> keyboard;
    std::unique_ptr<HfdigFtx> weak;
    std::unique_ptr<Js8Receiver> js8;
    std::unique_ptr<Mt63Receiver> mt63;
    std::vector<cf32> block;
    int weakMode = -1;
};

RadioHamTX *radio_ham_tx_create(int mode, const char *message, double startTime) {
    try {
        if (!message || !*message) return nullptr;
        auto source = makeTransmitter(mode, message, startTime);
        if (!source) return nullptr;
        return new RadioHamTX{std::move(source)};
    } catch (...) { return nullptr; }
}

void radio_ham_tx_destroy(RadioHamTX *tx) { delete tx; }

int radio_ham_tx_generate(RadioHamTX *tx, float *audio, int count) {
    if (!tx || !audio || count <= 0) return 0;
    try { tx->source->generate(audio, count); return count; }
    catch (...) { return 0; }
}

RadioHamRX *radio_ham_rx_create(int mode, double startTime) {
    try {
        auto rx = std::make_unique<RadioHamRX>();
        const int weak = weakSignalMode(mode);
        if (weak >= 0) {
            rx->weakMode = weak;
            rx->weak = makeFtxDecoder();
            rx->weak->setSceneSlotTiming(true);
            for (int index = 0; index < kFtxModes; ++index) rx->weak->setEnabled(index, index == weak);
            rx->weak->setStartTime(startTime);
            rx->weak->setMirrored(false);
        } else if (mode == RADIO_HAM_JS8) {
            rx->js8 = std::make_unique<Js8Receiver>();
            rx->js8->configure(complexInputRate);
            rx->js8->setStartTime(startTime);
            rx->js8->setEnabled(1, false);
            rx->js8->setEnabled(2, false);
        } else if (mode == RADIO_HAM_MT63) {
            rx->mt63 = std::make_unique<Mt63Receiver>();
            rx->mt63->configure(complexInputRate);
            rx->mt63->setBandwidth(1000);
            rx->mt63->setInterleave(1);
        } else {
            const auto config = keyboardMode(mode);
            if (config.family < 0) return nullptr;
            rx->keyboard = makeKbdDecoder();
            rx->keyboard->setConfig(config);
        }
        return rx.release();
    } catch (...) { return nullptr; }
}

void radio_ham_rx_destroy(RadioHamRX *rx) { delete rx; }

void radio_ham_rx_audio(RadioHamRX *rx, const float *audio, int count) {
    if (!rx || !audio || count <= 0) return;
    if (rx->keyboard) rx->keyboard->feedAudio(audio, count);
    if (rx->weak) rx->weak->feedAudio(audio, count);
}

void radio_ham_rx_iq(RadioHamRX *rx, const float *i, const float *q, int count) {
    if (!rx || !i || !q || count <= 0 || (!rx->js8 && !rx->mt63)) return;
    rx->block.resize(count);
    for (int index = 0; index < count; ++index) rx->block[index] = {i[index], q[index]};
    if (rx->js8) rx->js8->feed(rx->block.data(), count);
    else rx->mt63->feed(rx->block.data(), count);
}

int radio_ham_rx_text(RadioHamRX *rx, char *text, int capacity, RadioHamStatus *status) {
    if (!rx || !text || capacity <= 0) return 0;
    std::string value;
    if (status) *status = {};
    if (rx->keyboard) {
        HfdigKbdTelemetry state;
        rx->keyboard->telemetry(state);
        value = state.text;
    } else if (rx->weak) {
        HfdigFtxTelemetry state;
        rx->weak->telemetry(state);
        if (status) *status = {state.pending, state.slots[rx->weakMode]};
        auto best = std::max_element(state.decodes.begin(), state.decodes.end(),
            [](const FtxDecode& a, const FtxDecode& b) {
                if (a.slotUtc != b.slotUtc) return a.slotUtc < b.slotUtc;
                return a.snrDb < b.snrDb;
            });
        if (best != state.decodes.end()) value = best->msg;
    } else if (rx->js8) {
        Js8Telemetry state;
        if (rx->js8->telemetry(state, 0)) {
            if (status) *status = {rx->js8->pending() ? 1 : 0, state.slots[0]};
            if (!state.messages.empty()) value = state.messages.back().text;
        }
    } else if (rx->mt63) {
        Mt63Telemetry state;
        if (rx->mt63->telemetry(state, 0)) value = state.text;
    }
    const auto size = std::min(value.size(), size_t(capacity - 1));
    std::memcpy(text, value.data(), size);
    text[size] = 0;
    return int(size);
}

int radio_ham_rx_raster(RadioHamRX *rx, uint8_t *pixels, int capacity) {
    if (!rx || !rx->keyboard || !pixels || capacity <= 0) return 0;
    const auto config = rx->keyboard->config();
    if (config.family != KbdHell) return 0;
    HfdigKbdTelemetry state;
    rx->keyboard->telemetry(state);
    const auto size = std::min(state.hell.size(), size_t(capacity));
    const auto complete = size / kKbdHellRows * kKbdHellRows;
    if (complete) std::memcpy(pixels, state.hell.data() + state.hell.size() - complete, complete);
    return int(complete);
}

void radio_ham_rx_wait(RadioHamRX *rx) {
    if (!rx) return;
    if (rx->weak) rx->weak->waitIdle();
    if (rx->js8) rx->js8->waitIdle();
}

// Modified for AnaLine on 2026-12-05. See THIRD_PARTY_NOTICES.md.
// AnaLine uses its own audio output. Retain upstream decoder controls without opening a device.
#pragma once
#include "dect2/marine/marine_dsp.h"
#include <atomic>
#include <functional>
namespace dect2::hfdig {
struct Listen {
    std::atomic<bool> on{false}, silent{true}, muted{false};
    std::atomic<float> volume{1.f};
    void setTap(std::function<void(const float*, size_t)>) {}
    void reset() {}
    void playBase(const cf32*, size_t) {}
};
}

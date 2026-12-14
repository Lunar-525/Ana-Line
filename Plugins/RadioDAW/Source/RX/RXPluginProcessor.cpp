#include "RXPluginProcessor.h"
#include "RXPluginEditor.h"
#include <algorithm>
#include <cmath>

AnaLineRadioRXProcessor::AnaLineRadioRXProcessor()
    : AudioProcessor(BusesProperties()
                         .withOutput("Output", juce::AudioChannelSet::stereo(), true)),
      apvts(*this, nullptr, "PARAMETERS", analine::createRXParameterLayout()) {
    slotParam_ = apvts.getRawParameterValue("slot");
    outputGainParam_ = apvts.getRawParameterValue("outputGainDB");
    coarseMHzParam_ = apvts.getRawParameterValue("tuningCoarseMHz");
    fineKHzParam_ = apvts.getRawParameterValue("tuningFineKHz");
    sync_.bind(apvts);
    bridge_.ensureConnected();
}

AnaLineRadioRXProcessor::~AnaLineRadioRXProcessor() {
    if (lastSlot_ >= 0) {
        bridge_.releaseRX(lastSlot_);
    }
}

bool AnaLineRadioRXProcessor::isBusesLayoutSupported(const BusesLayout& layouts) const {
    const auto& out = layouts.getMainOutputChannelSet();
    if (out != juce::AudioChannelSet::mono() && out != juce::AudioChannelSet::stereo()) return false;
    return true;
}

void AnaLineRadioRXProcessor::prepareToPlay(double sampleRate, int samplesPerBlock) {
    currentSampleRate_ = sampleRate > 0.0 ? sampleRate : 48000.0;
    currentBlockSize_ = std::max(1, samplesPerBlock);
    resampler_.prepare(currentSampleRate_, currentBlockSize_);
    localReadPos_ = 0;
    wasOffline_ = false;
    outputGainSmoother_.reset(currentSampleRate_, 0.005);
    const float initGain = outputGainParam_ ? std::pow(10.0f, outputGainParam_->load(std::memory_order_relaxed) / 20.0f) : 1.0f;
    outputGainSmoother_.setCurrentAndTargetValue(initGain);
    bridge_.ensureConnected();
    if (isNonRealtime()) {
        // Offline Bounce uses 1:1 lock-step rendering with zero ring-buffer latency.
        setLatencySamples(0);
    } else {
        // Report adaptive real-time target latency matching the DAW's block size for accurate PDC.
        const int32_t target48k = resampler_.recommendedTargetLatency48k(currentBlockSize_);
        const int reportedLatency = static_cast<int>(
            std::lround(static_cast<double>(target48k) * currentSampleRate_ / 48000.0));
        setLatencySamples(reportedLatency);
    }
}

void AnaLineRadioRXProcessor::releaseResources() {
    if (lastSlot_ >= 0) {
        bridge_.releaseRX(lastSlot_);
        lastSlot_ = -1;
    }
}

double AnaLineRadioRXProcessor::effectiveTuningMHz() const noexcept {
    const double coarse = coarseMHzParam_ ? static_cast<double>(coarseMHzParam_->load(std::memory_order_relaxed)) : 100.0;
    const double fine = fineKHzParam_ ? static_cast<double>(fineKHzParam_->load(std::memory_order_relaxed)) : 0.0;
    return std::clamp(coarse + fine * 0.001, 1.8, 3000.0);
}

void AnaLineRadioRXProcessor::pullFromHostMirror() {
    if (!bridge_.ensureConnected()) return;
    auto* shm = bridge_.shm();
    const int slot = std::clamp(activeSlotIndex(), 0, RADIO_DAW_MAX_RX - 1);
    const auto& hp = shm->rx[slot].hostParams;

    auto setParam = [&](const char* id, float plainValue) {
        if (auto* p = apvts.getParameter(id)) {
            p->setValueNotifyingHost(p->convertTo0to1(plainValue));
        }
    };

    setParam("enabled", hp.enabled ? 1.0f : 0.0f);
    setParam("mode", static_cast<float>(hp.mode));
    setParam("tuningCoarseMHz", static_cast<float>(hp.tuningCoarseMHz));
    setParam("tuningFineKHz", static_cast<float>(hp.tuningFineKHz));
    setParam("gainDB", hp.gainDB);
    setParam("noiseFigureDB", hp.noiseFigureDB);
    setParam("posXKm", hp.posXKm);
    setParam("posYKm", hp.posYKm);
    setParam("heightM", hp.heightM);
    setParam("overloadEnabled", hp.overloadEnabled ? 1.0f : 0.0f);
}

void AnaLineRadioRXProcessor::processBlock(juce::AudioBuffer<float>& buffer, juce::MidiBuffer&) {
    juce::ScopedNoDenormals noDenormals;

    const int numSamples = buffer.getNumSamples();
    const int numOut = buffer.getNumChannels();
    if (numSamples <= 0 || numOut <= 0) return;

    const int slot = std::clamp(
        slotParam_ ? static_cast<int>(std::lround(slotParam_->load(std::memory_order_relaxed))) : 0,
        0, RADIO_DAW_MAX_RX - 1);
    currentSlot_.store(slot, std::memory_order_relaxed);

    const float gainDB = outputGainParam_ ? outputGainParam_->load(std::memory_order_relaxed) : 0.0f;
    const float gainLinear = std::pow(10.0f, gainDB / 20.0f);
    outputGainSmoother_.setTargetValue(gainLinear);

    float* outL = buffer.getWritePointer(0);
    float* outR = numOut > 1 ? buffer.getWritePointer(1) : nullptr;

    if (bridge_.ensureConnected()) {
        if (lastSlot_ >= 0 && lastSlot_ != slot) {
            bridge_.releaseRX(lastSlot_);
            localReadPos_ = 0;
        }
        lastSlot_ = slot;

        auto* shm = bridge_.shm();
        const bool offline = isNonRealtime();
        if (offline && !wasOffline_) {
            bridge_.notifyOfflineSessionStart();
            resampler_.reset();
            // Anchor cursor at current writePos so no stale real-time audio leaks into the bounce!
            localReadPos_ = __atomic_load_n(&shm->rx[slot].audio.writePos, __ATOMIC_ACQUIRE);
            sync_.markAllDirty();
        } else if (!offline && wasOffline_) {
            resampler_.reset();
            localReadPos_ = 0;
        }
        wasOffline_ = offline;

        bridge_.publishTransport(getPlayHead(), offline);
        bridge_.heartbeatRX(slot, static_cast<int>(std::lround(currentSampleRate_)), numSamples, offline);
        sync_.syncToSlot(shm->rx[slot]);
        hostOverloaded_.store(shm->rx[slot].hostOverloaded != 0, std::memory_order_relaxed);

        if (bridge_.isHostDAWModeActive() && bridge_.isHostEngineRunning()) {
            resampler_.popFromRing(bridge_, &shm->rx[slot].audio, localReadPos_, outL, outR, numSamples, outputGainSmoother_, offline);
        } else {
            outputGainSmoother_.skip(numSamples);
            buffer.clear();
        }
    } else {
        outputGainSmoother_.skip(numSamples);
        buffer.clear();
    }

    float peak = 0.0f;
    for (int i = 0; i < numSamples; ++i) {
        peak = std::max(peak, std::abs(outL[i]));
        if (outR) peak = std::max(peak, std::abs(outR[i]));
    }
    outputPeakDB_.store(20.0f * std::log10(std::max(1e-5f, peak)), std::memory_order_relaxed);
}

void AnaLineRadioRXProcessor::getStateInformation(juce::MemoryBlock& destData) {
    auto state = apvts.copyState();
    std::unique_ptr<juce::XmlElement> xml(state.createXml());
    copyXmlToBinary(*xml, destData);
}

void AnaLineRadioRXProcessor::setStateInformation(const void* data, int sizeInBytes) {
    std::unique_ptr<juce::XmlElement> xml(getXmlFromBinary(data, sizeInBytes));
    if (xml && xml->hasTagName(apvts.state.getType())) {
        apvts.replaceState(juce::ValueTree::fromXml(*xml));
        sync_.markAllDirty();
    }
}

juce::AudioProcessorEditor* AnaLineRadioRXProcessor::createEditor() {
    return new AnaLineRadioRXEditor(*this);
}

juce::AudioProcessor* JUCE_CALLTYPE createPluginFilter() {
    return new AnaLineRadioRXProcessor();
}

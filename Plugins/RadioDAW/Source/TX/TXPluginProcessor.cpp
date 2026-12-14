#include "TXPluginProcessor.h"
#include "TXPluginEditor.h"
#include <algorithm>
#include <cmath>

AnaLineRadioTXProcessor::AnaLineRadioTXProcessor()
    : AudioProcessor(BusesProperties()
                         .withInput("Input", juce::AudioChannelSet::stereo(), true)
                         .withOutput("Output", juce::AudioChannelSet::stereo(), true)),
      apvts(*this, nullptr, "PARAMETERS", analine::createTXParameterLayout()) {
    slotParam_ = apvts.getRawParameterValue("slot");
    inputGainParam_ = apvts.getRawParameterValue("inputGainDB");
    muteDryParam_ = apvts.getRawParameterValue("muteDry");
    coarseMHzParam_ = apvts.getRawParameterValue("carrierCoarseMHz");
    fineKHzParam_ = apvts.getRawParameterValue("carrierFineKHz");
    sync_.bind(apvts);
    bridge_.ensureConnected();
}

AnaLineRadioTXProcessor::~AnaLineRadioTXProcessor() {
    if (lastSlot_ >= 0) {
        bridge_.releaseTX(lastSlot_);
    }
}

bool AnaLineRadioTXProcessor::isBusesLayoutSupported(const BusesLayout& layouts) const {
    const auto& in = layouts.getMainInputChannelSet();
    const auto& out = layouts.getMainOutputChannelSet();
    if (in != juce::AudioChannelSet::mono() && in != juce::AudioChannelSet::stereo()) return false;
    if (out != juce::AudioChannelSet::mono() && out != juce::AudioChannelSet::stereo()) return false;
    return true;
}

void AnaLineRadioTXProcessor::prepareToPlay(double sampleRate, int samplesPerBlock) {
    currentSampleRate_ = sampleRate > 0.0 ? sampleRate : 48000.0;
    currentBlockSize_ = std::max(1, samplesPerBlock);
    resampler_.prepare(currentSampleRate_, currentBlockSize_);
    wasOffline_ = false;
    inputGainSmoother_.reset(currentSampleRate_, 0.005);
    dryThruSmoother_.reset(currentSampleRate_, 0.005);
    const float initGain = inputGainParam_ ? std::pow(10.0f, inputGainParam_->load(std::memory_order_relaxed) / 20.0f) : 1.0f;
    const float initDry = (muteDryParam_ && muteDryParam_->load(std::memory_order_relaxed) >= 0.5f) ? 0.0f : 1.0f;
    inputGainSmoother_.setCurrentAndTargetValue(initGain);
    dryThruSmoother_.setCurrentAndTargetValue(initDry);
    bridge_.ensureConnected();
    setLatencySamples(0);
}

void AnaLineRadioTXProcessor::releaseResources() {
    if (lastSlot_ >= 0) {
        bridge_.releaseTX(lastSlot_);
        lastSlot_ = -1;
    }
}

double AnaLineRadioTXProcessor::effectiveCarrierMHz() const noexcept {
    const double coarse = coarseMHzParam_ ? static_cast<double>(coarseMHzParam_->load(std::memory_order_relaxed)) : 100.0;
    const double fine = fineKHzParam_ ? static_cast<double>(fineKHzParam_->load(std::memory_order_relaxed)) : 0.0;
    return std::clamp(coarse + fine * 0.001, 1.8, 3000.0);
}

void AnaLineRadioTXProcessor::pullFromHostMirror() {
    if (!bridge_.ensureConnected()) return;
    auto* shm = bridge_.shm();
    const int slot = std::clamp(activeSlotIndex(), 0, RADIO_DAW_MAX_TX - 1);
    const auto& hp = shm->tx[slot].hostParams;

    auto setParam = [&](const char* id, float plainValue) {
        if (auto* p = apvts.getParameter(id)) {
            p->setValueNotifyingHost(p->convertTo0to1(plainValue));
        }
    };

    setParam("enabled", hp.enabled ? 1.0f : 0.0f);
    setParam("mode", static_cast<float>(hp.mode));
    setParam("carrierCoarseMHz", static_cast<float>(hp.carrierCoarseMHz));
    setParam("carrierFineKHz", static_cast<float>(hp.carrierFineKHz));
    setParam("powerDBm", hp.powerDBm);
    setParam("posXKm", hp.posXKm);
    setParam("posYKm", hp.posYKm);
    setParam("heightM", hp.heightM);
    setParam("toneHz", hp.toneHz);
    setParam("cwWpm", hp.cwWpm);
}

void AnaLineRadioTXProcessor::processBlock(juce::AudioBuffer<float>& buffer, juce::MidiBuffer&) {
    juce::ScopedNoDenormals noDenormals;

    const int numSamples = buffer.getNumSamples();
    const int numIn = buffer.getNumChannels();
    if (numSamples <= 0 || numIn <= 0) return;

    const int slot = std::clamp(
        slotParam_ ? static_cast<int>(std::lround(slotParam_->load(std::memory_order_relaxed))) : 0,
        0, RADIO_DAW_MAX_TX - 1);
    currentSlot_.store(slot, std::memory_order_relaxed);

    const float gainDB = inputGainParam_ ? inputGainParam_->load(std::memory_order_relaxed) : 0.0f;
    const float gainLinear = std::pow(10.0f, gainDB / 20.0f);
    const bool muteDry = muteDryParam_ ? (muteDryParam_->load(std::memory_order_relaxed) >= 0.5f) : true;
    inputGainSmoother_.setTargetValue(gainLinear);
    dryThruSmoother_.setTargetValue(muteDry ? 0.0f : 1.0f);

    const float* left = buffer.getReadPointer(0);
    const float* right = numIn > 1 ? buffer.getReadPointer(1) : nullptr;

    float peak = 0.0f;
    for (int i = 0; i < numSamples; ++i) {
        peak = std::max(peak, std::abs(left[i] * gainLinear));
        if (right) peak = std::max(peak, std::abs(right[i] * gainLinear));
    }
    inputPeakDB_.store(20.0f * std::log10(std::max(1e-5f, peak)), std::memory_order_relaxed);

    if (bridge_.ensureConnected()) {
        if (lastSlot_ >= 0 && lastSlot_ != slot) {
            bridge_.releaseTX(lastSlot_);
            radio_daw_ring_reset(&bridge_.shm()->tx[slot].audio);
        }
        lastSlot_ = slot;

        auto* shm = bridge_.shm();
        const bool offline = isNonRealtime();
        if (offline && !wasOffline_) {
            bridge_.notifyOfflineSessionStart();
            resampler_.reset();
            radio_daw_ring_reset(&shm->tx[slot].audio);
            sync_.markAllDirty();
        }
        wasOffline_ = offline;

        bridge_.publishTransport(getPlayHead(), offline);
        bridge_.heartbeatTX(slot, static_cast<int>(std::lround(currentSampleRate_)), numSamples, offline);
        sync_.syncToSlot(shm->tx[slot]);
        resampler_.pushToRing(&shm->tx[slot].audio, left, right, numSamples, inputGainSmoother_);
    } else {
        inputGainSmoother_.skip(numSamples);
    }

    // Click-free smooth dry mute/thru transition
    if (dryThruSmoother_.isSmoothing()) {
        for (int i = 0; i < numSamples; ++i) {
            const float d = dryThruSmoother_.getNextValue();
            for (int ch = 0; ch < numIn; ++ch) {
                buffer.getWritePointer(ch)[i] *= d;
            }
        }
    } else if (muteDry) {
        buffer.clear();
    }
}

void AnaLineRadioTXProcessor::getStateInformation(juce::MemoryBlock& destData) {
    auto state = apvts.copyState();
    std::unique_ptr<juce::XmlElement> xml(state.createXml());
    copyXmlToBinary(*xml, destData);
}

void AnaLineRadioTXProcessor::setStateInformation(const void* data, int sizeInBytes) {
    std::unique_ptr<juce::XmlElement> xml(getXmlFromBinary(data, sizeInBytes));
    if (xml && xml->hasTagName(apvts.state.getType())) {
        apvts.replaceState(juce::ValueTree::fromXml(*xml));
        sync_.markAllDirty();
    }
}

juce::AudioProcessorEditor* AnaLineRadioTXProcessor::createEditor() {
    return new AnaLineRadioTXEditor(*this);
}

juce::AudioProcessor* JUCE_CALLTYPE createPluginFilter() {
    return new AnaLineRadioTXProcessor();
}
